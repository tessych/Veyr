import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import qs.Common
import qs.Services
import qs.DCommon.Widgets

ColumnLayout {
    id: root
    property bool central: false
    property bool compact: false
    property bool live: true
    property real viewportHeight: 600
    property bool collectionBarAllowed: true
    readonly property bool collectionScrollable: visible && collectionScrollbar.scrollable
    readonly property bool collectionHovered: collectionScrollable && (collectionHover.hovered || collectionScrollbar.hovered)
    readonly property bool collectionMoving: collectionScrollable && (collectionList.moving || collectionList.flicking)
    readonly property bool collectionPressed: collectionScrollbar.pressed
    readonly property bool collectionScrollRequested: collectionHovered || collectionMoving || collectionPressed
    readonly property bool canAction: LocalQueueService.canMutate
    readonly property var collection: LocalQueueService.searchCollection
    readonly property bool hasCollection: !!collection
    readonly property bool collectionQueued: hasCollection && LocalQueueService.searchCollectionHidden && !LocalQueueService.showAcceptedCollection
    readonly property string namePrefix: root.central ? "central" : "drawer"
    readonly property string provider: LocalQueueService.draftProvider === 1 ? "soundcloud" : "youtube"
    spacing: Theme.spacingM

    Material.theme: Theme.isLightMode ? Material.Light : Material.Dark
    Material.accent: MediaAccentService.accent
    Material.background: Theme.surfaceContainer
    Material.foreground: Theme.onSurface

    function safeCover(value) {
        return /^https:\/\/(?:[a-z0-9-]+\.)*(?:ytimg\.com|sndcdn\.com)(?:[/?#]|$)|^https:\/\/img\.youtube\.com(?:[/?#]|$)/i.test(value || "") ? value : "";
    }
    function countLabel() {
        if (!collection) return "";
        const shown = collection.count ?? LocalQueueService.searchResults.length;
        const total = collection.totalCount;
        let label = total != null && total > shown ? shown + I18n.veyr(" из ") + total + I18n.veyr(" треков") : shown + I18n.veyr(" треков");
        if (collection.truncated) label += I18n.veyr(" · показано не более 200");
        if (collection.skipped > 0) label += I18n.veyr(" · недоступно: ") + collection.skipped;
        return label;
    }
    function focusEntry() { if (LocalQueueService.ready) address.forceActiveFocus(); }
    function submit() {
        if (!canAction || !LocalQueueService.draftQuery.trim())
            return;
        LocalQueueService.send("search", {input: LocalQueueService.draftQuery, provider});
    }

    DIcon {
        Layout.alignment: Qt.AlignHCenter
        visible: root.central && !root.compact
        name: "music_note"
        size: Theme.veyrPx(44)
        color: MediaAccentService.accent
    }
    Label {
        Layout.fillWidth: true
        visible: root.central
        horizontalAlignment: Text.AlignHCenter
        text: I18n.veyr("Найти музыку")
        color: Theme.onSurface
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSizeXXLarge
        font.bold: true
    }
    Label {
        Layout.fillWidth: true
        visible: root.central && !root.compact
        horizontalAlignment: Text.AlignHCenter
        text: I18n.veyr("Найди трек или вставь ссылку. Затем выбери, что воспроизвести или добавить.")
        color: Theme.onSurfaceVariant
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSizeMedium
        wrapMode: Text.WordWrap
    }

    RowLayout {
        Layout.fillWidth: true
        visible: root.central && !LocalQueueService.ready
        Label {
            Layout.fillWidth: true
            color: Theme.onSurfaceVariant
            text: LocalQueueService.closing ? I18n.veyr("Завершение работы…") : LocalQueueService.starting ? I18n.veyr("Подключение локального проигрывателя…") : I18n.veyr("Локальный проигрыватель недоступен")
            wrapMode: Text.Wrap
        }
        DButton {
            text: I18n.veyr("Повторить")
            iconName: "refresh"
            enabled: LocalQueueService.canRestart
            onClicked: LocalQueueService.restart()
        }
    }

    Label {
        Layout.fillWidth: true
        visible: root.central && LocalQueueService.storageWarning !== ""
        text: LocalQueueService.storageWarning
        wrapMode: Text.Wrap
        color: Theme.warning
        font.pixelSize: Theme.fontSizeSmall
    }

    DSmoothRectangle {
        Layout.fillWidth: true
        implicitHeight: form.implicitHeight + Theme.spacingM * 2
        radius: Theme.cornerRadiusL
        color: Theme.surfaceContainerHigh
        ColumnLayout {
            id: form
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            spacing: Theme.spacingS
            Label {
                Layout.fillWidth: true
                visible: !root.central
                text: I18n.veyr("Найти музыку")
                color: Theme.onSurface
                font.bold: true
                font.pixelSize: Theme.fontSizeMedium
            }
            DTextField {
                id: address
                objectName: root.central ? "centralSearchAddress" : "drawerSearchAddress"
                Layout.fillWidth: true
                placeholderText: I18n.veyr("Ссылка или название трека")
                maximumLength: 2000
                text: LocalQueueService.draftQuery
                onTextEdited: if (activeFocus || inputFocused) LocalQueueService.draftQuery = text
                onCleared: LocalQueueService.draftQuery = ""
                Connections {
                    target: LocalQueueService
                    function onDraftQueryChanged() {
                        if (address.text !== LocalQueueService.draftQuery)
                            address.text = LocalQueueService.draftQuery;
                    }
                }
                leftIconName: "search"
                showClearButton: true
                expressive: true
                focusedBorderColor: MediaAccentService.focusRing
                enabled: LocalQueueService.ready
                onAccepted: root.submit()
            }
            GridLayout {
                Layout.fillWidth: true
                columns: width >= Theme.veyrPx(320) ? 2 : 1
                DButtonGroup {
                    objectName: root.central ? "centralSearchProvider" : "drawerSearchProvider"
                    Layout.fillWidth: true
                    fillWidth: true
                    size: root.central && !root.compact ? "medium" : "small"
                    currentIndex: LocalQueueService.draftProvider
                    enabled: root.canAction
                    checkEnabled: false
                    selectedColor: MediaAccentService.accentContainer
                    selectedContentColor: MediaAccentService.onAccentContainer
                    unselectedColor: Theme.chipSurface
                    unselectedContentColor: Theme.onSurfaceVariant
                    focusRingColor: MediaAccentService.focusRing
                    model: ["YouTube", "SoundCloud"]
                    onSelectionChanged: (index, selected) => { if (selected) LocalQueueService.draftProvider = index }
                }
                DButton {
                    objectName: root.central ? "centralSearchSubmit" : "drawerSearchSubmit"
                    Layout.fillWidth: parent.columns === 1
                    text: I18n.veyr("Найти")
                    iconName: "search"
                    variant: "filled"
                    enableScaleAnimation: true
                    backgroundColor: MediaAccentService.accent
                    textColor: MediaAccentService.onAccent
                    enabled: root.canAction && LocalQueueService.draftQuery.trim().length > 0
                    onClicked: root.submit()
                }
            }

        }
    }

    RowLayout {
        Layout.fillWidth: true
        visible: LocalQueueService.busy || LocalQueueService.mutationPending || LocalQueueService.openingTrack || LocalQueueService.status !== ""
        BusyIndicator { running: root.live && root.visible && (LocalQueueService.busy || LocalQueueService.mutationPending || LocalQueueService.openingTrack); visible: LocalQueueService.busy || LocalQueueService.mutationPending || LocalQueueService.openingTrack; Layout.preferredWidth: 24; Layout.preferredHeight: 24 }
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
        objectName: root.namePrefix + "CollectionHeader"
        Layout.fillWidth: true
        visible: root.hasCollection && !root.collectionQueued
        implicitHeight: collectionBody.implicitHeight + Theme.spacingM * 2
        color: Theme.surfaceContainerHigh
        radius: Theme.cornerRadiusL
        ColumnLayout {
            id: collectionBody
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            spacing: Theme.spacingS
            RowLayout {
                Layout.fillWidth: true
                DSmoothRectangle {
                    Layout.preferredWidth: Theme.veyrPx(root.central ? 88 : 64)
                    Layout.preferredHeight: Layout.preferredWidth
                    Layout.alignment: Qt.AlignTop
                    radius: Theme.cornerRadiusL
                    color: Theme.chipSurface
                    clip: true
                    DIcon {
                        anchors.centerIn: parent
                        name: "queue_music"
                        size: 36
                        color: MediaAccentService.accent
                        visible: playlistArt.status !== Image.Ready
                    }
                    SafeThumbnail {
                        id: playlistArt
                        objectName: root.namePrefix + "CollectionCover"
                        anchors.fill: parent
                        artworkActive: root.live && root.visible
                        artworkSource: root.safeCover(root.collection?.thumbnail)
                        sourceSize: Qt.size(Theme.veyrPx(176), Theme.veyrPx(176))
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        visible: status === Image.Ready
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingXXS
                    Label {
                        Layout.fillWidth: true
                        text: I18n.veyr("Плейлист")
                        color: MediaAccentService.accent
                        font.pixelSize: Theme.fontSizeSmall
                        font.bold: true
                    }
                    Label {
                        objectName: root.namePrefix + "CollectionTitle"
                        Layout.fillWidth: true
                        text: root.collection?.title || I18n.veyr("Плейлист")
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.onSurface
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeLarge
                        font.bold: true
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.collection?.creator || I18n.veyr("Неизвестный автор")
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.onSurfaceVariant
                    }
                    Label {
                        objectName: root.namePrefix + "CollectionCount"
                        Layout.fillWidth: true
                        text: root.countLabel()
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.onSurfaceVariant
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
                DIconButton {
                    objectName: root.namePrefix + "CollectionCollapse"
                    Layout.alignment: Qt.AlignTop
                    visible: LocalQueueService.searchCollectionHidden && LocalQueueService.showAcceptedCollection
                    iconName: "expand_less"
                    tooltipText: I18n.veyr("Свернуть треки плейлиста")
                    onClicked: LocalQueueService.showAcceptedCollection = false
                }
                DIconButton {
                    Layout.alignment: Qt.AlignTop
                    iconName: "close"
                    tooltipText: I18n.veyr("Скрыть плейлист")
                    enabled: root.canAction
                    onClicked: LocalQueueService.send("clearSearch")
                }
            }
            GridLayout {
                Layout.fillWidth: true
                columns: width >= 460 ? 2 : 1
                rowSpacing: Theme.spacingS
                columnSpacing: Theme.spacingS
                DButton {
                    objectName: root.namePrefix + "CollectionPlay"
                    Layout.fillWidth: true
                    text: I18n.veyr("Воспроизвести плейлист")
                    iconName: "play_arrow"
                    variant: "filled"
                    enableScaleAnimation: true
                    backgroundColor: MediaAccentService.accent
                    textColor: MediaAccentService.onAccent
                    enabled: root.canAction && LocalQueueService.searchResults.length > 0
                    tooltipText: I18n.veyr("Воспроизвести весь плейлист и заменить очередь")
                    onClicked: {
                        if (LocalQueueService.send("selectSearchCollection", {append: false, resultsRevision: LocalQueueService.resultsRevision}))
                            LocalQueueService.showAcceptedCollection = false;
                    }
                }
                DButton {
                    Layout.fillWidth: true
                    text: "Скачать плейлист"
                    iconName: "download"
                    variant: "tonal"
                    enabled: root.canAction && LocalQueueService.searchResults.length > 0
                    onClicked: LocalQueueService.send("offlineCopies", {source:"collection", resultsRevision:LocalQueueService.resultsRevision})
                }
                DButton {
                    objectName: root.namePrefix + "CollectionAdd"
                    Layout.fillWidth: true
                    text: I18n.veyr("Добавить плейлист")
                    iconName: "add"
                    variant: "tonal"
                    backgroundColor: MediaAccentService.accentContainer
                    textColor: MediaAccentService.onAccentContainer
                    enabled: root.canAction && LocalQueueService.searchResults.length > 0
                    tooltipText: I18n.veyr("Добавить все треки плейлиста в очередь")
                    onClicked: {
                        if (LocalQueueService.send("selectSearchCollection", {append: true, resultsRevision: LocalQueueService.resultsRevision}))
                            LocalQueueService.showAcceptedCollection = false;
                    }
                }
            }
        }
    }

    RowLayout {
        objectName: root.namePrefix + "CollectionAlreadyQueued"
        Layout.fillWidth: true
        visible: root.collectionQueued
        DIcon { name: "check_circle"; color: MediaAccentService.accent; size: 20 }
        Label {
            Layout.fillWidth: true
            text: (root.collection?.title || I18n.veyr("Плейлист")) + I18n.veyr(" · все треки уже в очереди")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.onSurfaceVariant
        }
        DIconButton {
            objectName: root.namePrefix + "CollectionReopen"
            iconName: "expand_more"
            tooltipText: I18n.veyr("Показать треки плейлиста")
            onClicked: LocalQueueService.showAcceptedCollection = true
        }
        DIconButton {
            iconName: "close"
            tooltipText: I18n.veyr("Скрыть подборку")
            enabled: root.canAction
            onClicked: LocalQueueService.send("clearSearch")
        }
    }

    RowLayout {
        Layout.fillWidth: true
        visible: !root.collectionQueued && LocalQueueService.searchResults.length > 0
        Label { Layout.fillWidth: true; text: root.hasCollection ? I18n.veyr("Треки плейлиста · ") + LocalQueueService.searchResults.length : I18n.veyr("Результаты поиска"); color: Theme.onSurface; font.bold: true }
        DIconButton { iconName: "close"; visible: !root.hasCollection; tooltipText: I18n.veyr("Скрыть результаты"); enabled: root.canAction; onClicked: LocalQueueService.send("clearSearch") }
    }

    // Short text searches use their existing expanded cards. A collection can contain
    // 200 tracks: only instantiate the currently visible rows and a small scroll cache.
    Repeater {
        model: root.visible && !root.hasCollection ? LocalQueueService.searchResults : []
        delegate: resultDelegate
    }
    ListView {
        id: collectionList
        objectName: root.namePrefix + "CollectionTracks"
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(root.compact ? 230 : Math.max(275, Math.min(root.central ? 640 : 540, root.viewportHeight * 0.36)), Math.max(80, count * 80))
        visible: root.hasCollection && !root.collectionQueued && count > 0
        model: root.visible && root.hasCollection && !root.collectionQueued ? LocalQueueService.searchResults : []
        delegate: resultDelegate
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        spacing: Theme.spacingS
        cacheBuffer: 100
        reuseItems: true
        Connections {
            target: LocalQueueService
            function onResultsRevisionChanged() { collectionList.positionViewAtBeginning(); }
        }
        HoverHandler { id: collectionHover }
        ScrollBar.vertical: StandaloneScrollbar {
            id: collectionScrollbar
            objectName: root.namePrefix + "CollectionScrollbar"
            allowed: root.collectionBarAllowed
            scopeActive: root.collectionHovered
        }
    }

    Component {
        id: resultDelegate
        DSmoothRectangle {
            id: result
            required property var modelData
            required property int index
            objectName: (root.central ? "centralSearchResult" : "drawerSearchResult") + index
            Layout.fillWidth: true
            width: root.hasCollection ? Math.max(1, collectionList.width - collectionScrollbar.width) : root.width
            height: implicitHeight
            implicitHeight: card.implicitHeight + Theme.spacingS * 2
            radius: Theme.cornerRadiusL
            color: Theme.cardSurface
            border.color: Theme.outlineVariant
            border.width: 1
            GridLayout {
                id: card
                readonly property bool stacked: result.width < Theme.veyrPx(440)
                columns: stacked ? 2 : 3
                anchors.fill: parent
                anchors.margins: Theme.spacingS
                columnSpacing: Theme.spacingS
                rowSpacing: Theme.spacingXS
                DSmoothRectangle {
                    Layout.preferredWidth: Theme.veyrPx(root.central ? 64 : 48)
                    Layout.preferredHeight: width
                    Layout.alignment: Qt.AlignTop
                    radius: Theme.cornerRadiusM
                    color: Theme.surfaceContainerHigh
                    clip: true
                    DIcon {
                        name: "album"
                        color: Theme.onSurfaceVariant
                        size: root.central ? 28 : 24
                        anchors.centerIn: parent
                        visible: artwork.status !== Image.Ready
                    }
                    SafeThumbnail {
                        id: artwork
                        objectName: result.objectName + "Cover"
                        anchors.fill: parent
                        // Resolver accepts only credential-free HTTPS on known provider image CDNs.
                        artworkActive: root.live && root.visible
                        artworkSource: root.safeCover(result.modelData.thumbnail)
                        sourceSize: Qt.size(Theme.veyrPx(128), Theme.veyrPx(128))
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        visible: status === Image.Ready
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: Theme.spacingXXS
                    Label {
                        objectName: result.objectName + "Title"
                        Layout.fillWidth: true
                        text: result.modelData.title || I18n.veyr("Без названия")
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.onSurface
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeMedium
                        font.bold: true
                    }
                    Label {
                        Layout.fillWidth: true
                        text: (root.hasCollection ? String(result.index + 1) + ". · " : "") + (result.modelData.artist || I18n.veyr("Неизвестный исполнитель"))
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.onSurfaceVariant
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
                GridLayout {
                    columns: 5
                    Layout.columnSpan: card.stacked ? 2 : 1
                    Layout.alignment: Qt.AlignCenter
                    rowSpacing: Theme.spacingXXS
                    columnSpacing: Theme.spacingXXS
                    DIconButton {
                        iconName: "download"
                        size: "s"
                        tooltipText: "Скачать в кэш"
                        enabled: root.canAction
                        onClicked: LocalQueueService.send("offlineCopies", {source:"search", index:result.index, resultsRevision:LocalQueueService.resultsRevision})
                    }
                    TrackFavoriteButton {
                        objectName: result.objectName + "Favorite"
                        track: result.modelData
                        trackSource: "search"
                        trackIndex: result.index
                    }
                    DIconButton {
                        objectName: result.objectName + "Play"
                        iconName: "play_arrow"
                        size: "s"
                        variant: "tonal"
                        containerColor: MediaAccentService.accentContainer
                        contentColor: MediaAccentService.onAccentContainer
                        tooltipText: I18n.veyr("Воспроизвести")
                        Accessible.name: I18n.veyr("Воспроизвести ") + result.modelData.title
                        enabled: root.canAction
                        onClicked: LocalQueueService.send("selectSearchResult", {index: result.index, append: false, resultsRevision: LocalQueueService.resultsRevision})
                    }
                    TrackPlaylistButton {
                        objectName: result.objectName + "Playlist"
                        track: result.modelData
                        trackSource: "search"
                        trackIndex: result.index
                    }
                    DIconButton {
                        objectName: result.objectName + "Add"
                        iconName: "add"
                        size: "s"
                        tooltipText: I18n.veyr("Добавить в очередь")
                        Accessible.name: I18n.veyr("Добавить в очередь ") + result.modelData.title
                        enabled: root.canAction
                        onClicked: LocalQueueService.send("selectSearchResult", {index: result.index, append: true, resultsRevision: LocalQueueService.resultsRevision})
                    }
                }
            }
        }
    }
}
