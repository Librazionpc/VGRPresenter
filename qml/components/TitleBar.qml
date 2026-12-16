import QtQuick
import VGRPresenterUI

Rectangle {
    id: root

    property string searchPlaceholder: "Search settings"

    signal sectionRequested(string key)
    signal closeRequested()

    // Dropdown state. searchOpen only while there's a query with results.
    property bool searchOpen: false
    property var results: []
    property int selectedIndex: 0
    readonly property int visibleRows: 6

    function closeSearch() {
        root.searchOpen = false
        root.selectedIndex = 0
    }

    function runSearch() {
        const q = searchBox.text.trim().toLowerCase()
        if (q === "") {
            root.results = []
            root.closeSearch()
            return
        }
        // Each result: { title, section, key, ... } - the backend owns the list.
        const out = SearchService.searchSettings(q, 50)
        root.results = out
        root.selectedIndex = 0
        root.searchOpen = out.length > 0
    }

    function acceptSelected() {
        if (!root.searchOpen || root.selectedIndex < 0 || root.selectedIndex >= root.results.length)
            return
        const key = root.results[root.selectedIndex].key
        root.sectionRequested(key)
        searchBox.text = ""
        root.closeSearch()
    }

    implicitHeight: 56
    color: Theme.surface

    Rectangle {
        id: logo
        x: 20
        anchors.verticalCenter: parent.verticalCenter
        width: 26
        height: 26
        radius: Theme.radiusMd
        color: Theme.accent
    }

    // The shared search box — the same control the Metadata palette wears.
    SearchField {
        id: searchBox
        objectName: "selfTestSettingsSearchBox"
        anchors.right: closeButton.left
        anchors.rightMargin: Theme.space4
        anchors.verticalCenter: parent.verticalCenter
        width: 200
        height: 30
        placeholder: root.searchPlaceholder
        onEdited: root.runSearch()
        onStepUp: {
            if (root.searchOpen)
                root.selectedIndex = Math.max(0, root.selectedIndex - 1)
        }
        onStepDown: {
            if (root.searchOpen)
                root.selectedIndex = Math.min(root.results.length - 1, root.selectedIndex + 1)
        }
        onAccepted: root.acceptSelected()
        onDismissed: {
            searchBox.text = ""
            root.closeSearch()
        }
    }

    // ---- Suggestions dropdown ----
    Rectangle {
        id: suggestionsPanel
        visible: root.searchOpen
        x: searchBox.x + searchBox.width - width
        y: root.height + 6
        width: 300
        height: suggestionsCol.height + 12
        radius: Theme.radiusLg
        color: Theme.surface
        border.color: Theme.border
        border.width: 1

        // Keeps the dropdown up when a click lands inside it (the shell's
        // outside-click closer only fires on genuine outside clicks).
        MouseArea { anchors.fill: parent; onClicked: {} }

        Column {
            id: suggestionsCol
            x: 8
            y: 8
            width: parent.width - 16
            spacing: 0

            Text {
                leftPadding: 8
                bottomPadding: 6
                text: qsTr("SUGGESTIONS")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: 10
                font.weight: Font.Bold
            }

            Flickable {
                id: resultsFlick
                width: parent.width
                // Fixed visible window — extra results scroll (the shared
                // scrollbar below), it's a list like any other.
                height: Math.min(root.results.length, root.visibleRows) * 34
                contentWidth: width
                contentHeight: root.results.length * 34
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Repeater {
                    model: root.results
                    delegate: Rectangle {
                        id: resultRow
                        required property var modelData
                        required property int index
                        readonly property bool selected: resultRow.index === root.selectedIndex

                        y: resultRow.index * 34
                        width: resultsFlick.width
                        height: 34
                        radius: Theme.radiusMd
                        color: resultRow.selected ? Theme.accentSoft : "transparent"
                        // Selection is state; hover is the app's shared layer.
                        HoverGlow {
                            anchors.fill: parent
                            radius: parent.radius
                            hovered: rowArea.containsMouse && !resultRow.selected
                            glowColor: Theme.chip
                        }

                        Row {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 5
                                height: 5
                                radius: 2.5
                                color: resultRow.selected ? Theme.accentLight : Theme.textMuted
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 170
                                text: resultRow.modelData.title
                                color: resultRow.selected ? Theme.controlInk : Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textSm
                                elide: Text.ElideRight
                            }
                        }

                        // Section tag chip — where this entry lives.
                        Rectangle {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: chipLabel.width + 14
                            height: 18
                            radius: 9
                            color: resultRow.selected ? Qt.alpha(Theme.accent, 0.24) : Theme.chip

                            Text {
                                id: chipLabel
                                anchors.centerIn: parent
                                text: resultRow.modelData.section
                                color: resultRow.selected ? Theme.controlInk : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: rowArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onPositionChanged: root.selectedIndex = resultRow.index
                            onClicked: root.acceptSelected()
                        }
                    }
                }
            }

            AppScrollBar {
                x: resultsFlick.width - width
                y: 0
                height: resultsFlick.height
                flickable: resultsFlick
            }

            Text {
                visible: root.results.length === 0
                leftPadding: 8
                height: 34
                verticalAlignment: Text.AlignVCenter
                text: qsTr("No matches")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
            }

            Text {
                leftPadding: 8
                topPadding: 6
                text: qsTr("↑↓ navigate    ↵ open    esc close")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: 10
            }
        }
    }

    Rectangle {
        id: closeButton
        anchors.right: parent.right
        anchors.rightMargin: Theme.space5
        anchors.verticalCenter: parent.verticalCenter
        width: 34
        height: 34
        radius: Theme.radiusMd
        color: Theme.inset

        // Hover is the shared layer (painted before the glyph so the wash
        // cannot hide it).
        HoverGlow {
            anchors.fill: parent
            radius: parent.radius
            hovered: closeArea.containsMouse
            glowColor: Theme.chip
        }

        IconGlyph {
            anchors.centerIn: parent
            name: "close"   // drawn, not the "✕" character: finding a font that has it cost the start ~0.4 s
            color: Theme.textSecondary
            width: 10
            height: 10
        }

        MouseArea {
            id: closeArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.closeRequested()
        }
    }
}