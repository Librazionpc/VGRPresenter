#!/usr/bin/env node
// AOT BARE-READ GUARD — a QML binding that READS a value only to depend on it
// (`ShowService.peekRevision` or `void root.userRevision` as a statement of its own) loses that
// dependency when qmlcachegen compiles the binding to C++: the value goes nowhere, so the read is
// dropped, and the binding is never re-run when the value changes. Found on the Dynamic shows page:
// every thumbnail answered "pending" once and stayed blank for the whole run.
//
// The interpreter keeps such reads, so only COMPILED bindings are at risk. This scan reads the
// compiler's own record (build/.rcc/qmlcache/**/*.aotstats: which functions compiled, at which
// file:line) and, for each compiled binding / function, looks for a statement that is nothing but a
// read. The fix is to USE the value (`const rev = X.revision; return rev >= 0 && ...`).
//
//   node tools/check_aot_bare_reads.mjs            # findings, exit 1 when there are any
//   node tools/check_aot_bare_reads.mjs --list     # compact file:line list
//
// Needs a build (the .aotstats files are written by qmlcachegen).
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1")), "..");
const cacheDir = path.join(root, "build", ".rcc", "qmlcache");
const listOnly = process.argv.includes("--list");

function walk(dir, out) {
    if (!fs.existsSync(dir))
        return out;
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, e.name);
        if (e.isDirectory())
            walk(p, out);
        else if (e.name.endsWith(".aotstats"))
            out.push(p);
    }
    return out;
}

// The body of the binding / function that starts at (line, column): from the first "{" at or after
// that point to its matching "}". A one-line binding with no block has no statements to check.
function bodyAt(lines, line, column) {
    let depth = 0, started = false, inStr = null;
    const out = [];
    for (let i = line - 1; i < lines.length; ++i) {
        const text = lines[i];
        let from = i === line - 1 ? Math.max(0, column - 1) : 0;
        let seg = "";
        for (let c = from; c < text.length; ++c) {
            const ch = text[c];
            if (inStr) {
                if (ch === "\\") { seg += ch + (text[c + 1] ?? ""); ++c; continue; }
                if (ch === inStr) inStr = null;
                seg += ch;
                continue;
            }
            if (ch === "/" && text[c + 1] === "/") break;            // the rest is a comment
            if (ch === '"' || ch === "'" || ch === "`") { inStr = ch; seg += ch; continue; }
            if (ch === "{") { ++depth; started = true; if (depth === 1) { seg = ""; continue; } }
            if (ch === "}") { --depth; if (started && depth === 0) { out.push({ line: i + 1, text: seg }); return out; } }
            if (!started)
                continue;
            seg += ch;
        }
        // A binding / function whose block does not open on its own line is a one-line expression:
        // it has no statements of its own (and the next block in the file is somebody else's).
        if (!started)
            return [];
        out.push({ line: i + 1, text: seg });
        inStr = null;
    }
    return out;
}

const BARE = /^\s*(void\s+)?[A-Za-z_$][\w$]*(\.[A-Za-z_$][\w$]*)+\s*;?\s*$/;
const findings = [];
for (const stats of walk(cacheDir, [])) {
    let json;
    try { json = JSON.parse(fs.readFileSync(stats, "utf8")); } catch { continue; }
    for (const m of json.modules ?? [])
        for (const f of m.moduleFiles ?? []) {
            const file = f.filePath;
            if (!file || !fs.existsSync(file))
                continue;
            const lines = fs.readFileSync(file, "utf8").split(/\r?\n/);
            for (const e of f.entries ?? []) {
                if (e.codegenResult !== 0)
                    continue;                      // interpreted: the read is kept
                // (each statement on the line: a one-line block `{ void X.map; return … }` holds two, and
                // its bare read was missed while only whole lines were judged)
                for (const stmt of bodyAt(lines, e.line, e.column))
                    for (const part of stmt.text.split(";"))
                        if (BARE.test(part) && part.trim() !== "")
                            findings.push({ file: path.relative(root, file).replace(/\\/g, "/"), line: stmt.line,
                                            fn: e.functionName, text: part.trim() });
            }
        }
}
// A SIGNAL READ AS A DEPENDENCY (`void GroupListModel.rosterChanged`) is wrong compiled OR interpreted: a
// signal is not a property, so nothing is tracked. Every .qml file, every binding.
function qmlFiles(dir, out) {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, e.name);
        if (e.isDirectory())
            qmlFiles(p, out);
        else if (e.name.endsWith(".qml"))
            out.push(p);
    }
    return out;
}
const SIGNAL_READ = /(^|[{;]\s*)(void\s+)?([A-Za-z_$][\w$]*(\.[A-Za-z_$][\w$]*)*\.[a-z][\w$]*Changed)\s*(;|$|\/\/)/;
for (const file of qmlFiles(path.join(root, "qml"), [])) {
    const lines = fs.readFileSync(file, "utf8").split(/\r?\n/);
    lines.forEach((text, i) => {
        const code = text.replace(/\/\/.*$/, "");
        const m = SIGNAL_READ.exec(code);
        if (m && !/\b(function|on[A-Z]\w*\s*:|connect|disconnect|emit)\b/.test(code) && !/\(\s*$/.test(code))
            findings.push({ file: path.relative(root, file).replace(/\\/g, "/"), line: i + 1, fn: "signal read",
                            text: code.trim() + "   (a signal is not a property: nothing is tracked)" });
    });
}

const seen = new Set();
const unique = findings.filter((x) => { const k = x.file + ":" + x.line; if (seen.has(k)) return false; seen.add(k); return true; });
for (const x of unique)
    console.log(listOnly ? `${x.file}:${x.line}` : `${x.file}:${x.line}  [${x.fn}]  ${x.text}`);
console.log(unique.length === 0 ? "aot-bare-reads: PASS" : `aot-bare-reads: FAIL (${unique.length} dropped dependencies)`);
process.exit(unique.length === 0 ? 0 : 1);
