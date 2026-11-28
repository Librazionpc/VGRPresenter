.pragma library
// SPLITTING A SHOW'S LONG SLIDES BY MAX WORDS (Shows · Slide options: "Split long verses" + "Max words per slide").
//
// The Bible and The Table page a passage by the same max-words number; a show's slide is a stanza, so it is
// split BETWEEN ITS LINES: lines are packed onto a slide while the slide stays within the limit, and a single
// line is only cut (by words) when that line alone is over it. Nothing is written to the show: the split is
// how the Show page presents and plays it, and changing the number re-splits at once.
//
// Each presented slide is a copy of its source with:
//   _sourceIndex  which stored slide it came from (the list view and editing work on the stored slides),
//   _part / _parts  its place in that slide (0-based) and how many parts the slide became,
//   the content block's text replaced by its part, and the title numbered ("Chorus 1/2").
// Pure functions — tested by tools/tests/slide_split_test.mjs.

function wordCount(text) {
    const m = String(text ?? "").match(/\S+/g)
    return m ? m.length : 0
}

// The slide's main text block: the text block with the most words (what a template's body box is filled with).
function contentBlockIndex(slide) {
    const blocks = (slide && slide.blocks) ? slide.blocks : []
    let best = -1
    let bestWords = 0
    for (let i = 0; i < blocks.length; ++i) {
        const b = blocks[i]
        if (!b || String(b.kind ?? "") !== "text")
            continue
        const w = wordCount(b.text)
        if (w > bestWords) {
            best = i
            bestWords = w
        }
    }
    return best
}

// The text, cut into parts of at most `maxWords` words, between lines where it can be — and EVEN: the fewest
// parts the limit allows, with the lines spread across them (13/14/12/9 words, not 13/14/16/5 — packing each
// part full left the last line alone on a slide, where the template's grow-to-fit blew it up).
function chunks(text, maxWords) {
    const max = Math.max(1, Math.floor(Number(maxWords) || 0))
    const full = packLines(text, max, max)
    if (full.length <= 1)
        return full
    let total = 0
    for (const part of full)
        total += wordCount(part)
    // The smallest per-part target that still needs no more parts than packing them full.
    for (let target = Math.ceil(total / full.length); target < max; ++target) {
        const even = packLines(text, target, max)
        if (even.length <= full.length)
            return even
    }
    return full
}

// Lines packed onto parts while a part stays within `target` words. A line over `max` (the real limit) is cut by
// words on parts of its own; a line within the limit but over the target simply takes a part to itself.
function packLines(text, target, max) {
    const lines = String(text ?? "").split("\n")
    const out = []
    let current = []
    let count = 0
    const flush = () => {
        // (blank lines at the edges of a part are dropped; blank lines inside it are kept)
        while (current.length > 0 && current[0].trim() === "")
            current.shift()
        while (current.length > 0 && current[current.length - 1].trim() === "")
            current.pop()
        if (current.length > 0)
            out.push(current.join("\n"))
        current = []
        count = 0
    }
    for (const line of lines) {
        const w = wordCount(line)
        if (w > max) {
            // ONE LINE OVER THE LIMIT on its own (a verse paragraph is one long line): it starts a part of its own
            // and is cut by words into EVEN pieces — the fewest the limit allows (47 words at 20: 16/16/15, not
            // 20/20/7).
            flush()
            const words = line.trim().split(/\s+/)
            const pieces = Math.ceil(words.length / max)
            const base = Math.floor(words.length / pieces)
            const extra = words.length % pieces   // (the first `extra` pieces take one word more)
            for (let k = 0, at = 0; k < pieces; ++k) {
                const size = base + (k < extra ? 1 : 0)
                out.push(words.slice(at, at + size).join(" "))
                at += size
            }
            continue
        }
        if (count + w > target && count > 0)
            flush()
        current.push(line)
        count += w
    }
    flush()
    return out
}

// The slides as the Show page presents them. `on` false (or no limit) gives every slide as it is, tagged.
function split(slides, maxWords, on) {
    const out = []
    const list = slides || []
    for (let i = 0; i < list.length; ++i) {
        const slide = list[i]
        // (a slide already split by its items keeps the stored slide it came from)
        const source = slide._sourceIndex ?? i
        const whole = Object.assign({}, slide, { _sourceIndex: source, _part: slide._part ?? 0, _parts: slide._parts ?? 1 })
        // (a slide a reading tab made — History's Make show — is split the same way: its passage block is the
        // main one, and its reference block stays on every part)
        const bi = on ? contentBlockIndex(slide) : -1
        if (bi < 0 || !(Number(maxWords) > 0) || wordCount(slide.blocks[bi].text) <= Number(maxWords)) {
            out.push(whole)
            continue
        }
        const parts = chunks(slide.blocks[bi].text, maxWords)
        if (parts.length <= 1) {
            out.push(whole)
            continue
        }
        const title = String(slide.title ?? "")
        // A READING TAB'S SLIDE keeps its passage twice: in the block, and in the slide's own `body` — which is
        // what that tab's template draws (the outputs bind the body, not the block). When the body IS that passage,
        // each part replaces it too; otherwise the parts all drew the whole verse.
        const blockText = String(slide.blocks[bi].text ?? "").trim()
        const bodyIsPassage = String(slide.body ?? "").trim() === blockText
        const textIsPassage = String(slide.text ?? "").trim() === blockText
        for (let k = 0; k < parts.length; ++k) {
            const blocks = slide.blocks.slice()
            blocks[bi] = Object.assign({}, blocks[bi], { text: parts[k] })
            const part = Object.assign({}, slide, {
                blocks: blocks,
                title: (title !== "" ? title + " " : "") + (k + 1) + "/" + parts.length,
                _sourceIndex: source, _part: k, _parts: parts.length
            })
            if (bodyIsPassage)
                part.body = parts[k]
            if (textIsPassage)
                part.text = parts[k]
            out.push(part)
        }
    }
    return out
}

// ---- PER ITEM: an item's own Max lines / Max words (the Edit canvas's right-click menu) --------------------------
// A text item (a variable's too) carrying meta.maxLines and/or meta.maxWords is cut into pages; its slide plays as
// many slides as its longest limited item needs. On each, a limited item shows its next page (nothing once it has
// run out) and EVERY OTHER ITEM STAYS WHERE IT IS. `resolve(text)` turns {variable_…} tokens into their words (the
// page is cut from what is shown, not from the token). A slide with no limited item — or one within its limits —
// is given back as it is (its variables keep resolving live).
function itemPages(text, maxLines, maxWords) {
    const lines = Number(maxLines) || 0
    const words = Number(maxWords) || 0
    // (blank lines at the end are not lines to page: a list built line by line ends in a newline, and its last
    // "page" would be an empty slide)
    let pages = [String(text ?? "").replace(/(?:\s*\n)+\s*$/, "")]
    if (lines > 0) {
        const all = pages[0].split("\n")
        pages = []
        for (let i = 0; i < all.length; i += lines)
            pages.push(all.slice(i, i + lines).join("\n"))
    }
    if (words > 0) {
        const out = []
        for (const page of pages)
            for (const part of (wordCount(page) > words ? chunks(page, words) : [page]))
                out.push(part)
        pages = out
    }
    pages = pages.filter((page) => page.trim() !== "")
    return pages.length > 0 ? pages : [""]
}

function hasItemLimit(slide) {
    for (const block of (slide && slide.blocks) || []) {
        const meta = block && block.meta ? block.meta : {}
        if (block && String(block.kind ?? "") === "text" && (Number(meta.maxLines) > 0 || Number(meta.maxWords) > 0))
            return true
    }
    return false
}

// `formatList(text, style)` (optional) puts an item's list markers on ("1. ", "• "): a NUMBERED item is numbered
// ONCE, whole, before it is cut — its parts then carry on (4., 5., 6. on the second page) instead of each starting at
// 1 again — and the parts are marked as already numbered (meta.list "none"), so nothing numbers them a second time.
function splitByItems(slides, resolve, formatList) {
    const list = slides || []
    // NO ITEM LIMITS ANYWHERE (most shows): the slides as they are — `split` tags them by their index, which is then
    // still the stored index — so they are not copied twice, and no variable is resolved (nothing re-splits as one
    // changes).
    if (!list.some(hasItemLimit))
        return list
    const out = []
    for (let i = 0; i < list.length; ++i) {
        const slide = list[i]
        const blocks = slide.blocks || []
        const paged = {}            // block index -> its pages
        let count = 1
        for (let b = 0; b < blocks.length; ++b) {
            const block = blocks[b]
            const meta = block && block.meta ? block.meta : {}
            if (!block || String(block.kind ?? "") !== "text" || !(Number(meta.maxLines) > 0 || Number(meta.maxWords) > 0))
                continue
            let shown = resolve ? String(resolve(String(block.text ?? ""))) : String(block.text ?? "")
            const listStyle = String(meta.list ?? "none")
            const numbered = listStyle !== "" && listStyle !== "none" && !!formatList
            if (numbered)
                shown = String(formatList(shown, listStyle))
            const pages = itemPages(shown, meta.maxLines, meta.maxWords)
            if (pages.length > 1) {
                paged[b] = { pages: pages, numbered: numbered }
                count = Math.max(count, pages.length)
            }
        }
        if (count <= 1) {
            out.push(Object.assign({}, slide, { _sourceIndex: slide._sourceIndex ?? i, _part: 0, _parts: 1 }))
            continue
        }
        const title = String(slide.title ?? "")
        for (let k = 0; k < count; ++k) {
            const pageBlocks = blocks.map((block, b) => {
                const cut = paged[b]
                if (cut === undefined)
                    return block
                const part = Object.assign({}, block, { text: k < cut.pages.length ? cut.pages[k] : "" })
                if (cut.numbered)
                    part.meta = Object.assign({}, block.meta, { list: "none" })   // (its markers are already on)
                return part
            })
            out.push(Object.assign({}, slide, {
                blocks: pageBlocks,
                title: (title !== "" ? title + " " : "") + (k + 1) + "/" + count,
                _sourceIndex: slide._sourceIndex ?? i, _part: k, _parts: count
            }))
        }
    }
    return out
}

// The first presented slide of stored slide `sourceIndex` (-1 when there is none).
function firstPartOf(presented, sourceIndex) {
    for (let i = 0; i < (presented || []).length; ++i)
        if (presented[i]._sourceIndex === sourceIndex)
            return i
    return -1
}
