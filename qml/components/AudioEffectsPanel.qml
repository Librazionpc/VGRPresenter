import QtQuick
import VGRPresenterUI
import "."

// The effect rack: Edit Audio Input, Add Source and Edit Speakers all show this one.
// A tile selects an effect, its switch turns it on or off, and the selected effect's
// settings open underneath. The host owns the values and writes what the rack reports.
Column {
    id: root

    property var effects: []
    property string selectedKey: ""

    signal effectSelected(string key)
    signal effectToggled(string key, bool enabled)
    signal effectValueMoved(string key, real value)
    // One equalizer band: `slot` is the frequency it belongs to.
    signal eqBandMoved(int slot, real gainDb)

    spacing: Theme.space3

    readonly property var selectedEffect: {
        for (let i = 0; i < root.effects.length; ++i) {
            if (root.effects[i].key === root.selectedKey)
                return root.effects[i]
        }
        return null
    }
    readonly property int onCount: {
        let n = 0
        for (let i = 0; i < root.effects.length; ++i)
            if (root.effects[i].enabled)
                ++n
        return n
    }
    // The equalizer frequencies the selected band count uses (none for other effects).
    readonly property var usedSlots: root.slotsOf(root.selectedEffect)
    readonly property int bandCount: root.usedSlots.length

    function slotsOf(effect) {
        if (!effect || !effect.bandSlots)
            return []
        const count = Math.max(1, Math.min(effect.bandSlots.length, Math.round(effect.value)))
        return effect.bandSlots[count - 1]
    }

    function valueText(effect) {
        if (!effect)
            return ""
        const v = Math.round(effect.value)
        const sign = effect.minValue < 0 && effect.maxValue > 0 && v > 0 ? "+" : ""
        let text = sign + v + effect.suffix
        // An equalizer with every band at zero changes nothing; the tile says so.
        const used = root.slotsOf(effect)
        let flat = used.length > 0
        for (let i = 0; i < used.length; ++i)
            if (Math.round(effect.gains[used[i]]) !== 0)
                flat = false
        return flat ? qsTr("%1 · flat").arg(text) : text
    }

    Item {
        width: parent.width
        height: heading.implicitHeight

        Text {
            id: heading
            anchors.left: parent.left
            text: qsTr("Effects")
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
            font.weight: Font.DemiBold
        }
        Text {
            anchors.right: parent.right
            anchors.baseline: heading.baseline
            text: qsTr("%1 on · click one to adjust it").arg(root.onCount)
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
        }
    }

    Grid {
        id: rack
        width: parent.width
        columns: width >= 500 ? 4 : 2
        spacing: Theme.space2

        // By index, so a tile (and its switch's slide) lives on while values change.
        Repeater {
            model: root.effects.length

            delegate: Rectangle {
                id: chip
                required property int index
                readonly property var effect: chip.index < root.effects.length ? root.effects[chip.index] : null
                readonly property bool on: chip.effect !== null && chip.effect.enabled === true
                readonly property bool selected: chip.effect !== null && root.selectedKey === chip.effect.key

                objectName: chip.effect ? "effectTile_" + chip.effect.key : ""
                width: Math.floor((rack.width - rack.spacing * (rack.columns - 1)) / rack.columns)
                height: 52
                radius: Theme.radiusMd
                color: chip.on ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                               : Theme.inset
                border.width: chip.selected ? 2 : 1
                border.color: chip.selected ? Theme.accent : Theme.border
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.effectSelected(chip.selected ? "" : chip.effect.key)
                }

                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.right: power.left
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Text {
                        width: parent.width
                        text: chip.effect ? chip.effect.label : ""
                        color: chip.on ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: root.valueText(chip.effect)
                        color: chip.on ? Theme.textSecondary : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textXs
                        elide: Text.ElideRight
                    }
                }

                ToggleSwitch {
                    id: power
                    objectName: chip.effect ? "effectSwitch_" + chip.effect.key : ""
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 16
                    checked: chip.on
                    // Selected as well: switching one on is when you want to set it.
                    onToggled: (checked) => {
                        const key = chip.effect.key
                        root.effectToggled(key, checked)
                        root.effectSelected(key)
                    }
                }
            }
        }
    }

    // The selected effect's settings.
    Column {
        width: parent.width
        spacing: Theme.space3
        visible: root.selectedEffect !== null

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.border
        }

        Column {
            width: parent.width
            spacing: 3

            Text {
                width: parent.width
                text: !root.selectedEffect ? ""
                      : root.selectedEffect.enabled ? root.selectedEffect.label
                      : qsTr("%1 — off, switch it on to hear it").arg(root.selectedEffect.label)
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: root.selectedEffect ? root.selectedEffect.hint : ""
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                wrapMode: Text.WordWrap
            }
        }

        LabeledSlider {
            width: parent.width
            label: root.selectedEffect ? root.selectedEffect.paramLabel : ""
            value: root.selectedEffect ? root.selectedEffect.value : 0
            minValue: root.selectedEffect ? root.selectedEffect.minValue : 0
            maxValue: root.selectedEffect ? root.selectedEffect.maxValue : 100
            suffix: root.selectedEffect ? root.selectedEffect.suffix : ""
            step: root.selectedEffect && root.selectedEffect.maxValue - root.selectedEffect.minValue > 200 ? 10 : 1
            onMoved: (v) => root.effectValueMoved(root.selectedKey, Math.round(v))
        }

        Repeater {
            model: root.bandCount

            delegate: LabeledSlider {
                id: band
                required property int index
                readonly property int slot: band.index < root.usedSlots.length ? root.usedSlots[band.index] : 0
                readonly property bool live: root.selectedEffect !== null && root.selectedEffect.gains !== undefined

                objectName: "eqBand_" + band.slot
                width: parent.width
                label: band.live ? root.selectedEffect.bandLabels[band.slot] : ""
                value: band.live ? root.selectedEffect.gains[band.slot] : 0
                minValue: -12
                maxValue: 12
                step: 1
                suffix: " dB"
                onMoved: (v) => root.eqBandMoved(band.slot, Math.round(v))
            }
        }
    }
}
