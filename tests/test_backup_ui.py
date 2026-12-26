#!/usr/bin/env python3
"""Launcher-backed backup UI regression; synthetic controller, no network or user state."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BACKEND = r"""
const fs = require('node:fs'), rl = require('node:readline').createInterface({input: process.stdin});
let preview = null, rev = 0, message = '';
function state(ack = 0) {
 console.log(JSON.stringify({type:'state', queue:[{title:'Queue fixture'}], queueRevision:1, playlists:['Current'], savedPlaylists:{Current:[]}, playlistRevision:rev, favorites:[{title:'Favorite fixture'}], favoritesRevision:rev, searchResults:[], resultsRevision:1, idle:true, busy:false, ackRequestId:ack, message, backupPreview:preview}));
}
rl.on('line', line => {
 const c = JSON.parse(line);
 fs.appendFileSync(process.env.PROBE_LOG, JSON.stringify(c)+'\n');
 switch(c.action) {
 case 'backupPreview':
   preview={token:'preview-'+(++rev), playlists:1, tracks:5, favorites:2, conflicts:1, localPlaylists:1, localFavorites:1, mergeAllowed:!c.file.includes('blocked')};
   message='Проверь содержимое перед импортом.'; break;
 case 'backupApply': if(c.token!==preview?.token) throw new Error('Wrong token'); preview=null; message='Библиотека восстановлена.'; break;
 case 'backupCancel': preview=null; message='Импорт отменён.'; break;
 case 'backupExport': message='Копия библиотеки сохранена.'; break;
 case 'shutdown': process.exit(0);
 }
 state(c.requestId);
}); state();
"""
PROBE = r"""
    Timer {
        interval: 160
        repeat: true
        running: true
        property int stage: -4
        function check(ok, name) { if (!ok) throw new Error(name); }
        onTriggered: {
            if (!LocalQueueService.ready || LocalQueueService.mutationPending) return;
            try {
                switch (stage++) {
                case -4:
                    check(exportButton.enabled, "export button enabled");
                    exportButton.clicked(); break;
                case -3:
                    check(saveDialog.visible, "export file picker opens");
                    saveDialog.close(); break;
                case -2:
                    importButton.clicked(); break;
                case -1:
                    check(openDialog.visible, "import file picker opens");
                    openDialog.close(); break;
                case 0:
                    check(root.preview === null, "initial empty preview");
                    check(exportButton.text === "Экспорт", "RU label");
                    check(root.exportBackup("file:///tmp/test%20file.veyr.json"), "export path forwarded"); break;
                case 1:
                    check(root.backupMessage === "Копия библиотеки сохранена.", "local export status");
                    root.openBackup("file:///tmp/sample.veyr.json"); break;
                case 2:
                    check(root.preview.playlists === 1 && counts.text.includes("Треки в плейлистах: 5"), "counts displayed");
                    check(mergeButton.enabled, "merge enabled after preview");
                    I18n.toggleVeyrLanguage(); break;
                case 3:
                    check(exportButton.text === "Export" && counts.text.includes("Matching playlist names: 1"), "EN live translation");
                    replaceButton.clicked();
                    check(root.replacementToken === root.previewToken && !mergeButton.enabled && confirmButton.enabled, "replacement separately armed");
                    rejectButton.clicked(); break;
                case 4:
                    check(root.replacementToken === "" && root.preview.token === "preview-1", "back preserves preview");
                    cancelButton.clicked(); break;
                case 5:
                    check(root.preview === null && LocalQueueService.queue.length === 1, "cancel preserves queue");
                    root.openBackup("file:///tmp/blocked.veyr.json"); break;
                case 6:
                    check(!mergeButton.enabled, "over-limit merge disabled");
                    replaceButton.clicked(); root.openBackup("file:///tmp/sample.veyr.json"); break;
                case 7:
                    check(root.replacementToken === "" && !confirmButton.enabled && mergeButton.enabled, "new preview disarms replacement");
                    mergeButton.clicked(); break;
                case 8:
                    check(root.preview === null && root.backupMessage === "Библиотека восстановлена.", "merge acknowledged");
                    root.openBackup("file:///tmp/sample.veyr.json"); break;
                case 9:
                    replaceButton.clicked(); confirmButton.clicked(); break;
                case 10:
                    check(root.preview === null && LocalQueueService.queue.length === 1, "confirmed restore preserves queue");
                    check(root.backupMessage === "Библиотека восстановлена.", "restore status");
                    console.log("BACKUP-UI-OK"); LocalQueueService.shutdown(); Qt.quit(); break;
                }
            } catch (e) { console.error("BACKUP-UI-FAIL", stage, e); Qt.quit(); }
        }
    }
"""
with tempfile.TemporaryDirectory(prefix='veyr-backup-ui-') as tmp:
    base = Path(tmp)
    shutil.copytree(ROOT/'app', base/'app')
    shell = base/'app/shell.qml'
    shell.write_text(shell.read_text().replace('property bool queueOpen: false', 'property bool queueOpen: true',1))
    shutil.copytree(ROOT/'icons', base/'icons')
    for name in ('launch', 'migrate-offsets.py', 'art-cache.py'):
        shutil.copy2(ROOT/name, base/name)
    local = base/'local-audio'; local.mkdir()
    shutil.copy2(ROOT/'local-audio/pdeath-exec.py', local/'pdeath-exec.py')
    (local/'player.cjs').write_text(BACKEND)
    panel = base/'app/Modules/DDash/LibraryBackupPanel.qml'
    src = panel.read_text().replace('    objectName: "veyrLibraryBackup"', PROBE+'\n    objectName: "veyrLibraryBackup"',1)
    for name, qml_id in {'backupImportButton':'importButton', 'backupExportButton':'exportButton', 'backupMergeButton':'mergeButton','backupReplaceButton':'replaceButton','backupConfirmReplaceButton':'confirmButton', 'backupRejectReplaceButton':'rejectButton','backupCancelButton':'cancelButton','backupCounts':'counts'}.items():
        src = src.replace(f'objectName: "{name}"',f'id: {qml_id}\n                objectName: "{name}"',1)
    panel.write_text(src)
    for part in ('home','runtime','config','cache','state','data'): (base/part).mkdir(mode=0o700)
    log = base/'calls'
    env = dict(os.environ, HOME=str(base/'home'), XDG_RUNTIME_DIR=str(base/'runtime'), XDG_CONFIG_HOME=str(base/'config'), XDG_CACHE_HOME=str(base/'cache'),XDG_STATE_HOME=str(base/'state'),XDG_DATA_HOME=str(base/'data'), QT_QPA_PLATFORM='offscreen', QT_QUICK_BACKEND='software', XDG_CONFIG_DIRS='/nonexistent', PROBE_LOG=str(log), PIPEWIRE_REMOTE='nonexistent')
    for var in ('DISPLAY','WAYLAND_DISPLAY','DBUS_SESSION_BUS_ADDRESS','HYPRLAND_INSTANCE_SIGNATURE','SWAYSOCK','DUX_LOCAL_STATE_DIR','DUX_MEDIA_LYRICS_BRIDGE','QML_IMPORT_PATH'): env.pop(var,None)
    result = subprocess.run(['timeout','20','dbus-run-session','--',str(base/'launch')],cwd=base,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    assert result.returncode == 0 and 'BACKUP-UI-OK' in result.stdout and 'BACKUP-UI-FAIL' not in result.stdout, result.stdout[-9000:]
    assert not any('LibraryBackupPanel.qml' in line and ('WARN' in line or 'ERROR' in line) for line in result.stdout.splitlines()), result.stdout[-9000:]
    commands=[json.loads(l) for l in log.read_text().splitlines() if l]
    backup=[x for x in commands if x['action'].startswith('backup')]
    applies = [x for x in backup if x['action']=='backupApply']
    assert [(c['mode'], c['token']) for c in applies] == [('merge','preview-3'),('replace','preview-4')], applies
    assert all(c.get('requestId') for c in backup), backup
    assert backup[0]['file']=='file:///tmp/test%20file.veyr.json',backup
    assert len([x for x in backup if x['action']=='backupCancel'])==1,backup
    print('PASS backup UI: guarded export, preview counts, RU/EN, cancel, merge limits, stale confirmation reset, explicit replacement')
