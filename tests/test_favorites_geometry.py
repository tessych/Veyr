"""Private offscreen launcher regression: favorite controls stay within their rows."""
from pathlib import Path
import os, sys, subprocess, tempfile, shutil
root=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else Path(__file__).resolve().parents[1]
backend="""const names=['A'.repeat(180),'B'.repeat(180)]; const state={type:'state',queue:[],queueRevision:1,favoritesRevision:1,resultsRevision:1,playlists:[],savedPlaylists:{},idle:true,favorites:names.map((title,i)=>({title,artist:'artist',id:'test'+i})),searchResults:[],busy:false}; console.log(JSON.stringify(state));require('readline').createInterface({input:process.stdin}).on('line',l=>{if(JSON.parse(l).action==='shutdown')process.exit(0);else console.log(JSON.stringify(state));});"""
probe="""
        Timer {
            interval: 120; repeat: true; running: true
            property int stage: 0
            property int tries: 0
            function find(n,key){if(!n)return null;if(n.objectName===key)return n;for(const c of n.children||[]){const a=find(c,key);if(a)return a;}return null;}
            onTriggered: {
                if(!LocalQueueService.ready)return;
                if(stage===0){win.width=2048;win.height=1365;win.queueOpen=true;stage++;return;}
                if(win.boundedQueueProgress<1)return;
                let toggle=find(sourcePanel,"favoritesExpand");
                if(stage===1){toggle.clicked();stage++;return;}
                let list=find(sourcePanel,"favoritesTracks"), row=list.itemAtIndex(0);
                if(!row){if(++tries>24){console.log("FAVORITE-NOROW",list.count,LocalQueueService.favorites.length);Qt.quit();}return;}
                let play=find(row,"favoriteTrackPlay0"),add=find(row,"favoriteTrackAdd0"), title=row.children[0].children[0], pos=play.mapToItem(row,0,0),end=add.mapToItem(row,add.width,add.height), namepos=title.mapToItem(row,0,0);
                console.log("FAVORITE-BOUNDS",JSON.stringify({row:[row.width,row.height],play:[pos.x,pos.y,play.width,play.height],end:[end.x,end.y],title:[namepos.x,title.width],nominal:play.buttonSize,list:[list.count,list.height,list.contentHeight]}));
                console.log((end.x<=row.width+1 && end.y<=row.height+1 && pos.y>=-1 && title.width>=12 && play.height>=play.buttonSize-1)?"FAVORITE-PASS":"FAVORITE-FAIL");Qt.quit();
            }
        }
"""
with tempfile.TemporaryDirectory(prefix='veyr-favorites-geometry-') as td:
    work=Path(td); shutil.copytree(root/'app',work/'app');shutil.copytree(root/'icons',work/'icons')
    for name in ('launch','migrate-offsets.py','art-cache.py'):shutil.copy2(root/name,work/name)
    loc=work/'local-audio';loc.mkdir();shutil.copy2(root/'local-audio/pdeath-exec.py',loc/'pdeath-exec.py');(loc/'player.cjs').write_text(backend)
    shell=work/'app/shell.qml';shell.write_text(shell.read_text().replace('        id: win\n','        id: win\n'+probe,1))
    env={k:v for k,v in os.environ.items() if k in ('PATH','LANG','LC_ALL','USER','SHELL')}
    for var,name in [('HOME','home'),('XDG_RUNTIME_DIR','runtime'),('XDG_CONFIG_HOME','config'),('XDG_CACHE_HOME','cache'),('XDG_STATE_HOME','state'),('XDG_DATA_HOME','data')]:
        p=work/name;p.mkdir(mode=0o700);env[var]=str(p)
    env.update(QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',PIPEWIRE_REMOTE='nonexistent',XDG_CONFIG_DIRS='/nonexistent')
    proc=subprocess.run(['timeout','12','dbus-run-session','--',str(work/'launch')],cwd=work,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    print('\n'.join(l for l in proc.stdout.splitlines() if 'FAVORITE-' in l) or proc.stdout[-1800:]);sys.exit(int(proc.returncode!=0 or 'FAVORITE-PASS' not in proc.stdout))
