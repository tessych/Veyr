#!/usr/bin/env python3
"""Discord desktop IPC contract and QML integration. Private test socket, no music, network or Discord account."""
import json, os, socket, struct, subprocess, tempfile, threading, shutil
from pathlib import Path
from time import sleep, time, monotonic
ROOT = Path(__file__).resolve().parents[1]
ID = '123456789012345678'
def read_n(s, n):
    b = b''
    while len(b)<n:
        part=s.recv(n-len(b))
        if not part: raise EOFError()
        b+=part
    return b
def message(s):
    op, n=struct.unpack('<II',read_n(s,8)); assert n<=65536
    return op,json.loads(read_n(s,n))
def frame(op,obj):
    b=json.dumps(obj).encode(); return struct.pack('<II',op,len(b))+b
def ready(s):
    op,obj=message(s); assert (op,obj)==(0,{'v':1,'client_id':ID})
    raw=frame(1,{'cmd':'DISPATCH','evt':'READY','data':{}})
    s.sendall(raw[:3]);s.sendall(raw[3:])
def command(s):
    op,obj=message(s)
    assert op==1 and obj['cmd']=='SET_ACTIVITY' and set(obj)=={'cmd','args','nonce'}
    assert set(obj['args'])=={'pid','activity'} and isinstance(obj['args']['pid'],int)
    return obj
def ack(s,obj):
    s.sendall(frame(1,{'cmd':'SET_ACTIVITY','nonce':obj['nonce'],'evt':None}))
def activity_validation():
    script=r"""
const a = require('node:assert/strict');
const { makeActivity, publicCover } = require(process.argv[1]);
const now=1700000000000,p={action:'play',title:'Test fixture',artist:'Tester',position:10,duration:120};
const x=makeActivity(p,null,true,now);
a.deepEqual(x.timestamps,{start:1699999990,end:1700000110});
a.deepEqual(makeActivity({...p,position:12},x,true,now+2000),x);
a.deepEqual(makeActivity({...p,position:80},x,true,now+2000).timestamps,{start:1699999922,end:1700000042});
a.equal(makeActivity({...p,duration:0},x,true,now).timestamps,undefined);
a.equal(makeActivity({...p,duration:NaN},x,true,now).timestamps,undefined);
a.equal(makeActivity({...p,position:200},x,true,now).timestamps,undefined);
a.equal(makeActivity({...p,position:-50},x,true,now).timestamps,undefined);
a.equal(makeActivity({...p,action:'clear'},x,true,now),null);
for(const url of [
    'file:///private/folder/image.jpg','http://i1.sndcdn.com/artworks-abcd-original.jpg',
    'https://foo.i1.sndcdn.com/artworks-abcd-original.jpg','https://i1.sndcdn.com/redirect?url=private',
    'https://user:secret@i1.sndcdn.com/artworks-abcd-original.jpg','https://i1.sndcdn.com:1234/artworks-abcd-original.jpg',
    'https://i.ytimg.com/vi/abcdefghijk/privatefile.jpg','https://i.ytimg.com/vi/abcdefghijk/%2e%2e/secret.jpg'
]) a.equal(publicCover(url),'');
a.equal(publicCover('https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg?token=private#fragment'),
    'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg');
console.log('PASS epoch seconds, stable progress anchor, seek, invalid duration/position, strict CDN paths');
"""
    subprocess.run(['node','-e',script,str(ROOT/'local-audio/discord-presence.cjs')],check=True)

def unit(base):
    env=dict(os.environ,XDG_RUNTIME_DIR=str(base))
    server=socket.socket(socket.AF_UNIX)
    server.bind(str(base/'discord-ipc-0'));server.listen();server.settimeout(5)
    helper=str(ROOT/'local-audio/discord-presence.cjs')
    assert subprocess.run(['node',helper,'123'],env=env).returncode==2
    proc=subprocess.Popen(['node',helper,ID],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,env=env)
    def send(d): proc.stdin.write(json.dumps(d)+'\n');proc.stdin.flush()
    try:
        s,_=server.accept();s.settimeout(3)
        op,hello=message(s);assert op==0 and hello['client_id']==ID
        s.sendall(struct.pack('<II',1,65537));assert s.recv(1)==b'';s.close()
        s,_=server.accept();s.settimeout(3);ready(s)
        payload={'action':'play','title':'Local fixture','artist':'Tester','url':'https://invalid.example','userId':'private','art':'not shared','cover':'https://i1.sndcdn.com/artworks-testfixture-original.jpg?secret=hidden#x','position':30,'duration':180,'track':'1'}
        send(payload)
        a=command(s);act=a['args']['activity']; stamps=act.pop('timestamps');first=monotonic()
        assert act=={'type':2,'status_display_type':0,'details':'Local fixture','state':'Tester','assets':{'large_image':'https://i1.sndcdn.com/artworks-testfixture-original.jpg'}}
        assert stamps['end']-stamps['start']==180 and abs(time()-stamps['start']-30)<3
        ack(s,a)
        send(payload);s.settimeout(.25)
        try: s.recv(1);raise AssertionError('duplicate SET_ACTIVITY')
        except socket.timeout: pass
        # A seek plus an untrusted new cover URL: update throttled, art omitted.
        send(dict(payload,position=95,cover='https://i1.sndcdn.com.attacker.invalid/artworks-testfixture-original.jpg'))
        s.settimeout(7);a=command(s);changed=a['args']['activity']
        assert monotonic()-first>=4.8 and abs(stamps['start']-changed['timestamps']['start'])>55 and 'assets' not in changed
        ack(s,a);s.settimeout(3)
        send({'action':'clear'});a=command(s);assert a['args']['activity'] is None;ack(s,a)
        # Prove reconnect republishes the desired presence, and EOF clears it.
        s.close();send(payload)
        s,_=server.accept();s.settimeout(3);ready(s)
        a=command(s);assert a['args']['activity']['details']=='Local fixture';ack(s,a)
        proc.stdin.close();assert command(s)['args']['activity'] is None
        s.close();assert proc.wait(timeout=2)==0
    finally:
        if proc.poll() is None: proc.kill();proc.wait()
        server.close()
    print('PASS ID validation, fragmented handshake, oversized frame, reconnect, whitelist, duplicate suppression, timed cover + seek rate limit, pause + EOF clear')
PROBE = '''
    Timer {
        running: true; repeat:true; interval:110
        property int stage:0
        onTriggered: {
            if (!LocalQueueService.ready) return;
            try {
                if (stage===0) {
                    if (DiscordPresence.sharing || DiscordPresence.state!=="off") throw new Error("default-on");
                    if (DiscordPresence.enable("invalid")) throw new Error("invalid id accepted");
                    root.expanded=true; idField.text="123456789012345678"; ++stage;
                } else if (stage===1) {
                    if (!testToggle.enabled) throw new Error("button disabled");
                    testToggle.clicked(); ++stage;
                } else if (stage===2 && DiscordPresence.state==="shared") {
                    LocalQueueService.send("testOpen"); ++stage;
                } else if (stage===3 && DiscordPresence.state==="connected" && LocalQueueService.openingTrack) {
                    LocalQueueService.send("testCancel"); ++stage;
                } else if (stage===4 && DiscordPresence.state==="shared" && !LocalQueueService.openingTrack) {
                    LocalQueueService.send("testOpen"); ++stage;
                } else if (stage===5 && DiscordPresence.state==="connected" && LocalQueueService.openingTrack) {
                    LocalQueueService.send("testFinish"); ++stage;
                } else if (stage===6 && DiscordPresence.state==="shared" && !LocalQueueService.openingTrack) {
                    testToggle.clicked(); ++stage;
                } else if (stage===7 && !DiscordPresence.sharing && !DiscordPresence.stopping) {
                    console.log("VEYR-RPC-QML-OK"); LocalQueueService.shutdown(); Qt.quit();
                }
            } catch (e) { console.error("VEYR-RPC-QML-FAIL",e); Qt.quit(); }
        }
    }
'''
BACKEND = """
const readline=require('node:readline').createInterface({input:process.stdin});
const current = {title:'QML fixture',artist:'Tester',thumbnail:'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg'};
const state = changed => console.log(JSON.stringify({type:'state',current,queue:[],playlists:[],savedPlaylists:{},idle:false,paused:false,...changed}));
readline.on('line',s=>{
    const action=JSON.parse(s).action;
    if(action==='shutdown') process.exit(0);
    if(action==='testOpen') state({openingTrack:true,openingTrackTitle:'Pending fixture',current:{title:'Pending fixture',artist:'Not yet playing'}});
    if(action==='testCancel') state({openingTrack:false});
    if(action==='testFinish') state({openingTrack:false,current:{title:'Next fixture',artist:'Tester'}});
});
state({});
"""
def integration(base):
    for name in ('home','runtime','state','data','config','cache'): (base/name).mkdir(mode=0o700)
    shutil.copytree(ROOT/'app',base/'app')
    for name in ('launch','migrate-offsets.py','art-cache.py'): shutil.copy2(ROOT/name,base/name)
    shutil.copytree(ROOT/'icons',base/'icons')
    local=base/'local-audio';local.mkdir()
    for name in ('discord-presence.cjs','pdeath-exec.py'):shutil.copy2(ROOT/'local-audio'/name,local/name)
    (local/'player.cjs').write_text(BACKEND)
    shell=base/'app/shell.qml';shell.write_text(shell.read_text().replace('property bool queueOpen: false','property bool queueOpen: true',1))
    # Emulate our MPRIS object only in the isolated copy; nothing connects to live MPRIS.
    singleton=base/'app/Services/DiscordPresence.qml'
    src=singleton.read_text()
    start=src.index('    readonly property var localPlayer:')
    end=src.index('    readonly property bool playing:',start)
    src=src[:start]+'''    readonly property var localPlayer: fake
    QtObject {
        id: fake
        property string trackTitle: "QML fixture"
        property real position: 41
        property real length: 100
        property bool positionSupported: true
        property bool lengthSupported: true
        property int playbackState: MprisPlaybackState.Playing
    }
'''+src[end:]
    singleton.write_text(src)
    panel=base/'app/Modules/DDash/ExperimentalPanel.qml'
    s=panel.read_text().replace('    property bool expanded:',PROBE+'\n    property bool expanded:',1)
    panel.write_text(s.replace('objectName: "veyrDiscordToggle"','id: testToggle\n            objectName: "veyrDiscordToggle"',1))
    drawer=base/'app/Modules/DDash/LocalQueuePanel.qml'
    src=drawer.read_text()
    if 'ExperimentalPanel {' not in src: drawer.write_text(src.replace('id: panelContent','id: panelContent\n        ExperimentalPanel { Layout.fillWidth: true }',1))
    server=socket.socket(socket.AF_UNIX);server.bind(str(base/'runtime/discord-ipc-0'));server.listen();server.settimeout(14)
    outcome=[]
    def peer():
        try:
            s,_=server.accept();s.settimeout(4);ready(s)
            a=command(s);act=a['args']['activity'];ts=act.pop('timestamps')
            assert act=={'type':2,'status_display_type':0,'details':'QML fixture','state':'Tester','assets':{'large_image':'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg'}}
            assert ts['end']-ts['start']==100 and abs(time()-ts['start']-41)<3
            ack(s,a)
            clear=command(s);assert clear['args']['activity'] is None, clear;ack(s,clear)
            s.settimeout(8)
            resumed=command(s);assert resumed['args']['activity']['details']=='QML fixture';ack(s,resumed)
            s.settimeout(3);clear=command(s);assert clear['args']['activity'] is None, clear;ack(s,clear)
            s.settimeout(8)
            confirmed=command(s)
            assert confirmed['args']['activity']=={'type':2,'status_display_type':0,'details':'Next fixture','state':'Tester'}
            ack(s,confirmed);s.settimeout(3)
            assert command(s)['args']['activity'] is None;s.close();outcome.append('ok')
        except BaseException as e:outcome.append(repr(e))
    thread=threading.Thread(target=peer,daemon=True);thread.start()
    env=dict(os.environ, HOME=str(base/'home'),XDG_RUNTIME_DIR=str(base/'runtime'),XDG_CONFIG_HOME=str(base/'config'),
        XDG_STATE_HOME=str(base/'state'),XDG_CACHE_HOME=str(base/'cache'),XDG_DATA_HOME=str(base/'data'),
        XDG_CONFIG_DIRS='/nonexistent',QT_QPA_PLATFORM='offscreen',QT_QUICK_BACKEND='software',PIPEWIRE_REMOTE='nonexistent')
    for k in ('DBUS_SESSION_BUS_ADDRESS','DISPLAY','WAYLAND_DISPLAY','HYPRLAND_INSTANCE_SIGNATURE','SWAYSOCK',
              'DUX_LOCAL_STATE_DIR','DUX_MEDIA_LYRICS_BRIDGE','QML_IMPORT_PATH'):env.pop(k,None)
    proc=subprocess.run(['timeout','30','dbus-run-session','--',str(base/'launch')],env=env,cwd=base,
        stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    thread.join(1);server.close()
    assert 'VEYR-RPC-QML-OK' in proc.stdout and proc.returncode==0 and outcome==['ok'], (outcome,proc.stdout[-9000:])
    saved=list((base/'config').rglob('veyr-discord.ini')); assert saved and ID in saved[0].read_text()
    print('PASS actual Veyr launcher/QML disclosure, off default, opt-in, app ID persistence, synthetic MPRIS timing/art, clear while opening, cancelled switch restores confirmed track, no premature new title, disable clears')
if __name__=='__main__':
    activity_validation()
    with tempfile.TemporaryDirectory(prefix='veyr-rpc-ipc-') as d: unit(Path(d))
    with tempfile.TemporaryDirectory(prefix='veyr-rpc-qml-') as d: integration(Path(d))
