import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets

DIconButton {
    id: root
    required property var track
    required property string trackSource
    required property int trackIndex
    readonly property bool liked: LocalQueueService.isFavorite(track)
    size: "s"
    widthMode: "narrow"
    iconName: "favorite"
    iconFilled: liked
    iconColor: liked ? MediaAccentService.accent : Theme.onSurfaceVariant
    enabled: LocalQueueService.canMutate
    tooltipText: liked ? I18n.veyr("Убрать из избранного") : I18n.veyr("В избранное")
    Accessible.name: tooltipText + " " + (track?.title || "")
    Accessible.checkable: true
    Accessible.checked: liked
    onClicked: LocalQueueService.send("toggleFavorite", LocalQueueService.trackParams(trackSource, trackIndex))
}
