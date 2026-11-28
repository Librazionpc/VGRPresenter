import QtQuick
import VGRPresenterUI

// ONE SERMON (or chapter) OF A READING TAB'S HISTORY, as the full-width History list draws it.
//
// The row is a CHOICE for what gets pushed into a list variable: a switch picks the sermon, and the
// chevron opens the sermon's own paragraphs, each with a switch, so the reader names exactly the
// paragraphs wanted ("1, 2, 3-10"). A click on the citation opens the sermon where sermons are read.
//
// Pure presentation: the pane owns what is picked and answers through the signals below.
Item {
    id: root

    property var row: ({})
    // Scripture lists VERSES of a CHAPTER, The Table PARAGRAPHS of a SERMON: the words follow the tab.
    property bool verses: false
    property bool picked: true            // the sermon will be pushed
    property bool expanded: false         // its paragraphs are listed under the row
    property bool current: false          // it is the sermon open in the reader
    property string whenText: ""          // "4:29 pm", or the day for an older one
    property string partsText: ""         // the paragraphs that will be pushed, as "1, 2, 3-10"
    property int excludedCount: 0         // the paragraphs read and switched OFF — not on air
    // Filled by the pane while expanded: [{ number, text, picked, read }].
    property var paragraphs: []

    signal pickToggled()
    signal expandToggled()
    signal partToggled(int number)
    signal openRequested()
    // A click on a paragraph's line opens the sermon AT that paragraph (only its switch switches it).
    signal partOpenRequested(int number)
    signal contextRequested(real x, real y)

    readonly property int headHeight: 46
    readonly property int partHeight: 30

    width: parent ? parent.width : 400
    height: root.headHeight + (root.expanded ? partsCol.height + 8 : 0)

    // ---- the sermon's own line ----
    Item {
        id: head
        width: parent.width
        height: root.headHeight

        Rectangle {
            anchors.fill: parent
            anchors.margins: 2
            radius: 4
            color: root.current ? Theme.activeBg : "transparent"
        }
        HoverGlow { anchors.fill: parent; anchors.margins: 2; radius: 4; hovered: headHover.hovered; glowColor: Theme.hoverBg }

        ToggleSwitch {
            id: pickSwitch
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 36
            height: 20
            z: 3
            checked: root.picked
            onToggled: root.pickToggled()
        }

        Text {
            id: citation
            x: 62
            y: 7
            width: parent.width - x - whenLabel.width - 56
            text: String(root.row.citation ?? "")
            color: root.picked ? Theme.textPrimary : Theme.textMuted
            elide: Text.ElideRight
            font.family: Theme.fontFamily
            font.pixelSize: 15
        }
        Text {
            x: 62
            y: 27
            width: citation.width
            elide: Text.ElideRight
            text: (root.partsText !== "" ? (root.verses ? qsTr("Verses: %1") : qsTr("Paragraphs: %1")).arg(root.partsText)
                                         : (root.verses ? qsTr("No verses read yet — the whole chapter is pushed")
                                                        : qsTr("No paragraphs read yet — the whole sermon is pushed")))
                  + (root.excludedCount > 0 ? " \u00b7 " + qsTr("%n off", "", root.excludedCount) : "")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: 12
        }

        Text {
            id: whenLabel
            anchors.right: chevron.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: root.whenText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: 12
        }

        // Click the line: read it in Sermons. Right-click: push this one.
        PositionHoverArea {
            id: headHover
            anchors.fill: parent
            anchors.leftMargin: 54
            anchors.rightMargin: 34
            checkAncestors: false
            showCursor: true
            onClicked: root.openRequested()
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            cursorShape: Qt.ArrowCursor
            onClicked: (mouse) => root.contextRequested(mouse.x, mouse.y)
        }

        // The chevron opens / closes the paragraph list.
        Item {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            width: 26
            height: 26
            z: 3
            HoverGlow { anchors.fill: parent; radius: 5; hovered: chevronHover.hovered; glowColor: Theme.hoverBg }
            Text {
                anchors.centerIn: parent
                text: "▾"
                rotation: root.expanded ? 180 : 0
                color: Theme.textSecondary
                font.pixelSize: 14
                Behavior on rotation { NumberAnimation { duration: Theme.hoverFade } }
            }
            PositionHoverArea {
                id: chevronHover
                anchors.fill: parent
                checkAncestors: false
                showCursor: true
                onClicked: root.expandToggled()
            }
        }
    }

    // ---- the sermon's paragraphs, each its own choice ----
    Column {
        id: partsCol
        visible: root.expanded
        anchors.top: head.bottom
        anchors.left: parent.left
        anchors.leftMargin: 40
        anchors.right: parent.right
        anchors.rightMargin: 8

        Text {
            visible: root.expanded && root.paragraphs.length === 0
            height: root.partHeight
            verticalAlignment: Text.AlignVCenter
            text: root.verses ? qsTr("No verses of this chapter have gone on air yet — put one on air and it lands here.")
                              : qsTr("No paragraphs of this sermon have gone on air yet — put one on air and it lands here.")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
        }

        Repeater {
            model: root.expanded ? root.paragraphs : []
            delegate: Item {
                id: part
                required property var modelData
                width: partsCol.width
                height: root.partHeight

                HoverGlow { anchors.fill: parent; radius: 4; hovered: partHover.hovered; glowColor: Theme.hoverBg }
                ToggleSwitch {
                    id: partSwitch
                    anchors.left: parent.left
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    width: 32
                    height: 18
                    z: 3
                    checked: part.modelData.picked === true
                    onToggled: root.partToggled(Number(part.modelData.number))
                }
                Text {
                    id: number
                    x: 50
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    text: "¶" + String(part.modelData.number)
                    color: part.modelData.picked === true ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Text {
                    x: 88
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - x - readTag.width - 14
                    elide: Text.ElideRight
                    text: String(part.modelData.text ?? "").replace(/\s+/g, " ")
                    color: part.modelData.picked === true ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    // READ BUT SWITCHED OFF: struck through, so the row says why the paragraph is out.
                    font.strikeout: part.modelData.excluded === true
                }
                Text {
                    id: readTag
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: part.modelData.excluded === true ? qsTr("off")
                                                          : (part.modelData.read === true ? qsTr("read") : "")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                }
                // THE LINE OPENS, THE SWITCH SWITCHES. A click anywhere on the paragraph's line used to flip its switch,
                // so reaching for the paragraph to read it took it out of the push instead (both tabs). Like the
                // sermon's own line above, it now opens the sermon — at this paragraph.
                PositionHoverArea {
                    id: partHover
                    anchors.fill: parent
                    anchors.leftMargin: 42
                    checkAncestors: false
                    showCursor: true
                    onClicked: root.partOpenRequested(Number(part.modelData.number))
                }
            }
        }
    }
}
