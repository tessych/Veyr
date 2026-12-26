'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {pathToFileURL} = require('node:url');
const {spawn, spawnSync} = require('node:child_process');
const {once} = require('node:events');
const readline = require('node:readline');
const test = require('node:test');

const root = path.resolve(__dirname, '..');
const track = (n, title = 'Fixture ' + n) => ({
    url: 'https://soundcloud.com/fixture/track-' + n,
    title, artist: 'Fixture artist', album:'Fixture album', duration:30 + n
});
const storedTrack = (n, title) => ({...track(n, title),
    thumbnail:'https://i.ytimg.com/vi/fixture/default.jpg', source:'soundcloud'});
const portable = (playlists = [], favorites = []) => ({
    format:'veyr-library', version:1, playlists, favorites
});
const fixture = portable([
    {name:'A', tracks:[track(1, 'Incoming title'), track(3), track(3)]},
    {name:'B', tracks:[track(4), track(4)]},
], [track(2, 'Incoming favorite'), track(5)]);

function temp() {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'veyr-library-test-'));
    const home = path.join(dir, 'state');
    fs.mkdirSync(home, {mode:0o700});
    const state = {queue:[storedTrack(7)], sourceName:'Original queue', loopMode:'song',
        playlists:{A:[storedTrack(1, 'Local title')], Local:[storedTrack(6)]}};
    const favorites = {favorites:[storedTrack(2, 'Local favorite')]};
    fs.writeFileSync(path.join(home,'library.json'), JSON.stringify(state));
    fs.writeFileSync(path.join(home,'favorites.json'), JSON.stringify(favorites));
    return {dir, home, state, favorites};
}

function record(home) {
    return [fs.readFileSync(path.join(home,'library.json')),fs.readFileSync(path.join(home,'favorites.json'))];
}
function file(home, filename) {return JSON.parse(fs.readFileSync(path.join(home,filename),'utf8'));}
function write(dir, filename, body) {
    const result = path.join(dir,filename);
    fs.writeFileSync(result, JSON.stringify(body), {mode:0o600});
    return result;
}

async function launch(home) {
    const env = {...process.env, DUX_LOCAL_STATE_DIR:home, HOME:home,
        XDG_CONFIG_HOME:home, XDG_STATE_HOME:home, XDG_DATA_HOME:home, XDG_CACHE_HOME:home,
        XDG_RUNTIME_DIR:home, PIPEWIRE_REMOTE:'unavailable-test'};
    for (const name of ['DISPLAY','WAYLAND_DISPLAY','DBUS_SESSION_BUS_ADDRESS','DUX_MEDIA_STATE_DIR','DUX_LOCAL_TEST']) delete env[name];
    const child = spawn(process.execPath,[path.join(root,'local-audio/player.cjs')],{env,stdio:['pipe','pipe','pipe']});
    const lines = readline.createInterface({input:child.stdout});
    let stderr = '', latest, request = 0;
    const events = [];
    let closed = false;
    child.stderr.on('data',buf => stderr += buf.toString());
    child.on('exit',()=>{closed = true;});
    lines.on('line',line => {
        const data = JSON.parse(line);
        events.push(data);
        if (data.type === 'state') latest = data;
    });
    const waitFor = async predicate => {
        for(let i=0;i<500;i++) {
            if(latest && predicate(latest)) return latest;
            if (closed) throw new Error('Controller exited before acknowledgement: ' + stderr);
            await new Promise(r=>setTimeout(r,10));
        }
        throw new Error('Controller acknowledgement timed out: ' + JSON.stringify(latest) + '; stderr: ' + stderr);
    };
    await waitFor(()=>true);
    return {
        get state(){return latest;},
        events,
        async cmd(action, params={}) {
            const requestId=++request;
            child.stdin.write(JSON.stringify({...params,action,requestId})+'\n');
            return waitFor(data=>data.ackRequestId===requestId);
        },
        async stop(){
            if(closed) return;
            const done=once(child,'exit');
            child.stdin.write('{"action":"shutdown"}\n');
            const timeout=setTimeout(()=>child.kill('SIGKILL'),4000);
            try {await done;} finally {clearTimeout(timeout);}
        }
    };
}

const assertQueue = (snapshot, original) => {
    assert.deepEqual(snapshot.queue.map(({identity,...t})=>t), original.queue);
    assert.equal(snapshot.loopMode,original.loopMode);
    assert.equal(snapshot.sourceName,original.sourceName);
    assert.equal(snapshot.idle,true);
    assert.equal(snapshot.running,false);
};
function playlistNames(snapshot){return Object.keys(snapshot.savedPlaylists || {});}
function titles(tracks){return tracks.map(t=>t.title);}
function preview(snapshot){assert.ok(snapshot.backupPreview?.token,'Missing preview token');return snapshot.backupPreview;}
function errorState(snapshot){assert.equal(snapshot.backupPreview ?? null,null);assert.ok(snapshot.message);}

test('portable metadata export (file URI), no overwrite, preview, cancel, merge, replacement, persistent restart',async()=>{
    const f=temp();
    let c;
    try {
        c=await launch(f.home);
        const baseline=record(f.home);
        assertQueue(c.state,f.state);
        const exp=path.join(f.dir,'new library.veyr.json');
        let s=await c.cmd('backupExport',{file:pathToFileURL(exp).href});
        assert.equal(s.running,false);
        assert.deepEqual(record(f.home),baseline);
        assert.deepEqual(file(f.dir,path.basename(exp)),portable(
            [{name:'A',tracks:[track(1,'Local title')]},{name:'Local',tracks:[track(6)]}],
            [track(2,'Local favorite')]));
        const oldBytes=fs.readFileSync(exp);
        await c.cmd('backupExport',{file:exp});
        assert.deepEqual(fs.readFileSync(exp),oldBytes);
        const src=write(f.dir,'input.veyr.json',fixture);
        s=await c.cmd('backupPreview',{file:pathToFileURL(src).href});
        let p=preview(s);
        assert.equal(p.playlists,2); assert.equal(p.conflicts,1);
        assert.ok(p.tracks>=3 && p.tracks<=5); assert.equal(p.favorites,2);
        assert.equal(p.localPlaylists,2); assert.equal(p.localFavorites,1);
        assert.equal(p.mergeAllowed,true);
        assert.deepEqual(record(f.home),baseline); assertQueue(s,f.state);
        s=await c.cmd('backupCancel');
        assert.equal(s.backupPreview ?? null,null);
        await c.cmd('backupApply',{token:p.token,mode:'replace'});
        assert.deepEqual(record(f.home),baseline);
        s=await c.cmd('backupPreview',{file:src});
        p=preview(s);
        s=await c.cmd('backupApply',{token:p.token,mode:'merge'});
        assert.equal(s.backupPreview ?? null,null);
        assert.deepEqual(playlistNames(s),['A','Local','B']);
        assert.deepEqual(titles(s.savedPlaylists.A),['Local title','Fixture 3']);
        assert.deepEqual(titles(s.savedPlaylists.Local),['Fixture 6']);
        assert.deepEqual(titles(s.savedPlaylists.B),['Fixture 4']);
        assert.deepEqual(titles(s.favorites),['Local favorite','Fixture 5']);
        assertQueue(s,f.state);
        const merged=record(f.home);
        await c.cmd('backupApply',{token:p.token,mode:'replace'});
        assert.deepEqual(record(f.home),merged);
        await c.stop();
        c=await launch(f.home);
        assert.deepEqual(titles(c.state.savedPlaylists.A),['Local title','Fixture 3']);
        assert.deepEqual(titles(c.state.favorites),['Local favorite','Fixture 5']);
        assertQueue(c.state,f.state);
        s=await c.cmd('backupPreview',{file:src});
        s=await c.cmd('backupApply',{token:preview(s).token,mode:'replace'});
        assert.deepEqual(playlistNames(s),['A','B']);
        assert.deepEqual(titles(s.savedPlaylists.A),['Incoming title','Fixture 3','Fixture 3']);
        assert.deepEqual(titles(s.savedPlaylists.B),['Fixture 4','Fixture 4']);
        assert.deepEqual(titles(s.favorites),['Incoming favorite','Fixture 5']);
        assertQueue(s,f.state);
        await c.stop();
        c=await launch(f.home);
        assert.deepEqual(playlistNames(c.state),['A','B']);
        assert.deepEqual(titles(c.state.savedPlaylists.A),['Incoming title','Fixture 3','Fixture 3']);
        assert.deepEqual(titles(c.state.favorites),['Incoming favorite','Fixture 5']);
        assertQueue(c.state,f.state);
    } finally {if(c) await c.stop(); fs.rmSync(f.dir,{recursive:true,force:true});}
});

test('stale preview cannot replace a changed library; invalid mode cannot commit',async()=>{
    const f=temp(); let c;
    try {
        const src=write(f.dir,'input.veyr.json',fixture);
        c=await launch(f.home);
        let s=await c.cmd('backupPreview',{file:src});
        const stale=preview(s).token;
        await c.cmd('renamePlaylist',{name:'Local',newName:'Renamed',playlistRevision:s.playlistRevision});
        const current=record(f.home);
        s=await c.cmd('backupApply',{token:stale,mode:'replace'});
        assert.deepEqual(record(f.home),current);
        assert.ok(playlistNames(s).includes('Renamed'));
        s=await c.cmd('backupPreview',{file:src});
        const token=preview(s).token;
        await c.cmd('backupApply',{token,mode:'invalid'});
        assert.deepEqual(record(f.home),current);
    } finally {if(c) await c.stop(); fs.rmSync(f.dir,{recursive:true,force:true});}
});

test('strict invalid schema, private URL, unsupported format, bounded file and regular-file imports',async()=>{
    const f=temp(); let c;
    try {
        const invalid = [
            {...fixture,version:2},
            {...fixture,format:'other'},
            {...fixture,cookies:'DO NOT STORE'},
            portable([{name:'A',tracks:[{...track(1),secret_token:'fixture'}]}]),
            portable([{name:'A',tracks:[{...track(1),url:'https://soundcloud.com/fixture/track-1?secret_token=private'}]}]),
            portable([{name:'A',tracks:[{...track(1),url:'file:///tmp/fixture.wav'}]}]),
            portable([{name:'A',tracks:[{...track(1),duration:'30'}]}]),
            portable([{name:'A',tracks:[{...track(1),title:''}]}]),
            portable([{name:'A',tracks:[]},{name:'A',tracks:[]}]),
            portable([{name:'__proto__',tracks:[]}]),
            portable([{name:'A',tracks:Array.from({length:201},(_,i)=>track(i+1))}]),
            portable(Array.from({length:41},(_,i)=>({name:'List '+i,tracks:[]}))),
            portable([],Array.from({length:201},(_,i)=>track(i+1))),
            portable([],[track(1),track(1)]),
        ];
        const paths=invalid.map((value,i)=>write(f.dir,'invalid-'+i+'.veyr.json',value));
        const good=write(f.dir,'valid.veyr.json',fixture);
        paths.push(path.join(f.dir,'link.veyr.json'));
        fs.symlinkSync(good,paths.at(-1));
        const fifo=path.join(f.dir,'fifo.veyr.json');
        assert.equal(spawnSync('mkfifo',[fifo]).status,0);
        paths.push(fifo);
        const huge=path.join(f.dir,'oversize.veyr.json');
        fs.closeSync(fs.openSync(huge,'w'));
        fs.truncateSync(huge,16*1024*1024+1);
        paths.push(huge);
        const malformed=path.join(f.dir,'bad-utf8.veyr.json');
        fs.writeFileSync(malformed,Buffer.from([0x7b,0xff,0x7d]));
        paths.push(malformed, f.dir, 'https://example.invalid/file.veyr.json');
        c=await launch(f.home);
        const baseline=record(f.home);
        for(const candidate of paths) {
            const s=await c.cmd('backupPreview',{file:candidate});
            errorState(s);
            assert.deepEqual(record(f.home),baseline,candidate);
            assertQueue(s,f.state);
        }
        for (const candidate of [path.join(f.dir,'wrong.txt'),good,paths[invalid.length],fifo]) {
            const s=await c.cmd('backupExport',{file:candidate});
            assert.ok(s.message);
            assert.deepEqual(record(f.home),baseline);
        }
        assert.equal(fs.existsSync(path.join(f.dir,'wrong.txt')),false);
        assert.deepEqual(file(f.dir,'valid.veyr.json'),fixture);
        assert.equal(fs.lstatSync(paths[invalid.length]).isSymbolicLink(),true);
        assert.equal(fs.lstatSync(fifo).isFIFO(),true);
    } finally {if(c) await c.stop(); fs.rmSync(f.dir,{recursive:true,force:true});}
});

test('merge exceeding cap is not committed; replacement remains available',async()=>{
    const f=temp(); let c;
    try{
        const many=Object.fromEntries(Array.from({length:40},(_,i)=>['List '+i,[storedTrack(i+1)]]));
        fs.writeFileSync(path.join(f.home,'library.json'),JSON.stringify({...f.state,playlists:many}));
        const source=write(f.dir,'input.veyr.json',portable([{name:'New',tracks:[track(100)]}],[]));
        c=await launch(f.home);
        let s=await c.cmd('backupPreview',{file:source});
        const token=preview(s).token;
        assert.equal(s.backupPreview.mergeAllowed,false);
        const baseline=record(f.home);
        await c.cmd('backupApply',{token,mode:'merge'});
        assert.deepEqual(record(f.home),baseline);
        s=await c.cmd('backupPreview',{file:source});
        s=await c.cmd('backupApply',{token:preview(s).token,mode:'replace'});
        assert.deepEqual(playlistNames(s),['New']);
        assert.deepEqual(s.favorites,[]);
        assertQueue(s,f.state);
    }finally{if(c) await c.stop();fs.rmSync(f.dir,{recursive:true,force:true});}
});

test('partially applied restore is rolled back on restart, including originally absent store',async()=>{
    for (const favoritesExisted of [true,false]) {
        const f=temp(); let c;
        try {
            const pending=path.join(f.home,'.restore-pending-v1');
            fs.mkdirSync(pending);
            if (!favoritesExisted) fs.unlinkSync(path.join(f.home,'favorites.json'));
            fs.linkSync(path.join(f.home,'library.json'),path.join(pending,'library.json'));
            if(favoritesExisted) fs.linkSync(path.join(f.home,'favorites.json'),path.join(pending,'favorites.json'));
            fs.writeFileSync(path.join(pending,'manifest'),JSON.stringify([true,favoritesExisted]));
            // Simulate a crash after the first or second atomic write, but before journal commit.
            const next=path.join(f.home,'staged');
            fs.writeFileSync(next,JSON.stringify({...f.state,playlists:{Partial:[storedTrack(101)]}}));
            fs.renameSync(next,path.join(f.home,'library.json'));
            fs.writeFileSync(next,JSON.stringify({favorites:[storedTrack(102)]}));
            fs.renameSync(next,path.join(f.home,'favorites.json'));
            c=await launch(f.home);
            assert.deepEqual(playlistNames(c.state),['A','Local']);
            assert.deepEqual(titles(c.state.favorites),favoritesExisted?['Local favorite']:[]);
            assert.deepEqual(file(f.home,'library.json'),f.state);
            if (favoritesExisted) assert.deepEqual(file(f.home,'favorites.json'),f.favorites);
            else assert.equal(fs.existsSync(path.join(f.home,'favorites.json')),false);
            assert.equal(fs.existsSync(pending),false);
            assertQueue(c.state,f.state);
        } finally {if(c) await c.stop();fs.rmSync(f.dir,{recursive:true,force:true});}
    }
});

test('corrupt storage blocks a restore without destroying original bytes',async()=>{
    const f=temp(); let c;
    try {
        fs.writeFileSync(path.join(f.home,'favorites.json'),'{corrupt fixture');
        const baseline=record(f.home);
        const src=write(f.dir,'input.veyr.json',fixture);
        c=await launch(f.home);
        assert.ok(c.state.storageWarning);
        let s=await c.cmd('backupPreview',{file:src});
        if (s.backupPreview?.token) s=await c.cmd('backupApply',{token:s.backupPreview.token,mode:'replace'});
        assert.ok(s.message);
        assert.deepEqual(record(f.home),baseline);
    } finally {if(c) await c.stop();fs.rmSync(f.dir,{recursive:true,force:true});}
});
