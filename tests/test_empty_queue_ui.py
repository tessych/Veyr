#!/usr/bin/env python3
"""Actual launcher: empty queue layout must size itself and pending Stop stays reachable."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BACKEND = r"""
const read = require('readline').createInterface({input: process.stdin});
let opening = false, ack = 0;
function emit() { console.log(JSON.stringify({type:'state',queue:[],queueRevision:1,
  resultsRevision:1, favoritesRevision:1, playlists:[],savedPlaylists:{},
  idle:true,favorites:[],searchResults:[],busy:false,openingTrack:opening,
  openingTrackTitle:opening?'Pending fixture':'',ackRequestId:ack})); }
read.on('line',line=>{const action=JSON.parse(line);ack=action.requestId||0;
  if(action.action==='shutdown')process.exit(0);
  if(action.action==='probeOpen')opening=true;
  if(action.action==='stop')opening=false;
  emit();
});emit();
"""
PROBE = r"""
        Timer {
            id: emptyProbe
            running: true; repeat: true; interval: 160
            property int stage: 0
            property int sizeIndex: 0
            property var sizes: [[420,300],[752,1138],[1050,700],[2048,1365]]
            function find(node, name) {
                if (node.objectName === name) return node;
                for (const child of node.children ?? []) {
                    const value = find(child,name);
                    if (value) return value;
                }
                return null;
            }
            function check(ok, label) { if(!ok) throw new Error(label); }
            onTriggered: {
                if(!LocalQueueService.ready || LocalQueueService.mutationPending) return;
                try {
                    if (stage === 0) {
                        win.width=sizes[sizeIndex][0];win.height=sizes[sizeIndex][1];
                        win.queueOpen=true;stage++;return;
                    }
                    if (stage === 1) {
                        if(win.boundedQueueProgress<1)return;
                        const box=find(sourcePanel,"emptyQueueState");
                        const button=find(sourcePanel,"emptyQueueAddButton");
                        const list=find(sourcePanel,"localQueueTracks");
                        const stop=find(sourcePanel,"queueStopButton");
                        check(box && button && list && stop,"controls exist");
                        const p=button.mapToItem(box,0,0);
                        check(box.visible&&button.visible&&!list.visible,"separate visible empty state");
                        check(p.x>=-.5&&p.y>=-.5&&p.x+button.width<=box.width+.5&&p.y+button.height<=box.height+.5,"empty circle wholly within natural layout");
                        check(!stop.enabled,"idle Stop disabled");
                        if(++sizeIndex<sizes.length) {stage=0;return}
                        LocalQueueService.send("probeOpen");stage++;return;
                    }
                    if (stage === 2) {
                        if(!LocalQueueService.openingTrack)return;
                        const stop=find(sourcePanel,"queueStopButton");
                        check(stop.enabled,"Stop available for a pending first track");
                        stop.clicked();stage++;return;
                    }
                    if (stage === 3) {
                        if(LocalQueueService.openingTrack)return;
                        check(!find(sourcePanel,"queueStopButton").enabled,"Stop disabled again after cancellation");
                        console.log("EMPTY-UI-OK");Qt.quit();
                    }
                } catch(e) { console.error("EMPTY-UI-FAIL",e);Qt.quit(); }
            }
        }
"""
with tempfile.TemporaryDirectory(prefix="veyr-empty-layout-") as tmp:
    p=Path(tmp)
    shutil.copytree(ROOT/'app',p/'app')
    shutil.copytree(ROOT/'icons',p/'icons')
    for n in ('launch','migrate-offsets.py','art-cache.py'): shutil.copy2(ROOT/n,p/n)
    local=p/'local-audio';local.mkdir()
    shutil.copy2(ROOT/'local-audio/pdeath-exec.py',local/'pdeath-exec.py')
    (local/'player.cjs').write_text(BACKEND)
    shell=p/'app/shell.qml';shell.write_text(shell.read_text().replace('        id: win\n','        id: win\n'+PROBE,1))
    for scale in ("1","1.5"):
        case=p/scale;case.mkdir()
        for name in ('home','runtime','config','cache','state','data'): (case/name).mkdir(mode=0o700)
        env={k:v for k,v in os.environ.items() if k in ('PATH','LANG','LC_ALL','USER','SHELL')}
        env.update({k:str(case/v) for k,v in dict(HOME='home',XDG_RUNTIME_DIR='runtime', XDG_CONFIG_HOME='config',
             XDG_CACHE_HOME='cache', XDG_STATE_HOME='state', XDG_DATA_HOME='data').items()})
        env.update(QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',QT_SCALE_FACTOR=scale,
                   XDG_CONFIG_DIRS='/nonexistent',PIPEWIRE_REMOTE='nonexistent')
        proc=subprocess.run(['timeout','40','dbus-run-session','--',str(p/'launch')],cwd=p,env=env,
                            stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        assert proc.returncode==0 and 'EMPTY-UI-OK' in proc.stdout and 'EMPTY-UI-FAIL' not in proc.stdout,proc.stdout[-5000:]
        print('PASS',scale,'DPR: four sizes, unclipped natural empty icon, pending Stop.')
