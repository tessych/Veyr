import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import qs.DCommon.Widgets
import Quickshell.Services.Mpris
import qs.Common
import qs.Services
import qs.Modules.DDash.Media

Item {
    id: root

    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    property MprisPlayer activePlayer: MprisController.activePlayer
    readonly property real stableLength: MprisController.activePlayerStableLength
    property var allPlayers: MprisController.availablePlayers
    property bool live: (Window.window?.visible ?? false) && Window.window?.visibility !== Window.Minimized
    readonly property real viewportHeight: Math.max(1, contentViewport?.height ?? height)
    property bool audioRefHeld: false
    property string entryId: "media"
    readonly property var options: DashRegistry.resolvedOptions(entryId)
    readonly property string playerStyle: options?.playerStyle ?? MediaOptions.defaultPlayerStyle
    readonly property bool lyricsEnabled: (options?.lyrics ?? MediaOptions.defaults.lyrics) && DMSService.capabilities.includes("lyrics")
    readonly property bool smoothLyrics: options?.smoothLyrics ?? MediaOptions.defaults.smoothLyrics
    property bool lyricsOpen: false
    // Up while the tab brings its lyrics back, so the art view takes them without the toggle transition.
    property bool lyricsRestoring: false
    property Item lyricsFocusTarget: null
    property Item lyricsOpener: null
    property Item lyricsSourceButton: null
    readonly property var presentation: mediaPresentation.current
    readonly property bool innerScrollActive: idleSearch.item?.innerScrollActive ?? false
    property bool outerScrollActive: false
    readonly property bool idle: !presentation || (presentation.stopped && !mediaPresentation.settling && !MprisController.holdsExplicitLocal())
    property bool wallpaperEnabled: MediaOptions.albumArtBackdrop
    property string panel: ""
    property Item panelOpener: null
    property Item contentViewport: null
    readonly property bool blocksTabNavigation: panel !== ""
    property bool isSeeking: false
    property real previousVolume: 0.0

    readonly property color accent: MediaAccentService.accent

    readonly property Item focusTarget: mediaChrome.item?.focusTarget ?? null
    readonly property Item previousFocusTarget: mediaChrome.item?.previousFocusTarget ?? null

    readonly property bool __isChromeBrowser: {
        if (!activePlayer?.identity)
            return false;
        const id = activePlayer.identity.toLowerCase();
        return id.includes("chrome") || id.includes("chromium");
    }
    readonly property bool volumeAvailable: !!((activePlayer && activePlayer.volumeSupported && !__isChromeBrowser) || (AudioService.sink && AudioService.sink.audio))
    readonly property bool usePlayerVolume: activePlayer && activePlayer.volumeSupported && !__isChromeBrowser
    readonly property real reportedVolume: usePlayerVolume ? activePlayer.volume : AudioService.getNodeVolume(AudioService.sink)
    readonly property real currentVolume: pendingVolume >= 0 ? pendingVolume : reportedVolume
    readonly property real maxVolumePercent: usePlayerVolume ? 100 : AudioService.sinkMaxVolume

    // MPRIS volume round-trips through the player, so successive steps would each read a stale
    // activePlayer.volume and collapse into one. Drive them from the value we last asked for.
    property real pendingVolume: -1

    onReportedVolumeChanged: {
        if (pendingVolume >= 0 && Math.abs(reportedVolume - pendingVolume) < 0.005)
            clearPendingVolume();
    }

    onUsePlayerVolumeChanged: clearPendingVolume()
    onActivePlayerChanged: clearPendingVolume()

    implicitWidth: DashMetrics.contentWidthFor(SettingsData.showWeekNumber, DashMetrics.panelColumnsFor(entryId))
    implicitHeight: mediaChrome.item?.implicitHeight ?? idleSearch.item?.implicitHeight ?? DashMetrics.tabMinHeight

    onPlayerStyleChanged: {
        panel = "";
        lyricsOpen = false;
        isSeeking = false;
        restoreLyrics();
    }

    onLyricsEnabledChanged: {
        if (lyricsEnabled) {
            restoreLyrics();
            return;
        }
        lyricsOpen = false;
    }

    onIdleChanged: {
        if (!idle)
            return;
        panel = "";
        isSeeking = false;
    }

    onLyricsOpenChanged: {
        if (lyricsOpen)
            return;
        lyricsFocusTimer.restart();
        if (panel === "lyrics")
            panel = "";
    }

    Timer {
        id: lyricsFocusTimer
        interval: 0
        onTriggered: {
            if (!root.live || !root.lyricsOpener?.visible || !root.lyricsOpener.enabled)
                return;
            if (typeof root.lyricsOpener.requestFocus === "function") {
                root.lyricsOpener.requestFocus(false, Qt.OtherFocusReason);
                return;
            }
            root.lyricsOpener.forceActiveFocus(Qt.OtherFocusReason);
        }
    }

    Timer {
        id: pendingVolumeTimer
        interval: DashMetrics.mediaVolumeEchoTimeout
        onTriggered: root.pendingVolume = -1
    }

    MediaPresentation {
        id: mediaPresentation
        player: root
    }

    function syncAudioRef(wanted) {
        if (wanted === audioRefHeld)
            return;
        audioRefHeld = wanted;
        if (wanted) {
            AudioService.addRef();
            return;
        }
        AudioService.removeRef();
    }

    Component.onCompleted: syncAudioRef(live)
    Component.onDestruction: syncAudioRef(false)

    onLiveChanged: {
        syncAudioRef(live);
        if (live) {
            restoreLyrics();
            return;
        }
        panel = "";
        if (!(Window.window?.visible ?? false))
            lyricsOpen = false;
    }

    function cycleFocus(backwards) {
        return mediaChrome.item?.cycleFocus(backwards) ?? false;
    }

    function selectablePlayers() {
        return (allPlayers || []).filter(p => p && (p === activePlayer || !MprisController.isIdle(p)));
    }

    function outputStatus(node) {
        if (node !== AudioService.sink)
            return I18n.tr("Available");
        if (node?.audio?.muted)
            return I18n.tr("Muted");
        return presentation?.playing ? I18n.tr("Playing", "Audio output currently playing media") : I18n.tr("Active");
    }

    function togglePanel(panelId, opener) {
        panelOpener = opener ?? null;
        panel = panel === panelId ? "" : panelId;
    }

    function showPanel(panelId) {
        panel = panelId;
    }

    function revealVolume() {
        if (mediaChrome.item?.inlineVolume)
            return;
        showPanel("volume");
    }

    function restoreLyrics() {
        if (!live || !lyricsEnabled || !CacheData.mediaLyricsOpen)
            return;
        lyricsRestoring = true;
        lyricsOpen = true;
        lyricsRestoring = false;
    }

    // A plain Item's activeFocus stays false while a child holds focus.
    function ownsFocus() {
        for (let item = Window.activeFocusItem; item; item = item.parent) {
            if (item === root)
                return true;
        }
        return false;
    }

    function toggleLyrics(opener) {
        if (!lyricsEnabled)
            return;
        lyricsOpener = opener ?? null;
        lyricsOpen = !lyricsOpen;
        CacheData.set("mediaLyricsOpen", lyricsOpen);
        lyricsFocusTimer.stop();
    }

    function getVolumeIcon() {
        if (!volumeAvailable)
            return "volume_off";
        if (usePlayerVolume)
            return currentVolume === 0 ? "music_off" : "music_note";
        return AudioService.sinkVolumeIconName;
    }

    function clearPendingVolume() {
        pendingVolume = -1;
        pendingVolumeTimer.stop();
    }

    function setVolume(ratio) {
        if (!volumeAvailable)
            return;
        const clamped = Math.min(maxVolumePercent / 100, Math.max(0, ratio));
        SessionData.suppressOSDTemporarily();
        if (usePlayerVolume) {
            pendingVolume = clamped;
            pendingVolumeTimer.restart();
            activePlayer.volume = clamped;
            return;
        }
        const audio = AudioService.sink?.audio;
        if (!audio)
            return;
        AudioService.setNodeVolume(AudioService.sink, clamped);
        if (clamped > 0)
            audio.muted = false;
    }

    function adjustVolume(step) {
        setVolume((Math.round(currentVolume * 100) + step) / 100);
    }

    function toggleMute() {
        if (!volumeAvailable)
            return;
        if (!usePlayerVolume) {
            SessionData.suppressOSDTemporarily();
            AudioService.sink.audio.muted = !AudioService.sink.audio.muted;
            return;
        }
        if (currentVolume > 0) {
            root.previousVolume = currentVolume;
            setVolume(0);
            return;
        }
        setVolume(root.previousVolume > 0 ? root.previousVolume : 0.5);
    }

    function handleKeyEvent(event) {
        if (idle)
            return false;
        const mods = event.modifiers & ~Qt.KeypadModifier;
        if (event.key === Qt.Key_F6 && (mods === Qt.NoModifier || mods === Qt.ShiftModifier))
            return cycleFocus(mods === Qt.ShiftModifier);
        if (mods !== Qt.NoModifier)
            return false;
        if (event.key === Qt.Key_Escape) {
            if (panel === "")
                return false;
            const panelId = panel;
            panel = "";
            mediaChrome.item?.focusPanelButton(panelId);
            return true;
        }
        if (panel !== "") {
            if (panel === "volume" && volumeAvailable) {
                if (event.key === Qt.Key_Up || event.key === Qt.Key_K)
                    adjustVolume(AudioService.wheelVolumeStep);
                else if (event.key === Qt.Key_Down || event.key === Qt.Key_J)
                    adjustVolume(-AudioService.wheelVolumeStep);
            }
            return true;
        }
        if (!activePlayer)
            return false;

        if (event.key >= Qt.Key_0 && event.key <= Qt.Key_9) {
            if (!activePlayer.canSeek || stableLength <= 0)
                return false;
            const targetPosition = (event.key - Qt.Key_0) * 0.1 * stableLength;
            activePlayer.position = Math.max(0, Math.min(targetPosition, Math.max(0, stableLength - 0.1)));
            return true;
        }

        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_H:
            if (!activePlayer.canSeek)
                return false;
            activePlayer.position = Math.max(0, activePlayer.position - 5);
            return true;
        case Qt.Key_Right:
        case Qt.Key_L:
            if (!activePlayer.canSeek || stableLength <= 0)
                return false;
            activePlayer.position = Math.max(0, Math.min(stableLength - 0.1, activePlayer.position + 5));
            return true;
        case Qt.Key_Up:
        case Qt.Key_K:
            if (!volumeAvailable)
                return false;
            adjustVolume(AudioService.wheelVolumeStep);
            revealVolume();
            return true;
        case Qt.Key_Down:
        case Qt.Key_J:
            if (!volumeAvailable)
                return false;
            adjustVolume(-AudioService.wheelVolumeStep);
            revealVolume();
            return true;
        case Qt.Key_Space:
            if (!activePlayer.canTogglePlaying)
                return false;
            SessionData.suppressOSDTemporarily();
            activePlayer.togglePlaying();
            return true;
        case Qt.Key_M:
            if (!volumeAvailable)
                return false;
            toggleMute();
            revealVolume();
            return true;
        }
        return false;
    }

    Loader {
        id: mediaChrome
        anchors.fill: parent
        active: !root.idle
        sourceComponent: root.playerStyle === "material" ? materialChrome : bentoChrome
    }

    Loader {
        id: idleSearch
        anchors.fill: parent
        active: root.idle
        sourceComponent: Item {
            objectName: "idleMusicSearch"
            readonly property bool innerScrollActive: form.collectionScrollRequested
            readonly property real topReserve: Theme.buttonHeightS + 2 * Theme.spacingS
            readonly property real sideInset: root.viewportHeight < 420 ? Theme.spacingS : Theme.spacingL
            implicitHeight: form.implicitHeight + topReserve + sideInset
            function focusEntry() { form.focusEntry(); }
            LocalMusicSearch {
                id: form
                objectName: "centralMusicSearch"
                // Preserve large result cards without stretching a search box across an ultrawide desk.
                width: Math.round(Math.max(1, Math.min(parent.width - 2 * parent.sideInset,
                            Theme.veyrPx(780), Math.max(650, parent.width * 0.72))))
                height: implicitHeight
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.round(Math.max(parent.topReserve, (parent.height - height) / 2))
                central: true
                live: root.live
                viewportHeight: root.viewportHeight
                collectionBarAllowed: !root.outerScrollActive
                compact: root.contentViewport ? root.contentViewport.height < 420 : root.height < 420
            }
        }
    }

    // A pending streaming request is not a playing track. Keep the previous
    // presentation intact and identify the actual pending selection separately.
    Rectangle {
        objectName: "pendingTrackOverlay"
        z: 10
        visible: LocalQueueService.openingTrack
        width: Math.max(1, Math.min(root.width - 2 * Theme.spacingM, Theme.veyrPx(540)))
        height: pendingRow.implicitHeight + 2 * Theme.spacingM
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(0, root.contentViewport?.contentY ?? 0) + Theme.buttonHeightS + 2 * Theme.spacingS
        radius: Theme.cornerRadiusL
        color: Theme.surfaceContainerHigh
        border.color: Theme.outlineVariant
        border.width: Theme.layerOutlineWidth
        antialiasing: true
        Accessible.name: pendingText.text

        RowLayout {
            id: pendingRow
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            spacing: Theme.spacingM
            DSpinner {
                size: Theme.iconSize
                running: parent.visible && root.live && LocalQueueService.openingTrack && !Theme.reduceMotion
                color: MediaAccentService.accent
                Layout.alignment: Qt.AlignVCenter
                Accessible.ignored: true
            }
            Text {
                id: pendingText
                objectName: "pendingTrackTitle"
                Layout.fillWidth: true
                text: LocalQueueService.openingTrackTitle
                    ? I18n.veyr("Открываем: ") + LocalQueueService.openingTrackTitle
                    : I18n.veyr("Открываем трек…")
                textFormat: Text.PlainText
                color: Theme.onSurface
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeMedium
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }
    }

    Component {
        id: bentoChrome
        BentoChrome {
            player: root
        }
    }

    Component {
        id: materialChrome
        MaterialChrome {
            player: root
        }
    }
}
