import QtQuick
import Quickshell
import qs.DCommon.Common
import "MediaGlyphPaths.js" as MediaGlyphPaths

Item {
    id: root

    property alias name: icon.text
    property alias size: icon.font.pixelSize
    property alias color: icon.color
    property bool filled: false
    property real fill: filled ? 1.0 : 0.0
    property int grade: Style.isLightMode ? 0 : -25
    property int weight: filled ? 500 : 400
    property bool smoothTransform: false

    property real _shownFill: fill
    property int _shownWeight: weight
    property bool _ready: false
    property Loader _incoming: null
    // The standalone launcher is the opt-in boundary; the complete Dux shell
    // keeps its existing Material glyphs. Unsupported icons retain their fallback.
    readonly property bool _standaloneMedia: !!Quickshell.env("DUX_MEDIA_LOCAL_BACKEND")
    readonly property bool _mediaReady: !!mediaLoader.item?.ready
    Loader {
        id:mediaLoader
        anchors.fill:parent
        active:root._standaloneMedia && MediaGlyphPaths.has(root.name)
        visible:!!item?.ready
        sourceComponent: DMediaGlyph {
            name:root.name;color:root.color;fill:root.fill;strong:root.filled || root.weight>=500
        }
    }

    implicitWidth: Math.round(size)
    implicitHeight: Math.round(size)

    // Qt rendering keeps the font's fractional baseline, which leaves the glyph off its em center by this much
    function emCenterShift() {
        return height / 2 + size / 2 - icon.baselineOffset;
    }

    onFillChanged: retarget()
    onWeightChanged: retarget()

    function retarget() {
        if (!_ready || !visible || _mediaReady || Style.reduceMotion) {
            settle();
            return;
        }
        if (fill === _shownFill && weight === _shownWeight) {
            settle();
            return;
        }
        if (!_incoming)
            _incoming = incomingComponent.createObject(root);
        _incoming.fadeIn();
    }

    function settle() {
        _incoming?.stopFade();
        _shownFill = fill;
        _shownWeight = weight;
        if (!_incoming)
            return;
        icon.opacity = 1;
        _incoming.active = false;
    }

    Component.onCompleted: {
        _shownFill = fill;
        _shownWeight = weight;
        _ready = true;
    }

    DIconGlyph {
        id: icon

        anchors.fill: parent
        visible:!root._mediaReady

        font.pixelSize: Math.round(Style.fontSizeMedium)
        font.weight: root._shownWeight
        color: Style.surfaceText
        renderType: root.smoothTransform ? Text.QtRendering : Text.NativeRendering

        font.variableAxes: {
            "FILL": root._shownFill,
            "GRAD": root.grade,
            "opsz": 24,
            "wght": root._shownWeight
        }
    }

    Component {
        id: incomingComponent

        Loader {
            id: incoming

            function fadeIn() {
                active = true;
                crossfade.restart();
            }

            function stopFade() {
                crossfade.stop();
            }

            anchors.fill: parent
            visible:!root._mediaReady
            active: false
            opacity: 0

            sourceComponent: DIconGlyph {
                text: icon.text
                font.pixelSize: icon.font.pixelSize
                font.weight: root.weight
                color: icon.color
                renderType: icon.renderType

                font.variableAxes: {
                    "FILL": root.fill,
                    "GRAD": root.grade,
                    "opsz": 24,
                    "wght": root.weight
                }
            }

            // In parallel: an outlined glyph under a fully faded-in filled one fills its cut-outs.
            ParallelAnimation {
                id: crossfade

                NumberAnimation {
                    target: incoming
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: Style.expressiveDurations.expressiveFastEffects
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Style.expressiveCurves.expressiveFastEffects
                }
                NumberAnimation {
                    target: icon
                    property: "opacity"
                    from: 1
                    to: 0
                    duration: Style.expressiveDurations.expressiveFastEffects
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Style.expressiveCurves.expressiveFastEffects
                }

                onFinished: root.settle()
            }
        }
    }
}
