#!/usr/bin/env python3
"""Actual Dux launcher and QML controls, private offscreen session and synthetic Node controller."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BACKEND = r"""
const fs=require('node:fs'), rl=require('node:readline').createInterface({input:process.stdin});
const modern=process.env.PROBE_MODE==='modern';
let sub=false, queue=[{title:'mock 1'},{title:'mock 2'}], lists={A:[],B:[{title:'mock B'}]}, qr=1, pr=1;
function emit(full, ack=0) {
 const s={type:'state',queue,queueRevision:qr,playlists:Object.keys(lists),playlistRevision:pr,idle:true,
          ackRequestId:ack,resultsRevision:1,favoritesRevision:0,searchResults:[],favorites:[],busy:false};
 if(modern)s.playlistDeltasSupported=true;
 if(full||!modern)s.savedPlaylists=lists;
 console.log(JSON.stringify(s));
}
rl.on('line',l=>{const c=JSON.parse(l); fs.appendFileSync(process.env.PROBE_LOG,c.action+'\n');
 switch(c.action){
 case 'subscribePlaylistDeltas': sub=true; emit(true); break;
 case 'resyncPlaylists': emit(true); break;
 case 'renamePlaylist': lists[c.newName]=lists[c.name];delete lists[c.name];pr++;emit(true,c.requestId);break;
 case 'probeMissing': pr++; emit(false);break;
 case 'probeChanged': qr++;emit(false);break;
 case 'repeat':emit(!sub,c.requestId);break;
 case 'loadPlaylist':emit(!sub,c.requestId);break;
 case 'clear':queue=[];qr++;emit(!sub,c.requestId);break;
 case 'shutdown':process.exit(0)
 }
});emit(true);
"""
PROBE = r"""
    Timer {
        interval: 120
        repeat: true
        running: true
        property int stage: -3
        function check(ok, name) { if (!ok) throw new Error(name); }
        onTriggered: {
            if (!LocalQueueService.ready || LocalQueueService.mutationPending || LocalQueueService.playlistResyncPending) return;
            try {
                switch(stage++) {
                case -3:
                    check(queueHeading.text === "Очередь и музыка","Russian queue label");
                    languageButton.clicked(); break;
                case -2:
                    check(queueHeading.text === "Queue & music","English queue label");
                    check(I18n.veyrStatus("Загружено: 2; пропущено недоступных: 1") === "Loaded: 2; unavailable tracks skipped: 1","dynamic translated status");
                    check(I18n.tr("Play") === "Play","English media controls");
                    languageButton.clicked(); break;
                case -1:
                    check(queueHeading.text === "Очередь и музыка","Russian restored");
                    languageButton.clicked(); break;
                case 0:
                    check(saved.options.join() === "A,B","initial names");
                    saved.currentValue="B"; renameName.text="C"; testRename.clicked(); break;
                case 1:
                    check(saved.currentValue==="C" && renameName.text==="","rename selection");
                    check(LocalQueueService.savedPlaylists.C[0].title==="mock B","initial detail");
                    LocalQueueService.send("repeat"); break;
                case 2:
                    check(LocalQueueService.savedPlaylists.C[0].title==="mock B","delta retained detail");
                    testLoad.clicked(); check(queueConfirm.visible && queueConfirm.action==="replace","replace asks");
                    queueConfirm.reject(); break;
                case 3:
                    testClear.clicked(); check(queueConfirm.visible && queueConfirm.action==="clear","clear asks");
                    queueConfirm.reject(); break;
                case 4:
                    check(LocalQueueService.queue.length===2,"cancel preserves queue");
                    testClear.clicked(); LocalQueueService.send("probeChanged"); break;
                case 5:
                    queueConfirm.accept(); break;
                case 6:
                    check(LocalQueueService.queue.length===2,"stale confirm ignored");
                    if (Quickshell.env("PROBE_MODE")==="modern") LocalQueueService.send("probeMissing"); break;
                case 7:
                    check(LocalQueueService.savedPlaylists.C[0].title==="mock B","resync restores detail");
                    testLoad.clicked();queueConfirm.accept();break;
                case 8:
                    testClear.clicked();queueConfirm.accept();break;
                case 9:
                    check(LocalQueueService.queue.length===0,"affirmative clear");
                    console.log("QUEUE-UI-OK",Quickshell.env("PROBE_MODE"));
                    LocalQueueService.shutdown(); Qt.quit(); break;
                }
            } catch(e) { console.error("QUEUE-UI-FAIL",stage,e); Qt.quit(); }
        }
    }
"""
def trial(base, mode):
    case=base/mode
    case.mkdir()
    for part in ('home','runtime','config','cache','state','data'): (case/part).mkdir(mode=0o700)
    log=case/'calls'
    env=dict(os.environ, HOME=str(case/'home'), XDG_RUNTIME_DIR=str(case/'runtime'), XDG_CONFIG_HOME=str(case/'config'),
             XDG_CACHE_HOME=str(case/'cache'),XDG_STATE_HOME=str(case/'state'),XDG_DATA_HOME=str(case/'data'),
             QT_QPA_PLATFORM='offscreen', QT_QUICK_BACKEND='software', XDG_CONFIG_DIRS='/nonexistent',
             PROBE_MODE=mode, PROBE_LOG=str(log), PIPEWIRE_REMOTE='nonexistent')
    for var in ('DISPLAY','WAYLAND_DISPLAY','DBUS_SESSION_BUS_ADDRESS','HYPRLAND_INSTANCE_SIGNATURE',
                'SWAYSOCK','DUX_LOCAL_STATE_DIR','DUX_MEDIA_LYRICS_BRIDGE','QML_IMPORT_PATH'): env.pop(var,None)
    proc=subprocess.run(['timeout','20','dbus-run-session','--',str(base/'launch')],cwd=base,env=env,
                        stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    lines=proc.stdout
    assert not any("LocalQueuePanel.qml" in l and 'Binding loop detected for property "implicitHeight"' in l for l in lines.splitlines()),lines[-8000:]
    if proc.returncode or 'QUEUE-UI-OK' not in lines or 'QUEUE-UI-FAIL' in lines:
        raise AssertionError((proc.returncode,lines[-8000:]))
    import json
    sessions=list((case/'state').rglob('session.json'))
    assert any(json.loads(f.read_text()).get('locale')=='en' for f in sessions),sessions
    cmds=log.read_text().splitlines()
    assert cmds.count('loadPlaylist')==1 and cmds.count('clear')==1,cmds
    assert cmds.count('subscribePlaylistDeltas')==int(mode=='modern'),cmds
    assert cmds.count('resyncPlaylists')==int(mode=='modern'),cmds
    print('PASS',mode, 'rename retention, confirmed + cancelled + stale queue changes, playlist frames')
with tempfile.TemporaryDirectory(prefix='dux-ui-confirm-') as tmp:
    base=Path(tmp)
    shutil.copytree(ROOT/'app',base/'app')
    for name in ('launch','migrate-offsets.py','art-cache.py'):
        shutil.copy2(ROOT/name,base/name)
    shutil.copytree(ROOT/'icons',base/'icons')
    local=base/'local-audio'; local.mkdir()
    shutil.copy2(ROOT/'local-audio/pdeath-exec.py',local/'pdeath-exec.py')
    (local/'player.cjs').write_text(BACKEND)
    panel=base/'app/Modules/DDash/LocalQueuePanel.qml'; src=panel.read_text()
    src=src.replace('import QtQuick\n','import QtQuick\nimport Quickshell\n',1)
    src=src.replace('    signal closeRequested()',PROBE+'\n    signal closeRequested()',1)
    src=src.replace('widthMode: "narrow"; iconName: "delete_sweep"','widthMode: "narrow"; id: testClear; iconName: "delete_sweep"',1)
    src=src.replace('text: I18n.veyr("Включить")','id: testLoad\n                text: I18n.veyr("Включить")',1)
    src=src.replace('tooltipText: I18n.veyr("Переименовать")','id: testRename\n                tooltipText: I18n.veyr("Переименовать")',1)
    src=src.replace('objectName: "veyrDrawerLanguageToggle"','id: languageButton\n                objectName: "veyrDrawerLanguageToggle"',1)
    src=src.replace('text: I18n.veyr("Очередь и музыка")','id: queueHeading\n                text: I18n.veyr("Очередь и музыка")',1)
    panel.write_text(src)
    for mode in ('modern','legacy'): trial(base,mode)
