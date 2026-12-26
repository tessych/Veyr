"""Generate standalone service shims from Dux v2.2.1. Run on a COPY of the quickshell tree."""
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
services = root / "Services"
def write(name, body):
    (services/f"{name}.qml").write_text(body)

# Preserve upstream display/volume icon logic, skipping desktop/global audio policy.
orig = (services/"AudioService.qml").read_text()
def fn(name):
    pattern = r"^    function " + re.escape(name) + r"\([^\n]*\)[^\n]*\{.*?^    \}"
    m = re.search(pattern, orig, re.M|re.S)
    if not m:
        raise SystemExit("No upstream function " + name)
    return m.group(0)
preserved = "\n\n".join(fn(n) for n in ["isSilent", "volumeIcon", "volumeIconName", "sinkIcon", "displayName"])
write("AudioService", """// Standalone service adapter; UI and helper functions are from upstream Dux Shell.
pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

Singleton {
    id: root
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property int sinkMaxVolume: 100
    readonly property int wheelVolumeStep: 5
    readonly property string sinkVolumeIconName: volumeIconName(sink)
    readonly property bool sinkSilent: isSilent(sink)
    readonly property var deviceAliases: ({})
    property int refCount: 0

    function addRef() { refCount++ }
    function removeRef() { refCount = Math.max(0, refCount - 1) }

    PwObjectTracker {
        objects: Pipewire.nodes.values.filter(node => node.audio && node.isSink && !node.isStream)
    }

    function getAvailableSinks() {
        return Pipewire.nodes.values.filter(node => node.audio && node.isSink && !node.isStream);
    }
    function getMaxVolumePercent(node) { return 100; }
    function getNodeVolume(node) { return node?.audio?.volume ?? 0; }
    function setNodeVolume(node, volumeRatio) {
        if (node?.audio) node.audio.volume = Math.max(0, Math.min(1, volumeRatio));
    }
    function setSink(node): bool {
        if (!node) return false;
        Pipewire.preferredDefaultAudioSink = node;
        return true;
    }

""" + preserved + "\n}\n")

write("DMSService", """// Offline runtime compatibility: no daemon, socket or system subscription.
pragma Singleton
import Quickshell

Singleton {
    property var capabilities: []
    property var activeSubscriptions: []
    property bool isConnected: false
    readonly property bool dmsAvailable: false
    property bool subscribeConnected: false
    property string mprisCommandLease: ""
    signal connectionStateChanged
    signal capabilitiesReceived
    signal mprisCommandReceived(string command)
    function addSubscription(service) {}
    function removeSubscription(service) {}
    function sendRequest(method, params, callback, timeoutMs) {
        if (callback) callback({error: "DMS backend unavailable in standalone mode"})
    }
}
""")

write("MultimediaService", """// No additional QtMultimedia player; MPRIS browser playback is unaffected.
pragma Singleton
import Quickshell
Singleton {
    readonly property bool available: false
    readonly property bool unavailable: true
    function ensureProbed() {}
}
""")

# Lyrics gated off in MediaPlayerTab; provide correct property defaults to inactive components' bindings.
write("LyricsService", """pragma Singleton
import QtQuick
import Quickshell
Singleton {
    readonly property bool allowed: false
    readonly property bool subscribed: false
    readonly property QtObject controller: QtObject {
        readonly property bool pending: false
        readonly property bool found: false
        readonly property bool available: false
        readonly property bool synced: false
        readonly property bool playing: false
        readonly property bool settling: false
        readonly property string state: "idle"
        readonly property string trackKey: ""
        readonly property real sampleTime: 0
        readonly property int followIndex: -1
        readonly property var lines: []
        readonly property var plainLines: []
        readonly property var choices: []
        readonly property string chosen: ""
        readonly property string source: ""
        readonly property bool canSeekLines: false
        readonly property bool jumping: false
        readonly property int wordRevision: 0
        readonly property int activeIndex: -1
        readonly property bool listingChoices: false
        readonly property string attributionName: ""
        readonly property string attributionUrl: ""
        readonly property string attributionText: ""
        readonly property string attributionContributor: ""
        readonly property string attributionContributorUrl: ""
        function holdsSong() { return false }
        function shownTime() { return 0 }
        function seekToTime(t) {}
        function seekToLine(line) {}
        function request() {}
        function listChoices() {}
        function dropChoices() {}
        function choose(source) {}
    }
    function addRef() {}
    function removeRef() {}
}
""")
