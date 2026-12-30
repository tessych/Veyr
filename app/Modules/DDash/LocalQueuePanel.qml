import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.DDash.Media

DSmoothRectangle {
    id: root
    signal closeRequested()
    implicitWidth: 420
    implicitHeight: 520
    color: Theme.cardSurface
    radius: Theme.cornerRadiusL
    clip: true
    property bool canAction: LocalQueueService.canMutate
    property bool showSearch: true
    property bool live: true
    readonly property bool stackQueueActions: tracks.width - queueBar.width < Theme.veyrPx(500)
    readonly property int queueRowHeight: stackQueueActions ? Theme.veyrPx(112) : 92
    readonly property bool narrow: width < 430
    property var pendingRename: null
    function resolveSelection() {
        const options = LocalQueueService.playlists;
        const r = pendingRename;
        if (r && LocalQueueService.playlistRevision > r.revision) {
            if (options.includes(r.to) && !options.includes(r.from)) {
                saved.currentValue = r.to;
                if (renameName.text.trim() === r.to) renameName.text = "";
            }
            pendingRename = null;
        } else if (r && (!LocalQueueService.ready || LocalQueueService.snapshot.ackRequestId === r.request)) {
            pendingRename = null;
        }
        if (!options.includes(saved.currentValue)) saved.currentValue = options[0] || "";
    }
    Connections {
        target: LocalQueueService
        function onSnapshotChanged() { Qt.callLater(root.resolveSelection); }
    }
    function confirmQueueChange(action, selectedName) {
        queueConfirm.action = action;
        queueConfirm.selectedName = selectedName;
        queueConfirm.revision = LocalQueueService.queueRevision;
        queueConfirm.playlistRevision = LocalQueueService.playlistRevision;
        queueConfirm.count = LocalQueueService.queue.length;
        queueConfirm.open();
    }
    // Keep a warm viewport through quick drawer toggles, release delegate work
    // only after it has stayed hidden. Avoid rebuilding rows mid-animation.
    property bool queueModelActive: true
    readonly property bool displayActive: visible && live
    onDisplayActiveChanged: {
        if (displayActive) {
            releaseQueueModel.stop();
            queueModelActive = true;
        } else {
            releaseQueueModel.restart();
        }
    }
    Component.onCompleted: if (!displayActive) releaseQueueModel.start()
    Timer {
        id: releaseQueueModel
        interval: 2500
        onTriggered: if (!root.displayActive) root.queueModelActive = false
    }
    // One scrollbar scope at a time: a pressed thumb wins, then active scrolling,
    // then the inner viewport under the pointer; otherwise the whole drawer.
    readonly property int scrollScope: {
        if (drawerBar.pressed) return 0;
        if (queueBar.pressed) return 2;
        if (discover.collectionPressed) return 1;
        if (favoritesPanel.scrollPressed) return 3;
        if (savedBar.pressed) return 4;
        if (queueBar.scrollable && tracks.moving) return 2;
        if (discover.collectionMoving) return 1;
        if (favoritesPanel.scrollMoving) return 3;
        if (savedBar.scrollable && savedTracks.moving) return 4;
        if (queueBar.scrollable && (queueHover.hovered || queueBar.hovered)) return 2;
        if (discover.collectionHovered) return 1;
        if (favoritesPanel.scrollHovered) return 3;
        if (savedBar.scrollable && (savedHover.hovered || savedBar.hovered)) return 4;
        if (drawerScroll.moving) return 0;
        return 0;
    }
    function focusEntry() {
        if (showSearch && LocalQueueService.ready)
            discover.focusEntry();
        else
            queueClose.forceActiveFocus();
    }
    function moveTrack(from, to, revision = LocalQueueService.queueRevision) {
        const finalIndex = Math.max(0, Math.min(LocalQueueService.queue.length - 1, to));
        if (canAction && from >= 0 && from !== finalIndex)
            LocalQueueService.send("move", {from: from, to: finalIndex, queueRevision: revision});
    }
    Material.theme: Theme.isLightMode ? Material.Light : Material.Dark
    Material.accent: MediaAccentService.accent
    Material.background: Theme.surfaceContainer
    Material.foreground: Theme.onSurface

    Flickable {
        id: drawerScroll
        objectName: "localQueueDrawerScroll"
        anchors.fill: parent
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: panelContent.height + Theme.spacingM * 2
        HoverHandler { id: drawerHover }
        ScrollBar.vertical: StandaloneScrollbar {
            id: drawerBar
            // Keep the thumb attached to the panel edge across live width changes.
            anchors.right: drawerScroll.right
            anchors.top: drawerScroll.top
            anchors.bottom: drawerScroll.bottom
            objectName: "drawerOuterScrollbar"
            allowed: root.scrollScope === 0
            scopeActive: drawerHover.hovered
        }

        ColumnLayout {
        id: panelContent
        x: Theme.spacingM
        y: Theme.spacingM
        width: Math.max(1, drawerScroll.width - Theme.spacingM * 2)
        height: implicitHeight
        spacing: Theme.spacingM

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: I18n.veyr("Очередь и музыка")
                color: Theme.onSurface
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeLarge
                font.bold: true
            }
            Label { text: LocalQueueService.queue.length + " / 200"; color: Theme.onSurfaceVariant }
            DButton {
                objectName: "veyrDrawerLanguageToggle"
                text: I18n.veyrLanguage.toUpperCase()
                variant: "text"
                tooltipText: I18n.veyrLanguage === "ru" ? "Switch to English" : "Переключить на русский"
                Accessible.name: tooltipText
                onClicked: I18n.toggleVeyrLanguage()
            }
            DIconButton {
                id: queueClose
                iconName: "right_panel_close"
                variant: "tonal"
                containerColor: MediaAccentService.accentContainer
                contentColor: MediaAccentService.onAccentContainer
                tooltipText: I18n.veyr("Свернуть очередь")
                onClicked: root.closeRequested()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: !LocalQueueService.ready
            Label {
                Layout.fillWidth: true
                text: LocalQueueService.closing ? I18n.veyr("Завершение работы…") : LocalQueueService.starting ? I18n.veyr("Подключение локального проигрывателя…") : I18n.veyr("Локальный проигрыватель недоступен")
                color: Theme.onSurfaceVariant
                wrapMode: Text.Wrap
            }
            DButton {
                text: I18n.veyr("Повторить")
                iconName: "refresh"
                variant: "tonal"
                enabled: LocalQueueService.canRestart
                onClicked: LocalQueueService.restart()
            }
        }

        Label {
            Layout.fillWidth: true
            visible: LocalQueueService.storageWarning !== ""
            textFormat: Text.PlainText
            text: LocalQueueService.storageWarning
            color: Theme.warning
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fontSizeSmall
        }
        LocalMusicSearch {
            viewportHeight: root.height
            live: root.live
            id: discover
            objectName: "drawerMusicSearch"
            Layout.fillWidth: true
            visible: root.showSearch
            enabled: visible
            collectionBarAllowed: root.scrollScope === 1
        }

        RowLayout {
            Layout.fillWidth: true
            visible: !root.showSearch && (LocalQueueService.busy || LocalQueueService.mutationPending || LocalQueueService.openingTrack || LocalQueueService.status !== "")
            BusyIndicator { running: root.displayActive && (LocalQueueService.busy || LocalQueueService.mutationPending || LocalQueueService.openingTrack); visible: LocalQueueService.busy || LocalQueueService.mutationPending || LocalQueueService.openingTrack; Layout.preferredWidth: 24; Layout.preferredHeight: 24 }
            Label {
                Layout.fillWidth: true
                color: Theme.onSurfaceVariant
                textFormat: Text.PlainText
                text: LocalQueueService.openingTrack ? (LocalQueueService.openingTrackTitle ? I18n.veyr("Открываем: ") + LocalQueueService.openingTrackTitle : I18n.veyr("Открываем трек…")) : LocalQueueService.committing ? I18n.veyr("Применение изменений…") : LocalQueueService.status || (LocalQueueService.mutationPending ? I18n.veyr("Выполнение команды…") : "")
                wrapMode: Text.Wrap
            }
            DIconButton {
                iconName: "close"
                visible: LocalQueueService.ready && LocalQueueService.resolving && !LocalQueueService.committing
                tooltipText: I18n.veyr("Отменить поиск или импорт")
                onClicked: LocalQueueService.send("cancelResolve")
            }
        }

        DSmoothRectangle {
            Layout.fillWidth: true
            implicitHeight: queueContent.implicitHeight + Theme.spacingM * 2
            radius: Theme.cornerRadiusL
            color: Theme.surfaceContainerHigh
            ColumnLayout {
                id: queueContent
                anchors.fill: parent
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS
            Label {
                Layout.fillWidth: true
                text: LocalQueueService.sourceName || I18n.veyr("Локальная очередь")
                textFormat: Text.PlainText
                color: Theme.onSurface
                font.bold: true
                font.pixelSize: Theme.fontSizeMedium
                elide: Text.ElideRight
            }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacingXS
            Item { Layout.fillWidth: true }
            DIconButton { size: "s"; widthMode: "narrow"; iconName: "skip_previous"; enabled: LocalQueueService.ready && LocalQueueService.position > 0; tooltipText: I18n.veyr("Предыдущий"); onClicked: LocalQueueService.send("prev") }
            DIconButton {
                size: "s"; widthMode: "narrow"
                iconName: LocalQueueService.idle || LocalQueueService.paused ? "play_arrow" : "pause"
                variant: "tonal"
                containerColor: MediaAccentService.accentContainer
                contentColor: MediaAccentService.onAccentContainer
                enabled: LocalQueueService.ready && LocalQueueService.queue.length > 0
                tooltipText: I18n.veyr("Воспроизведение / пауза")
                onClicked: LocalQueueService.send("toggle")
            }
            DIconButton { size: "s"; widthMode: "narrow"; iconName: "skip_next"; enabled: LocalQueueService.ready && LocalQueueService.queue.length > 0; tooltipText: I18n.veyr("Следующий"); onClicked: LocalQueueService.send("next") }
            DIconButton { size: "s"; widthMode: "narrow"; iconName: "stop"; objectName: "queueStopButton"; enabled: LocalQueueService.ready && (!LocalQueueService.idle || LocalQueueService.openingTrack); tooltipText: I18n.veyr("Остановить"); onClicked: LocalQueueService.send("stop") }
            DIconButton { size: "s"; widthMode: "narrow"; iconName: "delete_sweep"; enabled: root.canAction && LocalQueueService.queue.length > 0; tooltipText: I18n.veyr("Очистить очередь"); onClicked: root.confirmQueueChange("clear", "") }
            Item { Layout.fillWidth: true }
        }

        RowLayout {
            Layout.fillWidth: true
            DIconButton {
                iconName: LocalQueueService.loopMode === "song" ? "repeat_one" : "repeat"
                variant: LocalQueueService.loopMode === "off" ? "standard" : "tonal"
                containerColor: MediaAccentService.accentContainer
                contentColor: MediaAccentService.onAccentContainer
                enabled: root.canAction
                tooltipText: I18n.veyr("Повтор: переключить режим")
                onClicked: LocalQueueService.send("repeat")
            }
            Label {
                Layout.fillWidth: true
                text: LocalQueueService.loopMode === "song" ? I18n.veyr("Повтор одного трека") :
                    LocalQueueService.loopMode === "queue" ? I18n.veyr("Повтор плейлиста") : I18n.veyr("Повтор выключен")
                color: LocalQueueService.loopMode === "off" ? Theme.onSurfaceVariant : MediaAccentService.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
            }
        }

        ListView {
            id: tracks
            objectName: "localQueueTracks"
            Layout.fillWidth: true
            visible: count > 0
            Layout.preferredHeight: count > 0 ? Math.min(Math.max(180, Math.min(720, root.height * 0.38)), count * (root.queueRowHeight + spacing)) : 0
            clip: true
            model: root.queueModelActive ? LocalQueueService.queue : []
            currentIndex: LocalQueueService.position
            spacing: Theme.spacingXS
            property int dragFrom: -1
            property int dragTo: -1
            property real dragY: 0
            property int dragRevision: -1
            property bool dragMoved: false
            onModelChanged: {
                dragFrom = -1;
                dragTo = -1;
                dragRevision = -1;
                dragMoved = false;
            }
            function endDrag() {
                dragFrom = -1;
                dragTo = -1;
                dragRevision = -1;
                dragMoved = false;
                if (currentIndex >= 0)
                    positionViewAtIndex(currentIndex, ListView.Contain);
            }
            function updateDragTarget(y) {
                dragY = y;
                dragTo = Math.max(0, Math.min(count - 1, Math.floor((contentY - originY + y) / (root.queueRowHeight + spacing))));
            }
            Timer {
                interval: 35
                repeat: true
                running: root.live && tracks.dragFrom >= 0 && tracks.dragMoved && (tracks.dragY < 26 || tracks.dragY > tracks.height - 26)
                onTriggered: {
                    let delta = tracks.dragY < 26 ? -10 : tracks.dragY > tracks.height - 26 ? 10 : 0;
                    if (delta) {
                        tracks.contentY = Math.max(tracks.originY, Math.min(tracks.originY + Math.max(0, tracks.contentHeight - tracks.height), tracks.contentY + delta));
                        tracks.updateDragTarget(tracks.dragY);
                    }
                }
            }
            HoverHandler { id: queueHover }
            ScrollBar.vertical: StandaloneScrollbar {
                id: queueBar
                objectName: "drawerQueueScrollbar"
                allowed: root.scrollScope === 2
                scopeActive: queueHover.hovered
            }
            onCurrentIndexChanged: if (currentIndex >= 0 && dragFrom < 0) positionViewAtIndex(currentIndex, ListView.Contain)

            delegate: DSmoothRectangle {
                required property var modelData
                required property int index
                width: Math.max(1, tracks.width - queueBar.width)
                height: root.queueRowHeight
                id: queueRow
                radius: Theme.cornerRadiusM
                opacity: tracks.dragFrom === index ? 0.6 : 1
                ToolTip.visible: rowHover.hovered && rowTitle.truncated
                ToolTip.delay: 700
                ToolTip.text: (modelData.title || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                HoverHandler { id: rowHover }
                border.width: tracks.dragFrom >= 0 && tracks.dragTo === index ? 2 : 0
                border.color: MediaAccentService.accent
                color: index === LocalQueueService.position ? MediaAccentService.accentContainer : Theme.chipSurface
                Behavior on color {
                    enabled: root.displayActive && !Theme.reduceMotion
                    ColorAnimation {
                        duration: Theme.expressiveDurations.expressiveEffects
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.expressiveCurves.expressiveEffects
                    }
                }
                GridLayout {
                    columns: root.stackQueueActions ? 3 : 4
                    anchors.fill: parent
                    anchors.margins: Theme.spacingS
                    columnSpacing: Theme.spacingXS
                    rowSpacing: 0
                    DIconButton {
                        id: dragHandle
                        objectName: "localQueueDragHandle" + index
                        iconName: "drag_indicator"
                        size: "s"
                        widthMode: "narrow"
                        enabled: root.canAction && tracks.count > 1
                        tooltipText: I18n.veyr("Перетащить трек; ↑/↓ — переместить")
                        Accessible.name: I18n.veyr("Переместить трек ") + modelData.title
                        Keys.onUpPressed: event => {
                            root.moveTrack(index, index - 1);
                            event.accepted = true;
                        }
                        Keys.onDownPressed: event => {
                            root.moveTrack(index, index + 1);
                            event.accepted = true;
                        }
                        MouseArea {
                            id: handleArea
                            anchors.fill: parent
                            enabled: dragHandle.enabled
                            acceptedButtons: Qt.LeftButton
                            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                            preventStealing: true
                            onPressed: mouse => {
                                dragHandle.forceActiveFocus();
                                tracks.dragFrom = index;
                                tracks.dragRevision = LocalQueueService.queueRevision;
                                tracks.dragMoved = false;
                                tracks.updateDragTarget(mapToItem(tracks, mouse.x, mouse.y).y);
                            }
                            onPositionChanged: mouse => {
                                if (pressed) {
                                    tracks.dragMoved = true;
                                    tracks.updateDragTarget(mapToItem(tracks, mouse.x, mouse.y).y);
                                }
                            }
                            onReleased: mouse => {
                                if (tracks.dragFrom >= 0 && tracks.dragMoved)
                                    root.moveTrack(tracks.dragFrom, tracks.dragTo, tracks.dragRevision);
                                tracks.endDrag();
                            }
                            onCanceled: tracks.endDrag()
                        }
                    }
                    SafeThumbnail {
                        id: thumbnail
                        width: 38; height: 38
                        Layout.preferredHeight: 38; Layout.preferredWidth: 38
                        Layout.alignment: Qt.AlignVCenter
                        artworkActive: root.live && root.visible
                        artworkSource: /^https:\/\/(?:[a-z0-9-]+\.)*(?:ytimg\.com|sndcdn\.com)(?:[/?#]|$)/i.test(modelData.thumbnail || "") ? modelData.thumbnail : ""
                        sourceSize: Qt.size(76, 76) // 2x the 38px queue artwork
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        visible: status === Image.Ready
                    }
                    Label {
                        visible: thumbnail.status !== Image.Ready
                        text: String(index + 1).padStart(2, "0")
                        color: Theme.onSurfaceVariant
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label {
                            id: rowTitle
                            Layout.fillWidth: true
                            text: modelData.title
                            textFormat: Text.PlainText
                            color: index === LocalQueueService.position ? MediaAccentService.onAccentContainer : Theme.onSurface
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSizeMedium
                            font.bold: index === LocalQueueService.position
                            maximumLineCount: 2
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: [modelData.artist, modelData.source,
                                   modelData.duration > 0 ? Math.floor(modelData.duration/60) + ":" + String(Math.floor(modelData.duration%60)).padStart(2,"0") : ""].filter(Boolean).join(" · ")
                            color: index === LocalQueueService.position ? MediaAccentService.onAccentContainer : Theme.onSurfaceVariant
                            elide: Text.ElideRight
                            visible: text.length > 0
                            font.pixelSize: Theme.fontSizeSmall
                        }
                    }
                    GridLayout {
                        Layout.columnSpan: root.stackQueueActions ? 3 : 1
                        Layout.alignment: Qt.AlignHCenter
                        columns: 5
                        rowSpacing: 0
                        columnSpacing: 0
                    DIconButton {
                        iconName: modelData.offline ? "offline_pin" : "download"
                        size: "s"; widthMode: "narrow"; enabled: root.canAction
                        tooltipText: modelData.offline ? "Удалить копию из кэша" : "Скачать в кэш"
                        onClicked: LocalQueueService.send("offlineCopies", {source:"queue", index, queueRevision:LocalQueueService.queueRevision})
                    }
                    TrackFavoriteButton { objectName: "queueTrackFavorite" + index; track: modelData; trackSource: "queue"; trackIndex: index }
                    TrackPlaylistButton { objectName: "queueTrackPlaylist" + index; track: modelData; trackSource: "queue"; trackIndex: index }
                    DIconButton { iconName: "play_arrow"; size: "s"; widthMode: "narrow"; tooltipText: I18n.veyr("Воспроизвести"); enabled: root.canAction; onClicked: LocalQueueService.send("playIndex", {index, queueRevision: LocalQueueService.queueRevision}) }
                    DIconButton { iconName: "close"; size: "s"; widthMode: "narrow"; tooltipText: I18n.veyr("Убрать трек"); enabled: root.canAction && (index !== LocalQueueService.position || LocalQueueService.idle); onClicked: LocalQueueService.send("remove", {index, queueRevision: LocalQueueService.queueRevision}) }
                    }
                }
            }

        }

            // Empty state is layout content, not a delegate inside the clipped
            // ListView. Its height follows the actual icon, wrapping text,
            // language and adaptive scale rather than a fixed 108px viewport.
            ColumnLayout {
                id: emptyQueue
                objectName: "emptyQueueState"
                Layout.fillWidth: true
                Layout.topMargin: Theme.spacingS
                Layout.bottomMargin: Theme.spacingS
                spacing: Theme.spacingS
                visible: tracks.count === 0
                DIconButton {
                    objectName: "emptyQueueAddButton"
                    Layout.alignment: Qt.AlignHCenter
                    iconName: "queue_music"
                    size: "m"
                    variant: "tonal"
                    containerColor: MediaAccentService.accentContainer
                    contentColor: MediaAccentService.onAccentContainer
                    onClicked: { if (root.showSearch) discover.focusEntry(); else root.closeRequested() }
                    tooltipText: I18n.veyr("Добавить музыку")
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: I18n.veyr("Очередь пока пуста")
                    color: Theme.onSurface
                    font.bold: true
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: root.showSearch ? I18n.veyr("Найди трек или вставь ссылку") : I18n.veyr("Найди трек на главном экране")
                    color: Theme.onSurfaceVariant
                    font.pixelSize: Theme.fontSizeSmall
                }
            }
            }
        }

        LocalFavoritesPanel {
            id: favoritesPanel
            Layout.fillWidth: true
            barAllowed: root.scrollScope === 3
        }

        DSmoothRectangle {
            Layout.fillWidth: true
            implicitHeight: savedContent.implicitHeight + Theme.spacingM * 2
            radius: Theme.cornerRadiusL
            color: Theme.surfaceContainerHigh
            ColumnLayout {
                id: savedContent
                anchors.fill: parent
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS

        Label { text: I18n.veyr("Плейлисты"); color: Theme.onSurface; font.pixelSize: Theme.fontSizeMedium; font.bold: true }

        RowLayout {
            Layout.fillWidth: true
            DTextField {
                id: playlistName
                Layout.fillWidth: true
                placeholderText: I18n.veyr("Название")
                maximumLength: 80
                expressive: true
                onAccepted: { if (saveButton.enabled) saveButton.clicked() }
            }
            DIconButton {
                id: saveButton
                iconName: "save"
                variant: "tonal"
                containerColor: MediaAccentService.accentContainer
                contentColor: MediaAccentService.onAccentContainer
                enabled: root.canAction && LocalQueueService.queue.length > 0 && playlistName.text.trim().length > 0
                tooltipText: I18n.veyr("Сохранить очередь как плейлист")
                onClicked: LocalQueueService.send("savePlaylist", {name: playlistName.text})
            }
        }
        RowLayout {
            Layout.fillWidth: true
            DDropdown {
                id: saved
                Layout.fillWidth: true
                options: LocalQueueService.playlists
                currentValue: ""
                onOptionsChanged: Qt.callLater(root.resolveSelection)
                Component.onCompleted: currentValue = options[0] || ""
                emptyText: I18n.veyr("Нет плейлистов")
                showLabel: true
                dropdownWidth: width
                triggerRadius: Theme.cornerRadiusL
                triggerHeight: Theme.buttonHeightM
                backgroundColor: Theme.chipSurface
                focusedBorderColor: MediaAccentService.focusRing
                enabled: root.canAction && options.length > 0
                visible: options.length > 0
                onValueChanged: value => currentValue = value
            }
            Label {
                Layout.fillWidth: true
                text: I18n.veyr("Нет сохранённых плейлистов")
                visible: saved.options.length === 0
                color: Theme.onSurfaceVariant
                font.pixelSize: Theme.fontSizeSmall
                elide: Text.ElideRight
            }
            DButton {
                text: I18n.veyr("Включить")
                iconName: "play_arrow"
                Accessible.description: I18n.veyr("Воспроизвести плейлист вместо текущей очереди")
                variant: "tonal"
                backgroundColor: MediaAccentService.accentContainer
                textColor: MediaAccentService.onAccentContainer
                enabled: root.canAction && saved.currentValue !== ""
                onClicked: {
                    if (LocalQueueService.queue.length) root.confirmQueueChange("replace", saved.currentValue);
                    else LocalQueueService.send("loadPlaylist", {name: saved.currentValue, playlistRevision: LocalQueueService.playlistRevision, queueRevision: LocalQueueService.queueRevision});
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: saved.currentValue !== ""
            DTextField {
                id: renameName
                Layout.fillWidth: true
                placeholderText: I18n.veyr("Новое название")
                maximumLength: 80
                expressive: true
            }
            DIconButton {
                size: "s"; widthMode: "narrow"
                iconName: "edit"
                tooltipText: I18n.veyr("Переименовать")
                enabled: root.canAction && renameName.text.trim() !== "" && renameName.text.trim() !== saved.currentValue
                onClicked: {
                    const from = saved.currentValue, to = renameName.text.trim(), revision = LocalQueueService.playlistRevision;
                    if (LocalQueueService.send("renamePlaylist", {name: from, newName: to, playlistRevision: revision}))
                        root.pendingRename = {from, to, revision, request: LocalQueueService.pendingRequestId};
                }
            }
            DIconButton {
                size: "s"; widthMode: "narrow"
                iconName: "delete"
                tooltipText: I18n.veyr("Удалить плейлист")
                enabled: root.canAction
                onClicked: { removeConfirm.name = saved.currentValue; removeConfirm.revision = LocalQueueService.playlistRevision; removeConfirm.open(); }
            }
        }
        Dialog {
            id: queueConfirm
            objectName: "confirmQueueChange"
            implicitWidth: 320
            width: Math.min(320, Math.max(1, root.width - Theme.spacingM * 2))
            parent: root
            anchors.centerIn: parent
            modal: true
            property string action: ""
            property string selectedName: ""
            property int revision: -1
            property int playlistRevision: -1
            property int count: 0
            title: action === "clear" ? I18n.veyr("Очистить очередь?") : I18n.veyr("Заменить очередь?")
            standardButtons: Dialog.Yes | Dialog.No
            onOpened: { standardButton(Dialog.Yes).text = I18n.veyr("Да"); standardButton(Dialog.No).text = I18n.veyr("Нет"); }
            onAccepted: {
                if (!root.canAction || revision !== LocalQueueService.queueRevision) return;
                if (action === "clear") LocalQueueService.send("clear", {queueRevision: revision});
                else if (playlistRevision === LocalQueueService.playlistRevision)
                    LocalQueueService.send("loadPlaylist", {name: selectedName, playlistRevision, queueRevision: revision});
            }
            contentItem: Label {
                textFormat: Text.PlainText
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                // Do not lay out wrapped text while the hidden drawer is still unsized.
                text: !queueConfirm.visible ? "" : queueConfirm.action === "clear" ? I18n.veyr("Удалить все треки из очереди (") + queueConfirm.count + I18n.veyr(") и остановить воспроизведение? Сохранённые плейлисты останутся.") :
                    I18n.veyr("Вместо текущих треков (") + queueConfirm.count + I18n.veyr(") начать воспроизведение плейлиста «") + queueConfirm.selectedName + I18n.veyr("»? Чтобы добавить без замены, выбери «В очередь».")
            }
        }
        Dialog {
            id: removeConfirm
            implicitWidth: 320
            width: Math.min(320, Math.max(1, root.width - Theme.spacingM * 2))
            property string name: ""
            property int revision: -1
            parent: root
            anchors.centerIn: parent
            modal: true
            title: I18n.veyr("Удалить плейлист?")
            standardButtons: Dialog.Yes | Dialog.No
            onOpened: { standardButton(Dialog.Yes).text = I18n.veyr("Да"); standardButton(Dialog.No).text = I18n.veyr("Нет"); }
            onAccepted: LocalQueueService.send("deletePlaylist", {name, playlistRevision: revision})
            contentItem: Label { text: removeConfirm.name; textFormat: Text.PlainText; wrapMode: Text.WrapAtWordBoundaryOrAnywhere }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: saved.currentValue !== ""
            DIconButton {
                iconName: "download"
                enabled: root.canAction
                tooltipText: "Скачать плейлист в кэш"
                onClicked: LocalQueueService.send("offlineCopies", {source:"playlist", name:saved.currentValue, playlistRevision:LocalQueueService.playlistRevision})
            }
            DButton {
                Layout.fillWidth: true
                text: I18n.veyr("В очередь")
                iconName: "add"
                enabled: root.canAction
                variant: "tonal"
                onClicked: LocalQueueService.send("loadPlaylist", {name: saved.currentValue, append: true, playlistRevision: LocalQueueService.playlistRevision})
            }
            DButton {
                Layout.fillWidth: true
                text: savedTracks.expanded ? I18n.veyr("Скрыть треки") : I18n.veyr("Треки")
                iconName: savedTracks.expanded ? "expand_less" : "expand_more"
                variant: "tonal"
                onClicked: savedTracks.expanded = !savedTracks.expanded
            }
        }
        ListView {
            id: savedTracks
            property bool expanded: false
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(260, count * 58)
            visible: expanded && count > 0
            model: root.displayActive && expanded ? (LocalQueueService.savedPlaylists[saved.currentValue] || []) : []
            clip: true
            reuseItems: true
            boundsBehavior: Flickable.StopAtBounds
            HoverHandler { id: savedHover }
            ScrollBar.vertical: StandaloneScrollbar {
                id: savedBar
                allowed: root.scrollScope === 4
                scopeActive: savedHover.hovered
            }
            delegate: RowLayout {
                required property var modelData
                required property int index
                width: Math.max(1, ListView.view.width - savedBar.width)
                height: 58
                Label {
                    Layout.fillWidth: true
                    text: modelData.title || I18n.veyr("Без названия")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    maximumLineCount: 2
                    color: Theme.onSurface
                }
                DIconButton {
                    iconName: modelData.offline ? "offline_pin" : "download"
                    size: "s"; widthMode: "narrow"; enabled: root.canAction
                    tooltipText: modelData.offline ? "Удалить копию из кэша" : "Скачать в кэш"
                    onClicked: LocalQueueService.send("offlineCopies", {source:"playlist", name:saved.currentValue, index, playlistRevision:LocalQueueService.playlistRevision})
                }
                DIconButton {
                    size: "s"; widthMode: "narrow"
                    iconName: "close"
                    tooltipText: I18n.veyr("Удалить из плейлиста")
                    enabled: root.canAction
                    onClicked: LocalQueueService.send("removePlaylistTrack", {name: saved.currentValue, index, playlistRevision: LocalQueueService.playlistRevision})
                }
            }
        }
            }
        }

        LibraryBackupPanel { Layout.fillWidth: true }
        ExperimentalPanel { Layout.fillWidth: true }
    }
    }
}
