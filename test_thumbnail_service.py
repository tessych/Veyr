#!/usr/bin/env python3
"""Run the queue component through the isolated local launcher with fake image I/O."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from PIL import Image

base = Path(__file__).resolve().parent
with tempfile.TemporaryDirectory(prefix='dux-thumbnail-qa-') as tmp:
    p = Path(tmp)
    app = p / 'app'
    for d in ['Services', 'Common', 'Media']:
        (app / d).mkdir(parents=True)
    (p/'runtime').mkdir(mode=0o700)
    for filename in ('launch','migrate-offsets.py'):
        shutil.copy2(base/filename,p/filename)
    shutil.copy2(base/'app/Services/ThumbnailService.qml',app/'Services')
    shutil.copy2(base/'app/Modules/DDash/Media/SafeThumbnail.qml',app/'Media')
    (app/'Common'/'Paths.qml').write_text('pragma Singleton\nimport QtQuick\nQtObject { readonly property string imagecache: "/tmp"; function strip(s){return s} }')
    Image.new('RGB',(4,4),'#334455').save(p/'synthetic.png')
    (p/'art-cache.py').write_text("""import sys,json,time,fcntl
from pathlib import Path
base=Path(__file__).parent
data=json.loads(sys.stdin.buffer.readline(32769))
assert len(sys.argv)==2 and 'https:' not in str(sys.argv) and data['thumbnail'] is True
def event(key):
    with (base/'events').open('a') as out:
        fcntl.flock(out.fileno(),fcntl.LOCK_EX)
        out.write(key+':'+data['url']+'\\n')
event('+');time.sleep(.14);event('-')
print(json.dumps({'url':(base/'synthetic.png').as_uri(),'side':4}))
""")
    (app/'shell.qml').write_text('''import QtQuick
import Quickshell
import qs.Media
ShellRoot {
    id: root
    property int ticks: 0
    property list<SafeThumbnail> images: [
        SafeThumbnail { artworkSource: "https://test.invalid/a" },
        SafeThumbnail { artworkSource: "https://test.invalid/a" },
        SafeThumbnail { artworkSource: "https://test.invalid/b" },
        SafeThumbnail { artworkSource: "https://test.invalid/c" }
    ]
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            if (root.images.every(i => i.status === Image.Ready)) {
                console.log("PASS: all safe thumbnail delegates ready"); Qt.quit()
            } else if (++root.ticks > 50) { console.log("FAIL: empty thumbnails"); Qt.quit() }
        }
    }
}''')
    env=dict(os.environ,HOME=tmp,XDG_RUNTIME_DIR=str(p/'runtime'),QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',
             XDG_CONFIG_HOME=str(p/'cfg'),XDG_CACHE_HOME=str(p/'cache'),XDG_STATE_HOME=str(p/'state'),XDG_DATA_HOME=str(p/'data'))
    for k in ('WAYLAND_DISPLAY','DISPLAY','DBUS_SESSION_BUS_ADDRESS','HYPRLAND_INSTANCE_SIGNATURE','QML_IMPORT_PATH'):
        env.pop(k,None)
    child=subprocess.run(['dbus-run-session','--',str(p/'launch')],env=env,cwd=p,stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT,timeout=12,text=True)
    assert 'PASS:' in child.stdout and child.returncode==0, child.stdout
    events=(p/'events').read_text().splitlines()
    active=high=0
    for e in events:
        active += 1 if e.startswith('+') else -1
        high=max(active,high)
    assert len(events)==6 and 1<=high<=2 and active==0, events
    print(f'4 QML delegates ready; 3 unique source requests; peak simultaneous workers: {high}; fake I/O only')

    # Switching pages must not wait for downloads with no visible consumers.
    (p/'events').unlink()
    (p/'art-cache.py').write_text("""import sys,json,time,fcntl
from pathlib import Path
base=Path(__file__).parent
url=json.loads(sys.stdin.buffer.readline())['url'].split('/')[-1]
def event(key):
    with (base/'events').open('a') as out:
        fcntl.flock(out.fileno(),fcntl.LOCK_EX)
        out.write(key+url+'\\n')
event('+')
mark=base/(url+'.started')
slow=url.startswith('old') and not mark.exists()
mark.touch()
time.sleep(3 if slow else .04)
event('-')
print(json.dumps({'url':(base/'synthetic.png').as_uri(),'side':4}))
""")
    (app/'shell.qml').write_text("""import QtQuick
import Quickshell
import qs.Media
ShellRoot {
    id:root
    property string page:"old"
    property int ticks:0
    property list<SafeThumbnail> covers:[
        SafeThumbnail { artworkSource:"https://test.invalid/"+root.page+"1" },
        SafeThumbnail { artworkSource:"https://test.invalid/"+root.page+"2" }
    ]
    Timer { interval:500; running:true; onTriggered:root.page="new" }
    Timer { interval:50; running:true; repeat:true
        onTriggered:{
            if(++root.ticks>110) {console.log("FAIL: page swap timeout");Qt.quit();return;}
            if(!root.covers.every(i=>i.status===Image.Ready)) return;
            if(root.page==="new") { root.page="old"; }
            else if(root.page==="old" && root.ticks>12) {console.log("PASS: both pages ready");Qt.quit();}
        }
    }
}""")
    child=subprocess.run(['dbus-run-session','--',str(p/'launch')],env=env,cwd=p,stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT,timeout=12,text=True)
    assert 'PASS:' in child.stdout and child.returncode==0, child.stdout
    events=(p/'events').read_text().splitlines()
    assert events[:2] in (['+old1','+old2'],['+old2','+old1']),events
    assert max(events.index('+new1'),events.index('+new2')) < min(events.index('-old1'),events.index('-old2')),events
    assert events.count('+old1') == events.count('+old2') == 2,events
    print('PASS: visible thumbnails preempt both obsolete workers; revisiting canceled URLs succeeds')
