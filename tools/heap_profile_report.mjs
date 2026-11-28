#!/usr/bin/env node
// Reads build/logs/heapprofile_<s>s.txt (written by src/HeapProfile.cpp when the app runs with VGR_HEAP_PROFILE=1) and
// prints where the live heap is: by the module that asked for the memory, by the first function of OURS on the stack,
// and the biggest stacks with their frames named. Our exe is named with nm; other modules are named by their export
// table when they have one, else by module+offset.
//
//   node tools/heap_profile_report.mjs build/logs/heapprofile_20s.txt [--top 30] [--stacks 12]
import fs from 'fs';
import path from 'path';
import { makeSymbolizer } from './lib/pe_symbols.mjs';

const args = process.argv.slice(2);
const file = args.find(a => !a.startsWith('--'));
const opt = (n, d) => { const i = args.indexOf('--' + n); return i >= 0 ? Number(args[i + 1]) : d; };
if (!file) { console.error('usage: heap_profile_report.mjs <heapprofile_Ns.txt> [--top N] [--stacks N]'); process.exit(2); }
const TOP = opt('top', 30), NSTACKS = opt('stacks', 12);
const root = path.resolve(process.argv[1], "..", "..");
const buildDir = path.join(root, 'build');

const text = fs.readFileSync(file, 'utf8').split(/\r?\n/);
const header = text[0];
const stacks = [];
for (let i = 1; i < text.length; i++) {
    const m = /^S ([\d.]+) MB (\d+) blocks/.exec(text[i]);
    if (!m) continue;
    const frames = [];
    while (i + 1 < text.length && text[i + 1].startsWith('  ')) { frames.push(text[++i].trim()); }
    stacks.push({ mb: Number(m[1]), blocks: Number(m[2]), frames: frames.map(f => { const k = f.lastIndexOf('+0x'); return { mod: f.slice(0, k), rva: parseInt(f.slice(k + 3), 16) }; }) });
}

const { nameOf, hasSymbols } = makeSymbolizer(buildDir);

const RUNTIME = /^(ucrtbase|msvcrt|libstdc\+\+-6|ntdll|KERNEL32|KERNELBASE|libgcc_s_seh-1|api-ms-win.*|libwinpthread-1)\.dll$/i;
const byOwner = new Map(), byOurs = new Map();
let total = 0;
for (const s of stacks) {
    total += s.mb;
    const owner = s.frames.find(f => f.mod !== '?' && !RUNTIME.test(f.mod));
    const va = s.frames[0] && s.frames[0].mod === '?';
    const o = (va ? '[VirtualAlloc] ' : '') + (owner ? owner.mod : '(runtime only)');
    byOwner.set(o, (byOwner.get(o) || 0) + s.mb);
    const ours = s.frames.find(f => /appVGRPresenterUI\.exe/i.test(f.mod));
    const k = ours ? nameOf(ours) : '(none of our frames within the captured depth)';
    byOurs.set(k, (byOurs.get(k) || 0) + s.mb);
}
const show = (title, map) => {
    console.log(`\n== ${title}`);
    [...map.entries()].sort((a, b) => b[1] - a[1]).slice(0, TOP).forEach(([k, v]) => console.log(`${v.toFixed(1).padStart(8)} MB  ${k}`));
};
console.log(header);
console.log(`(stacks listed in the file: ${stacks.length}, ${total.toFixed(1)} MB)`);
show('by the module that asked for the memory (first non-runtime frame, leaf outward)', byOwner);
show('by the first function of OURS on the stack', byOurs);
console.log('\n== biggest stacks');
stacks.slice().sort((a, b) => b.mb - a.mb).slice(0, NSTACKS).forEach(s => {
    console.log(`\n${s.mb.toFixed(2)} MB in ${s.blocks} block(s)`);
    s.frames.forEach(f => console.log('    ' + nameOf(f)));
});
