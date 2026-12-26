pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common

Singleton {
    id: root

    property var snapshot: ({queue: [], playlists: [], pos: -1, current: null, mprisBusName: "", idle: true, paused: false, busy: false, loopMode: "off", message: ""})
    property string draftQuery: ""
    property int draftProvider: 0
    property var queueModel: []
    property var resultsModel: []
    property var favoritesModel: []
    property string favoritesSignature: ""
    property int favoritesModelRevision: -1
    property string queueSignature: ""
    property int queueModelRevision: -1
    property string resultsSignature: ""
    property int resultsModelRevision: -1
    readonly property var queue: queueModel
    readonly property var searchResults: resultsModel
    readonly property var searchCollection: snapshot.searchCollection ?? null
    readonly property bool searchCollectionInQueue: snapshot.searchCollectionInQueue ?? false
    readonly property bool searchCollectionHidden: snapshot.searchCollectionHidden ?? false
    property bool showAcceptedCollection: false
    onResultsRevisionChanged: showAcceptedCollection = false
    readonly property var favorites: favoritesModel
    readonly property var favoriteKeys: snapshot.favoriteKeys ?? []
    readonly property int favoritesRevision: snapshot.favoritesRevision ?? 0
    signal playlistPickerRequested(var trackParams, string title)
    function isFavorite(track) {
        return !!track?.identity && favoriteKeys.includes(track.identity);
    }
    function trackParams(source, index) {
        const params = {source, index, favoritesRevision};
        if (source === "queue") params.queueRevision = queueRevision;
        if (source === "search") params.resultsRevision = resultsRevision;
        return params;
    }
    function requestPlaylist(source, index, title) {
        if (canMutate)
            playlistPickerRequested(trackParams(source, index), title || I18n.veyr("Трек"));
    }

    // Preserve delegates/focus while a state update changes only pause, position or repeat.
    function updateModels(state, force = false) {
        // Backend revisions identify structural changes; avoid re-stringifying up to
        // 600 tracks for every transient playback/status event.
        const qrev = state.queueRevision;
        const rrev = state.resultsRevision;
        const frev = state.favoritesRevision;
        if (force || Number.isInteger(qrev) && qrev !== queueModelRevision) {
            queueModelRevision = Number.isInteger(qrev) ? qrev : -1;
            queueModel = state.queue ?? [];
            queueSignature = "";
        } else if (!Number.isInteger(qrev)) {
            const items = state.queue ?? [];
            const signature = JSON.stringify(items);
            if (signature !== queueSignature) {
                queueSignature = signature;
                queueModel = items;
            }
        }
        if (force || Number.isInteger(rrev) && rrev !== resultsModelRevision) {
            resultsModelRevision = Number.isInteger(rrev) ? rrev : -1;
            resultsModel = state.searchResults ?? [];
            resultsSignature = "";
        } else if (!Number.isInteger(rrev)) {
            const items = state.searchResults ?? [];
            const signature = JSON.stringify(items);
            if (signature !== resultsSignature) {
                resultsSignature = signature;
                resultsModel = items;
            }
        }
        if (force || Number.isInteger(frev) && frev !== favoritesModelRevision) {
            favoritesModelRevision = Number.isInteger(frev) ? frev : -1;
            favoritesModel = state.favorites ?? [];
            favoritesSignature = "";
        } else if (!Number.isInteger(frev)) {
            const items = state.favorites ?? [];
            const signature = JSON.stringify(items);
            if (signature !== favoritesSignature) {
                favoritesSignature = signature;
                favoritesModel = items;
            }
        }
    }
    readonly property var backupPreview: snapshot.backupPreview ?? null
    readonly property var playlists: snapshot.playlists ?? []
    readonly property var savedPlaylists: snapshot.savedPlaylists ?? ({})
    readonly property int playlistRevision: snapshot.playlistRevision ?? 0
    readonly property bool shuffle: snapshot.shuffle ?? false
    readonly property int position: snapshot.pos ?? -1
    // Every IPC frame has a freshly deserialized object, including status-only
    // changes. Preserve the current track reference so artwork, lyrics and
    // MPRIS metadata are not invalidated by these unrelated frames.
    property var currentTrack: null
    readonly property var current: currentTrack
    onSnapshotChanged: {
        const next = snapshot.current ?? null;
        const previous = currentTrack;
        if (next === previous) return;
        if (next && previous && Object.keys(next).length === Object.keys(previous).length
                && Object.keys(next).every(key => Object.prototype.hasOwnProperty.call(previous, key) && next[key] === previous[key]))
            return;
        currentTrack = next;
    }
    readonly property string mprisBusName: snapshot.mprisBusName ?? ""
    readonly property bool busy: snapshot.busy ?? false
    readonly property bool idle: snapshot.idle ?? true
    readonly property bool paused: snapshot.paused ?? false
    readonly property string loopMode: snapshot.loopMode ?? "off"
    property bool helperWanted: !!Quickshell.env("DUX_MEDIA_LOCAL_BACKEND")
    property bool snapshotReceived: false
    property bool playlistDeltaSubscribed: false
    property bool playlistResyncPending: false
    property int playlistCacheRevision: -1

    function mergePlaylistState(state) {
        if (state.playlistDeltasSupported !== true) return;
        const rev = state.playlistRevision;
        if (!Number.isSafeInteger(rev) || rev < 0) return;
        const full = state.savedPlaylists && typeof state.savedPlaylists === "object"
            && !Array.isArray(state.savedPlaylists);
        if (full) {
            playlistCacheRevision = rev;
            playlistResyncPending = false;
            if (!playlistDeltaSubscribed) {
                playlistDeltaSubscribed = true;
                helper.write('{"action":"subscribePlaylistDeltas"}\n');
            }
        } else if (snapshotReceived && playlistCacheRevision === rev && !playlistResyncPending) {
            state.savedPlaylists = snapshot.savedPlaylists;
        } else {
            // Never apply actions to a collection from another revision.
            playlistCacheRevision = -1;
            state.savedPlaylists = {};
            if (!playlistResyncPending) {
                playlistResyncPending = true;
                helper.write('{"action":"resyncPlaylists"}\n');
            }
        }
    }
    property bool watchdogExpired: false
    property bool closing: false
    readonly property bool helperAlive: helper.running
    signal shutdownComplete()
    readonly property bool ready: helper.running && snapshotReceived && !closing
    readonly property bool starting: helper.running && !snapshotReceived && !closing
    readonly property bool canRestart: !helper.running && !!Quickshell.env("DUX_MEDIA_LOCAL_BACKEND") && !closing
    readonly property int localPlaySerial: snapshot.localPlaySerial ?? 0
    readonly property bool openingTrack: ready && (snapshot.openingTrack ?? false)
    readonly property string openingTrackTitle: openingTrack ? (snapshot.openingTrackTitle ?? "") : ""
    readonly property bool resolving: snapshot.resolverBusy ?? false
    readonly property bool committing: snapshot.committing ?? false
    readonly property string resolveAction: snapshot.resolveAction ?? ""
    readonly property int queueRevision: snapshot.queueRevision ?? 0
    readonly property int resultsRevision: snapshot.resultsRevision ?? 0
    property int nextRequestId: 0
    property int pendingRequestId: 0
    readonly property bool mutationPending: pendingRequestId !== 0
    readonly property bool canMutate: ready && !busy && !mutationPending && !playlistResyncPending

    function guardedAction(action) {
        return ["remove", "move", "playIndex", "selectSearchResult", "selectSearchCollection", "toggleFavorite", "addTrackToPlaylist", "selectFavorite", "loadFavorites", "clearSearch", "clear", "savePlaylist", "renamePlaylist", "deletePlaylist", "removePlaylistTrack", "loadPlaylist", "shuffle", "repeat", "import", "search", "backupExport", "backupPreview", "backupApply", "backupCancel"].includes(action);
    }

    function restart() {
        if (!canRestart)
            return;
        helperWanted = false;
        snapshotReceived = false;
        watchdogExpired = false;
        snapshot = Object.assign({}, snapshot, {message: "Подключение локального проигрывателя…"});
        Qt.callLater(() => { if (!root.closing) root.helperWanted = true; });
    }
    readonly property string status: I18n.veyrStatus(snapshot.message ?? "")
    readonly property string storageWarning: I18n.veyrStatus(snapshot.storageWarning ?? "")
    readonly property string sourceName: snapshot.sourceName ?? ""

    function send(action, params = {}) {
        if (!ready)
            return;
        const guarded = guardedAction(action);
        if (guarded && !canMutate)
            return false;
        if (action === "cancelResolve" && !resolving)
            return false;
        let command = Object.assign({}, params, {action});
        if (guarded) {
            pendingRequestId = ++nextRequestId;
            command.requestId = pendingRequestId;
        }
        const encoded = JSON.stringify(command) + "\n";
        if (encoded.length > 8000 && unescape(encodeURIComponent(encoded)).length > 32768) {
            pendingRequestId = 0;
            snapshot = Object.assign({}, snapshot, {message: "Команда слишком длинная."});
            return false;
        }
        helper.write(encoded);
        if (guarded) requestDeadline.restart();
        return true;
    }

    function metadataFor(player) {
        if (!player || !mprisBusName || player.dbusName !== mprisBusName)
            return null;
        return current;
    }

    function shutdown() {
        closing = true;
        if (helper.running)
            helper.write(JSON.stringify({action: "shutdown"}) + "\n");
        else
            Qt.callLater(() => shutdownComplete());
    }

    Timer {
        id: requestDeadline
        interval: 180000
        onTriggered: {
            if (!root.pendingRequestId || root.closing) return;
            root.pendingRequestId = 0;
            root.watchdogExpired = true;
            root.helperWanted = false;
            root.snapshotReceived = false;
            root.snapshot = Object.assign({}, root.snapshot, {message: "Контроллер не подтвердил команду. Подключись снова."});
        }
    }

    // A helper that never publishes a handshake cannot receive commands reliably.
    Timer {
        interval: 5000
        running: root.starting && !root.closing
        onTriggered: {
            root.helperWanted = false;
            root.snapshotReceived = false;
            root.snapshot = Object.assign({}, root.snapshot, {
                message: "Локальный контроллер не ответил. Попробуй подключиться снова."
            });
        }
    }
    Process {
        id: helper
        command: ["python3", (Quickshell.env("DUX_MEDIA_LOCAL_BACKEND") || "").replace(/player\.cjs$/, "pdeath-exec.py"), "node", Quickshell.env("DUX_MEDIA_LOCAL_BACKEND")]
        running: root.helperWanted
        stdinEnabled: true
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: data => {
                if (Quickshell.env("VEYR_PLAYBACK_TIMING") === "1" && /^VEYR_TIMING \{"stage":"(?:command|start-file|resolver-ready|file-loaded|playback-restart)","commandMs":\d+(?:,"requestMs":\d+)?\}$/.test(data))
                    console.info(data);
            }
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => {
                try {
                    const state = JSON.parse(data);
                    if (state.type === "ack") {
                        if (root.pendingRequestId && state.requestId === root.pendingRequestId) {
                            requestDeadline.stop();
                            root.pendingRequestId = 0;
                        }
                        return;
                    }
                    if (state.type === "state") {
                        const framingError = root.snapshotReceived && Number.isSafeInteger(state.protocolError)
                            && state.protocolError > (root.snapshot.protocolError ?? 0);
                        root.mergePlaylistState(state);
                        root.updateModels(state, !root.snapshotReceived);
                        root.snapshot = state;
                        root.snapshotReceived = true;
                        if (root.pendingRequestId && (state.ackRequestId === root.pendingRequestId || framingError)) {
                            requestDeadline.stop();
                            root.pendingRequestId = 0;
                        }
                    }
                } catch (_) {}
            }
        }
        onExited: {
            root.playlistDeltaSubscribed = false;
            root.playlistResyncPending = false;
            root.playlistCacheRevision = -1;
            root.helperWanted = false;
            root.snapshotReceived = false;
            requestDeadline.stop();
            root.pendingRequestId = 0;
            root.snapshot = Object.assign({}, root.snapshot, {
                pos: -1, current: null, mprisBusName: "", idle: true, paused: false,
                busy: false, openingTrack: false, openingTrackTitle: "", resolverBusy: false, committing: false, resolveAction: "", localPlaySerial: 0, searchResults: [], searchCollection: null, searchCollectionInQueue: false, searchCollectionHidden: false,
                message: root.snapshot.storageLocked || root.watchdogExpired ? root.snapshot.message : "Локальный контроллер остановлен."
            });
            root.updateModels(root.snapshot, true);
            if (root.closing)
                root.shutdownComplete();
        }
    }
}
