import QtQuick
import VGRPresenterUI
import "."

// A level meter that says what it is metering: one bar for a mono signal, two (left over right) for a stereo one,
// with the word beside them.
Item {
    id: root

    property var levels: [0, 0]      // [left, right], 0..1
    // What the source sends: 1 = mono, more than 2 = that many (the first two are shown). Anything else, including
    // nothing heard yet (0), is shown as stereo until the source's own data says otherwise.
    property int channels: 0
    property color fillColor: Theme.success
    property bool fixedColor: false

    readonly property bool stereo: root.channels !== 1
    readonly property real value: Math.max(root.at(0), root.at(1))   // the louder side, 0..100
    readonly property string tag: root.channels === 1 ? qsTr("MONO")
                                  : root.channels > 2 ? qsTr("%1 CH").arg(root.channels) : qsTr("STEREO")

    function at(i) { return root.levels && root.levels.length > i ? Math.min(100, (Number(root.levels[i]) || 0) * 100) : 0 }

    implicitWidth: 120
    implicitHeight: 10

    Text {
        id: tagText
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 40
        text: root.tag
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: 8
        font.weight: Font.DemiBold
        font.letterSpacing: 0.4
    }

    Column {
        anchors.left: tagText.right
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        LevelTrack {
            width: parent.width
            height: root.stereo ? 3 : 4
            showDot: false
            fixedColor: root.fixedColor
            fillColor: root.fillColor
            value: root.stereo ? root.at(0) : Math.max(root.at(0), root.at(1))
        }
        LevelTrack {
            width: parent.width
            height: 3
            visible: root.stereo
            showDot: false
            fixedColor: root.fixedColor
            fillColor: root.fillColor
            value: root.at(1)
        }
    }
}
