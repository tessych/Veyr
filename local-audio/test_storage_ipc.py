"""Offline real-controller checks for idempotent recovery, short IPC and deltas."""
import json, os, pathlib, select, subprocess, tempfile
from contextlib import contextmanager

ROOT = pathlib.Path(__file__).resolve().parent.parent

@contextmanager
def controller(state, runtime):
    env = dict(os.environ, DUX_LOCAL_TEST='1', DUX_LOCAL_TEST_MPRIS='0',
               DUX_LOCAL_STATE_DIR=str(state), XDG_RUNTIME_DIR=str(runtime))
    proc = subprocess.Popen(['node', str(ROOT/'local-audio/player.cjs')], env=env,
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    def send(action, **args):
        proc.stdin.write((json.dumps(dict(action=action, **args))+'\n').encode())
        proc.stdin.flush()
    buffer = b''
    def read():
        nonlocal buffer
        while b'\n' not in buffer:
            assert select.select([proc.stdout], [], [], 10)[0], 'timeout'
            block = os.read(proc.stdout.fileno(),65536)
            assert block, 'controller quit before sending the expected frame'
            buffer += block
        line,buffer = buffer.split(b'\n',1)
        return json.loads(line)
    def ack(action, rid, **args):
        send(action, requestId=rid, **args)
        for _ in range(100):
            frame = read()
            if frame.get('ackRequestId') == rid:
                return frame
        raise AssertionError('no matching ACK')
    try:
        yield send,read,ack
    finally:
        send('shutdown')
        proc.wait(timeout=8)
        assert proc.returncode == 0

with tempfile.TemporaryDirectory(prefix='dux-audit-') as d:
    runtime = pathlib.Path(d)
    state = runtime/('state-' + 'a'*118)
    state.mkdir(mode=0o700)
    # Preserved unrecognized fields trigger normalization; neither source nor backup is overwritten.
    original = b'{"favorites":[],"obsolete":true}'
    (state/'favorites.json').write_bytes(original)
    track = dict(url='https://soundcloud.com/fixture/track', title='x')
    play = {f'List{i}':[dict(track, title=f'track{j}') for j in range(100)] for i in range(4)}
    (state/'library.json').write_text(json.dumps(dict(queue=[],playlists=play)))
    for _ in range(2):
        with controller(state,runtime) as (send,read,ack):
            first = read()
            assert first['playlistDeltasSupported'] and len(first['savedPlaylists'])==4
            send('subscribePlaylistDeltas')
            full = read()
            assert len(full['savedPlaylists'])==4
            small = ack('repeat',1)
            assert 'savedPlaylists' not in small and full['playlistRevision']==small['playlistRevision']
            full_bytes = len(json.dumps(full,separators=(',',':')).encode())
            delta_bytes = len(json.dumps(small,separators=(',',':')).encode())
            assert delta_bytes < full_bytes // 20, (full_bytes,delta_bytes)
            send('resyncPlaylists')
            assert len(read()['savedPlaylists'])==4
            saved = ack('renamePlaylist',2,name='List0',newName='Renamed',playlistRevision=full['playlistRevision'])
            assert 'Renamed' in saved['savedPlaylists'] and saved['playlistRevision']>full['playlistRevision']
            ack('renamePlaylist',3,name='Renamed',newName='List0',playlistRevision=saved['playlistRevision'])
            # No read between two structural writes and a status. Large snapshots exceed pipe capacity.
            rev = saved['playlistRevision']+1
            for action,rid,params in [('renamePlaylist',4,dict(name='List0',newName='Busy',playlistRevision=rev)),
                                      ('renamePlaylist',5,dict(name='Busy',newName='List0',playlistRevision=rev+1)),
                                      ('repeat',6,{})]:
                send(action,requestId=rid,**params)
            cached,acks = rev,set()
            while acks != {4,5,6}:
                frame = read()
                if frame['type']=='state':
                    if frame['playlistRevision'] != cached:
                        assert 'savedPlaylists' in frame
                    if 'savedPlaylists' in frame:
                        cached = frame['playlistRevision']
                        if cached == rev+2:
                            assert 'List0' in frame['savedPlaylists'] and 'Busy' not in frame['savedPlaylists']
                rid = frame.get('requestId',frame.get('ackRequestId'))
                if rid in (4,5,6): acks.add(rid)
            assert cached == rev+2
        assert (state/'favorites.json').read_bytes()==original
        backups = list(state.glob('favorites.json.recovery-*.bak'))
        assert len(backups)==1 and backups[0].read_bytes()==original
        assert backups[0].stat().st_mode & 0o777 == 0o600
    # Legacy protocol remains full; long persistent path supports actual silent/null playback.
    with controller(state,runtime) as (send,read,ack):
        first = read()
        assert 'savedPlaylists' in ack('repeat',1)
        for rid,(action,params) in enumerate([('clear',{}),('loadPlaylist',{'name':'List0','append':False})],8):
            held = ack(action,rid,queueRevision=first['queueRevision']+1,**params)
            assert 'изменились' in held['message'] and not held['running']
        active = ack('testImport',2,tracks=[dict(url=str(ROOT/'test-silence.ogg'),title='Silent fixture')])
        assert active['running'] and not active['idle'], active.get('message')
        sockets=list(runtime.glob('mpv-*/ipc'))
        assert len(sockets)==1 and sockets[0].parent.stat().st_mode & 0o777 == 0o700
    assert not list(runtime.glob('mpv-*/ipc'))
    print('PASS: two restarts preserve one backup, delta negotiation and resync, legacy full, long state path, private owned socket cleanup; normalized frame bytes:', full_bytes, '->', delta_bytes)
