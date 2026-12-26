import QtQuick
import QtQuick.Window
import QtQuick.Effects
import Quickshell.Services.Mpris
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.DCommon.Widgets

Item {
    id: root

    property MprisPlayer activePlayer
    property real radius: Theme.cornerRadius
    property real artOpacity: 0.7
    property real surfaceTint: 0.3
    property real stableHeight: 0
    property string artUrl: TrackArtService.resolvedArtUrl

    readonly property bool pinned: root.stableHeight > 0
    readonly property real anchorHeight: root.pinned ? root.stableHeight : root.height
    // This background is deliberately blurred: a 128px extent bucket keeps
    // MultiEffect texture dimensions stable while the drawer animates.
    readonly property real blurExtent: Math.max(128, Math.ceil(Math.max(root.width, root.height, root.anchorHeight) / 128) * 128) * 1.1
    readonly property int blurDecodeSize: Math.min(384, Math.max(128, Math.ceil(root.blurExtent / 128) * 128))

    signal artReady

    readonly property string curArt: artUrl
    property bool _showA: true
    readonly property bool transitioning: layerA.revealing || layerB.revealing
    readonly property bool onScreen: visible && (Window.window?.visible ?? false) && Window.window?.visibility !== Window.Minimized

    visible: layerA.ready || layerB.ready

    onCurArtChanged: syncArt()
    onOnScreenChanged: {
        if (onScreen)
            return;
        layerA.finishReveal();
        layerB.finishReveal();
    }
    Component.onCompleted: syncArt()

    function syncArt() {
        if (curArt === "") {
            layerA.art = "";
            layerB.art = "";
            return;
        }
        const front = _showA ? layerA : layerB;
        const back = _showA ? layerB : layerA;
        if (front.art == curArt)
            return;
        front.finishReveal();
        if (back.art == curArt) {
            if (back.ready)
                promote(back);
            return;
        }
        back.art = curArt;
    }

    function promote(layer) {
        const front = _showA ? layerA : layerB;
        const back = _showA ? layerB : layerA;
        if (layer !== back || layer.art != curArt)
            return;
        const animate = onScreen && !Theme.reduceMotion;
        _showA = (layer === layerA);
        if (animate)
            layer.reveal();
        else
            layer.finishReveal();
        root.artReady();
    }

    Item {
        anchors.fill: parent
        opacity: root.artOpacity
        layer.enabled: root.onScreen
        layer.textureSize: Qt.size(Math.max(1, Math.round(width * Math.min(1, 768 / Math.max(1, width, height)))), Math.max(1, Math.round(height * Math.min(1, 768 / Math.max(1, width, height)))))
        clip: true
        // Mask after the existing reduced-resolution blur composition. Masking
        // each low-res image first magnified its jagged edge on high-DPI screens.
        layer.effect: ShaderEffect {
            property real widthPx: root.width
            property real heightPx: root.height
            property real radiusPx: root.radius
            fragmentShader: Qt.resolvedUrl("../Shaders/qsb/rounded_clip.frag.qsb")
        }

        BgBlurLayer {
            id: layerA
            front: root._showA
        }

        BgBlurLayer {
            id: layerB
            front: !root._showA
        }
    }

    DSmoothRectangle {
        anchors.fill: parent
        radius: root.radius
        color: Theme.cardSurface
        opacity: root.surfaceTint
    }

    component BgBlurLayer: Item {
        id: layer
        property alias art: layerImg.source
        readonly property bool ready: layerImg.status === Image.Ready && layerImg.source != ""
        readonly property bool revealing: fadeIn.running
        property bool front: false

        anchors.fill: parent
        z: front ? 1 : 0
        visible: front || root.transitioning

        function reveal() {
            fadeIn.restart();
        }

        function finishReveal() {
            fadeIn.stop();
            opacity = 1;
        }

        Timer {
            id: promoteDeferred
            interval: 0
            onTriggered: root.promote(layer)
        }

        NumberAnimation {
            id: fadeIn
            target: layer
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.expressiveDurations.expressiveEffects
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.expressiveCurves.expressiveEffects
        }

        Image {
            id: layerImg
            width: root.blurDecodeSize
            height: width
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(root.blurDecodeSize, root.blurDecodeSize)
            asynchronous: true
            cache: true
            visible: false
            onStatusChanged: {
                if (status === Image.Ready && source != "")
                    promoteDeferred.restart();
            }
        }

        MultiEffect {
            x: (parent.width - width) / 2
            y: (parent.height - height) / 2
            scale: root.blurExtent / width
            width: layerImg.width
            height: layerImg.height
            source: layerImg
            blurEnabled: root.onScreen
            blurMax: 64
            blur: 0.8
            saturation: -0.2
            brightness: -0.25
        }
    }
}
