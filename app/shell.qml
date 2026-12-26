//@ pragma Env QT_QUICK_CONTROLS_STYLE=Material
//@ pragma UseQApplication
//@ pragma AppId io.github.tessychlove.veyr
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls
import Qt.labs.platform as Platform
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.DCommon.Common as DC
import qs.DCommon.Widgets
import qs.Modules.DDash
import qs.Modules.DDash.Media
ShellRoot {
    Component.onCompleted: {
        Qt.application.name = "Veyr";
        Qt.application.displayName = "Veyr";
        trayIcon.visible = !!Quickshell.env("DUX_MEDIA_TRAY_ICON");
        DC.Style.theme = Theme;
        DC.Style.settings = SettingsData;
        DC.I18n.backend = I18n;
        DC.Paths.backend = Paths;
        DC.Log.backend = Log;
        DC.Host.cache = CacheData;
        DC.Host.ownWindowDecorations = false;
    }
    Connections { target: Quickshell; function onLastWindowClosed() { Qt.quit() } }
    IpcHandler {
        target: "duxStandalone"
        function activatePlayer(): string { trayIcon.showPlayer(); return "dux-visible"; }
    }
    Binding { target: TrackArtService; property: "consumerVisible"; value: win.visible && win.visibility !== Window.Minimized }
    // Qt already supplies logical window dimensions. Scale Veyr design tokens, not
    // the window, its scene graph, or the desktop DPI. Resizing the drawer cannot
    // change this factor; short tiled windows keep their original control density.
    Binding {
        target: Theme
        property: "veyrWindowScale"
        value: 1 + Math.round(48 * Math.max(0, Math.min(1, (win.width - 640) / 1250, (win.height - 540) / 720))) / 100
    }
    // Qt exports a real StatusNotifierItem to the desktop's tray watcher.
    // Closing the window still stops local playback; minimizing never substitutes for Close.
    Platform.SystemTrayIcon {
        id: trayIcon
        visible: false
        icon.source: "file://" + (Quickshell.env("DUX_MEDIA_TRAY_ICON") || "")
        tooltip: "Veyr"
        onActivated: reason => {
            if (reason === Platform.SystemTrayIcon.Trigger || reason === Platform.SystemTrayIcon.DoubleClick)
                showPlayer()
        }
        function showPlayer() {
            if (win.visibility === Window.Minimized)
                win.showNormal()
            else
                win.show()
            win.raise()
            win.requestActivate()
        }
        menu: Platform.Menu {
            Platform.MenuItem { text: I18n.veyr("Показать плеер"); onTriggered: trayIcon.showPlayer() }
            Platform.MenuItem { text: I18n.veyr("Свернуть плеер"); onTriggered: win.showMinimized() }
            Platform.MenuItem { text: I18n.veyrLanguage === "ru" ? "English (EN)" : "Русский (RU)"; onTriggered: I18n.toggleVeyrLanguage() }
            Platform.MenuSeparator {}
            Platform.MenuItem { text: I18n.veyr("Выйти"); onTriggered: win.requestShutdown() }
        }
    }
    Window {
        id: win
        flags: Qt.Dialog
        property bool queueOpen: false
        property real queueProgress: queueOpen ? 1 : 0
        readonly property real drawerWidth: body.width < 480 ? Math.max(1, body.width)
            : Math.min(Math.max(360, Math.round(body.width * 0.34)), Theme.veyrPx(500), Math.max(1, body.width))
        readonly property real boundedQueueProgress: Math.max(0, Math.min(1, queueProgress))
        readonly property real drawerShownWidth: drawerWidth * boundedQueueProgress
        // The drawer itself slides every frame; heavyweight player layout is
        // invalidated at small pixel intervals, with pixel-exact final geometry.
        readonly property real rawPlayerWidth: Math.max(0, body.width - (overlayDrawer ? 0 : drawerShownWidth + Theme.spacingM * boundedQueueProgress))
        readonly property real layoutPlayerWidth: overlayDrawer || boundedQueueProgress === 0 || boundedQueueProgress === 1
            ? rawPlayerWidth : Math.floor(rawPlayerWidth / 16) * 16
        readonly property bool overlayDrawer: body.width < drawerWidth + Theme.veyrPx(535) + Theme.spacingM
        function closeQueue() {
            queueOpen = false;
            if (win.boundedQueueProgress < 0.05) Qt.callLater(() => queueToggle.forceActiveFocus());
        }
        onQueueOpenChanged: if (queueOpen) Qt.callLater(() => sourcePanel.focusEntry())
        onBoundedQueueProgressChanged: if (!queueOpen && boundedQueueProgress === 0) Qt.callLater(() => queueToggle.forceActiveFocus())
        Behavior on queueProgress {
            enabled: !Theme.reduceMotion && player.live
            NumberAnimation {
                duration: Theme.expressiveDurations.expressiveDefaultSpatial
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.expressiveCurves.expressiveDefaultSpatial
            }
        }
        Timer {
            interval: 3000
            running: Quickshell.env("DUX_MEDIA_SELFTEST") === "1"
            repeat: false
            onTriggered: {
                if (player.activePlayer?.trackTitle !== "Dux original source test") return;
                console.log("SELFTEST:", player.activePlayer.trackTitle, player.live, player.idle, !!player.presentation?.artUrl);
                console.log("SELFTEST transport:", player.handleKeyEvent({key: Qt.Key_Space, modifiers: Qt.NoModifier}));
            }
        }
        visible: true
        title: "Veyr"
        color: Theme.surface
        // Initial size only: a tiled compositor owns the live surface geometry.
        width: 1050
        height: 700
        minimumWidth: 420
        minimumHeight: 300
        // Give our helper enough time to stop its private MPV before quitting.
        // The Linux parent-death guard is the fallback for forced termination.
        property bool shuttingDown: false
        function requestShutdown() {
            if (shuttingDown) return;
            shuttingDown = true;
            if (LocalQueueService.helperAlive) {
                LocalQueueService.shutdown();
                closeDeadline.restart();
            } else {
                Qt.quit();
            }
        }
        onClosing: event => {
            if (LocalQueueService.helperAlive) event.accepted = false;
            requestShutdown();
        }
        Connections {
            target: LocalQueueService
            function onShutdownComplete() { closeDeadline.stop(); Qt.quit() }
        }
        Timer {
            id: closeDeadline
            interval: 2500
            onTriggered: Qt.quit()
        }
        Timer {
            interval: 5000
            running: Quickshell.env("DUX_MEDIA_LYRICS_SELFTEST") === "1"
            onTriggered: {
                if (player.activePlayer?.trackTitle === "Dux original source test")
                    player.toggleLyrics(null);
            }
        }
        Timer {
            interval: 11000
            running: Quickshell.env("DUX_MEDIA_LYRICS_SELFTEST") === "1"
            onTriggered: {
                const c = LyricsService.controller
                console.log("LYRICS SELFTEST:", player.lyricsOpen, c.state, c.synced, c.lines.length, c.activeIndex, c.sampleTime);
            }
        }
        FocusScope {
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: event => {
                if (win.queueOpen) {
                    win.closeQueue();
                    event.accepted = true;
                }
            }
            Item {
                id: body
                anchors.fill: parent
                anchors.margins: Theme.spacingM
                clip: true
                FocusScope {
                    id: playerPane
                    focus: true
                    enabled: !playlistDialog.opened && (!win.overlayDrawer || !win.queueOpen)
                    Keys.onPressed: event => { event.accepted = player.handleKeyEvent(event); }
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    width: win.layoutPlayerWidth
                    clip: true

                    Flickable {
                        id: playerScroll
                        objectName: "standalonePlayerScroll"
                        anchors.fill: parent
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        contentWidth: width
                        contentHeight: Math.max(height, player.implicitHeight)
                        interactive: contentHeight > height
                        HoverHandler { id: playerScrollHover }
                        ScrollBar.vertical: StandaloneScrollbar {
                            id: playerScrollbar
                            objectName: "mainOuterScrollbar"
                            allowed: !player.innerScrollActive || pressed || playerScroll.moving
                            scopeActive: playerScrollHover.hovered
                        }

                        MediaPlayerTab {
                            id: player
                            width: Math.max(1, playerScroll.width - playerScrollbar.width)
                            height: playerScroll.contentHeight
                            contentViewport: playerScroll
                            outerScrollActive: playerScrollbar.pressed || playerScroll.moving
                        }
                    }

                    DButton {
                        objectName: "veyrLanguageToggle"
                        z: 5
                        anchors.top: parent.top
                        anchors.right: queueToggle.left
                        anchors.margins: Theme.spacingS
                        visible: queueToggle.visible
                        text: I18n.veyrLanguage.toUpperCase()
                        variant: "tonal"
                        tooltipText: I18n.veyrLanguage === "ru" ? "Switch to English" : "Переключить на русский"
                        Accessible.name: tooltipText
                        onClicked: I18n.toggleVeyrLanguage()
                    }
                    DIconButton {
                        id: queueToggle
                        z: 5
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: Theme.spacingS
                        visible: !win.queueOpen && win.boundedQueueProgress < 0.05
                        enabled: !win.queueOpen
                        iconName: "right_panel_open"
                        variant: "tonal"
                        containerColor: MediaAccentService.accentContainer
                        contentColor: MediaAccentService.onAccentContainer
                        tooltipText: I18n.veyr("Открыть очередь, треки и плейлисты")
                        onClicked: win.queueOpen = true
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    z: 8
                    color: Theme.withAlpha(Theme.background, 0.45)
                    visible: win.overlayDrawer && win.queueProgress > 0
                    opacity: Math.max(0, Math.min(1, win.queueProgress))
                    TapHandler { onTapped: win.closeQueue() }
                }
                TrackPlaylistDialog {
                    id: playlistDialog
                    anchors.fill: parent
                    z: 30
                }
                Item {
                    id: drawerClip
                    clip: true
                    z: 10
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    x: Math.round(parent.width - win.drawerShownWidth)
                    width: win.drawerWidth
                    visible: win.drawerShownWidth > 0.5
                    LocalQueuePanel {
                        id: sourcePanel
                        objectName: "standaloneSourcePanel"
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        width: win.drawerWidth
                        opacity: Math.max(0, Math.min(1, win.queueProgress))
                        enabled: win.queueOpen && !playlistDialog.opened
                        showSearch: !player.idle
                        live: player.live
                        onCloseRequested: win.closeQueue()
                    }
                }
            }
        }
    }
}
