import QtQuick
import VGRPresenterUI
import "../../components"

// PRIVACY & SENSORS (docs/privacy_and_sensors.md): every read this app makes, in one place.
//
// The switches are the engine's settings (AppSettings, group "privacy"), so their labels, defaults and
// descriptions come from the engine and a write is checked there. The engine pushes the same values to
// SensorsPolicy, and the reads ask that policy before touching a device: a switch that is off means the read
// does not happen, not that its result is hidden. The right-hand column of this page is the other half: rights
// the app cannot grant itself, which only the operator or an administrator can give.
Item {
    id: root

    signal sectionRequested(string key)

    readonly property var values: SettingsService.values
    readonly property var definitions: SettingsService.definitions
    readonly property string osName: Qt.platform.os

    function flip(key) { SettingsService.setValue(key, !root.values[key]) }
    function label(key) {
        return root.definitions[key] ? root.definitions[key].label : key
    }
    function note(key) {
        return root.definitions[key] ? root.definitions[key].description : ""
    }

    Flickable {
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: page.height + 48
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: page
            x: 24
            y: 24
            width: parent.width - 48
            spacing: 18

            Text {
                width: parent.width
                text: qsTr("Privacy & Sensors")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: 22
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                text: qsTr("Nothing here leaves this computer. No account, no upload, no analytics. "
                           + "A switch that is off stops the read; the value is not read and then hidden.")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSub
                wrapMode: Text.WordWrap
            }

            // ---- What is always read, so it is not invisible -------------
            Card {
                title: qsTr("Machine counters")
                subtitle: qsTr("No switch: a show cannot run without them. They carry nothing about a person.")
                InfoRow {
                    label: qsTr("Machine load")
                    detail: qsTr("CPU time counters, free RAM, free disk, thread count — used to drop quality before frames drop.")
                }
                InfoRow {
                    label: qsTr("Displays")
                    detail: qsTr("Resolution, refresh rate, scale, HDR and the display's name — an output opens on one and capture names one.")
                    last: true
                }
            }

            // ---- The switches --------------------------------------------
            Card {
                title: qsTr("What this app may read")
                subtitle: qsTr("Machine counters are on. Anything about a person is off until you allow it.")

                PrefRow { key: "privacy.gpuSensors" }
                PrefRow { key: "privacy.gpuVendorData" }
                PrefRow { key: "privacy.battery" }
                PrefRow { key: "privacy.windowTitles" }
                PrefRow { key: "privacy.clipboardImages" }
                PrefRow { key: "privacy.globalInput" }
                PrefRow { key: "privacy.microphone" }
                PrefRow { key: "privacy.camera" }
                PrefRow { key: "privacy.problemReports"; last: true }
            }

            // ---- Asked at the moment of use ------------------------------
            Card {
                title: qsTr("Asked each time")
                subtitle: qsTr("No switch: the moment of use asks.")
                InfoRow {
                    label: qsTr("Screen or window to capture")
                    detail: root.osName === "linux"
                            ? qsTr("The desktop's own picker asks, and the compositor decides. This app cannot pick a display by itself on Wayland.")
                            : qsTr("The picker asks when you choose a source.")
                }
                InfoRow {
                    label: qsTr("Incoming firewall rule")
                    detail: root.osName === "windows"
                            ? qsTr("NDI receive and a stream receiver need an open port. Windows asks an administrator; the app cannot open it alone.")
                            : qsTr("An incoming port needs root (nftables/ufw through polkit); the app cannot open it alone.")
                    last: true
                }
            }

            // ---- Rights the app cannot grant itself ----------------------
            Card {
                title: qsTr("Rights this app cannot give itself")
                subtitle: qsTr("An app can ask for these. Only the operator or an administrator grants them.")

                // Windows
                InfoRow {
                    visible: root.osName === "windows"
                    label: qsTr("Firewall (incoming)")
                    detail: qsTr("Windows Security → Firewall → Allow an app, or the administrator prompt the app raises.")
                }
                InfoRow {
                    visible: root.osName === "windows"
                    label: qsTr("Camera and microphone for desktop apps")
                    detail: qsTr("Settings → Privacy & security → Camera / Microphone → “Let desktop apps access …”. Windows has no per-app dialog for this, and the app cannot flip the switch.")
                    last: true
                }

                // macOS
                InfoRow {
                    visible: root.osName === "osx"
                    label: qsTr("Screen Recording")
                    detail: qsTr("System Settings → Privacy & Security → Screen Recording. Takes effect after a restart of the app.")
                }
                InfoRow {
                    visible: root.osName === "osx"
                    label: qsTr("Microphone, Camera")
                    detail: qsTr("The system asks on the first request; afterwards the same Privacy & Security page lists the app.")
                }
                InfoRow {
                    visible: root.osName === "osx"
                    label: qsTr("Local Network")
                    detail: qsTr("Asked on the first NDI or stream use (macOS 15 and later). Without it, NDI discovery finds nobody.")
                    last: true
                }

                // Linux
                InfoRow {
                    visible: root.osName === "linux"
                    label: qsTr("Screen capture on Wayland")
                    detail: qsTr("The desktop's portal shows the picker; the compositor decides what is shared.")
                }
                InfoRow {
                    visible: root.osName === "linux"
                    label: qsTr("Intel GPU counters")
                    detail: qsTr("perf_event_paranoid of 2 or less, or CAP_PERFMON. Without it the GPU load stays unknown.")
                }
                InfoRow {
                    visible: root.osName === "linux"
                    label: qsTr("Firewall")
                    detail: qsTr("nftables/ufw need root, asked for through polkit.")
                    last: true
                }
            }

            // ---- What is deliberately not offered ------------------------
            Card {
                title: qsTr("Not offered")
                subtitle: qsTr("These need a kernel driver or administrator rights. They are not in this app, and no switch here turns them on.")
                InfoRow {
                    label: qsTr("CPU temperature, fan speeds, voltages")
                    detail: qsTr("A kernel driver would be needed. Antivirus software flags it, and a bug in it can stop the machine.")
                }
                InfoRow {
                    label: qsTr("EC / SMC registers")
                    detail: qsTr("The same, and they differ per laptop model.")
                    last: true
                }
            }

            Text {
                width: parent.width
                text: qsTr("A change takes effect at the next sample — no restart. macOS Screen Recording is the one exception and says so above.")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSub
                wrapMode: Text.WordWrap
                bottomPadding: 8
            }
        }
    }

    // -----------------------------------------------------------------------
    component Card: Rectangle {
        id: card
        property string title: ""
        property string subtitle: ""
        default property alias rows: rowColumn.data
        width: page.width
        height: rowColumn.height + 78
        radius: Theme.radiusLg
        color: Theme.card
        border.color: Theme.border
        border.width: 1

        Text {
            x: 20
            y: 18
            width: card.width - 40
            text: card.title
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: 16
            font.weight: Font.DemiBold
        }
        Text {
            x: 20
            y: 42
            width: card.width - 40
            text: card.subtitle
            visible: card.subtitle !== ""
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSub
            wrapMode: Text.WordWrap
        }
        Column {
            id: rowColumn
            x: 20
            y: 70
            width: card.width - 40
        }
    }

    // A setting row: the engine's label and its one-line detail on the left, the switch on the right.
    component PrefRow: Column {
        id: prefRow
        property string key: ""
        property bool last: false
        width: parent ? parent.width : 0

        Item {
            width: prefRow.width
            height: Math.max(48, textColumn.height + 18)

            Column {
                id: textColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.rightMargin: 56
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3

                Text {
                    text: root.label(prefRow.key)
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                Text {
                    width: parent.width
                    text: root.note(prefRow.key)
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSub
                    wrapMode: Text.WordWrap
                }
            }

            ToggleSwitch {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                objectName: "privacyToggle_" + prefRow.key
                checked: root.values[prefRow.key] === true
                onToggled: root.flip(prefRow.key)
            }
        }
        Rectangle {
            visible: !prefRow.last
            width: prefRow.width
            height: 1
            color: Theme.border
        }
    }

    // A row with no switch: what is read, or who grants the right.
    component InfoRow: Column {
        id: infoRow
        property string label: ""
        property string detail: ""
        property bool last: false
        width: parent ? parent.width : 0

        Item {
            width: infoRow.width
            height: Math.max(44, textColumn.height + 16)
            Column {
                id: textColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Text {
                    text: infoRow.label
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                Text {
                    width: parent.width
                    text: infoRow.detail
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSub
                    wrapMode: Text.WordWrap
                }
            }
        }
        Rectangle {
            visible: !infoRow.last
            width: infoRow.width
            height: 1
            color: Theme.border
        }
    }
}
