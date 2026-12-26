import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets

DSmoothRectangle {
    id: root
    readonly property int trackRowHeight: Theme.veyrPx(54)
    property bool expanded: false
    property bool barAllowed: true
    readonly property bool scrollHovered: expanded && bar.scrollable && (hover.hovered || bar.hovered)
    readonly property bool scrollMoving: expanded && bar.scrollable && list.moving
    readonly property bool scrollPressed: bar.pressed
    implicitHeight: body.implicitHeight + Theme.spacingM * 2
    radius: Theme.cornerRadiusL
    color: Theme.surfaceContainerHigh
    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: Theme.spacingM
        spacing: Theme.spacingS
        RowLayout {
            Layout.fillWidth: true
            DIcon {
                name: "favorite"
                filled: true
                color: MediaAccentService.accent
                size: 20
            }
            Label {
                Layout.fillWidth: true
                text: I18n.veyr("Избранное · ") + LocalQueueService.favorites.length
                color: Theme.onSurface
                font.bold: true
            }
            DIconButton {
                objectName: "favoritesExpand"
                iconName: root.expanded ? "expand_less" : "expand_more"
                tooltipText: root.expanded ? I18n.veyr("Свернуть избранное") : I18n.veyr("Открыть избранное")
                onClicked: root.expanded = !root.expanded
            }
        }
        GridLayout {
            Layout.fillWidth: true
            columns: width >= 320 ? 2 : 1
            visible: root.expanded && LocalQueueService.favorites.length > 0
            DButton {
                objectName: "favoritesPlay"
                Layout.fillWidth: true
                text: I18n.veyr("Воспроизвести")
                enabled: LocalQueueService.canMutate
                variant: "filled"
                iconName: "play_arrow"
                onClicked: LocalQueueService.send("loadFavorites", {append:false, favoritesRevision: LocalQueueService.favoritesRevision})
            }
            DButton {
                objectName: "favoritesAdd"
                Layout.fillWidth: true
                text: I18n.veyr("Добавить")
                enabled: LocalQueueService.canMutate
                variant: "tonal"
                iconName: "add"
                onClicked: LocalQueueService.send("loadFavorites", {append:true, favoritesRevision: LocalQueueService.favoritesRevision})
            }
        }
        Label {
            Layout.fillWidth: true
            visible: root.expanded && LocalQueueService.favorites.length === 0
            text: I18n.veyr("Нажми на сердечко у трека, чтобы сохранить его здесь.")
            color: Theme.onSurfaceVariant
            wrapMode: Text.Wrap
        }
        ListView {
            id: list
            objectName: "favoritesTracks"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.veyrPx(275), count * root.trackRowHeight + Math.max(0, count - 1) * spacing)
            visible: root.expanded && count > 0
            model: root.visible && root.expanded ? LocalQueueService.favorites : []
            reuseItems: true
            clip: true
            spacing: Theme.spacingXS
            boundsBehavior: Flickable.StopAtBounds
            HoverHandler { id: hover }
            ScrollBar.vertical: StandaloneScrollbar {
                id: bar
                objectName: "favoritesScrollbar"
                allowed: root.barAllowed
                scopeActive: hover.hovered
            }
            delegate: RowLayout {
                required property int index
                required property var modelData
                width: Math.max(1, list.width - bar.width)
                height: root.trackRowHeight
                spacing: Theme.spacingXXS
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Label { Layout.fillWidth: true; text: modelData.title; textFormat: Text.PlainText; elide: Text.ElideRight; color: Theme.onSurface }
                    Label { Layout.fillWidth: true; text: modelData.artist || ""; textFormat: Text.PlainText; elide: Text.ElideRight; color: Theme.onSurfaceVariant; font.pixelSize: Theme.fontSizeSmall }
                }
                TrackFavoriteButton { objectName: "favoriteTrackFavorite" + index; track: modelData; trackSource: "favorites"; trackIndex: index }
                TrackPlaylistButton { objectName: "favoriteTrackPlaylist" + index; track: modelData; trackSource: "favorites"; trackIndex: index }
                DIconButton { objectName: "favoriteTrackPlay" + index; iconName: "play_arrow"; widthMode: "narrow"; tooltipText: I18n.veyr("Воспроизвести"); enabled: LocalQueueService.canMutate; onClicked: LocalQueueService.send("selectFavorite", {index, append:false, favoritesRevision: LocalQueueService.favoritesRevision}) }
                DIconButton { objectName: "favoriteTrackAdd" + index; iconName: "add"; widthMode: "narrow"; tooltipText: I18n.veyr("В очередь"); enabled: LocalQueueService.canMutate; onClicked: LocalQueueService.send("selectFavorite", {index, append:true, favoritesRevision: LocalQueueService.favoritesRevision}) }
            }
        }
    }
}
