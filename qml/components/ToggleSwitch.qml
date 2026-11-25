import QtQuick
import VGRPresenterUI

// THE app's on/off switch. Every toggle in the app is this file — the settings rows, the clock and timer
// options, the Functions pane's variables — so one track, one knob, one hit area, one animation cannot drift
// into three slightly different switches.
//
// THE CONTRACT: `checked` is the OWNER's state and this control never assigns it. A click reports the value the
// user asked for (`toggled(checked)`); the owner writes that value, and if the engine refuses the write the
// switch stays where the truth is. Self-flipping here would also destroy a `checked:` binding the moment it was
// clicked (QML drops a binding once the property is assigned).
//
// Geometry follows the box: the knob is `height - 4` with a 2px inset, so the default 36x20 and a chunky 44x24
// modal switch are the same control at two sizes.
Item {
    id: root

    property bool checked: false
    // The "on" track colour (a switch can be tinted, e.g. by a channel's state).
    property color onColor: Theme.accent
    // `enabled` is Item's own: off dims the track and swallows the click.
    signal toggled(bool checked)

    implicitWidth: 36
    implicitHeight: 20

    Rectangle {
        id: track
        anchors.fill: parent
        radius: height / 2
        color: root.checked ? root.onColor : Theme.toggleOffTrack
        opacity: root.enabled ? 1.0 : 0.45
        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

        Rectangle {
            id: knob
            width: Math.max(8, root.height - 4)
            height: width
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            x: root.checked ? root.width - width - 2 : 2
            color: Theme.controlInk
            Behavior on x { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
        }
    }

    // Hover lifts the track a touch — the app's whole interface answers the pointer.
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Theme.hoverBg
        opacity: root.enabled && hit.containsMouse ? 0.22 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.hoverFade } }
    }

    MouseArea {
        id: hit
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled(!root.checked)
    }
}
