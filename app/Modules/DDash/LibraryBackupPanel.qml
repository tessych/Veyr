import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as NativeDialogs
import qs.Common
import qs.Services
import qs.DCommon.Widgets

Rectangle {
    id: root
    objectName: "veyrLibraryBackup"
    implicitHeight: content.implicitHeight + Theme.spacingM * 2
    radius: Theme.cornerRadiusL
    color: Theme.surfaceContainerHigh

    readonly property var preview: LocalQueueService.ready ? LocalQueueService.backupPreview : null
    readonly property string previewToken: preview?.token ?? ""
    property string replacementToken: ""
    readonly property bool canAct: LocalQueueService.canMutate
    onPreviewTokenChanged: replacementToken = ""
    onVisibleChanged: if (!visible) replacementToken = ""

    property int backupRequest: 0
    property string backupMessage: ""
    Connections {
        target: LocalQueueService
        function onSnapshotChanged() {
            if (root.backupRequest !== 0 && LocalQueueService.snapshot.ackRequestId === root.backupRequest) {
                root.backupMessage = LocalQueueService.snapshot.message ?? "";
                root.backupRequest = 0;
            }
        }
        function onReadyChanged() {
            if (!LocalQueueService.ready && root.backupRequest !== 0) {
                root.backupMessage = LocalQueueService.snapshot.message ?? "";
                root.backupRequest = 0;
            }
        }
    }
    function request(action, params = {}) {
        if (!LocalQueueService.send(action, params)) return false;
        backupMessage = "";
        backupRequest = LocalQueueService.pendingRequestId;
        return true;
    }

    function openBackup(file) {
        if (!canAct || !file) return false;
        return root.request("backupPreview", {file: file.toString()});
    }
    function exportBackup(file) {
        if (!canAct || !file) return false;
        return root.request("backupExport", {file: file.toString()});
    }
    function apply(mode, token) {
        if (!canAct || !preview || token !== previewToken) return false;
        if (mode === "merge" && !preview.mergeAllowed) return false;
        if (mode === "replace" && replacementToken !== token) return false;
        if (mode !== "replace" && mode !== "merge") return false;
        replacementToken = "";
        return root.request("backupApply", {token, mode});
    }

    NativeDialogs.FileDialog {
        id: saveDialog
        title: I18n.veyr("Сохранить новую резервную копию")
        fileMode: NativeDialogs.FileDialog.SaveFile
        nameFilters: [I18n.veyr("Копии Veyr (*.veyr.json)")]
        defaultSuffix: "veyr.json"
        options: NativeDialogs.FileDialog.DontConfirmOverwrite
        onAccepted: root.exportBackup(selectedFile)
    }
    NativeDialogs.FileDialog {
        id: openDialog
        title: I18n.veyr("Открыть резервную копию")
        fileMode: NativeDialogs.FileDialog.OpenFile
        nameFilters: [I18n.veyr("Копии Veyr (*.veyr.json)")]
        onAccepted: root.openBackup(selectedFile)
    }
    ColumnLayout {
        id: content
        anchors.fill: parent
        anchors.margins: Theme.spacingM
        spacing: Theme.spacingS

        Label {
            Layout.fillWidth: true
            text: I18n.veyr("Резервная копия")
            color: Theme.onSurface
            font.pixelSize: Theme.fontSizeMedium
            font.bold: true
        }
        Label {
            Layout.fillWidth: true
            text: I18n.veyr("Плейлисты и избранное в одном JSON-файле. Очередь и воспроизведение не меняются.")
            color: Theme.onSurfaceVariant
            font.pixelSize: Theme.fontSizeSmall
            wrapMode: Text.WordWrap
        }
        Label {
            Layout.fillWidth: true
            text: I18n.veyr("Для экспорта выбери новый файл; существующий не перезаписывается.")
            color: Theme.onSurfaceVariant
            font.pixelSize: Theme.fontSizeSmall
            wrapMode: Text.WordWrap
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacingS
            DButton {
                objectName: "backupExportButton"
                Layout.fillWidth: true
                maximumWidth: Math.max(1, (content.width - Theme.spacingS) / 2)
                wrapText: true
                text: I18n.veyr("Экспорт")
                iconName: "download"
                variant: "tonal"
                enabled: root.canAct && !root.preview
                onClicked: saveDialog.open()
            }
            DButton {
                objectName: "backupImportButton"
                Layout.fillWidth: true
                maximumWidth: Math.max(1, (content.width - Theme.spacingS) / 2)
                wrapText: true
                text: I18n.veyr("Импорт")
                iconName: "upload"
                variant: "tonal"
                enabled: root.canAct
                onClicked: openDialog.open()
            }
        }
        Label {
            Layout.fillWidth: true
            visible: root.backupRequest !== 0 || root.backupMessage !== ""
            text: root.backupRequest !== 0 ? I18n.veyr("Выполнение команды…") : I18n.veyrStatus(root.backupMessage)
            color: Theme.onSurfaceVariant
            font.pixelSize: Theme.fontSizeSmall
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
        }
        ColumnLayout {
            Layout.fillWidth: true
            visible: !!root.preview
            spacing: Theme.spacingS
            Label {
                Layout.fillWidth: true
                text: I18n.veyr("В файле")
                color: Theme.onSurface
                font.bold: true
            }
            Label {
                objectName: "backupCounts"
                Layout.fillWidth: true
                text: I18n.veyr("Плейлисты: ") + (root.preview?.playlists ?? 0) + "\n" + I18n.veyr("Треки в плейлистах: ") + (root.preview?.tracks ?? 0) + "\n" + I18n.veyr("Записи избранного: ") + (root.preview?.favorites ?? 0) + "\n" + I18n.veyr("Совпадают названия плейлистов: ") + (root.preview?.conflicts ?? 0)
                color: Theme.onSurface
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
            }
            Label {
                Layout.fillWidth: true
                text: I18n.veyr("Объединение сохраняет локальные записи при совпадении ссылок на треки. Плейлисты с одинаковым названием объединяются.")
                color: Theme.onSurfaceVariant
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.WordWrap
            }
            Label {
                Layout.fillWidth: true
                visible: root.preview?.mergeAllowed === false
                text: I18n.veyr("Объединение превышает лимиты библиотеки.")
                color: Theme.error
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.WordWrap
            }
            DButton {
                objectName: "backupMergeButton"
                Layout.fillWidth: true
                maximumWidth: Math.max(1, content.width)
                wrapText: true
                text: I18n.veyr("Объединить")
                iconName: "merge"
                variant: "tonal"
                enabled: root.canAct && root.preview?.mergeAllowed === true && root.replacementToken === ""
                onClicked: root.apply("merge", root.previewToken)
            }
            DButton {
                objectName: "backupReplaceButton"
                Layout.fillWidth: true
                maximumWidth: Math.max(1, content.width)
                wrapText: true
                text: I18n.veyr("Заменить библиотеку…")
                variant: "outlined"
                enabled: root.canAct && !!root.preview && root.replacementToken === ""
                visible: root.replacementToken === ""
                onClicked: root.replacementToken = root.previewToken
            }
            ColumnLayout {
                Layout.fillWidth: true
                visible: root.replacementToken !== "" && root.replacementToken === root.previewToken
                spacing: Theme.spacingS
                Label {
                    Layout.fillWidth: true
                    text: I18n.veyr("Будут заменены все текущие сохранённые плейлисты и избранное. В файле нет текущей очереди.") + "\n" + I18n.veyr("Сейчас плейлистов: ") + (root.preview?.localPlaylists ?? 0) + "\n" + I18n.veyr("Сейчас избранных треков: ") + (root.preview?.localFavorites ?? 0)
                    color: Theme.onSurface
                    font.pixelSize: Theme.fontSizeSmall
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                }
                DButton {
                    objectName: "backupConfirmReplaceButton"
                    Layout.fillWidth: true
                    maximumWidth: Math.max(1, content.width)
                    wrapText: true
                    text: I18n.veyr("Да, заменить все сохранённые записи")
                    variant: "filled"
                    danger: true
                    enabled: root.canAct && root.replacementToken !== "" && root.replacementToken === root.previewToken
                    onClicked: root.apply("replace", root.replacementToken)
                }
                DButton {
                    objectName: "backupRejectReplaceButton"
                    Layout.fillWidth: true
                    maximumWidth: Math.max(1, content.width)
                    wrapText: true
                    text: I18n.veyr("Назад")
                    variant: "text"
                    onClicked: root.replacementToken = ""
                }
            }
            DButton {
                objectName: "backupCancelButton"
                Layout.fillWidth: true
                maximumWidth: Math.max(1, content.width)
                wrapText: true
                text: I18n.veyr("Отменить импорт")
                variant: "text"
                enabled: root.canAct
                onClicked: {
                    root.replacementToken = "";
                    root.request("backupCancel");
                }
            }
        }
    }
}
