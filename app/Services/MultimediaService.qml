// No additional QtMultimedia player; MPRIS browser playback is unaffected.
pragma Singleton
import Quickshell
Singleton {
    readonly property bool available: false
    readonly property bool unavailable: true
    function ensureProbed() {}
}
