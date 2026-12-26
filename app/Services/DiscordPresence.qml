pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import QtCore as Core
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

Singleton {
    id: root
    property bool sharing: false
    property bool stopping: false
    property string state: "off"
    readonly property string appId: preferences.appId
    readonly property string backend: Quickshell.env("DUX_MEDIA_LOCAL_BACKEND") || ""
    // The backend discovers the MPRIS bus by matching its own MPV process ID.
    // No external browser/desktop player may supply playback timing.
    readonly property var localPlayer: LocalQueueService.mprisBusName
        ? Mpris.players.values.find(p => p.dbusName === LocalQueueService.mprisBusName) || null : null
    // MPV may announce a new playlist position while its stream is still opening.
    // That title is a local loading preview, not a confirmed listening activity.
    readonly property bool playing: sharing && LocalQueueService.ready && !LocalQueueService.closing
        && !LocalQueueService.openingTrack && !LocalQueueService.idle
        && !LocalQueueService.paused && !!LocalQueueService.current
        && (!localPlayer || localPlayer.playbackState === MprisPlaybackState.Playing)
    readonly property string payload: playing ? JSON.stringify({action:"play",
        title:String(LocalQueueService.current?.title || "").slice(0, 300),
        artist:String(LocalQueueService.current?.artist || "").slice(0, 300),
        cover:String(LocalQueueService.current?.thumbnail || "").slice(0,1500),
        track:String(LocalQueueService.position) + ":" + String(LocalQueueService.localPlaySerial)}) : '{"action":"clear"}'

    function publish() {
        if (!sharing || !transport.running) return;
        const event = JSON.parse(payload);
        const p = localPlayer;
        if (event.action === "play" && p && p.trackTitle === event.title
                && p.positionSupported && p.lengthSupported && p.playbackState === MprisPlaybackState.Playing) {
            // Quickshell's position is interpolated in seconds; actual seek
            // signals correct the interpolation. Never guess length/position.
            event.position = p.position;
            event.duration = p.length;
        }
        transport.write(JSON.stringify(event) + "\n");
    }
    Timer {
        running: root.sharing && root.playing && !!root.localPlayer
        repeat: true
        interval: 1000
        onTriggered: root.publish()
    }
    Connections {
        target: root.localPlayer
        function onTrackTitleChanged() { Qt.callLater(root.publish); }
        function onLengthChanged() { Qt.callLater(root.publish); }
    }

    Core.Settings {
        id: preferences
        location: Core.StandardPaths.writableLocation(Core.StandardPaths.ConfigLocation) + "/veyr-discord.ini"
        property string appId: ""
    }

    function validId(s) {
        return /^[1-9][0-9]{16,19}$/.test(s) && (s.length < 20 || s <= "18446744073709551615");
    }
    function enable(id) {
        id = id.trim();
        if (sharing || stopping || !validId(id) || !backend.endsWith("/player.cjs")) return false;
        preferences.appId = id;
        sharing = true;
        state = "waiting";
        transport.running = true;
        return true;
    }
    function disable() {
        if (!sharing) return;
        sharing = false;
        state = "off";
        if (transport.running) {
            stopping = true;
            transport.write('{"action":"stop"}\n');
        }
    }
    // Read the settled snapshot after its derived playing/title bindings update.
    onPayloadChanged: Qt.callLater(root.publish)
    Connections {
        target: LocalQueueService
        function onClosingChanged() { if (LocalQueueService.closing) root.disable(); }
    }
    Process {
        id: transport
        command: ["python3", root.backend.replace(/player\.cjs$/, "pdeath-exec.py"), "node",
                  root.backend.replace(/player\.cjs$/, "discord-presence.cjs"), root.appId]
        stdinEnabled: true
        onStarted: {
            if (root.sharing) root.publish();
            else write('{"action":"stop"}\n');
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => {
                if (root.sharing && ["waiting","connected","shared","rejected"].includes(data))
                    root.state = data;
            }
        }
        onExited: {
            if (root.sharing) { root.sharing = false; root.state = "failed"; }
            root.stopping = false;
        }
    }
}
