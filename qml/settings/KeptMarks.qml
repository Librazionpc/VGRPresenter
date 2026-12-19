pragma Singleton

import QtQuick
import VGRPresenterUI

// HIGHLIGHTED WORDS. A highlighted word or stretch STAYS: it is saved (reading.keptMarks, Main.qml hands it to
// LiveOutputService) and every surface marks it wherever its words show, after another pick and after the app is
// opened again. A mark is { before, words, after, color }: the words, with what stands beside them to tell them apart.
// The one place that reads and writes them (the centre page's Pointer and the reference list's rows).
QtObject {
    id: root

    readonly property var list: {
        let out = []
        try { out = JSON.parse(String(SettingsService.values["reading.keptMarks"] ?? "[]")) } catch (e) { out = [] }
        return Array.isArray(out) ? out : []
    }
    function keptList() { return root.list.slice() }
    function saveKept(next) { SettingsService.setValue("reading.keptMarks", JSON.stringify(next)) }

    // [from, to) of a mark's words in `text` (ReadingPointerLayer.rangeOf finds them the same way).
    function rangeIn(text, mark) {
        const hay = String(text).toLowerCase()
        const words = String(mark.words ?? "").toLowerCase()
        const before = String(mark.before ?? "").toLowerCase()
        const after = String(mark.after ?? "").toLowerCase()
        if (words === "" || hay === "")
            return [0, 0]
        let at = hay.indexOf(before + words + after)
        if (at >= 0)
            at += before.length
        else if (words.length + after.length >= 12 && hay.indexOf(words + after) >= 0)
            at = hay.indexOf(words + after)
        else if (before.length + words.length >= 12 && hay.indexOf(before + words) >= 0)
            at = hay.indexOf(before + words) + before.length
        return at < 0 ? [0, 0] : [at, at + words.length]
    }
    // The kept mark over [start, end) of `text`, or -1.
    function keptAt(start, end, text) {
        const all = root.list
        for (let i = all.length - 1; i >= 0; --i) {
            const r = root.rangeIn(text, all[i])
            if (r[1] > r[0] && start < r[1] && end > r[0])
                return i
        }
        return -1
    }
    // ONE HIGHLIGHT, ONE COLOUR: kept marks that overlap the new stretch, or are parted from it by spaces only, become
    // part of it (two marks over the same words drew as two shades).
    function keepStretch(start, end, text) {
        const next = root.keptList()
        let from = start, to = end
        for (let grew = true; grew; ) {
            grew = false
            for (let i = next.length - 1; i >= 0; --i) {
                const r = root.rangeIn(text, next[i])
                if (r[1] <= r[0])
                    continue
                const gap = r[0] > to ? text.slice(to, r[0]) : (from > r[1] ? text.slice(r[1], from) : "")
                if (gap.trim() !== "")
                    continue
                from = Math.min(from, r[0])
                to = Math.max(to, r[1])
                next.splice(i, 1)
                grew = true
            }
        }
        next.push({ before: text.slice(Math.max(0, from - 40), from), words: text.slice(from, to),
                    after: text.slice(to, to + 24), color: String(SettingsService.pointerColor) })
        root.saveKept(next)
    }
    // Every kept mark over [start, end) comes off. Answers { removed, remaining }.
    function removeKeptOver(start, end, text) {
        const removed = [], remaining = []
        for (const mark of root.list) {
            const r = root.rangeIn(text, mark)
            if (r[1] > r[0] && start < r[1] && end > r[0])
                removed.push(mark)
            else
                remaining.push(mark)
        }
        root.saveKept(remaining)
        return { removed: removed, remaining: remaining }
    }
}
