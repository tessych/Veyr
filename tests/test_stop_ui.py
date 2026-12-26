#!/usr/bin/env python3
"""Private actual Veyr launcher; synthetic MPRIS snapshots and backend state only."""
from pathlib import Path
import os, tempfile, shutil, subprocess

ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='veyr-stop-ui-') as tmp:
    base=Path(tmp)
    shutil.copytree(ROOT/'app',base/'app')
    for name in ('launch','migrate-offsets.py','art-cache.py'): shutil.copy2(ROOT/name,base/name)
    shutil.copytree(ROOT/'icons',base/'icons')
    loc=base/'local-audio';loc.mkdir()
    shutil.copy2(ROOT/'local-audio/pdeath-exec.py',loc/'pdeath-exec.py')
    (loc/'player.cjs').write_text("""console.error('VEYR_TIMING {"stage":"command","commandMs":0,"requestMs":3}');console.error('VEYR_TIMING {"stage":"resolver-ready","commandMs":500,"requestMs":503}');console.error('VEYR_TIMING {"stage":"command","commandMs":0,"secret":"DO_NOT_PRINT_FIXTURE"}');console.log(JSON.stringify({type:'state',queue:[],queueRevision:1,current:null,pos:-1,resultsRevision:1,playlists:[],savedPlaylists:{},idle:false,favorites:[],searchResults:[],busy:false,mprisBusName:'org.mpris.MediaPlayer2.fixture'}));require('readline').createInterface({input:process.stdin}).on('line',l=>{if(JSON.parse(l).action==='shutdown')process.exit(0)});""")
    # Inject only the MPRIS inputs in the copied presenter, leaving its sync,
    # grace timers, publishing logic and actual page loaders intact.
    presenter=base/'app/Modules/DDash/Media/MediaPresentation.qml'
    code=presenter.read_text()
    start=code.index('    readonly property var incoming:')
    end=code.index('\n    // The owned player',start)
    code=code[:start]+'''    property var incoming: null
'''+code[end:]
    presenter.write_text(code)
    tab=base/'app/Modules/DDash/MediaPlayerTab.qml'
    code=tab.read_text().replace('    id: root','    id: root\n    property alias testPresenter: mediaPresentation',1)
    tab.write_text(code)
    shell=base/'app/shell.qml'
    code=shell.read_text()
    probe=r'''
        Timer {
            interval: 60; running:true; repeat:true
            property int step:0
            property int elapsed:0
            property real mark:0
            property string key:"org.mpris.MediaPlayer2.fixture"
            function ck(value,msg) { if(!value){console.error("STOP-FAIL",step,msg);Qt.quit();} }
            function named(node,name) { if(node.objectName===name)return node;for(let i=0;i<node.children.length;i++){const f=named(node.children[i],name);if(f)return f}return null; }
            function meta(title,stopped=false,playing=true,k=key) {
                return {key:k,identity:"Fixture",title:title,artist:"Artist",album:"Album",artUrl:"",length:100,playing:playing,stopped:stopped,play:true,previous:true,next:true,shuffle:true,repeat:true,shuffleEnabled:false,loopState:0,playerVolume:false}
            }
            function snapshot(idle, opening, title="") {
                LocalQueueService.snapshot=Object.assign({},LocalQueueService.snapshot,{idle:idle,openingTrack:opening,openingTrackTitle:title})
            }
            onTriggered: {
                if(!LocalQueueService.ready)return;
                const p=player.testPresenter;
                elapsed++;
                switch(step) {
                case 0:p.incoming=meta("Original");step++;break;
                case 1:ck(!player.idle && player.presentation.title==="Original","initial player");p.incoming=meta("Original",false,false);step++;break;
                case 2:ck(!player.idle && !player.presentation.playing,"pause preserved");snapshot(false,true,"Next fixture");p.incoming=meta("",true,false);step++;break;
                case 3:
                    ck(!player.idle && player.presentation.title==="Original","pending keeps original");
                    ck(named(player,"pendingTrackOverlay").visible && named(player,"pendingTrackTitle").text.includes("Next fixture"),"pending title visible");
                    snapshot(true,true,"Next fixture");p.incoming=null;step++;elapsed=0;break;
                case 4:if(elapsed<6)return;ck(!player.idle,"pending transition holds through idle");snapshot(false,false);p.incoming=meta("Next fixture");step++;break;
                case 5:ck(!player.idle && player.presentation.title==="Next fixture" && !named(player,"pendingTrackOverlay").visible,"pending clears to actual track");
                    snapshot(true,false);mark=Date.now();p.incoming=meta("",true,false);step++;elapsed=0;break;
                case 6:if(!player.idle){ck(player.presentation.title==="Next fixture","atomic presentation during stop");ck(Date.now()-mark<900,"stop takes too long");return}
                    ck(player.presentation===null,"complete clear");console.log("STOP-MS",Date.now()-mark);
                    snapshot(true,true,"Transient");p.incoming=meta("Transient",false,true);step++;break;
                case 7:ck(player.idle && named(player,"pendingTrackOverlay").visible,"opening from stopped stays idle");snapshot(false,false);step=70;break;
                case 70:ck(!player.idle,"confirmed replay");snapshot(true,false);p.incoming=meta("",true,false);step=8;break;
                case 8:snapshot(false,false);p.incoming=meta("Following");step++;elapsed=0;break;
                case 9:if(elapsed<6)return;ck(!player.idle && player.presentation.title==="Following","short idle gap does not flash search");
                    p.incoming=meta("Browser",false,true,"org.mpris.MediaPlayer2.browser");step++;break;
                case 10:p.incoming=null;step++;elapsed=0;break;
                case 11:if(elapsed<5)return;ck(!player.idle && player.presentation.title==="Browser","external MPRIS loss grace");
                    p.incoming=meta("Browser",false,true,"org.mpris.MediaPlayer2.browser");step++;break;
                case 12:ck(!player.idle,"external player recovery");console.log("STOP-UI-OK");LocalQueueService.shutdown();Qt.quit();break;
                }
            }
        }
'''
    shell.write_text(code.replace('        id: win\n','        id: win\n'+probe,1))
    for n in ('home','runtime','config','state','cache','data'):(base/n).mkdir(mode=0o700)
    env={k:v for k,v in os.environ.items() if k in ('PATH','LANG','LC_ALL','USER','SHELL')}
    env.update({k:str(base/v) for k,v in dict(HOME='home',XDG_RUNTIME_DIR='runtime',XDG_CONFIG_HOME='config',XDG_STATE_HOME='state',XDG_CACHE_HOME='cache',XDG_DATA_HOME='data').items()})
    env.update(QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',PIPEWIRE_REMOTE='nonexistent',XDG_CONFIG_DIRS='/nonexistent',VEYR_PLAYBACK_TIMING='1')
    proc=subprocess.run(['timeout','40','dbus-run-session','--',str(base/'launch')],env=env,cwd=base,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    assert proc.returncode==0 and 'STOP-UI-OK' in proc.stdout and 'STOP-FAIL' not in proc.stdout,proc.stdout[-6000:]
    assert 'VEYR_TIMING {"stage":"command","commandMs":0,"requestMs":3}' in proc.stdout,proc.stdout[-6000:]
    assert 'VEYR_TIMING {"stage":"resolver-ready","commandMs":500,"requestMs":503}' in proc.stdout
    assert 'DO_NOT_PRINT_FIXTURE' not in proc.stdout,proc.stdout[-6000:]
    print('PASS launcher forwards only allowlisted timing data.')
    print('\n'.join(line for line in proc.stdout.splitlines() if 'STOP-' in line))
