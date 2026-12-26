// Original vector geometry for the standalone player's media UI.
import QtQuick
import qs.DCommon.Common
import "MediaGlyphPaths.js" as Glyphs

Item {
    id: root
    property string name: ""
    property color color: Style.surfaceText
    property real fill: 0
    property bool strong: false
    readonly property bool supported: Glyphs.has(name)
    readonly property bool ready: baseImage.status===Image.Ready
    function hex(c) { return "#"+[c.r,c.g,c.b].map(v=>Math.round(v*255).toString(16).padStart(2,"0")).join(""); }
    function svg(solid) {
        if (!supported || width<=0 || height<=0) return "";
        const c=hex(color),items=Glyphs.get(name);
        const alwaysSolid=["play_arrow","pause","stop"].includes(name);
        const selective=["skip_previous","skip_next"].includes(name);
        const stroke=name==="drag_indicator"||name==="more_horiz"?3.3:(strong?2.15:1.85);
        const content=items.map((d,index)=>{
            let f=(solid && name==="favorite") || (alwaysSolid && strong) || (selective && strong && index===0);
            // The skip paths combine a line and a closed triangle; the line's fill has no area.
            return '<path d="'+d+'" fill="'+(f?c:"none")+'"/>';
        }).join("");
        const data='<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" stroke="'+c+'" stroke-width="'+stroke+'" stroke-linecap="round" stroke-linejoin="round">'+content+'</svg>';
        return "data:image/svg+xml,"+encodeURIComponent(data);
    }
    Image {
        id:baseImage
        anchors.fill: parent
        source:root.svg(false)
        sourceSize:Qt.size(Math.max(1,Math.ceil(root.width*2)),Math.max(1,Math.ceil(root.height*2)))
        opacity:root.color.a
        cache:true
        smooth:true
    }
    Image {
        anchors.fill:parent
        source:root.name==="favorite"?root.svg(true):""
        sourceSize:baseImage.sourceSize
        opacity:root.name==="favorite"?Math.max(0,Math.min(1,root.fill))*root.color.a:0
        cache:true
        smooth:true
        Behavior on opacity {enabled:!Style.reduceMotion; NumberAnimation {duration:Style.expressiveDurations.expressiveFastEffects}}
    }
}
