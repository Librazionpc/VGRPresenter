#!/usr/bin/env node
// Splitting a show's long slides by max words — tests for qml/components/SlideSplit.js (Shows · Slide options:
// "Split long verses" + "Max words per slide"; the Show page presents and plays these parts).
//
//   node tools/tests/slide_split_test.mjs        (or: ctest -R slide_split)
//
// As history_window_test.mjs does, the QML `.pragma library` line is dropped and the file is run as-is.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join } from "node:path";

const root = join(fileURLToPath(new URL(".", import.meta.url)), "..", "..");
const source = readFileSync(join(root, "qml", "components", "SlideSplit.js"), "utf8")
    .replace(/^\s*\.pragma\s+library\s*$/m, "");
const S = new Function(source + `
    return { wordCount, contentBlockIndex, chunks, packLines, split, firstPartOf, itemPages, splitByItems };`)();

let checks = 0;
const failures = [];
function check(name, actual, expected) {
    ++checks;
    const a = JSON.stringify(actual), e = JSON.stringify(expected);
    if (a !== e)
        failures.push(`${name}\n    expected ${e}\n    got      ${a}`);
}

// The chorus of "3 THEY COME" (51 words, 9 lines).
const chorus = "CHORUS\nSince Jesus has set me free,\nI’m happy as heart can be;\nNo longer I bear the burden of care,\n"
    + "His yoke is so sweet to me.\nMy soul was as black as night,\nBut darkness has taken flight;\n"
    + "Now I shout the victory\nFor Jesus has set me free.";
const slide = (title, text, extra = {}) => ({ id: "s-" + title, title,
    blocks: [{ id: "item-1", kind: "text", text }], ...extra });

check("wordCount", S.wordCount(chorus), 51);
check("wordCount empty", S.wordCount("  \n "), 0);

// ---- between lines ----
const parts = S.chunks(chorus, 20);
check("chunks: every part within the limit", parts.every((p) => S.wordCount(p) <= 20), true);
check("chunks: no word lost", parts.map(S.wordCount).reduce((a, b) => a + b, 0), 51);
check("chunks: cut between lines (no line split)", parts.join("\n"), chorus);
check("chunks: the heading stays with its first lines", parts[0].split("\n")[0], "CHORUS");
check("chunks: the limit above the whole text gives one part", S.chunks(chorus, 100), [chorus]);
// EVEN: as few parts as packing them full needs, but no lonely last line
check("chunks: as few parts as packing them full", S.chunks(chorus, 20).length, S.packLines(chorus, 20, 20).length);
check("chunks: the words are spread (no part under half the biggest)",
      (() => { const w = S.chunks(chorus, 20).map(S.wordCount); return Math.min(...w) * 2 >= Math.max(...w); })(), true);
check("chunks: packing full would have left the last line alone", S.wordCount(S.packLines(chorus, 20, 20).at(-1)) <= 6, true);
// a single line over the limit is cut by words, on a part of its own
check("chunks: a long line alone is cut by words, evenly",
      S.chunks("one two three four five six seven", 3), ["one two three", "four five", "six seven"]);
check("chunks: 47 words at 20 are 16/16/15, not 20/20/7",
      S.chunks(Array.from({ length: 47 }, (_, i) => "w" + i).join(" "), 20).map(S.wordCount), [16, 16, 15]);
check("chunks: short lines around a long one keep their own parts",
      S.chunks("a b\none two three four five\nc d", 3), ["a b", "one two three", "four five", "c d"]);
check("chunks: blank lines at the edges of a part are dropped", S.chunks("\n\na b\n\n", 5), ["a b"]);

// ---- slides ----
const show = [slide("Verse 1", "short verse here"), slide("Chorus", chorus, { nextTimer: 8 })];
const off = S.split(show, 20, false);
check("split off: the slides as they are", off.map((s) => s.title), ["Verse 1", "Chorus"]);
check("split off: tagged with their source", off.map((s) => s._sourceIndex), [0, 1]);
const on = S.split(show, 20, true);
check("split on: a short slide is untouched", on[0].title, "Verse 1");
check("split on: the long one becomes numbered parts",
      on.slice(1).map((s) => s.title), on.slice(1).map((s, k) => "Chorus " + (k + 1) + "/" + (on.length - 1)));
check("split on: parts know their source and place",
      on.slice(1).map((s) => [s._sourceIndex, s._part, s._parts]),
      on.slice(1).map((s, k) => [1, k, on.length - 1]));
check("split on: the content block carries the part", on[1].blocks[0].text, S.chunks(chorus, 20)[0]);
check("split on: the stored slide is not changed", show[1].blocks[0].text, chorus);
check("split on: the slide's other fields ride along", on[1].nextTimer, 8);
check("split on: the id stays the stored slide's (its template resolves by it)", on[1].id, "s-Chorus");
check("firstPartOf", S.firstPartOf(on, 1), 1);

// ---- per item: Max lines / Max words on one item; the other items stay where they are ----
{
    const list = "A\nB\nC\nD\nE\nF\nG";
    const dyn = { id: "d1", title: "", blocks: [
        { id: "title", kind: "text", text: "Today's readings" },
        { id: "list", kind: "text", text: "{variable_v5}", meta: { maxLines: 3 } },
        { id: "clock", kind: "clock" }] };
    const resolve = (t) => t === "{variable_v5}" ? list : t;
    const pages = S.splitByItems([dyn], resolve);
    check("items: 7 lines at max 3 lines are 3 slides", pages.length, 3);
    check("items: the limited item shows its next lines", pages.map((p) => p.blocks[1].text), ["A\nB\nC", "D\nE\nF", "G"]);
    check("items: every other item stays as it is", pages.map((p) => [p.blocks[0].text, p.blocks[2].kind]),
          [["Today's readings", "clock"], ["Today's readings", "clock"], ["Today's readings", "clock"]]);
    check("items: parts know their source", pages.map((p) => [p._sourceIndex, p._part, p._parts]), [[0, 0, 3], [0, 1, 3], [0, 2, 3]]);
    check("items: within the limit the slide is untouched (its variable still resolves live)",
          S.splitByItems([dyn], (t) => t === "{variable_v5}" ? "A\nB" : t)[0].blocks[1].text, "{variable_v5}");
    check("items: max words cuts evenly",
          S.itemPages("one two three four five six seven", 0, 3), ["one two three", "four five", "six seven"]);
    // 2 lines a page ("a b c d / e", "f"), then 3 words a page: the first page's 4-word line is cut evenly
    check("items: max lines and max words together", S.itemPages("a b c d\ne\nf", 2, 3), ["a b", "c d", "e", "f"]);
    // two limited items: the slide is as many slides as the longer needs; the shorter shows nothing once out
    const two = { blocks: [
        { kind: "text", text: "1\n2\n3\n4", meta: { maxLines: 1 } },
        { kind: "text", text: "x\ny", meta: { maxLines: 1 } }] };
    check("items: the longest limited item sets the count; a shorter one runs out empty",
          S.splitByItems([two]).map((p) => [p.blocks[0].text, p.blocks[1].text]),
          [["1", "x"], ["2", "y"], ["3", ""], ["4", ""]]);
    // a NUMBERED item is numbered once, whole: its second part carries on at 4, and is marked already numbered
    const numberedSlide = { blocks: [{ kind: "text", text: list, meta: { maxLines: 3, list: "decimal" } }] };
    const number = (t) => t.split("\n").map((line, n) => (n + 1) + ". " + line).join("\n");
    const numberedParts = S.splitByItems([numberedSlide], null, (t, style) => style === "decimal" ? number(t) : t);
    check("items: a numbered list carries on across parts",
          numberedParts.map((p) => p.blocks[0].text), ["1. A\n2. B\n3. C", "4. D\n5. E\n6. F", "7. G"]);
    check("items: its parts are marked already numbered", numberedParts.map((p) => p.blocks[0].meta.list), ["none", "none", "none"]);
    check("items: the stored item keeps its own list style", numberedSlide.blocks[0].meta.list, "decimal");
    // then Shows' "Split long verses" keeps each part's source
    check("items then split: the source index survives", S.split(pages, 100, true).map((p) => p._sourceIndex), [0, 0, 0]);
}
check("firstPartOf missing", S.firstPartOf(on, 7), -1);
// the main text block is the one with the most words; a slide with no text is never split
check("contentBlockIndex picks the longest text block",
      S.contentBlockIndex({ blocks: [{ kind: "text", text: "Title" }, { kind: "image" }, { kind: "text", text: chorus }] }), 2);
// A reading tab's slide (History's Make show): the passage block is split, the reference block rides on every part.
{
    const verses = Array.from({ length: 47 }, (_, i) => "w" + i).join(" ");
    const made = { id: "", title: "", contentType: "scripture", body: verses, blocks: [
        { id: "item-2", bind: "text", kind: "text", text: verses },
        { id: "item-4", bind: "ref", kind: "text", text: "Genesis 1:1-3" }] };
    const parts = S.split([made], 20, true);
    check("split: a reading slide is split too", parts.length, 3);
    check("split: its passage block carries each part", parts.map((p) => S.wordCount(p.blocks[0].text)), [16, 16, 15]);
    check("split: its reference stays on every part", parts.map((p) => p.blocks[1].text), ["Genesis 1:1-3", "Genesis 1:1-3", "Genesis 1:1-3"]);
    check("split: the body (what the tab's template draws) carries each part too",
          parts.map((p) => p.body), parts.map((p) => p.blocks[0].text));
    check("split: a body that is not the passage is left alone",
          S.split([Object.assign({}, made, { body: "something else" })], 20, true).map((p) => p.body),
          ["something else", "something else", "something else"]);
}
check("split: a slide without text stays whole", S.split([{ title: "Pic", blocks: [{ kind: "image" }] }], 3, true).length, 1);
// A list built line by line ends in a newline: that is not one more page (it used to play as an extra, blank slide).
check("items: a trailing newline is not a page", S.itemPages("a\nb\nc\n", 3, 0), ["a\nb\nc"]);
check("items: trailing blank lines are not pages", S.itemPages("a\nb\nc\n\n\n", 2, 0), ["a\nb", "c"]);
check("items: a page of blank lines only is dropped", S.itemPages("a\n\n\n\nb", 2, 0), ["a\n", "b"]);
{
    const limited = { title: "L", blocks: [{ kind: "text", text: "a\nb\nc\nd\n", meta: { maxLines: 2 } }] };
    check("items: a trailing newline adds no slide", S.splitByItems([limited]).length, 2);
    const plain = [{ title: "P", blocks: [{ kind: "text", text: "x" }] }];
    check("items: slides with no limit come back as they are (no copy)", S.splitByItems(plain), plain);
    check("items: ...and split still tags their stored index", S.split(S.splitByItems(plain), 40, false)[0]._sourceIndex, 0);
}

if (failures.length > 0) {
    console.log(failures.join("\n"));
    console.log(`slide_split: FAIL ${failures.length} of ${checks} checks`);
    process.exit(1);
}
console.log(`slide_split: PASS ${checks} checks`);
