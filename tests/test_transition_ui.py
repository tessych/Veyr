#!/usr/bin/env python3
"""Actual launcher, rapid synthetic artwork/metadata changes and fake local controller.
No external requests or playback. Timer gaps are a diagnostic only.
"""
from pathlib import Path
import os, re, tempfile, shutil, subprocess, json, sys
from PIL import Image, ImageDraw
root=Path(__file__).resolve().parents[1]
tmp=tempfile.TemporaryDirectory(prefix='veyr-transition-')
base=Path(tmp.name)
mode='snapshot' 
src=base/mode
src.mkdir(exist_ok=True)
shutil.copytree(root/'app',src/'app',dirs_exist_ok=True)
for n in ('launch','migrate-offsets.py','art-cache.py'):shutil.copy2(root/n,src/n)
shutil.copytree(root/'icons',src/'icons',dirs_exist_ok=True)
loc=src/'local-audio';loc.mkdir(exist_ok=True)
shutil.copy2(root/'local-audio/pdeath-exec.py',loc/'pdeath-exec.py')
(loc/'player.cjs').write_text("""const r=require('readline');const tr={title:'Synthetic track',artist:'Fixture',identity:'x',thumbnail:''};const queue=Array.from({length:200},(_,i)=>({...tr,identity:'test'+i,title:'Synthetic track '+i}));let i=0;const state={type:'state',queue,queueRevision:1,current:queue[0],pos:0,resultsRevision:1,playlists:[],savedPlaylists:{},idle:false,favorites:[],searchResults:[],busy:false,mprisBusName:'org.mpris.MediaPlayer2.fixture'};const emit=()=>console.log(JSON.stringify(state));emit();r.createInterface({input:process.stdin}).on('line',l=>{const cmd=JSON.parse(l);if(cmd.action==='shutdown')process.exit(0);if(cmd.action==='fixture'){state.pos=++i%5;state.current=queue[state.pos];for(let j=0;j<5;j++) {state.message='fixture'+j;emit();}}});""")
for i in range(5):
 img=Image.new('RGB',(900,900),[(45,80,130),(180,60,55),(65,155,80),(135,65,145),(120,104,55)][i]); d=ImageDraw.Draw(img);d.ellipse((100,120,810,800),fill=(30+i*25,90+i*15,200-i*20));img.save(src/f'{i}.png')
s=src/'app/shell.qml'
q=s.read_text()
probe=r"""
        property int fixture: 0
        property bool mockActive: true
        property string fixtureArt: ""
        property string prefix: "file://" + Quickshell.env("PROBE_BASE") + "/"
        Timer { id: sampleClock; interval: 16; repeat:true; running:true
            property real last: Date.now()
            property var gaps: []
            onTriggered: { const now=Date.now(); if(win.fixture>2 && win.fixture<25) gaps.push(now-last); last=now; }
        }
        Connections {
            target: LocalQueueService
            function onCurrentChanged() { probe.changes++; }
        }
        Timer { id: probe; interval: 180; repeat:true; running:true
            property int changes: 0
            property var colorSets: [["#234c81","#397bb2","#abacaf","#30333a"],["#bb4145","#b48243","#343533","#7b2539"],["#32855c","#82a84d","#d7b15d","#252c21"],["#9a44a4","#5f69bc","#25283b","#8c6574"],["#b68c36","#bf7044","#5d4638","#b1a173"]]
            onTriggered: {
                if(!LocalQueueService.ready) return;
                if(win.fixture===0) {win.width=1050;win.height=700;}
                if(win.fixture===24) {
                    const a=sampleClock.gaps.sort((a,b)=>a-b)
                    console.log("PERF-METRICS",JSON.stringify({n:a.length,p50:a[Math.floor(a.length*.5)],p95:a[Math.floor(a.length*.95)],max:a[a.length-1],calls:MediaAccentService.testCalls,ms:MediaAccentService.testMs,currentChanges:changes,subtitle:MediaAccentService.readableHighlight.toString()}))
                    Qt.quit();return;
                }
                win.fixture++;
                const index=win.fixture%5;
                if(win.fixture===12) {player.lyricsOpen=true; LyricsService.controller.state="ready"; LyricsService.controller.plainLines=["Synthetic text"]; MediaAccentService.lyricsConsumers=1;}
                win.fixtureArt=win.prefix+index+".png"
                TrackArtService.artwork={url:win.fixtureArt,key:String(win.fixture),source:win.fixtureArt,colors:colorSets[index].map(c=>Qt.color(c))}
                LocalQueueService.send("fixture")
            }
        }
"""
# Qt.color() isn't available on all versions; use Qt.rgba below.
probe=probe.replace("Qt.color(c)","Qt.rgba(parseInt(c.slice(1,3),16)/255,parseInt(c.slice(3,5),16)/255,parseInt(c.slice(5,7),16)/255,1)")
q=q.replace('        id: win\n','        id: win\n'+probe,1);s.write_text(q)
p=src/'app/Modules/DDash/MediaPlayerTab.qml'
s=p.read_text().replace('readonly property var presentation: mediaPresentation.current','readonly property var presentation: Window.window?.mockActive ? ({title:"Synthetic " + Window.window.fixture,artist:"Fixture",album:"",identity:"Local demo",playing:false,stopped:false,length:0,artUrl:Window.window.fixtureArt}) : mediaPresentation.current')
p.write_text(s)
p=src/'app/Services/MediaAccentService.qml';s=p.read_text().replace('id: root','id: root\n    property int testCalls: 0\n    property real testMs: 0',1).replace('function _readableColor(color, backgrounds) {','function _readableColor(color, backgrounds) {\n        const testStart = Date.now();').replace('        return result;\n    }\n\n    function _pickAccent','        const elapsed=Date.now()-testStart;\n        Qt.callLater(() => {root.testCalls++;root.testMs+=elapsed;});\n        return result;\n    }\n\n    function _pickAccent')
p.write_text(s)
case=Path(tempfile.mkdtemp(prefix='private-',dir=src))
for n in ('home','runtime','config','cache','state','data'): (case/n).mkdir(mode=0o700)
env={k:v for k,v in os.environ.items() if k in ('PATH','LANG','LC_ALL','USER','SHELL')}
env.update({k:str(case/v) for k,v in dict(HOME='home',XDG_RUNTIME_DIR='runtime', XDG_CONFIG_HOME='config', XDG_CACHE_HOME='cache', XDG_STATE_HOME='state', XDG_DATA_HOME='data').items()})
env.update(QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',XDG_CONFIG_DIRS='/nonexistent',PIPEWIRE_REMOTE='nonexistent',PROBE_BASE=str(src))
r=subprocess.run(['timeout','75','dbus-run-session','--',str(src/'launch')],env=env,cwd=src,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
(case/'probe.log').write_text(r.stdout)
assert r.returncode==0,r.stdout[-5000:]
m=next((line.split('PERF-METRICS ',1)[1] for line in r.stdout.splitlines() if 'PERF-METRICS ' in line),None)
assert m,r.stdout[-5000:]
metrics=json.loads(m)
# Regression checks count deterministic work, not machine-specific frame time.
assert metrics['currentChanges']<=26, metrics
assert metrics['calls']<=150, metrics
print("PASS track transitions",json.dumps(metrics))
tmp.cleanup()
