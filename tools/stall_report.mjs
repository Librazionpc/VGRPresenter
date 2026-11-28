#!/usr/bin/env node
// Where the interface thread froze: reads the `GuiStall:` samples in engine.log (written when the stall sampler runs —
// any non-deployment launch, e.g. tools/dev_cycle.sh or a selftest/soak) and names their frames.
//
//   node tools/stall_report.mjs [build/logs/engine.log ...] [--min 300] [--max 5000] [--top 25] [--stalls 12]
//
// Each sample is weighted by the time it stands for (the gap since the previous sample of the same stall), so a
// 3-second freeze sampled every 250 ms outweighs a 120 ms hiccup sampled 6 times. Tables:
//   * inclusive — the share of frozen time a function was anywhere on the stack (what to fix)
//   * leaf      — the share it was the innermost named frame (what the thread was literally doing)
//   * our code  — the innermost frame of OUR exe (C++ or ahead-of-time compiled QML), and any frame of it on the stack
//   * the longest stalls, each with the call that was traced into the interface and its dominant frames.
import fs from 'fs';
import path from 'path';
import { makeSymbolizer, parseFrame } from './lib/pe_symbols.mjs';

const args = process.argv.slice(2);
const opt = (n, d) => { const i = args.indexOf('--' + n); return i >= 0 ? Number(args[i + 1]) : d; };
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..');
const buildDir = path.join(root, 'build');
const files = args.filter((a, i) => !a.startsWith('--') && !(i > 0 && args[i - 1].startsWith('--')));
if (!files.length) files.push(path.join(buildDir, 'logs', 'engine.log'));
const MIN = opt('min', 300), MAX = opt('max', Infinity), TOP = opt('top', 25), NSTALLS = opt('stalls', 12);
const { nameOf } = makeSymbolizer(buildDir);

const RUNTIME = /^(ucrtbase|msvcrt|libstdc\+\+-6|ntdll|KERNEL32|KERNELBASE|libgcc_s_seh-1|api-ms-win.*|libwinpthread-1|win32u|USER32|\?)\.dll$|^\?$/i;
const OURS = /^appVGRPresenterUI\.exe$/i;

const stalls = [];
let cur = null;
for (const file of files) {
    for (const line of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
        let m = /^(\S+) .*GuiStall: interface thread silent for (\d+) ms - sample (\d+):(.*)$/.exec(line);
        if (m) {
            const ms = Number(m[2]);
            if (!cur || Number(m[3]) === 1) { cur = { at: m[1], samples: [], worst: 0, call: '' }; }
            const prev = cur.samples.length ? cur.samples[cur.samples.length - 1].ms : 0;
            cur.samples.push({ ms, weight: Math.max(1, ms - prev), frames: m[4].trim().split(/\s+/).map(parseFrame) });
            continue;
        }
        m = /GuiStall: the interface thread was silent for about (\d+) ms(?: - last traced call: (.*))?$/.exec(line);
        if (m && cur) {
            cur.worst = Number(m[1]);
            cur.call = m[2] || '';
            stalls.push(cur);
            cur = null;
        }
    }
}

const big = stalls.filter(s => s.worst >= MIN && s.worst <= MAX);   // --max leaves out freezes the OS caused (paging): few samples, each standing for seconds
const totalMs = stalls.reduce((a, s) => a + s.worst, 0);
console.log(`${stalls.length} stalls, ${(totalMs / 1000).toFixed(1)} s frozen in all; ${big.length} of ${MIN}${MAX < Infinity ? '-' + MAX : '+'} ms ` +
            `(${(big.reduce((a, s) => a + s.worst, 0) / 1000).toFixed(1)} s); worst ${Math.max(0, ...stalls.map(s => s.worst))} ms`);

const leafName = frames => { const f = frames.find(x => !RUNTIME.test(x.mod)); return f ? nameOf(f, 90) : '(runtime / unknown)'; };
const oursName = frames => { const f = frames.find(x => OURS.test(x.mod)); return f ? nameOf(f, 140) : '(none of ours in the captured depth)'; };

const inclusive = new Map(), leaf = new Map(), ours = new Map(), oursIncl = new Map();
let weightAll = 0;
for (const s of big) {
    // the samples' weights sum to roughly the stall's length; scale them so each stall counts for its measured worst
    const sum = s.samples.reduce((a, x) => a + x.weight, 0) || 1;
    for (const smp of s.samples) {
        const w = smp.weight * s.worst / sum;
        weightAll += w;
        const seen = new Set(smp.frames.filter(f => !RUNTIME.test(f.mod)).map(f => nameOf(f, 90)));
        for (const n of seen) inclusive.set(n, (inclusive.get(n) || 0) + w);
        const seenOurs = new Set(smp.frames.filter(f => OURS.test(f.mod)).map(f => nameOf(f, 140)));
        for (const n of seenOurs) oursIncl.set(n, (oursIncl.get(n) || 0) + w);
        const l = leafName(smp.frames); leaf.set(l, (leaf.get(l) || 0) + w);
        const o = oursName(smp.frames); ours.set(o, (ours.get(o) || 0) + w);
    }
}
const show = (title, map) => {
    console.log(`\n== ${title}`);
    [...map.entries()].sort((a, b) => b[1] - a[1]).slice(0, TOP)
        .forEach(([k, v]) => console.log(`${(v / 1000).toFixed(1).padStart(6)} s ${(100 * v / (weightAll || 1)).toFixed(0).padStart(3)}%  ${k}`));
};
show('inclusive (on the stack anywhere)', inclusive);
show('leaf (innermost named frame)', leaf);
show('innermost frame of our exe', ours);
show('our exe, anywhere on the stack', oursIncl);

const calls = new Map();
for (const s of big) { const k = s.call || '(no traced call)'; const e = calls.get(k) || { n: 0, ms: 0 }; e.n++; e.ms += s.worst; calls.set(k, e); }
console.log('\n== by the call traced into the interface when the stall began');
[...calls.entries()].sort((a, b) => b[1].ms - a[1].ms).slice(0, TOP)
    .forEach(([k, e]) => console.log(`${(e.ms / 1000).toFixed(1).padStart(6)} s ${String(e.n).padStart(4)}x  ${k}`));

console.log('\n== longest stalls');
for (const s of big.slice().sort((a, b) => b.worst - a.worst).slice(0, NSTALLS)) {
    console.log(`\n${s.at}  ${s.worst} ms  ${s.call ? 'traced: ' + s.call : ''}`);
    const byOurs = new Map();
    for (const smp of s.samples) { const k = oursName(smp.frames) + '  <- leaf ' + leafName(smp.frames); byOurs.set(k, (byOurs.get(k) || 0) + 1); }
    [...byOurs.entries()].sort((a, b) => b[1] - a[1]).slice(0, 5).forEach(([k, n]) => console.log(`   ${String(n).padStart(3)}x ${k}`));
}
