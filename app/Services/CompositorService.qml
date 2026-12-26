pragma Singleton
import Quickshell
Singleton {
    readonly property bool supportsLayoutConfig: false
    readonly property bool supportsSmartDock: false
    readonly property string configKey: ""
    readonly property bool isHyprland: false
    readonly property bool isNiri: false
    readonly property bool useHyprlandFocusGrab: false
    function frameWindowVisibleForScreen(screen) { return false }
    function usesConnectedFrameChromeForScreen(screen) { return false }
}
