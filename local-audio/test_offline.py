"""Exercise yt-dlp with synthetic local fixtures with and without license metadata, playlist cache and silent mpv with missing originals."""
import json, os, subprocess, tempfile, wave, select, time
from pathlib import Path

root = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='veyr-') as tmp:
    d=Path(tmp)
    wrapper=d/'yt-dlp'
    wrapper.write_text('''#!/usr/bin/python3
import os,sys,pathlib
track=pathlib.Path(sys.argv[-1]).stem[-1]
fixture=os.path.join(os.environ["DUX_LOCAL_STATE_DIR"],track+".json")
os.execv("/usr/bin/yt-dlp",["yt-dlp","--enable-file-urls","--load-info-json",fixture]+sys.argv[1:-2])
''')
    wrapper.chmod(0o700)
    tracks=[]
    for title in ['A','B']:
        tracks.append(dict(title=title,url=str(root/('test-missing-'+title+'.wav'))))
        with wave.open(str(d/(title+'.wav')), 'w') as w:
            w.setparams((1,2,8000,0,'NONE',''))
            w.writeframes(bytes(80000))
        fixture=dict(title=title,id=title,url=(d/(title+'.wav')).as_uri(),ext='wav',
                     license='CC0',extractor='generic',extractor_key='Generic',vcodec='none',acodec='pcm_s16le')
        if title=='B': fixture.pop('license')
        (d/(title+'.json')).write_text(json.dumps(fixture))
    env=dict(os.environ,DUX_LOCAL_TEST='1',DUX_LOCAL_STATE_DIR=tmp,XDG_RUNTIME_DIR=tmp,
             DUX_LOCAL_TEST_MPRIS='0',PATH=tmp+':'+os.environ['PATH'])
    p=subprocess.Popen(['node',str(root/'local-audio/player.cjs')],env=env,
                       stdin=subprocess.PIPE,stdout=subprocess.PIPE,bufsize=0)
    def send(action,**kwargs):
        p.stdin.write((json.dumps(dict(action=action,**kwargs))+'\n').encode())
    def until(check):
        deadline=time.monotonic()+10
        s={}
        while time.monotonic()<deadline and select.select([p.stdout],[],[],10)[0]:
            s=json.loads(p.stdout.readline())
            if check(s):return s
        raise AssertionError(s)
    try:
        send('testImport',tracks=tracks,append=True,requestId=1)
        state=until(lambda s:s['ackRequestId']==1)
        send('savePlaylist',name='Test',queueRevision=state['queueRevision'],requestId=2)
        state=until(lambda s:s['ackRequestId']==2)
        send('offlineCopies',source='playlist',name='Test',playlistRevision=state['playlistRevision'])
        state=until(lambda s:all(t['offline'] for t in s['queue']))
        for file in d.glob('*.wav'):file.unlink()
        send('loadPlaylist',name='Test',playlistRevision=state['playlistRevision'],requestId=3)
        state=until(lambda s:s['ackRequestId']==3)
        assert state['running'] and not state['idle'] and state['pos']==0,state
        send('next')
        until(lambda s:s['pos']==1 and not s['idle'])
        print('PASS: two offline tracks, playlist playback without original files')
    finally:
        send('shutdown')
        p.wait(timeout=6)
