import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets

// Keep the original Dux scroll handling and animation with a dedicated
// 10px hit gutter. No Material track or wide overlay across content.
DScrollbar {
    id: root
    property bool scopeActive: false
    width: Theme.scrollbarThickness + Theme.scrollbarGap
    leftPadding: Theme.scrollbarGap / 2
    rightPadding: Theme.scrollbarGap / 2
    z: 3
    _scrollBarActive: scopeActive
    contentItem: Rectangle {
        implicitWidth: Theme.scrollbarThickness
        radius: width / 2
        color: Theme.withAlpha(MediaAccentService.accent, root.pressed ? 1 : root.hovered ? 0.82 : 0.58)
    }
}
