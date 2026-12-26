"""Offline regressions. Run in a private D-Bus session; MPV uses null audio."""
import os, pathlib, subprocess, json, select, time, tempfile, socket, shutil

root = pathlib.Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='dx-') as d:
    home = pathlib.Path(d)
    (home/'local-audio').mkdir()
    for n in ('player.cjs','resolver.cjs','library-backup.cjs','pdeath-exec.py'):
        shutil.copy(root/'local-audio'/n, home/'local-audio'/n)
    env = dict(os.environ, DUX_LOCAL_TEST='1', DUX_LOCAL_TEST_MPRIS='1',
               DUX_LOCAL_STATE_DIR=str(home/'state'), XDG_RUNTIME_DIR=str(home))
    launch = ['node', str(home/'local-audio/player.cjs')]
    p = subprocess.Popen(launch, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    buffer = b''
    def get(predicate, timeout=10):
        global buffer
        deadline = time.monotonic()+timeout
        while time.monotonic()<deadline:
            if b'\n' in buffer:
                line, buffer = buffer.split(b'\n', 1)
                state=json.loads(line)
                if predicate(state): return state
            elif select.select([p.stdout], [], [], .1)[0]:
                data=os.read(p.stdout.fileno(), 65536)
                if not data: break
                buffer += data
        raise AssertionError('State not received')
    def send(action, **params):
        p.stdin.write((json.dumps(dict(action=action, **params))+'\n').encode())
        p.stdin.flush()
    def cmd(action, req, **params):
        send(action, requestId=req, **params)
        return get(lambda s:s.get('ackRequestId')==req)
    try:
        get(lambda _:True)
        concurrent=subprocess.run(launch, env=env, capture_output=True, input=b'',timeout=4)
        assert concurrent.returncode==73 and json.loads(concurrent.stdout)['storageLocked']
        tracks=[]
        for i in range(9):
            f=home/f'test-{i}.ogg'
            f.symlink_to(root/'test-silence.ogg')
            tracks.append(dict(url=str(f), title=f'fixture {i}'))
        state=cmd('testImport', 1, tracks=tracks)
        if not state['mprisBusName'] or state['idle']: state=get(lambda s:s['mprisBusName'] and not s['idle'])
        bus=state['mprisBusName']
        with socket.socket(socket.AF_UNIX) as connection:
            connection.connect(str(next(home.glob('mpv-*/ipc'))))
            stream=connection.makefile('r')
            def mp(*command):
                connection.sendall((json.dumps(dict(command=command,request_id=77))+'\n').encode())
                for line in stream:
                    event=json.loads(line)
                    if event.get('request_id')==77:return event['data'] if 'data' in event else None
            mp('set_property','pause',True)
            subprocess.run(['busctl','--user','set-property',bus,'/org/mpris/MediaPlayer2',
                            'org.mpris.MediaPlayer2.Player','Shuffle','b','true'],check=True)
            state=get(lambda s:s.get('shuffle'))
            expected=[entry['filename'] for entry in mp('get_property','playlist')]
            assert [track['url'] for track in state['queue']]==expected
            state=cmd('playIndex', 2, index=1, queueRevision=state['queueRevision'])
            actual=mp('get_property','playlist')
            assert actual[1]['filename']==state['queue'][1]['url']
        # Replacement fails to open, old committed list survives.
        prior=[track['url'] for track in state['queue']]
        state=cmd('testImport',3,tracks=[dict(url=str(home/'test-missing.ogg'),title='missing')])
        assert [track['url'] for track in state['queue']]==prior, state
        assert 'Предыдущая очередь сохранена' in state['message'],state
        state=cmd('savePlaylist',4,name='A')
        state=cmd('renamePlaylist',5,name='A',newName='B',playlistRevision=state['playlistRevision'])
        assert list(state['savedPlaylists'])==['B']
        state=cmd('removePlaylistTrack',6,name='B',index=0,playlistRevision=state['playlistRevision'])
        assert len(state['savedPlaylists']['B'])==8
        state=cmd('deletePlaylist',7,name='B',playlistRevision=state['playlistRevision'])
        assert not state['savedPlaylists']
        state=cmd('search',8,input='x'*33000)
        assert 'слишком длинная' in state['message']
        print('PASS: exclusive lock, external MPRIS shuffle, failed replacement, playlist edits, oversized request acknowledgement')
    finally:
        if p.poll() is None:
            send('shutdown')
            p.wait(timeout=5)
