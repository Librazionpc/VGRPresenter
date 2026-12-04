import QtQuick
import VGRPresenterUI

Item {
    anchors.fill: parent

    HoverHandler {
        id: catcherHandler
        blocking: false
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
        catcherHandler.cursorShape = AppCursor.active ? AppCursor.shape
                                                      : undefined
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