// Standalone adapter for original Dux lyrics IPC. No DMS socket or daemon.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property var capabilities: ["lyrics"]
    property var activeSubscriptions: []
    property bool isConnected: false
    readonly property bool dmsAvailable: false
    property bool subscribeConnected: false
    property string mprisCommandLease: ""
    property int nextLyricsRequest: 0
    signal connectionStateChanged
    signal capabilitiesReceived
    signal mprisCommandReceived(string command)
    function addSubscription(service) {}
    function removeSubscription(service) {}
    // Every request owns its actual subprocess: cancel is not merely callback suppression.
    property var requests: ({})
    function cancelRequest(id) {
        const job = requests[id];
        if (job)
            job.cancel();
    }
    function startRequest(id, args, callback, timeoutMs, inputLine = "") {
        const job = requestComponent.createObject(root, {
            requestId: id, args: args, handler: callback, timeoutMs: timeoutMs, inputLine: inputLine
        });
        if (!job) {
            Qt.callLater(() => callback?.("", -1, false));
            return null;
        }
        requests[id] = job;
        job.start();
        return id;
    }
    function dropRequest(id) {
        delete requests[id];
    }
    Component {
        id: requestComponent
        QtObject {
            id: job
            required property string requestId
            required property var args
            property string inputLine: ""
            property var handler
            property int timeoutMs: 16000
            property bool ended: false
            property bool cancelled: false
            function start() {
                child.running = true;
                deadline.start();
            }
            function cancel() {
                if (ended || cancelled)
                    return;
                cancelled = true;
                handler = null;
                deadline.stop();
                if (child.processId > 0) {
                    child.signal(15);
                } else {
                    child.running = false;
                }
                killDeadline.start();
            }
            function terminateTimeout() {
                if (ended || cancelled)
                    return;
                const cb = handler;
                cancel();
                if (cb)
                    cb("", 124, true);
            }
            function finish(code) {
                if (ended)
                    return;
                ended = true;
                deadline.stop();
                killDeadline.stop();
                const cb = handler;
                handler = null;
                root.dropRequest(requestId);
                if (!cancelled && cb)
                    cb(output.text ?? "", code, false);
                Qt.callLater(() => job.destroy());
            }
            property Timer deadline: Timer {
                interval: job.timeoutMs
                onTriggered: job.terminateTimeout()
            }
            property Timer killDeadline: Timer {
                interval: 350
                onTriggered: {
                    if (child.processId > 0)
                        child.signal(9);
                    else
                        job.finish(124);
                }
            }
            property Process child: Process {
                command: job.args
                stdinEnabled: job.inputLine.length > 0
                onStarted: { if (job.inputLine.length > 0) write(job.inputLine + "\n"); }
                stdout: StdioCollector { id: output }
                stderr: StdioCollector {}
                onExited: code => Qt.callLater(() => job.finish(code))
            }
            Component.onDestruction: {
                if (!ended && child.processId > 0)
                    child.signal(9);
            }
        }
    }
    // Read-only MPRIS position probe, independent of the DMS socket.
    function dbusGetProperty(bus, name, path, iface, propertyName, callback) {
        if (bus !== "session" || !/^org\.mpris\.MediaPlayer2\.[A-Za-z0-9_.-]+$/.test(name)
            || path !== "/org/mpris/MediaPlayer2" || iface !== "org.mpris.MediaPlayer2.Player" || propertyName !== "Position") {
            Qt.callLater(() => callback({error: "Unsupported position query"}));
            return null;
        }
        const id = "standalonePosition" + (++nextLyricsRequest);
        return startRequest(id, ["busctl", "--user", "get-property", name, path, iface, propertyName], (output, code, timedOut) => {
            const match = String(output).trim().match(/^x\s+(\d+)$/);
            callback(code === 0 && !timedOut && match ? {result: {value: Number(match[1])}} : {error: "Position unavailable"});
        }, 1500);
    }
    function sendRequest(method, params, callback, timeoutMs) {
        if (!["lyrics.get","lyrics.choices","lyrics.choose"].includes(method)) {
            if (callback) Qt.callLater(() => callback({error: "DMS backend unavailable in standalone mode"}))
            return null
        }
        const id = "standaloneLyrics" + (++nextLyricsRequest)
        const query = {
            title: String(params?.title || "").slice(0, 512),
            artist: String(params?.artist || "").slice(0, 512),
            album: String(params?.album || "").slice(0, 512),
            duration: params?.duration || 0,
            allowNetwork: params?.allowNetwork === true,
            source: params?.source || ""
        }
        return startRequest(id, [Quickshell.env("DUX_MEDIA_LYRICS_BRIDGE"), method], (output, code, timedOut) => {
            let response
            try {
                response = code === 0 && !timedOut && output.length <= 262144 ? JSON.parse(output) : {error: "Lyrics lookup timed out or failed"}
            } catch (_) {
                response = {error: "Invalid lyrics response"}
            }
            if (callback) callback(response)
        }, timeoutMs || 16000, JSON.stringify(query))
    }
}
