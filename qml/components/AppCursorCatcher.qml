import QtQuick
import VGRPresenterUI

Item {
    anchors.fill: parent

    HoverHandler {
        id: catcherHandler
        blocking: false
        // A BINDING, never an imperative `cursorShape = undefined`: under Qt 6.12 that assignment left the handler
        // claiming the ARROW, and this handler covers the whole window on top of everything — so no button, row or
        // MouseArea showed its own cursor (only the window edges did, through CursorService's override). A binding
        // that evaluates to undefined RESETS the shape, so with nothing on the stack the item under the pointer decides.
        cursorShape: AppCursor.active ? AppCursor.shape : undefined
        onHoveredChanged: {
            AppCursor.windowHovered = hovered
            if (!hovered)
                AppCursor.clearPointerPos()
        }
        onPointChanged: AppCursor.setPointerPos(point.scenePosition)
    }

    // Only watches (a passive grab): the press goes on to whatever is under it.
    PointHandler {
        id: pressCatcher
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onActiveChanged: if (active) AppCursor.pressedAt(pressCatcher.point.scenePosition)
    }

    function syncShape() {
        if (AppCursor.active)
            CursorService.apply(AppCursor.shape)
        else
            CursorService.clear()
    }
    Component.onCompleted: syncShape()
    Connections {
        target: AppCursor
        function onActiveChanged() { syncShape() }
        function onShapeChanged() {
            if (AppCursor.active)
                syncShape()
        }
    }
}