import QtQuick
import qs.Services
import qs.Common
import qs.DCommon.Widgets

DIconButton {
    required property var track
    required property string trackSource
    required property int trackIndex
    iconName: "playlist_add"
    size: "s"
    widthMode: "narrow"
    enabled: LocalQueueService.canMutate
    tooltipText: I18n.veyr("В личный плейлист")
    Accessible.name: tooltipText + " " + (track?.title || "")
    onClicked: LocalQueueService.requestPlaylist(trackSource, trackIndex, track?.title)
}
