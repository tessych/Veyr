pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common

Singleton {
    id: root
    // Only delegates with an active consumer subscribe. Never put a remote URL in Image.source.
    readonly property var _entries: new Map()
    readonly property var _recent: new Map()
    property int _active: 0
    readonly property int _maxJobs: 2

    function subscribe(url, consumer) {
        if (!url || url.length > 4096 || !/^https:\/\//i.test(url)) return;
        const hit = _recent.get(url);
        if (hit && hit.until > Date.now()) {
            consumer.deliverThumbnail(url, hit.path);
            return;
        }
        const existing = _entries.get(url);
        if (existing) {
            existing.consumers.add(consumer);
            return;
        }
        if (_entries.size >= 256) return;
        _entries.set(url, {consumers: new Set([consumer]), process: null});
        Qt.callLater(root._pump);
    }
    function unsubscribe(url, consumer) {
        const entry = _entries.get(url);
        if (!entry) return;
        entry.consumers.delete(consumer);
        if (entry.consumers.size === 0 && !entry.process) _entries.delete(url);
        // Keep warm work only while it is not delaying another visible delegate.
        if (entry.process && !entry.consumers.size) Qt.callLater(root._pump);
    }
    function invalidate(url) { _recent.delete(url); }
    function _pump() {
        let waiting = 0, retiring = 0;
        for (const entry of _entries.values()) {
            if (entry.process?.retiring) retiring++;
            else if (!entry.process && entry.consumers.size) waiting++;
        }
        let needed = waiting - (_maxJobs - _active) - retiring;
        if (needed > 0) {
            for (const entry of _entries.values()) {
                if (!entry.process || entry.process.retiring || entry.consumers.size) continue;
                entry.process.retiring = true;
                if (entry.process.processId > 0) entry.process.signal(9);
                if (--needed === 0) break;
            }
        }
        for (const [url, entry] of _entries) {
            if (_active >= _maxJobs) break;
            if (entry.process || !entry.consumers.size) continue;
            const job = worker.createObject(root, {remoteUrl: url});
            if (!job) {
                _entries.delete(url);
                continue;
            }
            entry.process = job;
            _active++;
            job.running = true;
        }
    }
    function _finish(job, path) {
        const entry = _entries.get(job.remoteUrl);
        if (!entry || entry.process !== job) return;
        const url = job.remoteUrl;
        _active--;
        if (job.retiring) {
            // A delegate could resubscribe while the terminated process exits.
            // Do not cache a synthetic failure; retry exactly once if still needed.
            entry.process = null;
            if (!entry.consumers.size) _entries.delete(url);
            job.destroy();
            Qt.callLater(root._pump);
            return;
        }
        _entries.delete(url);
        _recent.delete(url);
        if (_recent.size >= 96) _recent.delete(_recent.keys().next().value);
        _recent.set(url, {path: path, until: Date.now() + (path ? 120000 : 15000)});
        for (const c of entry.consumers) {
            if (c) c.deliverThumbnail(url, path);
        }
        job.destroy();
        Qt.callLater(root._pump);
    }

    Component {
        id: worker
        Process {
            id: proc
            required property string remoteUrl
            property bool retiring: false
            command: ["python3", Quickshell.env("DUX_MEDIA_ART_HELPER"), Paths.strip(Paths.imagecache) + "/standalone"]
            stdinEnabled: true
            onStarted: {
                if (retiring) { signal(9); return; }
                write(JSON.stringify({url: remoteUrl, thumbnail: true}) + "\n");
            }
            stdout: StdioCollector { id: output }
            stderr: StdioCollector {}
            property Timer deadline: Timer {
                interval: 15000
                running: proc.running
                onTriggered: if (proc.processId > 0) proc.signal(9)
            }
            onExited: code => Qt.callLater(() => {
                let path = "";
                try {
                    const r = code === 0 ? JSON.parse(output.text) : null;
                    if (r && r.side > 0 && r.side <= 256 && String(r.url).startsWith("file:///")) path = r.url;
                } catch (_) {}
                root._finish(proc, path);
            })
        }
    }
}
