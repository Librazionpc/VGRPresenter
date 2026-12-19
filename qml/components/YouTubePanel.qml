import QtQuick
import VGRPresenterUI

// The YouTube part of a YouTube streaming preset: sign in, make broadcasts, go live and
// watch the chat. Presentation only — every state, date and error sentence comes from YouTubeService.
//
// Everything YouTube sends (channel name, titles, chat) is drawn as PLAIN TEXT: the default would read a
// message that looks like markup as markup, pictures from the web included.
Item {
    id: root
    objectName: "selfTestYouTubePanel"
    implicitHeight: layout.height
    height: implicitHeight

    property string presetId: ""     // the preset being edited ("" while adding one)
    property bool isNew: false

    readonly property var broadcasts: YouTubeService.broadcasts
    // Only the outputs that stream with THIS preset can go live from here.
    readonly property var outputs: YouTubeService.streamOutputs.filter((o) => String(o.presetId) === root.presetId)
    readonly property bool signedIn: YouTubeService.available && YouTubeService.signedIn
    readonly property bool onAir: root.signedIn && YouTubeService.liveState !== ""

    // ---- Which output goes live: the one picked here, else the first ----
    property string pickedOutput: ""
    readonly property var output: {
        const list = root.outputs
        for (let i = 0; i < list.length; ++i)
            if (String(list[i].id) === root.pickedOutput)
                return list[i]
        return list.length > 0 ? list[0] : null
    }

    // ---- The "New broadcast" form ----
    property string formTitle: ""
    property string formDescription: ""
    property string formPrivacy: "unlisted"
    property string formStart: ""
    property bool formForKids: false
    property string formPicture: ""      // the thumbnail to add, "" = none
    function choosePicture() {
        const picked = YouTubeService.pickPicture()
        if (picked !== "")
            root.formPicture = picked
    }
    readonly property var privacies: [
        { key: "public", label: qsTr("Public") },
        { key: "unlisted", label: qsTr("Unlisted") },
        { key: "private", label: qsTr("Private") }
    ]
    function privacyLabel(key) {
        for (let i = 0; i < root.privacies.length; ++i)
            if (root.privacies[i].key === key)
                return root.privacies[i].label
        return String(key)
    }
    Connections {
        target: YouTubeService
        function onCreated() {
            root.formTitle = ""
            root.formDescription = ""
            root.formPrivacy = "unlisted"
            root.formStart = ""
            root.formForKids = false
            root.formPicture = ""
        }
    }

    // Enter in one of this panel's own fields is for that field, not the popup's Save.
    function takeEnter() {
        if (messageField.inputFocused) { messageRow.send(); return true }
        if (titleField.inputFocused || startField.inputFocused) { root.createBroadcast(); return true }
        if (descriptionEdit.activeFocus) { descriptionEdit.insert(descriptionEdit.cursorPosition, "\n"); return true }
        return false
    }

    function createBroadcast() {
        if (!YouTubeService.busy)
            YouTubeService.create(root.formTitle, root.formDescription, root.formPrivacy, root.formStart, root.formForKids,
                                  root.formPicture)
    }

    function refreshIfShown() {
        YouTubeService.watch(root.visible)
        if (root.visible)
            YouTubeService.refresh()
    }
    Component.onCompleted: root.refreshIfShown()
    Component.onDestruction: YouTubeService.watch(false)
    onVisibleChanged: root.refreshIfShown()

    // ---- Confirmations ----
    property string removeId: ""
    property string removeTitle: ""
    property bool removeLive: false   // one on air is ended rather than deleted
    ConfirmDialog {
        id: removeConfirm
        objectName: "selfTestYouTubeRemove"
        // The dialog's title is not plain text, so a "<" from the broadcast's name is swapped for a look-alike.
        title: (root.removeLive ? qsTr("End “%1”?") : qsTr("Delete “%1”?"))
                   .arg(root.removeTitle.replace(/</g, "\u2039"))
        message: root.removeLive ? qsTr("It is on air: this ends it for everyone watching. YouTube keeps the recording.")
                                 : qsTr("The broadcast is deleted from your YouTube channel.")
        confirmLabel: root.removeLive ? qsTr("End broadcast") : qsTr("Delete")
        onConfirmed: {
            if (root.removeId !== "")
                YouTubeService.remove(root.removeId)
            root.removeId = ""
            removeConfirm.close()
        }
        onDismissed: {
            root.removeId = ""
            removeConfirm.close()
        }
    }
    ConfirmDialog {
        id: endConfirm
        objectName: "selfTestYouTubeEnd"
        title: qsTr("End the broadcast?")
        message: qsTr("This ends it on YouTube for everyone watching. An ended broadcast can't be started again.")
        confirmLabel: qsTr("End broadcast")
        cancelLabel: qsTr("Keep going")
        onConfirmed: {
            YouTubeService.endBroadcast()
            endConfirm.close()
        }
        onDismissed: endConfirm.close()
    }

    // A line of the page's own text inside a card.
    component Body: Text {
        width: parent ? parent.width : 0
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        color: Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textSm
    }

    // A small coloured word: LIVE, Owner, Moderator.
    component Tag: Rectangle {
        id: tag
        property string text: ""
        property color tint: Theme.accentLight
        width: tagText.implicitWidth + 14
        height: 18
        radius: 9
        color: Qt.alpha(tag.tint, 0.14)
        Text {
            id: tagText
            anchors.centerIn: parent
            text: tag.text
            color: tag.tint
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
            font.weight: Font.Bold
        }
    }

    Column {
        id: layout
        width: parent.width
        spacing: Theme.space4
        visible: YouTubeService.ready

        // ---- The last thing that went wrong ----
        Rectangle {
            objectName: "selfTestYouTubeProblem"
            visible: YouTubeService.problem !== ""
            width: parent.width
            height: Math.max(problemText.height, dismissButton.height) + 20
            radius: Theme.radiusLg
            color: Qt.alpha(Theme.danger, 0.12)
            border.width: 1
            border.color: Qt.alpha(Theme.danger, 0.4)

            Body {
                id: problemText
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - dismissButton.width - 40
                text: YouTubeService.problem
                color: Theme.textPrimary
            }
            AppButton {
                id: dismissButton
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                variant: "ghost"
                text: qsTr("Dismiss")
                onClicked: YouTubeService.dismissProblem()
            }
        }

        // ---- This computer cannot keep a sign-in ----
        FormSection {
            visible: !YouTubeService.available
            width: parent.width
            title: qsTr("Not available")
            Body {
                text: qsTr("This computer has no secure place to keep a YouTube sign-in, so YouTube can't be used here. A Stream output with your stream key still works.")
            }
        }

        // ---- A copy of the app built without its Google client ----
        FormSection {
            visible: YouTubeService.available && !YouTubeService.configured && !YouTubeService.signedIn
            width: parent.width
            title: qsTr("Account")
            Body {
                text: qsTr("Signing in with YouTube is not part of this copy of the app. Choose “Use a stream key” instead.")
            }
        }

        // ---- Signed out ----
        FormSection {
            visible: YouTubeService.available && YouTubeService.configured && !YouTubeService.signedIn
            width: parent.width
            title: qsTr("Account")
            Body {
                text: YouTubeService.signingIn ? qsTr("Finish in your browser…")
                                               : qsTr("Sign in with the Google account that owns your channel.")
            }
            Row {
                spacing: Theme.space2
                AppButton {
                    objectName: "selfTestYouTubeSignIn"
                    visible: !YouTubeService.signingIn
                    text: qsTr("Sign in with YouTube")
                    enabled: !YouTubeService.busy
                    onClicked: YouTubeService.signIn()
                }
                AppButton {
                    visible: YouTubeService.signingIn
                    variant: "secondary"
                    text: qsTr("Cancel")
                    onClicked: YouTubeService.cancelSignIn()
                }
            }
        }

        // ---- Signed in ----
        FormSection {
            visible: root.signedIn
            width: parent.width
            title: qsTr("Channel")
            Item {
                width: parent.width
                height: signOutButton.height
                Text {
                    anchors.left: parent.left
                    anchors.right: signOutButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: YouTubeService.channelName
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textMd
                    font.weight: Font.DemiBold
                }
                AppButton {
                    id: signOutButton
                    anchors.right: parent.right
                    variant: "secondary"
                    text: qsTr("Sign out")
                    enabled: !YouTubeService.busy
                    onClicked: YouTubeService.signOut()
                }
            }
        }

        // ---- The broadcast the app is sending ----
        FormSection {
            objectName: "selfTestYouTubeLive"
            visible: root.onAir
            width: parent.width
            title: qsTr("On air")

            Item {
                width: parent.width
                height: Math.max(liveWords.height, endButton.height)
                Column {
                    id: liveWords
                    anchors.left: parent.left
                    anchors.right: endButton.left
                    anchors.rightMargin: 12
                    spacing: 4
                    Text {
                        width: parent.width
                        text: YouTubeService.liveTitle
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textMd
                        font.weight: Font.DemiBold
                    }
                    Body {
                        text: YouTubeService.statusText
                        color: YouTubeService.picturesStopped ? Theme.warningLight
                               : YouTubeService.liveState === "live" ? Theme.success : Theme.textSecondary
                    }
                    Body {
                        visible: YouTubeService.viewers >= 0
                        text: qsTr("%n watching", "", YouTubeService.viewers)
                        color: Theme.textMuted
                    }
                }
                AppButton {
                    id: endButton
                    anchors.right: parent.right
                    variant: "danger"
                    text: qsTr("End broadcast")
                    enabled: !YouTubeService.busy && YouTubeService.liveState !== "ending"
                    onClicked: endConfirm.open()
                }
            }

            FieldCaption { text: qsTr("Chat") }
            Rectangle {
                width: parent.width
                height: 260
                radius: Theme.radiusMd
                color: Theme.inset
                border.width: 1
                border.color: Theme.borderSubtle

                Body {
                    anchors.centerIn: parent
                    width: parent.width - 24
                    horizontalAlignment: Text.AlignHCenter
                    visible: chatList.count === 0
                    text: YouTubeService.chatOpen || YouTubeService.liveState === "starting"
                              ? qsTr("No messages yet.") : qsTr("This broadcast has no chat.")
                    color: Theme.textMuted
                }

                ListView {
                    id: chatList
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true
                    spacing: 8
                    boundsBehavior: Flickable.StopAtBounds

                    // A new list replaces the old one, which would send the view back to the top: it stays
                    // at the newest message, or where the reader scrolled to.
                    property var lines: YouTubeService.chat
                    property bool follow: true
                    onLinesChanged: {
                        const at = chatList.contentY
                        chatList.model = chatList.lines
                        chatList.forceLayout()
                        if (chatList.follow)
                            chatList.positionViewAtEnd()
                        else
                            chatList.contentY = at
                    }
                    onMovementEnded: chatList.follow = chatList.atYEnd

                    delegate: Column {
                        id: line
                        required property var modelData
                        width: chatList.width
                        spacing: 2
                        Row {
                            spacing: 6
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, line.width * 0.6)
                                text: String(line.modelData.author ?? "")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.Bold
                            }
                            Tag {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: line.modelData.owner === true
                                text: qsTr("Owner")
                                tint: Theme.warningLight
                            }
                            Tag {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: line.modelData.moderator === true && line.modelData.owner !== true
                                text: qsTr("Moderator")
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: String(line.modelData.time ?? "")
                                textFormat: Text.PlainText
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                            }
                        }
                        Body {
                            width: line.width
                            text: String(line.modelData.text ?? "")
                        }
                    }
                }
            }

            Item {
                id: messageRow
                width: parent.width
                height: messageField.height
                enabled: YouTubeService.chatOpen
                function send() {
                    if (!YouTubeService.chatOpen || YouTubeService.busy || messageField.text.trim() === "")
                        return
                    YouTubeService.say(messageField.text)
                    messageField.text = ""
                    chatList.follow = true
                }
                SettingsField {
                    id: messageField
                    anchors.left: parent.left
                    anchors.right: sendButton.left
                    anchors.rightMargin: 10
                    showLabel: false
                    placeholder: qsTr("Write a message to the chat")
                    onAccepted: messageRow.send()
                }
                AppButton {
                    id: sendButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Send")
                    enabled: !YouTubeService.busy && messageField.text.trim() !== ""
                    onClicked: messageRow.send()
                }
            }
        }

        Body {
            visible: root.signedIn && root.isNew
            text: qsTr("Save the preset, then open it again to make broadcasts and go live.")
        }

        // ---- The channel's broadcasts ----
        FormSection {
            objectName: "selfTestYouTubeBroadcasts"
            visible: root.signedIn && !root.isNew
            width: parent.width
            title: qsTr("Broadcasts")

            Body {
                visible: root.outputs.length === 0
                text: qsTr("To go live, add an output that uses this preset in Settings · Routing.")
                color: Theme.warningLight
            }
            SelectField {
                visible: root.outputs.length > 1
                width: Math.min(parent.width, 320)
                label: qsTr("Go live from")
                labelSize: Theme.textSub
                value: root.output ? String(root.output.name) : ""
                options: root.outputs.map((o) => ({ label: String(o.name), value: String(o.id) }))
                onValuePicked: (v) => root.pickedOutput = v
            }
            Body {
                visible: root.broadcasts.length === 0
                text: qsTr("No broadcasts yet. Make one below.")
                color: Theme.textMuted
            }

            Repeater {
                model: root.broadcasts

                delegate: Item {
                    id: entry
                    required property var modelData
                    required property int index
                    readonly property bool live: entry.modelData.live === true
                    width: parent ? parent.width : 0
                    height: Math.max(words.height, buttons.height) + 10

                    Rectangle {
                        visible: entry.index > 0
                        width: parent.width
                        height: 1
                        color: Theme.borderSubtle
                    }
                    Rectangle {
                        id: thumb
                        readonly property string source: String(entry.modelData.thumbnail ?? "")
                        visible: thumb.source !== ""
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: thumb.visible ? 64 : 0
                        height: 36
                        radius: Theme.radiusSm
                        color: Theme.inset
                        clip: true
                        Image {
                            anchors.fill: parent
                            source: thumb.source
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                        }
                    }
                    Column {
                        id: words
                        anchors.left: thumb.right
                        anchors.leftMargin: thumb.visible ? 10 : 0
                        anchors.right: buttons.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3
                        Row {
                            spacing: 8
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, Math.max(0, words.width - (liveTag.visible ? liveTag.width + 8 : 0)))
                                text: String(entry.modelData.title ?? "")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textSm
                                font.weight: Font.DemiBold
                            }
                            Tag {
                                id: liveTag
                                anchors.verticalCenter: parent.verticalCenter
                                visible: entry.live
                                text: qsTr("LIVE")
                                tint: Theme.dangerLight
                            }
                        }
                        Text {
                            width: parent.width
                            text: [String(entry.modelData.when ?? ""), root.privacyLabel(entry.modelData.privacy)]
                                      .filter((part) => part !== "").join(" · ")
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textXs
                        }
                    }
                    Row {
                        id: buttons
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.space2
                        AppButton {
                            text: qsTr("Go live")
                            enabled: !YouTubeService.busy && root.output !== null
                                     && (YouTubeService.liveState === ""
                                         || (YouTubeService.picturesStopped && String(entry.modelData.id) === YouTubeService.liveId))
                            onClicked: YouTubeService.goLive(String(entry.modelData.id), String(root.output.id))
                        }
                        AppButton {
                            variant: "ghost"
                            text: qsTr("Thumbnail")
                            enabled: !YouTubeService.busy
                            onClicked: {
                                const picked = YouTubeService.pickPicture()
                                if (picked !== "")
                                    YouTubeService.setPicture(String(entry.modelData.id), picked)
                            }
                        }
                        AppButton {
                            variant: "ghost"
                            text: entry.live ? qsTr("End") : qsTr("Delete")
                            enabled: !YouTubeService.busy && String(entry.modelData.id) !== YouTubeService.liveId
                            onClicked: {
                                root.removeId = String(entry.modelData.id)
                                root.removeLive = entry.live
                                root.removeTitle = String(entry.modelData.title ?? "")
                                removeConfirm.open()
                            }
                        }
                    }
                }
            }
        }

        // ---- A new broadcast ----
        FormSection {
            objectName: "selfTestYouTubeNew"
            visible: root.signedIn && !root.isNew
            width: parent.width
            title: qsTr("New broadcast")

            SettingsField {
                id: titleField
                width: parent.width
                label: qsTr("Title")
                placeholder: qsTr("e.g. Sunday service")
                text: root.formTitle
                onTextEdited: (t) => root.formTitle = t
            }

            Column {
                width: parent.width
                spacing: 6
                FieldCaption { text: qsTr("Description") }
                Rectangle {
                    width: parent.width
                    height: Math.max(80, descriptionEdit.contentHeight + 20)
                    radius: Theme.radiusMd
                    color: Theme.inset
                    border.width: 1
                    border.color: descriptionEdit.activeFocus ? Theme.accent : Theme.border
                    TextEdit {
                        id: descriptionEdit
                        anchors.fill: parent
                        anchors.margins: 10
                        anchors.leftMargin: 12
                        text: root.formDescription
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                        onTextChanged: root.formDescription = descriptionEdit.text
                    }
                }
            }

            Column {
                spacing: Theme.space2
                FieldCaption { text: qsTr("Who can watch") }
                Row {
                    spacing: Theme.space2
                    Repeater {
                        model: root.privacies
                        delegate: SelectableChip {
                            required property var modelData
                            label: modelData.label
                            selected: root.formPrivacy === modelData.key
                            onPicked: root.formPrivacy = modelData.key
                        }
                    }
                }
            }

            SettingsField {
                id: startField
                width: parent.width
                label: qsTr("Starts")
                placeholder: qsTr("Empty = now, or like 2026-12-20 10:00")
                text: root.formStart
                onTextEdited: (t) => root.formStart = t
            }

            Item {
                width: parent.width
                height: Math.max(kidsWords.height, kidsSwitch.height)
                Column {
                    id: kidsWords
                    anchors.left: parent.left
                    anchors.right: kidsSwitch.left
                    anchors.rightMargin: 12
                    spacing: 2
                    Body { text: qsTr("Made for kids"); color: Theme.textPrimary }
                    FieldNote {
                        width: parent.width
                        text: qsTr("YouTube asks this of every broadcast. It turns some features off, chat among them.")
                    }
                }
                ToggleSwitch {
                    id: kidsSwitch
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    checked: root.formForKids
                    onToggled: (on) => root.formForKids = on
                }
            }

            Column {
                width: parent.width
                spacing: Theme.space2
                FieldCaption { text: qsTr("Thumbnail (optional)") }
                Row {
                    spacing: Theme.space3
                    Rectangle {
                        visible: root.formPicture !== ""
                        width: 144
                        height: 81
                        radius: Theme.radiusMd
                        color: Theme.inset
                        clip: true
                        Image {
                            anchors.fill: parent
                            source: root.formPicture
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            sourceSize.width: 320
                        }
                    }
                    AppButton {
                        objectName: "selfTestYouTubePicture"
                        anchors.verticalCenter: parent.verticalCenter
                        variant: "secondary"
                        text: root.formPicture === "" ? qsTr("Choose picture…") : qsTr("Change…")
                        onClicked: root.choosePicture()
                    }
                    AppButton {
                        visible: root.formPicture !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        variant: "ghost"
                        text: qsTr("Remove")
                        onClicked: root.formPicture = ""
                    }
                }
                FieldNote {
                    width: parent.width
                    text: qsTr("The picture people see before they press play. 1280 × 720 looks best; bigger ones are shrunk for you.")
                }
            }

            AppButton {
                id: createButton
                objectName: "selfTestYouTubeCreate"
                text: qsTr("Create broadcast")
                enabled: !YouTubeService.busy
                onClicked: root.createBroadcast()
            }
        }
    }
}
