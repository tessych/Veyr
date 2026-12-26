pragma ComponentBehavior: Bound
import QtQuick

// Veyr rounded surface: analytic per-corner coverage in the native RHI path,
// with the standard Qt Rectangle retained for the software fallback. No layer,
// full-size multisample framebuffer, or texture readback is needed.
Item {
    id: root
    property alias color: fallback.color
    property alias border: fallback.border
    property alias radius: fallback.radius
    property alias topLeftRadius: fallback.topLeftRadius
    property alias topRightRadius: fallback.topRightRadius
    property alias bottomLeftRadius: fallback.bottomLeftRadius
    property alias bottomRightRadius: fallback.bottomRightRadius
    property alias antialiasing: fallback.antialiasing
    readonly property bool analytic: antialiasing && GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && width > 0 && height > 0
        && Math.max(radius, topLeftRadius, topRightRadius, bottomLeftRadius, bottomRightRadius) > 0

    Rectangle {
        id: fallback
        anchors.fill: parent
        z: -2
        visible: !root.analytic
        antialiasing: true
        color: "transparent"
        border.width: 0
    }
    ShaderEffect {
        x: -2
        y: -2
        width: root.width + 4
        height: root.height + 4
        z: -1
        visible: root.analytic
        property vector2d itemSize: Qt.vector2d(root.width, root.height)
        property vector4d cornerRadii: Qt.vector4d(root.topLeftRadius, root.topRightRadius, root.bottomRightRadius, root.bottomLeftRadius)
        property color fillColor: root.color
        property color outlineColor: root.border.color
        property real outlineWidth: root.border.width
        fragmentShader: Qt.resolvedUrl("../Shaders/qsb/veyr_rounded_surface.frag.qsb")
    }
}
