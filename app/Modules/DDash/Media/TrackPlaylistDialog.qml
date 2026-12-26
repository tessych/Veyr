import QtQuick
import QtQuick.Controls
import QtQuick.Window
import qs.Common
import qs.Services
import qs.DCommon.Widgets

FocusScope {
    id: root
    objectName: "trackPlaylistDialog"
    property bool opened: false
    visible: opened
    enabled: opened
    focus: opened
    property var pendingTrack: null
    property string trackTitle: ""
    property Item returnFocus: null
    readonly property string chosenName: newName.text.trim() || existing.currentValue || ""
    readonly property bool acceptEnabled: LocalQueueService.canMutate && !!pendingTrack && chosenName.length > 0
    function closePicker() {
        opened = false;
        pendingTrack = null;
        Qt.callLater(() => { if (returnFocus?.visible && returnFocus.enabled) returnFocus.forceActiveFocus(); });
    }
    function submit() {
        if (!acceptEnabled) return;
        if (LocalQueueService.send("addTrackToPlaylist", Object.assign({}, pendingTrack, {name: chosenName})))
            closePicker();
    }
    Connections {
        target: LocalQueueService
        function onPlaylistPickerRequested(params, trackTitle) {
            root.pendingTrack = params;
            root.trackTitle = trackTitle;
            root.returnFocus = root.Window.window?.activeFocusItem ?? null;
            newName.text = "";
            existing.currentValue = existing.options[0] || "";
            root.opened = true;
            Qt.callLater(() => newName.forceActiveFocus());
        }
    }
    Rectangle {
        anchors.fill: parent
        color: Theme.withAlpha(Theme.background, 0.68)
        MouseArea {
            anchors.fill: parent
            onClicked: root.closePicker()
        }
    }
    Rectangle {
        anchors.centerIn: parent
        width: Math.min(440, Math.max(1, root.width - Theme.spacingL * 2))
        height: Math.min(dialog.implicitHeight, Math.max(1, root.height - Theme.spacingL * 2))
        radius: Theme.cornerRadiusXL
        color: Theme.surfaceContainerHigh
        border.color: Theme.outlineVariant
        border.width: 1
        MouseArea { anchors.fill: parent }
        DDialog {
            id: dialog
            anchors.fill: parent
            embedded: true
            title: I18n.veyr("Добавить в плейлист")
            acceptEnabled: root.acceptEnabled
            onAccepted: root.submit()
            onRejected: root.closePicker()
            Label {
                width: parent.width
                text: root.trackTitle
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.onSurfaceVariant
                font.bold: true
            }
            DDropdown {
                id: existing
                objectName: "trackPlaylistExisting"
                width: parent.width
                options: LocalQueueService.playlists
                visible: options.length > 0
                showLabel: true
                emptyText: I18n.veyr("Нет плейлистов")
                dropdownWidth: width
                onValueChanged: value => currentValue = value
            }
            DTextField {
                id: newName
                objectName: "trackPlaylistName"
                width: parent.width
                placeholderText: existing.options.length ? I18n.veyr("Или новый плейлист") : I18n.veyr("Название нового плейлиста")
                maximumLength: 80
                expressive: true
                showClearButton: true
                onAccepted: root.submit()
            }
            actions: [
                DButton { text: I18n.veyr("Отмена"); variant: "text"; onClicked: root.closePicker() },
                DButton {
                    objectName: "trackPlaylistConfirm"
                    text: I18n.veyr("Добавить")
                    iconName: "add"
                    enabled: root.acceptEnabled
                    onClicked: root.submit()
                }
            ]
        }
    }
}
