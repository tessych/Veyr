"""Offline click-to-feedback test: fake MPV delays file-loaded, never opens a URL."""
import json, os, pathlib, queue, subprocess, tempfile, threading, time

ROOT = pathlib.Path(__file__).resolve().parents[1]
FAKE = r'''#!/usr/bin/env node
const net=require('node:net'),fs=require('node:fs');
let entries=[],id=0,pos=-1,pause=false,loopFile='no',loopPlaylist='no',loadTimer;
const addr=process.argv.find(x=>x.startsWith('--input-ipc-server=')).split('=').slice(1).join('=');
net.createServer(s=>{
 const observations={};
 const send=o=>s.write(JSON.stringify(o)+'\n');
 const value=p=>({'playlist':entries,'idle-active':pos<0,'playlist-pos':pos,'pause':pause,'loop-file':loopFile,'loop-playlist':loopPlaylist}[p]);
 const notify=p=>{if(observations[p])send({event:'property-change',name:p,data:value(p)});};
 const changed=()=>['playlist','idle-active','playlist-pos','pause'].forEach(notify);
 const stop=()=>{clearTimeout(loadTimer);if(pos>=0&&entries[pos])send({event:'end-file',playlist_entry_id:entries[pos].id,reason:'stop'});pos=-1;entries=[];changed()};
 const start=i=>{
   clearTimeout(loadTimer);
   pos=i; changed();const chosen=entries[i];
   fs.appendFileSync(process.env.FAKE_OPEN_LOG,chosen.filename+'\n');
   send({event:'start-file',playlist_entry_id:chosen.id});
   // Simulate an external MPRIS Stop during opening for one synthetic item.
   loadTimer=chosen.filename.endsWith('track-63') ? setTimeout(stop,60) : setTimeout(()=>{
     send({event:'client-message',args:['veyr-resolver-ready','999999']});
     send({event:'client-message',args:['veyr-resolver-ready',String(chosen.id),'secret-fixture']});
     send({event:'client-message',args:['veyr-resolver-ready',String(chosen.id)]});
     send({event:'client-message',args:['veyr-resolver-ready',String(chosen.id)]});
     send({event:'file-loaded'});
   },900);
 };
 let buffer='';
 s.on('data',b=>{buffer+=b;let end;while((end=buffer.indexOf('\n'))>=0){
  const c=JSON.parse(buffer.slice(0,end));buffer=buffer.slice(end+1);const [op,a,b,...rest]=c.command;let data;
  switch(op){
   case 'observe_property':observations[b]=a;notify(b);break;
   case 'get_property':data=value(a);break;
   case 'set_property':if(a==='pause'){pause=b;if(!pause&&pos>=0)send({event:'playback-restart'});}if(a==='loop-file')loopFile=b;if(a==='loop-playlist')loopPlaylist=b;notify(a);break;
   case 'stop':stop();break;
   case 'playlist-clear':entries=[];pos=-1;changed();break;
   case 'loadfile':if(b==='replace')stop();entries.push({id:++id,filename:a});if(b==='replace')start(0);else changed();data={playlist_entry_id:id};break;
   case 'playlist-play-index':start(a);break;
   default:throw Error(op);
  }send({request_id:c.request_id,error:'success',data});
 }});
}).listen(addr);
'''
with tempfile.TemporaryDirectory(prefix='veyr-open-') as tmp:
    d=pathlib.Path(tmp); exe=d/'mpv'; exe.write_text(FAKE);exe.chmod(0o700)
    log=d/'fake-open.log'; timing=d/'timing.log'
    env=dict(os.environ,PATH=f'{d}:{os.environ["PATH"]}',DUX_LOCAL_TEST='1',DUX_LOCAL_DELAY_RESOLVE='1',DUX_LOCAL_STATE_DIR=str(d/'state'),XDG_RUNTIME_DIR=tmp,FAKE_OPEN_LOG=str(log),VEYR_PLAYBACK_TIMING='1')
    with timing.open('w') as diagnostics:
        p=subprocess.Popen(['node', str(ROOT/'local-audio/player.cjs')],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=diagnostics,text=True)
    results=queue.Queue()
    threading.Thread(target=lambda:[results.put(json.loads(l)) for l in p.stdout],daemon=True).start()
    def until(cond,timeout=6):
        deadline=time.monotonic()+timeout
        while time.monotonic()<deadline:
            val=results.get(timeout=max(.001,deadline-time.monotonic()))
            if val.get('type')=='state' and cond(val):return val
        raise AssertionError('state timeout')
    def send(action,**kwargs):
        p.stdin.write(json.dumps(dict(action=action,**kwargs))+'\n');p.stdin.flush()
    def track(n):return dict(title='Synthetic '+str(n),url='https://soundcloud.com/fixture/track-'+str(n),artist='',album='')
    try:
        until(lambda s:True)
        send('testImport',tracks=[track(i) for i in range(8)],append=True,requestId=1)
        s=until(lambda s:s.get('ackRequestId')==1)
        send('playIndex',index=5,queueRevision=s['queueRevision'],requestId=2)
        s=until(lambda s:s.get('ackRequestId')==2)
        assert s['current']['title']=='Synthetic 5' and not s['openingTrack'],s
        assert log.read_text().splitlines()==[track(5)['url']],log.read_text()
        send('search',input='fixture',requestId=3)
        s=until(lambda s:s.get('ackRequestId')==3 and not s['busy'])
        assert s['searchResults'][0]['title']=='Fixture result'
        before=time.monotonic();send('selectSearchResult',index=0,resultsRevision=s['resultsRevision'],requestId=4)
        pending=until(lambda s:s.get('openingTrack'))
        elapsed=time.monotonic()-before
        assert elapsed<.4 and pending['openingTrackTitle']=='Fixture result' and pending['current']['title']=='Synthetic 5' and pending['ackRequestId']!=4,pending
        ready=until(lambda s:s.get('ackRequestId')==4)
        total=time.monotonic()-before
        assert total>=.85 and not ready['openingTrack'] and ready['current']['title']=='Fixture result'
        assert len(log.read_text().splitlines())==2
        # Stop must interrupt a slow open, not wait for file-loaded then stop it.
        previous=ready['queue']
        send('testImport',tracks=[track(42)],requestId=6)
        pending=until(lambda s:s.get('openingTrackTitle')=='Synthetic 42' and s['ackRequestId']!=6)
        deadline=time.monotonic()+1
        while len(log.read_text().splitlines())<3 and time.monotonic()<deadline: time.sleep(.005)
        tick=time.monotonic()
        send('stop',requestId=7)
        stopped=until(lambda s:s.get('ackRequestId')==7 and s['idle'] and not s['openingTrack'])
        stop_elapsed=time.monotonic()-tick
        assert stop_elapsed<.65,(stop_elapsed,stopped)
        assert stopped['queue']==previous and stopped['current'] is None,stopped
        assert stopped['queueRevision']==ready['queueRevision'] and stopped['localPlaySerial']==ready['localPlaySerial']
        # Two lines in one stdin chunk: don't launch the superseded request.
        n=len(log.read_text().splitlines())
        p.stdin.write('\n'.join(json.dumps(c) for c in [
            dict(action='testImport',tracks=[track(61)],requestId=8),
            dict(action='stop',requestId=9)])+'\n');p.stdin.flush()
        batch=until(lambda s:s.get('ackRequestId')==9)
        assert batch['idle'] and batch['queue']==previous and len(log.read_text().splitlines())==n,batch
        # External controller can stop MPV before file-loaded. Do not wait the whole timeout.
        before_external=time.monotonic()
        send('testImport',tracks=[track(63)],requestId=10)
        ext=until(lambda s:s.get('ackRequestId')==10)
        external_elapsed=time.monotonic()-before_external
        assert external_elapsed<1.5 and ext['idle'] and ext['queue']==previous and not ext['openingTrack'],(external_elapsed,ext)
        # A later Play must still work (fresh transaction, no poisoned waiter).
        send('playIndex',index=0,queueRevision=ext['queueRevision'],requestId=11)
        recovered=until(lambda s:s.get('ackRequestId')==11)
        assert recovered['current']==previous[0] and not recovered['idle']
        send('stop',requestId=12)
        normal=until(lambda s:s.get('ackRequestId')==12)
        assert normal['idle'] and normal['queue']==previous and normal['running'] and normal['message']=='',normal
        samples=[json.loads(line[len('VEYR_TIMING '):]) for line in timing.read_text().splitlines() if line.startswith('VEYR_TIMING ')]
        assert [sample['stage'] for sample in samples[:5]]==['command','start-file','resolver-ready','file-loaded','playback-restart'],samples
        assert samples[2]['commandMs']>=850 and samples[3]['commandMs']>=samples[2]['commandMs'] and samples[4]['commandMs']>=samples[3]['commandMs'],samples
        assert all(set(sample)<= {'stage','commandMs','requestMs'} and sample['commandMs']>=0 for sample in samples),samples
        assert all('requestMs' in sample and sample['requestMs']>=sample['commandMs'] for sample in samples[:5]),samples
        print('PASS timing samples contain only stages and numeric durations:',samples[:5])
        print('PASS batched Play/Stop, external Stop during open, subsequent Play and ordinary Stop.')
        print(f'PASS stop during pending open: {stop_elapsed*1000:.0f} ms; previous queue retained.')
        print(f'PASS cold nonzero index opens only selected entry; feedback {elapsed*1000:.0f} ms, fake provider completion {total*1000:.0f} ms, old metadata until commit.')
    finally:
        send('shutdown');p.wait(timeout=5)
