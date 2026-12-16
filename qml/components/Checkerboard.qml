import QtQuick
import QtQuick.Window
import VGRPresenterUI

Item {
    id: root

    property color shadeA: Qt.rgba(70 / 255, 70 / 255, 80 / 255, 0.15)
    property color shadeB: "transparent"
    property real tileSize: 13
    property real hostScale: 1

    // THE SCALE THIS BOARD IS REALLY DRAWN AT (user call: "when the app scales the inner grid
    // doesn't look cool enough"). `hostScale` is only what a host knew to declare (DesignPreview
    // passes its stage→item unit); the app applies ONE more uniform scale above every pane
    // (Main.qml's uiScale), and nothing passed that in. A board drawn for 1x under a 1.4x
    // transform lays a 13 px lattice at 18 px on screen and its device-pixel snap is off by the
    // same factor — the grid reads coarse and uneven. Measured from the ancestors (mapToItem
    // folds in every transform above, the same fold AppScale.inheritedScale uses), with the
    // declared hostScale kept as a floor for a host whose board sits outside the scaled content.
    readonly property real measuredScale: AppScale.inheritedScale(root)
    readonly property real screenScale: Math.max(0.01, Math.max(hostScale, measuredScale))

    readonly property real dpr: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1

    // ONE TILE, REPEATED BY THE GPU. This was a Canvas, painted on the interface thread: Qt split the fill across helper
    // threads and waited for them, and on a first start that wait never ended (Windows closed the app as not responding,
    // on opening Settings - Routing). A tiled image needs no painting at all.
    readonly property int cell: Math.max(1, Math.round(tileSize * dpr))   // in device pixels
    readonly property string tile: {
        const square = (x, y, c) => c.a <= 0.001 ? ""
            : "<rect x='" + x + "' y='" + y + "' width='" + cell + "' height='" + cell + "' fill='rgb("
              + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255)
              + ")' fill-opacity='" + c.a + "'/>"
        const svg = "<svg xmlns='http://www.w3.org/2000/svg' width='" + (cell * 2) + "' height='" + (cell * 2) + "'>"
                  + square(0, 0, shadeA) + square(cell, cell, shadeA)
                  + square(cell, 0, shadeB) + square(0, cell, shadeB) + "</svg>"
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg)
    }

    Item {
        id: board

        width: root.width * root.screenScale
        height: root.height * root.screenScale
        scale: 1 / root.screenScale
        transformOrigin: Item.TopLeft

        // Laid out in device pixels and scaled back, so one image pixel is one screen pixel.
        Image {
            width: Math.round(board.width * root.dpr)
            height: Math.round(board.height * root.dpr)
            scale: 1 / root.dpr
            transformOrigin: Item.TopLeft
            visible: width > 0 && height > 0
            source: root.tile
            fillMode: Image.Tile
            horizontalAlignment: Image.AlignHCenter
            verticalAlignment: Image.AlignVCenter
            smooth: false
        }
    }

    clip: true
}
