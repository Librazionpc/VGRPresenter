.pragma library

// HISTORY'S TIME WINDOW — the arithmetic, kept out of the pane so it can be tested on its own
// (tools/tests/history_window_test.mjs runs these exact functions under node).
//
// A window is a day choice plus a time frame:
//   mode   "all"    every day (no window),
//          "today"  the CURRENT SERVICE: it began at the most recent "From" time, which can be yesterday —
//                   a 22:00 service is still the same service at 01:00; the next begins when From comes round,
//          "<ms>"   one calendar day (its local midnight, in epoch ms);
//   fromMin minutes after midnight the window opens; toMin minutes it closes, -1 = "Now".

function dayStartOf(ms) {
    const d = new Date(Number(ms))
    return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
}

function dayEndOf(startMs) {
    const d = new Date(Number(startMs))
    return new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime()
}

// When the current service began: today's From, or yesterday's when today's has not come yet.
function serviceStart(nowMs, fromMin) {
    const now = new Date(Number(nowMs))
    let start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() + Number(fromMin) * 60000
    if (start > Number(nowMs)) {
        const d = new Date(start)
        start = new Date(d.getFullYear(), d.getMonth(), d.getDate() - 1).getTime() + Number(fromMin) * 60000
    }
    return start
}

// [from, to) in epoch ms; to = 0 means no end ("all").
function range(mode, fromMin, toMin, nowMs) {
    if (mode === "all")
        return { from: 0, to: 0 }
    if (mode === "today") {
        const from = serviceStart(nowMs, fromMin)
        // "Now" runs until the next service begins; a fixed To is measured from the start, so a
        // 22:00 – 01:00 window crosses midnight.
        let minutes = Number(toMin) < 0 ? 24 * 60 : Number(toMin) - Number(fromMin)
        if (minutes <= 0)
            minutes += 24 * 60
        return { from: from, to: from + minutes * 60000 }
    }
    const start = Number(mode)
    const end = dayEndOf(start)
    const from = start + Number(fromMin) * 60000
    const to = Number(toMin) < 0 ? end : Math.min(end, start + Number(toMin) * 60000)
    return { from: from, to: Math.max(from, to) }
}

function inRange(usedAt, r) {
    if (r.to === 0)
        return true
    return Number(usedAt) >= r.from && Number(usedAt) < r.to
}

// 570 -> "09:30"
function clockText(minutes) {
    const h = Math.floor(Number(minutes) / 60)
    const m = Number(minutes) % 60
    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
}

// [1, 2, 3, 4, 5, 9] -> "1-5, 9"
function partsLabel(numbers) {
    // (each number once: a paragraph picked twice is still one paragraph)
    const sorted = Array.from(new Set(numbers.map(Number).filter((n) => n > 0))).sort((a, b) => a - b)
    const out = []
    let i = 0
    while (i < sorted.length) {
        let j = i
        while (j + 1 < sorted.length && sorted[j + 1] === sorted[j] + 1)
            ++j
        out.push(j > i ? sorted[i] + "-" + sorted[j] : String(sorted[i]))
        i = j + 1
    }
    return out.join(", ")
}

// The quick buttons' From: "now" this minute, "2h" two hours back (over midnight), "day" midnight.
function quickFrom(kind, nowMin) {
    if (kind === "now")
        return Number(nowMin)
    if (kind === "2h")
        return (Number(nowMin) - 120 + 24 * 60) % (24 * 60)
    return 0
}

// The top bar's button: a tab's saved History setting (`raw`, JSON or "") with its window moved to
// "today, from <quick From> to Now" and its own-time override cleared (so Scripture follows The Table
// again until its time is changed by hand). Auto and the variable are kept. Returns the new JSON text.
function withQuickWindow(raw, kind, nowMin) {
    let s = {}
    if (String(raw ?? "") !== "") {
        try { s = JSON.parse(String(raw)) } catch (e) { s = {} }
    }
    if (s === null || typeof s !== "object")
        s = {}
    s.day = "today"
    s.from = quickFrom(kind, nowMin)
    s.to = -1
    s.override = false
    return JSON.stringify(s)
}

// The window a saved History setting names, as words: "10:00 – Now", "All dates".
function windowText(raw) {
    let s = {}
    if (String(raw ?? "") !== "") {
        try { s = JSON.parse(String(raw)) } catch (e) { s = {} }
    }
    if (s === null || typeof s !== "object" || s.day === "all")
        return "All dates"
    const from = clockText(Number(s.from ?? 0))
    const to = Number(s.to ?? -1) < 0 ? "Now" : clockText(Number(s.to))
    return from + " – " + to
}

// Is the service that is running now a DIFFERENT one from the one that began at `lastStart`?
function isNewService(lastStart, nowMs, fromMin) {
    return Number(lastStart) > 0 && serviceStart(nowMs, fromMin) !== Number(lastStart)
}
