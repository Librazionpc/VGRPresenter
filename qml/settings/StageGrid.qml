pragma Singleton
import QtQuick

//   1. THE FRAME'S RULE (mapX / mapY / mapW / mapH / mapRect). The engine lays a
//   2. THE STAGE'S OWN PROPORTION (fitScale / heightForWidth / widthForHeight).
// 1.7778): at 1920x1080 that is 0.9%, i.e. up to ~9px at the very edge of the
QtObject {
    id: grid

    // The stage the operator designs on, in its own units.
    readonly property real w: 754
    readonly property real h: 428
    // The stage's proportion (h / w) AS PICTURED: 16:9, the screen's own. The units above stay 754 x 428 (every saved
    // template, overlay and show is in them), so a picture of the stage is its width times this, and `yRatio` is the
    // ~0.991 the stage's height is drawn at to get there. The Edit canvas, the cards, the thumbnails and the screens
    // all draw the stage as 16:9, so a full-width box reaches the screen's edges everywhere, not only in the engine.
    readonly property real aspect: 9 / 16
    readonly property real yRatio: (w * aspect) / h

    // --- rule 1: the frame's mapping (axis by axis, full bleed) ---------------
    function mapX(x, targetW) { return x / grid.w * targetW }
    function mapY(y, targetH) { return y / grid.h * targetH }
    function mapW(width, targetW) { return width / grid.w * targetW }
    function mapH(height, targetH) { return height / grid.h * targetH }
    function mapRect(block, targetW, targetH) {
        return {
            x: grid.mapX(Number(block.x) || 0, targetW),
            y: grid.mapY(Number(block.y) || 0, targetH),
            width: grid.mapW(Number(block.width) || 0, targetW),
            height: grid.mapH(Number(block.height) || 0, targetH)
        }
    }
    // --- rule 2: the stage's own proportion (pictures of the whole stage) -----
    // Height for a given width, and the reverse — what the thumbnails use.
    function heightForWidth(px) { return Math.round(px * grid.aspect) }
    function widthForHeight(px) { return Math.round(px / grid.aspect) }
    // The scale (of the stage's WIDTH) at which the 16:9 picture of the stage fits `availW x availH` — the Edit
    // canvas's own fit rule, so a canvas and a card scale a stage identically.
    function fitScale(availW, availH) {
        return Math.min(availW / grid.w, availH / (grid.w * grid.aspect))
    }
}