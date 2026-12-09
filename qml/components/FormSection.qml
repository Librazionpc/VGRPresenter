import QtQuick
import VGRPresenterUI

// ONE BLOCK OF A POPUP: a small caps heading over a card holding its fields. Every Add / Edit popup is built from
// these, so they read as one family. Children land in the card's column.
//
//   FormSection { width: parent.width; title: qsTr("Quality"); SettingsField { ... } }
Column {
    id: root
    property string title: ""
    // The gap between the card's own rows.
    property real bodySpacing: Theme.space3
    default property alias body: sectionBody.data
    spacing: 8

    SectionLabel {
        visible: root.title !== ""
        text: root.title
    }
    Rectangle {
        width: root.width
        height: sectionBody.height + 28
        radius: Theme.radiusLg
        color: Theme.card
        border.width: 1
        border.color: Theme.borderSubtle

        Column {
            id: sectionBody
            x: 14
            y: 14
            width: parent.width - 28
            spacing: root.bodySpacing
        }
    }
}
