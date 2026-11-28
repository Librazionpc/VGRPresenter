// Names a `module+0xRVA` frame from the app's own logs (GuiStall samples, heap profiles). Our exe is named with nm (it
// keeps its symbols; ImageBase 0x140000000), any other DLL by its export table — for Qt that is most of its public
// functions, so the nearest export below an address is a good guess at the function it sits in. QML compiled ahead of
// time lives in our exe, so its frames name the .qml file and function.
import fs from 'fs';
import path from 'path';
import { execFileSync, spawnSync } from 'child_process';

const NM = process.env.NM_BIN || 'C:/msys64/ucrt64/bin/nm.exe';
const CPPFILT = process.env.CPPFILT_BIN || 'C:/msys64/ucrt64/bin/c++filt.exe';

export function makeSymbolizer(buildDir) {
    const DLL_DIRS = [buildDir, 'C:/Qt/6.11.1/mingw_64/bin', 'C:/msys64/ucrt64/bin', 'C:/Windows/System32'];
    const cache = new Map();

    function peExports(file) {
        const b = fs.readFileSync(file);
        const pe = b.readUInt32LE(0x3c);
        const nsec = b.readUInt16LE(pe + 6), optSize = b.readUInt16LE(pe + 20);
        const opt = pe + 24, magic = b.readUInt16LE(opt);
        const ddOff = opt + (magic === 0x20b ? 112 : 96);
        const expRva = b.readUInt32LE(ddOff);
        if (!expRva) return [];
        const secs = [];
        for (let i = 0; i < nsec; i++) { const o = opt + optSize + i * 40; secs.push({ va: b.readUInt32LE(o + 12), size: Math.max(b.readUInt32LE(o + 8), b.readUInt32LE(o + 16)), raw: b.readUInt32LE(o + 20) }); }
        const off = rva => { for (const sc of secs) if (rva >= sc.va && rva < sc.va + sc.size) return rva - sc.va + sc.raw; return -1; };
        const e = off(expRva);
        const nNames = b.readUInt32LE(e + 24), fns = off(b.readUInt32LE(e + 28)), names = off(b.readUInt32LE(e + 32)), ords = off(b.readUInt32LE(e + 36));
        const out = [];
        for (let i = 0; i < nNames; i++) {
            const no = off(b.readUInt32LE(names + i * 4)); let end = no; while (b[end]) end++;
            const ord = b.readUInt16LE(ords + i * 2); const rva = b.readUInt32LE(fns + ord * 4);
            if (rva && rva < 0x7fffffff) out.push([rva, b.toString('latin1', no, end)]);
        }
        out.sort((x, y) => x[0] - y[0]);
        const r = spawnSync(CPPFILT, [], { input: out.map(x => x[1]).join('\n'), maxBuffer: 1 << 28 });
        if (r.status === 0) { const dm = r.stdout.toString().split(/\r?\n/); out.forEach((x, i) => { if (dm[i]) x[1] = dm[i]; }); }
        return out;
    }

    function load(mod) {
        if (cache.has(mod)) return cache.get(mod);
        let syms = [];
        try {
            const exe = path.join(buildDir, mod);
            if (/^appVGRPresenterUI\.exe$/i.test(mod) && fs.existsSync(exe)) {
                const out = execFileSync(NM, ['-n', '-C', '--defined-only', exe], { maxBuffer: 1 << 30 }).toString();
                const base = 0x140000000;
                for (const line of out.split(/\r?\n/)) {
                    const m = /^([0-9a-f]+) \w (.+)$/.exec(line);
                    if (m) syms.push([parseInt(m[1], 16) - base, m[2]]);
                }
            } else {
                const dir = DLL_DIRS.find(d => fs.existsSync(path.join(d, mod)));
                if (dir) syms = peExports(path.join(dir, mod));
            }
        } catch (e) { /* no symbols */ }
        cache.set(mod, syms);
        return syms;
    }

    // f = { mod, rva }; the function's name without its argument list, or module+offset when nothing names it.
    function nameOf(f, width = 110) {
        const syms = load(f.mod);
        if (!syms.length) return `${f.mod}+0x${f.rva.toString(16)}`;
        let lo = 0, hi = syms.length - 1, best = -1;
        while (lo <= hi) { const mid = (lo + hi) >> 1; if (syms[mid][0] <= f.rva) { best = mid; lo = mid + 1; } else hi = mid - 1; }
        return best < 0 ? `${f.mod}+0x${f.rva.toString(16)}` : syms[best][1].replace(/\(.*$/, '').slice(0, width);
    }

    return { nameOf, hasSymbols: mod => load(mod).length > 0 };
}

// "Qt6Core.dll+0x99b91" -> { mod: 'Qt6Core.dll', rva: 0x99b91 }
export function parseFrame(text) {
    const k = text.lastIndexOf('+0x');
    return { mod: text.slice(0, k), rva: parseInt(text.slice(k + 3), 16) };
}
