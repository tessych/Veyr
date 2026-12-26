pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import Quickshell.Services.Mpris
import qs.Common

Singleton {
    id: root

    property string _lastArtUrl: ""
    property var artwork: ({
            url: "",
            key: "",
            source: "",
            colors: []
        })
    readonly property string resolvedArtUrl: artwork.url
    readonly property int resolvedArtSide: _largestArt.url === resolvedArtUrl ? _largestArt.side : 0
    property var _candidateArt: null
    property var _quantizedArt: ({
            url: "",
            colors: []
        })
    // A small session-only LRU avoids repeating quantizer work when a user
    // skips back to recently decoded artwork. The worker still validates and
    // resolves the image every time; the cache never stores external media.
    property var _paletteCache: new Map()
    readonly property int paletteCacheLimit: 16
    readonly property int paletteCacheTtlMs: 120000
    function rememberPalette(url, colors) {
        if (!url || !colors.length) return;
        _paletteCache.delete(url);
        _paletteCache.set(url, {colors, time: Date.now()});
        while (_paletteCache.size > paletteCacheLimit)
            _paletteCache.delete(_paletteCache.keys().next().value);
    }
    function recentPalette(url) {
        const cached = _paletteCache.get(url);
        if (!cached) return null;
        _paletteCache.delete(url);
        if (Date.now() - cached.time > paletteCacheTtlMs) return null;
        _paletteCache.set(url, cached);
        return cached.colors;
    }
    property var _largestArt: ({
            key: "",
            url: "",
            side: 0
        })
    property alias _bgArtSource: root.resolvedArtUrl
    property bool loading: false
    property bool consumerVisible: true
    property var _worker: null
    onConsumerVisibleChanged: {
        if (consumerVisible) _updateArtUrl();
        else {
            artUpdate.stop();
            reusedSourceDelay.stop();
            _cancelArtwork();
            _requestSerial++;
            _candidateArt = null;
            _queuedArtUrl = "";
            loading = false;
        }
    }

    function _cancelArtwork() {
        const job = _worker;
        _worker = null;
        if (job) {
            job.cancelled = true;
            if (job.processId > 0) job.signal(9);
            job.running = false;
            job.destroy();
        }
    }

    Component {
        id: workerComponent
        Process {
            id: job
            required property string sourceUrl
            required property string artKey
            required property int serial
            property bool cancelled: false
            command: ["python3", Quickshell.env("DUX_MEDIA_ART_HELPER"), Paths.strip(Paths.imagecache) + "/standalone"]
            stdinEnabled: true
            onStarted: write(JSON.stringify({url: sourceUrl}) + "\n")
            stdout: StdioCollector { id: output }
            stderr: StdioCollector {}
            property Timer deadline: Timer {
                interval: 15000
                running: job.running
                onTriggered: if (job.processId > 0) job.signal(9)
            }
            onExited: code => Qt.callLater(() => {
                if (job.cancelled || root._worker !== job) return;
                root._worker = null;
                let art = null;
                try {
                    if (code === 0) art = JSON.parse(output.text);
                } catch (_) {}
                if (root.consumerVisible && job.serial === root._requestSerial) {
                    if (art && art.url && art.side > 0) {
                        root._noteLargestArt(job.artKey, art, true);
                        root._commit(root._largestArt.url, job.artKey, job.sourceUrl);
                    } else {
                        root._commit("", "", "");
                    }
                }
                job.destroy();
            })
        }
    }

    function _directArtworkUrl(player) {
        if (!player)
            return "";

        const local = LocalQueueService.metadataFor(player);
        if (local?.thumbnail)
            return local.thumbnail;

        let artUrl = player.trackArtUrl || "";
        if (artUrl !== "") {
            return artUrl;
        }

        if (player.metadata && player.metadata["mpris:artUrl"]) {
            artUrl = player.metadata["mpris:artUrl"].toString();
            if (artUrl !== "")
                return artUrl;
        }

        // YouTube publishes no artUrl; derive the thumbnail from the video id.
        if (player.metadata && player.metadata["xesam:url"]) {
            const url = player.metadata["xesam:url"].toString();
            if (url.includes("youtube.com") || url.includes("youtu.be")) {
                const regExp = /^.*(youtu.be\/|v\/|u\/\w\/|embed\/|watch\?v=|\&v=)([^#\&\?]*).*/;
                const match = url.match(regExp);
                if (match && match[2].length === 11) {
                    return "https://img.youtube.com/vi/" + match[2] + "/hqdefault.jpg";
                }
            }
        }

        return "";
    }

    function getArtworkUrl(player) {
        const directUrl = _directArtworkUrl(player);
        if (directUrl !== "")
            return directUrl;

        const equivalent = MprisController.equivalentPlayers(player).find(candidate => {
            return candidate !== player && _directArtworkUrl(candidate) !== "";
        });
        return _directArtworkUrl(equivalent);
    }

    function _publish(candidate, colors) {
        if (candidate.url !== "" && (candidate.key !== _trackKey() || candidate.source !== getArtworkUrl(activePlayer)))
            return;
        artwork = {
            url: candidate.url,
            key: candidate.key,
            source: candidate.source,
            colors: colors
        };
        _candidateArt = null;
        loading = false;
    }

    function _commit(url, artKey, srcUrl) {
        const candidate = {
            url: url,
            key: artKey,
            source: srcUrl,
            serial: _requestSerial
        };
        if (url === "" || url === resolvedArtUrl) {
            _publish(candidate, url === "" ? [] : artwork.colors);
            return;
        }
        if (url === _quantizedArt.url) {
            _publish(candidate, _quantizedArt.colors);
            return;
        }
        const cached = recentPalette(url);
        if (cached !== null) {
            _publish(candidate, cached);
            return;
        }
        _candidateArt = candidate;
        _quantize(url);
    }

    property bool _quantizing: false
    property string _queuedArtUrl: ""

    // Replacing a live source makes ColorQuantizer wait for the whole global thread pool on the gui thread.
    function _quantize(url) {
        if (_quantizing) {
            _queuedArtUrl = url;
            return;
        }
        _queuedArtUrl = "";
        const previous = quantizer.source.toString();
        quantizer.source = url;
        _quantizing = quantizer.source.toString() !== previous;
    }

    function _startQueued() {
        if (_queuedArtUrl !== "" && !_quantizing)
            _quantize(_queuedArtUrl);
    }

    ColorQuantizer {
        id: quantizer
        depth: 4
        rescaleSize: 64
        onColorsChanged: {
            root._quantizing = false;
            root._quantizedArt = {
                url: source.toString(),
                colors: Array.from(colors)
            };
            root.rememberPalette(root._quantizedArt.url, root._quantizedArt.colors);
            const candidate = root._candidateArt;
            if (candidate && candidate.serial === root._requestSerial && candidate.url === source.toString())
                root._publish(candidate, root._quantizedArt.colors);
            // colorsChanged fires twice per run; start the queued source after both have seen this one.
            if (root._queuedArtUrl !== "")
                Qt.callLater(root._startQueued);
        }
    }

    // Chrome can attach the previous track's late, smaller cover to the new track.
    function _noteLargestArt(artKey, art, current) {
        if (artKey !== _pendingArtKey)
            return;
        const known = _largestArt.key === artKey;
        if (known && (current ? art.side > 0 && art.side < _largestArt.side : art.side <= _largestArt.side))
            return;
        _largestArt = {
            key: artKey,
            url: art.url,
            side: art.side
        };
    }

    function loadArtwork(url, artKey, requestSerial) {
        if (!url || url.length > 8192) {
            // Keep stale art; only blank once the empty url debounce settles.
            _lastArtUrl = "";
            loading = false;
            if (!_clearDebounce.running) {
                _clearDebounce.interval = _emptyArtClearMs;
                _clearDebounce.start();
            }
            return;
        }
        _clearDebounce.stop();
        // Same url must re-issue under a new serial; the bump cancelled the in-flight load.
        if (url === _lastArtUrl && requestSerial === _lastIssuedSerial)
            return;
        _lastArtUrl = url;
        _lastIssuedSerial = requestSerial;

        if (!consumerVisible) return;
        loading = true;
        _cancelArtwork();
        _worker = workerComponent.createObject(root, {sourceUrl: url, artKey: artKey, serial: requestSerial});
        if (_worker) _worker.running = true;
        else _commit("", "", "");
    }

    readonly property int _emptyArtClearMs: 800
    readonly property int _placeholderArtClearMs: 4000

    Timer {
        id: _clearDebounce
        interval: root._emptyArtClearMs
        onTriggered: {
            if (root._lastArtUrl === "")
                root._commit("", "", "");
        }
    }

    property MprisPlayer activePlayer: MprisController.activePlayer

    readonly property string _committedArtKey: artwork.key
    property string _pendingArtKey: ""
    readonly property string _committedSrcUrl: artwork.source
    property string _pendingSrcUrl: ""
    property int _requestSerial: 0
    property int _lastIssuedSerial: -1

    onActivePlayerChanged: _updateArtUrl()

    Connections {
        target: LocalQueueService
        function onCurrentChanged() { root._updateArtUrl() }
        function onMprisBusNameChanged() { root._updateArtUrl() }
    }

    Connections {
        target: MprisController
        function onAvailablePlayersChanged() {
            root._updateArtUrl();
        }
    }

    Connections {
        target: root.activePlayer
        function onIsPlayingChanged() {
            root._updateArtUrl();
        }
        function onTrackTitleChanged() {
            root._updateArtUrl();
        }
        function onTrackArtistChanged() {
            root._updateArtUrl();
        }
        function onTrackAlbumChanged() {
            root._updateArtUrl();
        }
        function onTrackArtUrlChanged() {
            root._updateArtUrl();
        }
        function onMetadataChanged() {
            root._updateArtUrl();
        }
    }

    function _trackKey(player) {
        const p = player ?? activePlayer;
        if (!p)
            return "";
        // dbusName is constant per player; uniqueId is per-track and would churn the key.
        const playerId = p.dbusName || p.identity || "";
        // Explicit local art is authoritative at playlist-pos change. MPV's
        // title/artist/trackid may arrive as separate MPRIS signals while the
        // exact same image worker is already decoding the new cover.
        const local = LocalQueueService.metadataFor(p);
        if (local?.thumbnail && (local.identity || local.url))
            return playerId + " local " + (local.identity || local.url);
        const tid = p.metadata && p.metadata["mpris:trackid"] ? p.metadata["mpris:trackid"].toString() : "";
        return playerId + " " + tid + " " + (p.trackTitle || "") + " " + (p.trackArtist || "");
    }

    function artReadyFor(player) {
        const url = getArtworkUrl(player);
        return url !== "" && url === _committedSrcUrl && _trackKey(player) === _committedArtKey && !loading && resolvedArtUrl !== "";
    }

    Timer {
        id: artUpdate
        interval: 0
        onTriggered: root._loadCurrentArtwork()
    }

    Timer {
        id: reusedSourceDelay
        interval: Timing.settle
        onTriggered: root.loadArtwork(root._pendingSrcUrl, root._pendingArtKey, root._requestSerial)
    }

    function _updateArtUrl() {
        if (consumerVisible) artUpdate.restart();
    }

    function _loadCurrentArtwork() {
        const key = _trackKey();
        const url = getArtworkUrl(activePlayer);
        if (key !== _pendingArtKey || url !== _pendingSrcUrl) {
            _cancelArtwork();
            _requestSerial++;
            _candidateArt = null;
            _queuedArtUrl = "";
            reusedSourceDelay.stop();
        }
        _pendingArtKey = key;
        _pendingSrcUrl = url;
        if (url !== "")
            _clearDebounce.stop();
        if (key !== "" && key === _committedArtKey && url === _committedSrcUrl) {
            _clearDebounce.stop();
            loading = false;
            return;
        }
        if (key !== "" && url !== "" && url === _committedSrcUrl && key !== _committedArtKey) {
            // Multiple tracks of a local playlist can share an album cover.
            // Unlike a browser's delayed MPRIS metadata, this source came from
            // our queue snapshot, so a new track key can reuse the validated art.
            if (LocalQueueService.metadataFor(activePlayer)?.thumbnail === url && resolvedArtUrl !== "") {
                _publish({url: resolvedArtUrl, key, source: url}, artwork.colors);
                return;
            }
            loading = true;
            if (!reusedSourceDelay.running)
                reusedSourceDelay.start();
            return;
        }
        loadArtwork(url, key, _requestSerial);
    }
}
