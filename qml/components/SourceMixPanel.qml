import QtQuick
import VGRPresenterUI
import "."

// The body the Edit bus and Edit Speakers cards share. On the left, what feeds this destination: an Overall row and
// every source, each with its own Left / Right. On the right, the selected row's settings: the card's own overall
// content, or one source's volume, delay and effects. The values are MixService's (the card opens and closes it).
Item {
    id: root

    // The Overall row's settings, shown when nothing else is selected.
    property Component overall
    // "" = Overall, else a source's node id.
    property string selected: ""
    // The bus card offers to take a source off the bus.
    property bool canDisconnect: false
    signal disconnectRequested(string source, string kind)
    signal revealRequested(Item item)

    // THE SELECTED SOURCE'S OWN CHANNELS, the same block as on its own card. They belong to the source, not to this
    // destination. The card that has the source lists and meters fills `channelInfo` for `channelSource`:
    // { count, levels, layout, muted, volume, percent }, or null for a source with no channels to set.
    readonly property string channelSource: root.entry && (root.entry.kind === "audio" || root.entry.kind === "video")
                                            ? root.entry.id : ""
    property var channelInfo: null
    readonly property bool hasChannels: root.channelSource !== "" && !!root.channelInfo
    signal channelRoutingRequested(string source)

    readonly property var entries: MixService.sources
    readonly property var entry: {
        const list = root.entries
        for (let i = 0; i < list.length; ++i)
            if (list[i].id === root.selected)
                return list[i]
        return null
    }
    // A source that left (disconnected, removed) puts the card back on Overall.
    onEntriesChanged: if (root.selected !== "" && MixService.loaded && root.entry === null) root.selected = ""

    readonly property int listWidth: 270

    implicitHeight: Math.max(listColumn.implicitHeight, detail.implicitHeight)

    function dbText(level) {
        if (level <= 0)
            return "-∞ dB"
        const db = Math.round(20 * Math.log10(level / 100))
        return (db === 0 ? "0" : String(db)) + " dB"
    }
    function summary(source) {
        const parts = []
        if (!source.left && !source.right)
            parts.push(qsTr("Not heard here"))
        else
            parts.push(root.dbText(source.level))
        if (source.delayMs > 0)
            parts.push(qsTr("%1 ms").arg(source.delayMs))
        if (source.shaped && source.delayMs === 0)
            parts.push(qsTr("effects"))
        return parts.join(" · ")
    }
    function select(id, item) {
        item.forceActiveFocus()   // a value still being typed is committed to the row it was typed for
        root.selected = id
    }

    // ---- LEFT: the sources --------------------------------------------------
    Column {
        id: listColumn
        width: root.listWidth
        spacing: 4

        Rectangle {
            id: overallRow
            objectName: "selfTestMixRow_overall"
            width: parent.width
            height: 44
            radius: Theme.radiusMd
            color: root.selected === "" ? Theme.accentSoft : (overallArea.containsMouse ? Theme.hoverBg : "transparent")
            border.width: 1
            border.color: root.selected === "" ? Theme.accent : Theme.borderSubtle

            IconGlyph {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                name: "sliders"
                width: 16; height: 16
                color: Theme.textSecondary
            }
            Text {
                anchors.left: parent.left
                anchors.leftMargin: 38
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Overall")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
                font.weight: Font.DemiBold
            }
            MouseArea {
                id: overallArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.select("", overallRow)
            }
        }

        Item {
            width: parent.width
            height: 30

            SectionLabel {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                text: qsTr("Sources")
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                spacing: 6
                visible: root.entries.length > 0
                Repeater {
                    model: [qsTr("L"), qsTr("R")]
                    delegate: Text {
                        required property string modelData
                        width: 26
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textXs
                        font.weight: Font.DemiBold
                    }
                }
            }
        }

        Text {
            width: parent.width
            visible: MixService.loaded && root.entries.length === 0
            text: qsTr("Nothing is wired in yet. Connect a source to it in Routing and it appears here.")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
            wrapMode: Text.WordWrap
        }

        Repeater {
            model: root.entries

            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                objectName: "selfTestMixRow_" + row.index
                readonly property bool current: root.selected === row.modelData.id
                readonly property bool heard: row.modelData.left || row.modelData.right

                width: listColumn.width
                height: 48
                radius: Theme.radiusMd
                color: row.current ? Theme.accentSoft : (rowArea.containsMouse ? Theme.hoverBg : "transparent")
                border.width: 1
                border.color: row.current ? Theme.accent : Theme.borderSubtle

                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.select(row.modelData.id, row)
                }

                IconGlyph {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    name: row.modelData.kind === "bus" ? "layers"
                        : row.modelData.kind === "video" ? "camera"
                        : row.modelData.kind === "media" ? "play" : "mic"
                    width: 16; height: 16
                    color: row.modelData.kind === "bus" ? Theme.info : Theme.success
                    opacity: row.heard && row.modelData.level > 0 ? 1 : 0.4
                }
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: 38
                    anchors.right: sides.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Text {
                        width: parent.width
                        text: row.modelData.name
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: root.summary(row.modelData)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textXs
                        elide: Text.ElideRight
                    }
                }
                Row {
                    id: sides
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Repeater {
                        model: 2
                        delegate: Rectangle {
                            id: cell
                            required property int index
                            objectName: "selfTestMixSide_" + row.index + "_" + cell.index
                            readonly property bool on: cell.index === 0 ? row.modelData.left : row.modelData.right
                            width: 26; height: 26
                            radius: Theme.radiusSm
                            color: cell.on ? Theme.accent : Theme.inset
                            border.width: 1
                            border.color: cell.on ? Theme.accent : Theme.border

                            Rectangle {
                                anchors.centerIn: parent
                                width: 8; height: 8; radius: 4
                                color: cell.on ? Theme.controlInk : "transparent"
                            }
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -2
                                cursorShape: Qt.PointingHandCursor
                                onClicked: MixService.setSide(row.modelData.id, cell.index, !cell.on)
                            }
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: root.listWidth + 10
        width: 1
        height: parent.height
        color: Theme.borderSubtle
    }

    // ---- RIGHT: the selected row's settings ---------------------------------
    Item {
        id: detail
        anchors.left: parent.left
        anchors.leftMargin: root.listWidth + 22
        anchors.right: parent.right
        implicitHeight: root.selected === "" ? overallLoader.implicitHeight : sourcePane.implicitHeight

        Loader {
            id: overallLoader
            width: parent.width
            visible: root.selected === ""
            sourceComponent: root.overall
        }

        Column {
            id: sourcePane
            width: parent.width
            spacing: Theme.space3
            visible: root.selected !== ""

            property string effectKey: ""
            Connections {
                target: root
                function onSelectedChanged() { sourcePane.effectKey = "" }
            }

            Item {
                width: parent.width
                height: 32

                Text {
                    anchors.left: parent.left
                    anchors.right: disconnect.visible ? disconnect.left : parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry ? root.entry.name : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textMd
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                PillButton {
                    id: disconnect
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.canDisconnect && root.entry !== null && root.entry.kind !== "media"
                    text: qsTr("Disconnect")
                    tone: "muted"
                    onClicked: {
                        const source = root.selected
                        const kind = root.entry.kind
                        root.selected = ""
                        root.disconnectRequested(source, kind)
                    }
                }
            }

            FormSection {
                width: parent.width
                title: qsTr("Source channels")
                visible: root.hasChannels

                Column {
                    width: parent.width
                    spacing: Theme.space2

                    FieldNote {
                        width: parent.width
                        text: qsTr("The same channels as on the source's own card: a change here changes the source everywhere it is used.")
                    }
                    // Rebuilt per source, so no knob keeps the last one's position.
                    Repeater {
                        model: root.hasChannels ? [root.channelSource] : []

                        delegate: ProAudioForm {
                            id: channelForm
                            required property string modelData
                            width: parent ? parent.width : 0
                            showNameSource: false
                            showDelay: false
                            showVolume: false
                            channels: root.channelInfo ? root.channelInfo.count : 2
                            meterLevels: root.channelInfo ? root.channelInfo.levels : []
                            meterLayout: root.channelInfo ? root.channelInfo.layout : ""
                            muted: root.channelInfo ? root.channelInfo.muted : false
                            volume: root.channelInfo ? root.channelInfo.volume : 100
                            percentVolume: root.channelInfo ? root.channelInfo.percent : false
                            gainFor: function(i) { return MixService.channelGain(channelForm.modelData, i) }
                            channelTrimFor: function(i) { return MixService.channelTrim(channelForm.modelData, i) }
                            channelOnFor: function(i) {
                                return !Db.isChannelOff(MixService.channelGain(channelForm.modelData, i))
                            }
                            onChannelGainEdited: (i, g) => MixService.setChannelGain(channelForm.modelData, i, g)
                            onChannelToggled: (i, on, gain) => MixService.setChannelGain(channelForm.modelData, i, gain)
                            onRoutingClicked: root.channelRoutingRequested(channelForm.modelData)
                        }
                    }
                }
            }

            FormSection {
                width: parent.width
                title: qsTr("Sound")

                ProAudioForm {
                    width: parent.width
                    showNameSource: false
                    showChannels: false
                    percentVolume: true
                    delayMs: root.entry ? root.entry.delayMs : 0
                    volume: root.entry ? root.entry.level : 100
                    onDelayEdited: (ms) => MixService.setDelayMs(root.selected, ms)
                    onVolumeEdited: (v) => MixService.setLevel(root.selected, v)
                }
            }

            FormSection {
                id: sourceEffects
                width: parent.width

                AudioEffectsPanel {
                    width: parent.width
                    effects: {
                        Deps.on(MixService.revision)
                        return root.selected === "" ? [] : MixService.effects(root.selected)
                    }
                    selectedKey: sourcePane.effectKey
                    onEffectSelected: (key) => {
                        sourcePane.effectKey = key
                        if (key !== "")
                            root.revealRequested(sourceEffects)
                    }
                    onEffectToggled: (key, enabled) => MixService.setEffectEnabled(root.selected, key, enabled)
                    onEffectValueMoved: (key, v) => MixService.setEffectValue(root.selected, key, v)
                    onEqBandMoved: (slot, gainDb) => MixService.setEqBand(root.selected, slot, gainDb)
                }
            }

            FieldNote {
                width: parent.width
                text: qsTr("Delay, volume and effects belong to this source here only; everywhere else it sounds as before.")
            }
        }
    }
}
