import QtQuick
import VGRPresenterUI

// THE OPERATOR'S POINTER on one text block: a mark behind the pointed words (LiveOutputService.readingPointerWords, or
// the surface's own mark), wherever this layout put them, as tall as the letters and in the colour the operator chose.
// It goes under the Text it points into and fills the same box; the app's own outputs (NDI, stream, recording) draw the
// same mark in RenderEngine.
Item {
    id: root

    // A mark that is this surface's alone ({ before, words, after }): words pointed at while they are not on air.
    property var own: null
    // The Text painting the glyphs.
    property var layout: null
    // One drawn line's advance, and where the first one starts, in the layout's coordinates.
    property real pitch: 0
    property real firstTop: 0

    // QML's Text cannot say which character is where; a TextEdit with the same font, box and wrapping can.
    TextEdit {
        id: map
        visible: false
        readOnly: true
        textFormat: TextEdit.PlainText
        width: root.layout ? root.layout.width : 0
        leftPadding: root.layout ? root.layout.leftPadding : 0
        rightPadding: root.layout ? root.layout.rightPadding : 0
        font: root.layout ? root.layout.font : Qt.font({ pixelSize: 16 })
        wrapMode: root.layout ? root.layout.wrapMode : TextEdit.WordWrap
        horizontalAlignment: root.layout ? root.layout.horizontalAlignment : TextEdit.AlignLeft
        text: root.layout ? String(root.layout.text ?? "") : ""
    }

    // Where the letters sit in a line: from the top of the tall ones to the foot of the descenders, without the spare
    // room the font keeps above and below (RenderEngine measures the same letters).
    FontMetrics { id: fontBox; font: map.font }
    TextMetrics { id: letters; font: map.font; text: "Hbdfhklgjpqy" }
    readonly property real air: map.font.pixelSize * 0.04
    readonly property real markTop: fontBox.ascent + letters.tightBoundingRect.y - root.air
    readonly property real markHeight: letters.tightBoundingRect.height + 2 * root.air

    function isSpace(c) { return c === undefined || c === "" || /\s/.test(c) }
    // The natural height of one of the map's lines, and the line a character of it is on.
    function mapLineHeight() { return Math.max(1, map.positionToRectangle(0).height) }
    function mapLineOf(index) {
        return Math.round((map.positionToRectangle(index).y - map.positionToRectangle(0).y) / root.mapLineHeight())
    }
    function mapLineMiddle(n) {
        const h = root.mapLineHeight()
        return map.positionToRectangle(0).y + n * h + h / 2
    }

    // The pointed words in this block's text: [from, to), empty when it does not hold them.
    readonly property var range: root.rangeOf(root.own ? root.own.before : LiveOutputService.readingPointerBefore,
                                              root.own ? root.own.words : LiveOutputService.readingPointerWords,
                                              root.own ? root.own.after : LiveOutputService.readingPointerAfter)
    // Where a mark's words are in this block's text (RenderEngine's PointedRange finds them the same way).
    function rangeOf(beforeText, wordsText, afterText) {
        const words = String(wordsText ?? "").toLowerCase()
        const before = String(beforeText ?? "").toLowerCase()
        const after = String(afterText ?? "").toLowerCase()
        const text = map.text.toLowerCase()
        if (words === "" || text === "")
            return [0, 0]
        let at = text.indexOf(before + words + after)
        if (at >= 0)
            at += before.length
        else if (words.length + after.length >= 12 && text.indexOf(words + after) >= 0)
            at = text.indexOf(words + after)
        else if (before.length + words.length >= 12 && text.indexOf(before + words) >= 0)
            at = text.indexOf(before + words) + before.length
        return at < 0 ? [0, 0] : [at, at + words.length]
    }

    // Every mark on this block, one per line: the kept stretches (each in its own colour), then the moving mark on top.
    readonly property var marks: {
        Deps.on(map.contentHeight, map.contentWidth, map.text, map.length, root.layout ? root.layout.width : 0)
        let out = []
        const kept = LiveOutputService.keptMarks
        for (let k = 0; k < kept.length; ++k) {
            const r = root.rangeOf(kept[k].before, kept[k].words, kept[k].after)
            out = out.concat(root.lineMarks(r[0], r[1], kept[k].color ? Qt.color(kept[k].color) : SettingsService.pointerColor))
        }
        return out.concat(root.lineMarks(root.range[0], root.range[1], SettingsService.pointerColor))
    }

    // One mark per line the characters [from, to) are on: { line, x, width, color }.
    function lineMarks(from, to, color) {
        const out = []
        // (the map takes its text in only once it is complete, and a mark can still carry a longer text's positions for a
        // moment: asking about a character it does not have yet made Qt log "setPosition: out of range" by the thousand)
        if (to <= from || to > map.length)
            return out
        const text = map.text
        const last = root.mapLineOf(to - 1)
        for (let n = root.mapLineOf(from); n <= last && out.length < 40; ++n) {
            const y = root.mapLineMiddle(n)
            let s = Math.max(from, map.positionAt(0, y))
            let e = Math.min(to, map.positionAt(map.width + 10000, y))
            while (s < e && root.isSpace(text[s]))
                ++s
            while (e > s && root.isSpace(text[e - 1]))
                --e
            if (e <= s)
                continue
            const x = map.positionToRectangle(s).x
            const end = root.mapLineOf(e) === n ? map.positionToRectangle(e).x : map.width - map.rightPadding
            out.push({ line: n, x: x, width: end - x, color: color })
        }
        return out
    }

    // The word under (x, y) of this item: { start, end, text }, or null between words and outside the lines.
    function wordAt(x, y) {
        if (!root.layout || !(root.pitch > 0))
            return null
        const n = Math.floor((y - root.firstTop) / root.pitch)
        if (n < 0 || n >= map.lineCount)
            return null
        const text = map.text
        let i = map.positionAt(x, root.mapLineMiddle(n))
        // (positionAt answers the nearest gap between letters: step back onto the letter under the mouse)
        if (i > 0 && (i >= text.length || root.mapLineOf(i) !== n || map.positionToRectangle(i).x > x))
            --i
        if (root.isSpace(text[i]) || root.mapLineOf(i) !== n)
            return null
        let s = i, e = i + 1
        while (s > 0 && !root.isSpace(text[s - 1]))
            --s
        while (e < text.length && !root.isSpace(text[e]))
            ++e
        const left = map.positionToRectangle(s).x
        const right = root.mapLineOf(e) === n ? map.positionToRectangle(e).x : map.width
        if (x < left - 6 || x > right + 6)
            return null
        return { start: s, end: e, text: text }
    }

    Repeater {
        model: root.marks
        delegate: Rectangle {
            required property var modelData
            x: modelData.x - 3
            width: modelData.width + 6
            y: root.firstTop + modelData.line * root.pitch + root.markTop
            height: root.markHeight
            radius: Math.min(4, height * 0.15)
            color: Qt.alpha(modelData.color, 0.5)
        }
    }
}
