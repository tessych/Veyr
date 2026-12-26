"""Local-only validation/reliability tests; never starts playback or accesses network."""
import json, os, pathlib, select, subprocess, tempfile, time

root=pathlib.Path(__file__).resolve().parent.parent
def start(directory):
    env=dict(os.environ,DUX_LOCAL_TEST='1',DUX_LOCAL_TEST_MPRIS='0',
             DUX_LOCAL_DELAY_RESOLVE='1',DUX_LOCAL_STATE_DIR=str(directory))
    return subprocess.Popen(['node',str(root/'local-audio/player.cjs')],env=env,
        stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,bufsize=0)

class Client:
    def __init__(self,directory):
        self.p=start(directory)
        self.buffer=b''
    def write(self,raw):
        view=memoryview(raw)
        while view:
            written=os.write(self.p.stdin.fileno(),view)
            view=view[written:]
    def send(self,action,**args):
        self.write((json.dumps(dict(action=action,**args))+'\n').encode())
    def read(self,predicate,timeout=5):
        deadline=time.monotonic()+timeout
        while time.monotonic()<deadline:
            if b'\n' in self.buffer:
                line,self.buffer=self.buffer.split(b'\n',1)
                state=json.loads(line)
                if predicate(state):return state
            elif select.select([self.p.stdout],[],[],.1)[0]:
                data=os.read(self.p.stdout.fileno(),65536)
                if not data:break
                self.buffer+=data
        raise AssertionError('Timeout waiting for backend state')
    def ack(self,n):
        return self.read(lambda s:s.get('ackRequestId')==n)
    def close(self):
        if self.p.poll() is None:
            self.send('shutdown')
            self.p.wait(timeout=5)
        assert self.p.returncode==0,self.p.stderr.read().decode()

with tempfile.TemporaryDirectory(prefix='dux-limit-test-') as directory:
    client=Client(directory)
    try:
        client.read(lambda s:s.get('type')=='state')
        client.write(b'x'*2_050_000+b'\n')
        error=client.read(lambda s:s.get('protocolError')==1)
        assert 'размер' in error['message']
        client.write(b'null\n')
        client.read(lambda s:s.get('protocolError')==2)
        tracks=[dict(url='https://soundcloud.com/example/track-'+str(i),title=str(i)) for i in range(2)]
        client.send('testImport',requestId=1,tracks=tracks,append=True)
        state=client.ack(1)
        client.send('remove',requestId=2,index=None,queueRevision=state['queueRevision'])
        state=client.ack(2)
        assert len(state['queue'])==2
        client.send('move',requestId=3,**{'from':False,'to':1,'queueRevision':state['queueRevision']})
        assert [t['title'] for t in client.ack(3)['queue']]==['0','1']
        client.send('search',requestId=4,input='synthetic fixture')
        client.read(lambda s:s.get('resolverBusy'))
        client.send('clearSearch',requestId=5)
        state=client.ack(5)
        assert not state['resolverBusy'] and not state['searchResults']
        time.sleep(3.1)
        client.send('savePlaylist',requestId=6,name='AfterCancel')
        assert not client.ack(6)['searchResults']
    finally:
        client.close()

# Non-regular, huge or symlinked store must be preserved/blocked. All targets are dummy.
with tempfile.TemporaryDirectory(prefix='dux-store-test-') as directory:
    d=pathlib.Path(directory)
    target=d/'dummy.json'
    target.write_text('dummy data')
    (d/'library.json').symlink_to(target)
    with (d/'favorites.json').open('wb') as f:f.truncate(5*1024*1024)
    client=Client(d)
    try:
        state=client.read(lambda s:s.get('type')=='state')
        assert state['storageWarning']
    finally:
        client.close()
    assert (d/'library.json').is_symlink() and target.read_text()=='dummy data'
    assert (d/'favorites.json').stat().st_size==5*1024*1024

# Force stdout backpressure with large, but valid, metadata. No URL is played or resolved.
with tempfile.TemporaryDirectory(prefix='dux-ack-test-') as directory:
    d=pathlib.Path(directory)
    tracks=[dict(url='https://soundcloud.com/example/track-'+str(i),title='fixture'*40,artist='dummy'*40,
        album='',duration=0,thumbnail='',source='SoundCloud') for i in range(200)]
    (d/'library.json').write_text(json.dumps(dict(queue=tracks,sourceName='',playlists={},loopMode='off')))
    client=Client(d)
    try:
        # Initial stdout is intentionally left unread for a moment, then two requests go in.
        time.sleep(.3)
        client.write(b'{"action":"savePlaylist","name":"one","requestId":10}\n{"action":"savePlaylist","name":"two","requestId":11}\n')
        seen=set()
        while seen != {10,11}:
            state=client.read(lambda s:s.get('ackRequestId') in (10,11) or s.get('type')=='ack')
            known=state.get('requestId',state.get('ackRequestId'))
            if known in (10,11):seen.add(known)
    finally:
        client.close()

print('PASS: bounded framing, malformed input, strict indices, clearSearch cancellation, bounded storage and reliable ACK under backpressure')
