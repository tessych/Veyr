import QtQuick
import qs.Services

Image {
    id: root
    property string artworkSource: ""
    property bool artworkActive: true
    property string _wanted: ""
    function deliverThumbnail(key, path) {
        if (key === _wanted && artworkActive) source = path;
    }
    function refresh() {
        const next = artworkActive ? artworkSource : "";
        if (next === _wanted) return;
        ThumbnailService.unsubscribe(_wanted, root);
        _wanted = next;
        source = "";
        if (next) ThumbnailService.subscribe(next, root);
    }
    onStatusChanged: if (status === Image.Error && _wanted) ThumbnailService.invalidate(_wanted)
    onArtworkSourceChanged: Qt.callLater(root.refresh)
    onArtworkActiveChanged: Qt.callLater(root.refresh)
    Component.onCompleted: refresh()
    Component.onDestruction: ThumbnailService.unsubscribe(_wanted, root)
}
