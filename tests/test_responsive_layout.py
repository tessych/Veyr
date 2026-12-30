#!/usr/bin/env python3
"""Measure the real shell offscreen with a private bus, synthetic metadata, and no audio.
Set VEYR_LAYOUT_CAPTURE to an absolute filename prefix for optional screenshots.
"""
from pathlib import Path
import json, os, tempfile, shutil, subprocess, sys
root=Path(__file__).resolve().parents[1]
tmp=tempfile.TemporaryDirectory(prefix='veyr-geometry-')
base=Path(tmp.name)
mode='snapshot' 
src=base/mode
src.mkdir(exist_ok=True)
shutil.copytree(root/'app',src/'app',dirs_exist_ok=True)
for n in ('launch','migrate-offsets.py','art-cache.py'): shutil.copy2(root/n,src/n)
shutil.copytree(root/'icons',src/'icons',dirs_exist_ok=True)
loc=src/'local-audio';loc.mkdir(exist_ok=True)
shutil.copy2(root/'local-audio/pdeath-exec.py',loc/'pdeath-exec.py')
(loc/'player.cjs').write_text("""const readline=require('readline');const state={type:'state',queue:[],queueRevision:1,resultsRevision:1,playlists:[],savedPlaylists:{},idle:true,favorites:[],searchResults:[],busy:false};const emit=()=>console.log(JSON.stringify(state));emit();readline.createInterface({input:process.stdin}).on('line',l=>{const c=JSON.parse(l);if(c.action==='shutdown')process.exit(0);if(c.action==='probeRows'){state.resultsRevision++;state.searchResults=Array.from({length:12},(_,i)=>({title:'Тестовый трек '+(i+1),artist:'Test artist',id:'probe-'+i}));emit()}});""")
s=src/'app/shell.qml'
q=s.read_text()
test=r"""
        // The item's background is normally painted by the native window itself.
        Rectangle { anchors.fill: parent; z: -100; color: win.color }
        property bool mockActive: false
        Timer {
            running: true; repeat: true; interval: 160
            property string shotDone: ""
            property bool saving: false
            property int index: 0
            property int stage: 0
            property var sizes: [[420,300],[1050,700],[720,1100],[1800,430],[2048,1365]]
            function named(node,name) {
                if (node.objectName === name) return node;
                const children=node.children ?? [];
                for(let n=0;n<children.length;n++){const f=named(children[n],name);if(f)return f;}
                return null;
            }
            function metric(n) { return Math.round(n*100)/100; }
            function log(phase) {
                const form=named(player,"centralMusicSearch"), address=named(player,"centralSearchAddress"), toggle=named(playerPane,"veyrLanguageToggle");
                const art=named(player,"adaptiveArtwork"),deck=named(player,"adaptiveDeck");
                const scroll=named(sourcePanel,"localQueueDrawerScroll");
                const bar=named(sourcePanel,"drawerOuterScrollbar");
                const pos=form?form.mapToItem(body,0,0):null;
                console.log("SIZE-DATA",JSON.stringify({phase:phase,window:[win.width,win.height], dpr:win.screen.devicePixelRatio,
                    form:form?[metric(form.width),metric(form.height),metric(pos.x),metric(pos.y)]:null,
                    field:address?metric(address.height):0,provider:named(player,"centralSearchProvider")?.height, font:Theme.fontSizeMedium,heading:Theme.fontSizeXXLarge,
                    barGap:metric(sourcePanel.width-bar.mapToItem(sourcePanel,bar.width,0).x),
                    toolbar:toggle?Math.round(toggle.height):0,drawer:win.drawerWidth,overlay:win.overlayDrawer,
                    view:playerScroll.height,content:playerScroll.contentHeight,scrollEnd:Math.ceil(scroll?.contentHeight??0),
                    art:art?[metric(art.width),metric(art.height)]:null, deck:deck?[metric(deck.width),metric(deck.height)]:null
                }))
            }
            function shot(suffix) {
                if (shotDone===suffix) return false;
                const file=Quickshell.env("PROBE_SHOT");
                if(!file || win.width!==2048 || !Quickshell.env("PROBE_SAVE"))return false;
                saving=true;
                if(!win.contentItem.grabToImage(res=>{console.log("SIZE-SHOT",res.saveToFile(file+"-"+suffix+".png"));shotDone=suffix;saving=false;})){throw Error("grab unavailable")};return true;
            }
            onTriggered: {
                if(saving || !LocalQueueService.ready) return;
                if(stage===0){win.width=sizes[index][0];win.height=sizes[index][1];stage++;return}
                if(stage===1){log("idle");if(shot("idle"))return;win.queueOpen=true;stage++;return}
                if(stage===2){if(win.boundedQueueProgress<1)return;log("queue");if(shot("drawer"))return;win.queueOpen=false;stage++;return}
                if(stage===3){if(win.boundedQueueProgress>0)return;win.mockActive=true;stage++;return}
                if(stage===4){log("active");if(shot("active"))return;win.mockActive=false;if(++index<sizes.length){stage=0;return}win.width=420;win.height=300;LocalQueueService.send("probeRows");stage++;return}
                if(stage===5){if(!LocalQueueService.searchResults.length)return;log("results");playerScroll.contentY=playerScroll.contentHeight-playerScroll.height;stage++;return}
                if(stage===6){console.log("SIZE-END",playerScroll.atYEnd,!!named(player,"centralSearchResult11"));Qt.quit();}
            }
        }
"""
q=q.replace('        id: win\n','        id: win\n'+test,1);s.write_text(q)
p=src/'app/Modules/DDash/MediaPlayerTab.qml'
q=p.read_text().replace('readonly property var presentation: mediaPresentation.current','readonly property var presentation: Window.window?.mockActive ? ({title:"Veyr",artist:"Тестовая запись",album:"",identity:"Local demo",playing:false,stopped:false,length:0,artUrl:""}) : mediaPresentation.current')
p.write_text(q)
prior={}
for factor in ('1','1.5'):
    case=src/('env-'+factor)
    for name in ('home','runtime','config','cache','state','data'): (case/name).mkdir(exist_ok=True,parents=True,mode=0o700)
    env={k:v for k,v in os.environ.items() if k in ('PATH','LANG','LC_ALL','USER','SHELL')}
    env.update({k:str(case/v) for k,v in dict(HOME='home',XDG_RUNTIME_DIR='runtime', XDG_CONFIG_HOME='config', XDG_CACHE_HOME='cache', XDG_STATE_HOME='state', XDG_DATA_HOME='data').items()})
    env.update(QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',XDG_CONFIG_DIRS='/nonexistent',PIPEWIRE_REMOTE='nonexistent',QT_SCALE_FACTOR=factor,PROBE_SHOT=os.environ.get('VEYR_LAYOUT_CAPTURE',''))
    if factor=='1':env['PROBE_SAVE']='1'
    proc=subprocess.run(['timeout','30','dbus-run-session','--',str(src/'launch')],cwd=src,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    (case/'probe.log').write_text(proc.stdout)
    assert proc.returncode==0 and 'SIZE-END true true' in proc.stdout,proc.stdout[-4500:]
    frames={}
    for line in proc.stdout.splitlines():
        if 'SIZE-DATA ' not in line: continue
        row=json.loads(line.split('SIZE-DATA ',1)[1]); x,y=row['window'];phase=row['phase']
        assert float(factor)==row['dpr'],row
        if phase=='idle':
            w,h,dx,dy=row['form']
            assert w>0 and dx>=0 and dx+w<=x and dy>=0 and dy+h<=row['content'],row
        frames[(x,y,phase)]=row
    assert len(frames)==16,frames.keys()
    small=frames[(420,300,'idle')]; big=frames[(2048,1365,'idle')]
    assert small['view']==small['content'] and small['overlay'],small
    assert 1000<=big['form'][0]<=1300 and big['field']>=64 and big['heading']>=36,big
    assert frames[(2048,1365,'active')]['art'][0]>=750
    assert frames[(420,300,'results')]['content']>small['view']
    for w,h in [(420,300),(1050,700),(720,1100),(1800,430),(2048,1365)]:
        idle=frames[(w,h,'idle')]; queue=frames[(w,h,'queue')]
        assert abs(queue["barGap"]) <= 1,queue
        assert idle['font']==queue['font'] and idle['toolbar']==queue['toolbar']
        if (w,h) in prior: assert prior[w,h]==(idle['form'][0],idle['font'],idle['toolbar']), idle
        prior[w,h]=(idle['form'][0],idle['font'],idle['toolbar'])
    print('PASS',factor,'DPR: five window sizes, idle/queue/playback; compact full form and final result reachable.')
tmp.cleanup()
