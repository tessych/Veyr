import QtQuick
import Quickshell.Services.Mpris
import qs.Services
import qs.Modules.DDash

QtObject {
    id: root

    required property var player
    property var current: null
    readonly property bool settling: settle.running
    readonly property var incoming: {
        const source = player.activePlayer;
        if (!source)
            return null;
        return {
            key: source.dbusName,
            identity: source.identity,
            title: String(MprisController.stableTitle || "").slice(0, 1024),
            artist: String(MprisController.stableArtist || "").slice(0, 1024),
            album: String(MprisController.stableAlbum || "").slice(0, 1024),
            artUrl: TrackArtService.resolvedArtUrl || "",
            length: player.stableLength,
            playing: source.playbackState === MprisPlaybackState.Playing,
            stopped: source.playbackState === MprisPlaybackState.Stopped,
            play: source.canTogglePlaying,
            previous: source.canGoPrevious || source.canSeek,
            next: source.canGoNext,
            shuffle: source.shuffleSupported,
            repeat: source.loopSupported,
            shuffleEnabled: source.shuffle,
            loopState: source.loopState,
            playerVolume: player.usePlayerVolume
        };
    }

    // The owned player reports its actual idle state independently of MPRIS.
    // Keep a short guard for transient playlist gaps, and never mistake pause
    // or a pending explicit Open for a completed Stop.
    readonly property bool locallyEnded: LocalQueueService.ready && LocalQueueService.idle
        && !LocalQueueService.openingTrack && !LocalQueueService.committing
        && LocalQueueService.mprisBusName !== ""
        && (incoming?.key === LocalQueueService.mprisBusName || (!incoming && current?.key === LocalQueueService.mprisBusName))
    property bool localEndConfirmed: false
    onLocallyEndedChanged: {
        if (locallyEnded) {
            localEndGuard.restart();
        } else {
            localEndGuard.stop();
            localEndConfirmed = false;
            sync();
        }
    }
    onIncomingChanged: sync()
    property Connections openingConnection: Connections {
        target: LocalQueueService
        function onOpeningTrackChanged() { root.sync() }
    }

    function publish(next) {
        const old = current;
        if (old === next || (old && next && Object.keys(old).length === Object.keys(next).length
                && Object.keys(next).every(key => old[key] === next[key])))
            return;
        current = next;
    }

    function sync() {
        const next = incoming;
        if (locallyEnded && localEndConfirmed) {
            settle.stop();
            publish(null);
            return;
        }
        if (locallyEnded && current)
            return;
        if (LocalQueueService.openingTrack) {
            settle.stop();
            return;
        }
        if (!next) {
            if (current && (!settle.running || settle.interval !== DashMetrics.mediaPlayerLossGraceInterval))
                startSettle(DashMetrics.mediaPlayerLossGraceInterval);
            return;
        }
        if (!current || current.key !== next.key) {
            settle.stop();
            publish(next.stopped ? null : next);
            return;
        }
        // Keep every visual field together during a stopped-state gap. The
        // title, cover, artwork palette and controls must not disappear in
        // separate MPRIS notifications; clear the whole presentation at once.
        if (next.stopped) {
            if (!settle.running)
                startSettle(DashMetrics.mediaTransitionGraceInterval);
            return;
        }
        const merged = Object.assign({}, next);
        let incomplete = false;
        for (const key of ["play", "previous", "next", "shuffle", "repeat", "playerVolume", "length", "artUrl", "title", "identity"]) {
            if (next[key] || !current[key])
                continue;
            merged[key] = current[key];
            incomplete = true;
        }
        if (!next.shuffle && current.shuffle)
            merged.shuffleEnabled = current.shuffleEnabled;
        if (!next.repeat && current.repeat)
            merged.loopState = current.loopState;
        publish(merged);
        if (!incomplete) {
            settle.stop();
            return;
        }
        if (!settle.running)
            startSettle(DashMetrics.mediaTransitionGraceInterval);
    }

    function startSettle(interval) {
        settle.interval = interval;
        settle.restart();
    }

    property Timer localEndGuard: Timer {
        interval: 180
        onTriggered: {
            if (!root.locallyEnded) return;
            root.localEndConfirmed = true;
            root.sync();
        }
    }

    property Timer settle: Timer {
        onTriggered: {
            if (LocalQueueService.openingTrack && root.current && (!root.incoming || root.incoming.stopped))
                return;
            root.publish(root.incoming?.stopped ? null : root.incoming);
        }
    }
}
