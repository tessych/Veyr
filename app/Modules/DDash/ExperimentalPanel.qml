pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets

ColumnLayout {
    id: root
    property bool expanded: false
    readonly property bool english: I18n.veyrLanguage === "en"
    spacing: Theme.spacingS
    function tr2(ru, en) { return english ? en : ru; }

    DButton {
        Layout.fillWidth: true
        objectName: "veyrExperimental"
        iconName: "experiment"
        variant: "tonal"
        text: root.tr2("Экспериментальные функции", "Experimental")
        Accessible.description: root.tr2("Показать или скрыть настройки Discord RPC", "Show or hide Discord RPC settings")
        onClicked: root.expanded = !root.expanded
    }
    ColumnLayout {
        visible: root.expanded
        enabled: visible
        Layout.fillWidth: true
        spacing: Theme.spacingS
        Label {
            Layout.fillWidth: true
            text: "Discord Rich Presence"
            font.bold: true
            color: Theme.onSurface
            wrapMode: Text.Wrap
        }
        Label {
            Layout.fillWidth: true
            text: root.tr2("В Discord могут быть видны название, исполнитель, публичная обложка и время текущего трека Veyr. На паузе статус скрывается.",
                           "Discord may show the title, artist, public cover art and playback time of your current Veyr track. Pausing clears the status.")
            wrapMode: Text.Wrap
            color: Theme.onSurfaceVariant
        }
        Label {
            Layout.fillWidth: true
            text: root.tr2("Нужны Discord для ПК и публичный Application ID приложения с именем Veyr в Discord Developer Portal. Не вводи токен.",
                           "Requires Discord Desktop and the public Application ID of an app named Veyr in the Discord Developer Portal. Do not enter a token.")
            color: Theme.onSurfaceVariant
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fontSizeSmall
        }
        TextField {
            id: idField
            objectName: "veyrDiscordId"
            Layout.fillWidth: true
            enabled: !DiscordPresence.sharing && !DiscordPresence.stopping
            placeholderText: "Application ID"
            Accessible.name: placeholderText
            inputMethodHints: Qt.ImhDigitsOnly
            maximumLength: 20
            validator: RegularExpressionValidator { regularExpression: /[0-9]{0,20}/ }
            Component.onCompleted: text = DiscordPresence.appId
        }
        DButton {
            objectName: "veyrDiscordToggle"
            Layout.fillWidth: true
            enabled: !DiscordPresence.stopping && (DiscordPresence.sharing || DiscordPresence.validId(idField.text))
            text: DiscordPresence.sharing ? root.tr2("Отключить", "Turn off") : root.tr2("Включить на этот сеанс", "Enable for this session")
            iconName: DiscordPresence.sharing ? "visibility_off" : "visibility"
            variant: "tonal"
            onClicked: {
                if (DiscordPresence.sharing) DiscordPresence.disable();
                else DiscordPresence.enable(idField.text);
            }
        }
        Label {
            objectName: "veyrDiscordStatus"
            Layout.fillWidth: true
            color: Theme.onSurfaceVariant
            wrapMode: Text.Wrap
            text: {
                switch (DiscordPresence.state) {
                case "waiting": return root.tr2("Ожидание Discord для ПК…", "Waiting for Discord Desktop…");
                case "connected": return root.tr2("Discord подключён. Статус скрыт.", "Connected. No listening status.");
                case "shared": return root.tr2("Discord принял статус трека.", "Discord accepted the track status.");
                case "rejected": return root.tr2("Discord отклонил статус. Проверь Application ID.", "Discord rejected the status. Check your Application ID.");
                case "failed": return root.tr2("Не удалось запустить Discord RPC.", "Could not start Discord RPC.");
                default: return root.tr2("Выключено. Статус не передаётся.", "Off. No activity is shared.");
                }
            }
        }
    }
}
