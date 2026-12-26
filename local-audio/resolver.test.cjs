'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {resolve, normalizedInput, normalizeEntry} = require('./resolver.cjs');
test('public supported playlist and search inputs, unsafe schemes rejected',()=>{
    assert.equal(normalizedInput('a good song'),'ytsearch1:a good song');
    assert.equal(normalizedInput('soundcloud.com/example/sets/music'),'https://soundcloud.com/example/sets/music');
    assert.throws(()=>normalizedInput('file:///etc/passwd'));
    assert.throws(()=>normalizedInput('http://localhost:80/'));
    assert.throws(()=>normalizedInput('https://name:pass@soundcloud.com/song'));
    assert.throws(()=>normalizedInput('https://accounts.spotify.com/'));
});
test('flat playlist ordering, canonical links, artist/art metadata, 200 cap',async()=>{
    const entries = Array.from({length:205},(_,i)=>({id:'A'+String(i).padStart(10,'0'),title:'Item '+i,uploader:'Artist',duration:80,thumbnail:'https://i.ytimg.com/example.jpg',ie_key:'Youtube'}));
    const result=await resolve('https://www.youtube.com/playlist?list=TEST',async(file,args)=>{
        assert.equal(file,'yt-dlp');
        assert.ok(args.includes('--flat-playlist'));
        assert.ok(!args.includes('--no-playlist'));
        assert.ok(args.includes('--ignore-config'));
        assert.ok(args.includes('--skip-download'));
        assert.ok(args.includes('1:200'));
        return {stdout:JSON.stringify({title:'Playlist',entries})};
    });
    assert.equal(result.tracks.length,200);
    assert.equal(result.tracks[0].title,'Item 0');
    assert.equal(result.tracks.at(-1).title,'Item 199');
    assert.equal(result.tracks[0].artist,'Artist');
    assert.equal(result.tracks[0].source,'YouTube');
    assert.equal(result.tracks[0].thumbnail,'https://i.ytimg.com/example.jpg');
    assert.equal(result.tracks[0].url,'https://www.youtube.com/watch?v=A0000000000');
});
test('SoundCloud item normalized, unknown thumbnail excluded',()=>{
    assert.equal(normalizeEntry({title:'Track',webpage_url:'https://soundcloud.com/artist/track',artist:'Artist',thumbnail:'https://example.org/image'}).source,'SoundCloud');
    assert.equal(normalizeEntry({title:'Track',webpage_url:'https://soundcloud.com/artist/track',thumbnail:'https://example.org/image'}).thumbnail,'');
});

test('search returns five individual SoundCloud results, no playback or download',async()=>{
    const entries=Array.from({length:7},(_,i)=>({title:"Match "+i,url:"https://soundcloud.com/artist/track-"+i,uploader:"Artist",duration:180,thumbnail:"https://i1.sndcdn.com/artworks-example-original.jpg"}));
    const result=await resolve("test query",async(file,args)=>{
        assert.ok(args.includes("scsearch5:test query"));
        assert.ok(args.includes("1:5"));
        assert.ok(args.includes("--skip-download"));
        return {stdout:JSON.stringify({entries})};
    },undefined,{searchOnly:true,provider:"soundcloud"});
    assert.equal(result.tracks.length,5);
    assert.equal(result.tracks[4].title,"Match 4");
});

test('single track text lookup respects provider; explicit links take precedence',async()=>{
    const entry={title:"Example",url:"https://soundcloud.com/artist/track",artist:"Author",duration:180,thumbnail:"https://i1.sndcdn.com/artworks-example-original.jpg"};
    for(const [input,provider,wanted] of [["test query","soundcloud","scsearch1:test query"],["test query","youtube","ytsearch1:test query"],["https://soundcloud.com/artist/track","youtube","https://soundcloud.com/artist/track"],["test query","youtube","ytsearch5:test query"]]){
        await resolve(input,async(file,args)=>{assert.equal(args.at(-1),wanted);return {stdout:JSON.stringify(entry)};},undefined,{provider,searchOnly:wanted.startsWith("ytsearch5:")});
    }
});

test('scheme-less SoundCloud and YouTube subdomains are links, not search terms', () => {
    assert.equal(normalizedInput('on.soundcloud.com/example'), 'https://on.soundcloud.com/example');
    assert.equal(normalizedInput('m.youtube.com/watch?v=A0000000000'), 'https://m.youtube.com/watch?v=A0000000000');
    assert.equal(normalizedInput('music.youtube.com/watch?v=A0000000000'), 'https://music.youtube.com/watch?v=A0000000000');
    assert.equal(normalizedInput('a song with words'), 'ytsearch1:a song with words');
});


test('nested collections are never accepted as individual MPV tracks', async () => {
    const nested = [
        {_type:'playlist', title:'Nested YT', url:'https://www.youtube.com/playlist?list=PLnested'},
        {_type:'multi_video', title:'Nested SC', url:'https://soundcloud.com/example/sets/nested'},
        {title:'Set masquerading as a track', url:'https://soundcloud.com/example/sets/nested'},
        {title:'Profile tracks', url:'https://soundcloud.com/example/tracks'},
        {title:'Shortener not resolved to actual track', url:'https://on.soundcloud.com/example'},
    ];
    for (const entry of nested) assert.equal(normalizeEntry(entry), null);
    assert.equal(normalizeEntry({title:'Unknown bare ID', id:'A0000000000'}), null);
    assert.equal(normalizeEntry({title:'Actual YT', url:'https://music.youtube.com/watch?v=A0000000000&list=PLnested'}).url, 'https://www.youtube.com/watch?v=A0000000000');
    const track={title:'Actual SC', url:'https://soundcloud.com/example/track', thumbnails:{}};
    const result=await resolve('https://soundcloud.com/example/sets/nested',async()=>({stdout:JSON.stringify({entries:[...nested,track]})}));
    assert.equal(result.tracks.length, 1);
    assert.equal(result.tracks[0].title,'Actual SC');
    assert.equal(result.skipped, nested.length);
});


test('complete search result keeps its full public title and artwork; makes no detail request', async () => {
    let calls = 0;
    const entry = {
        title: 'A full title — Live recording, second version',
        track: 'Embedded shorter song name',
        artists: ['Artist One', 'Artist Two'],
        webpage_url: 'https://www.youtube.com/watch?v=A0000000000',
        duration: 312, thumbnail: 'https://i.ytimg.com/vi/A0000000000/hq720.jpg'
    };
    const result = await resolve('example', async (_file, args) => {
        calls++; assert.ok(args.includes('--flat-playlist'));
        return {stdout: JSON.stringify({entries: [entry]})};
    }, undefined, {searchOnly:true});
    assert.equal(calls, 1);
    assert.equal(result.tracks[0].title, entry.title);
    assert.equal(result.tracks[0].artist, 'Artist One, Artist Two');
    assert.equal(result.tracks[0].thumbnail, entry.thumbnail);
    assert.equal(result.tracks[0].duration, 312);
});

test('missing search fields hydrate only missing results, preserve ordering and original title', async () => {
    const base = 'https://soundcloud.com/example/';
    const cover = 'https://i1.sndcdn.com/artworks-valid-original.jpg';
    const entries = [
        {title:'Full flat title', track:'Short tag', url:base+'first',duration:190},
        {title:'Already complete', url:base+'complete',artist:'Existing author',duration:180,thumbnail:cover},
        {url:base+'missing-title',artist:'Original author'},
        {title:'With invalid artwork candidate',url:base+'variant',artist:'Variant author',duration:100,
         thumbnail:'http://example.org/unsafe',thumbnails:[{url:cover},{url:'https://example.org/wrong'}]},
        {title:'With failed details',url:base+'failed'},
    ];
    const ac = new AbortController();
    const detailUrls = [];
    let active=0, maximum=0;
    const result = await resolve('example', async (_file,args,opts)=>{
        if (args.includes('--flat-playlist')) return {stdout:JSON.stringify({entries})};
        assert.ok(args.includes('--skip-download'));
        assert.ok(args.includes('--no-playlist'));
        assert.equal(opts.signal, ac.signal);
        assert.equal(opts.timeout, 8000);
        const url=args.at(-1);
        detailUrls.push(url);
        active++; maximum=Math.max(active,maximum);
        await new Promise(r=>setTimeout(r,15));
        active--;
        if (url.endsWith('failed')) throw Error('unavailable');
        return {stdout:JSON.stringify({title:'Detailed title', webpage_url:url, artist:'Detailed author',
          duration:210, thumbnail:cover, album:'Album'})};
    },ac.signal,{searchOnly:true,provider:'soundcloud'});
    assert.deepEqual(detailUrls.sort(),[base+'first',base+'missing-title',base+'failed'].sort());
    assert.ok(maximum<=3);
    assert.deepEqual(result.tracks.map(t=>t.title),['Full flat title','Already complete','Detailed title','With invalid artwork candidate','With failed details']);
    assert.equal(result.tracks[0].artist,'Detailed author');
    assert.equal(result.tracks[0].duration,190);
    assert.equal(result.tracks[0].thumbnail,cover);
    assert.equal(result.tracks[2].artist,'Original author');
    assert.equal(result.tracks[3].thumbnail,cover);
    assert.equal(result.tracks[4].artist,'');
    assert.equal(result.tracks[4].thumbnail,'');
    assert.equal(result.tracks[4].duration,0);
});

test('cancelling search interrupts all active detail requests and never starts pending ones', async () => {
    const ac = new AbortController();
    const entries=Array.from({length:5},(_,i)=>({title:'Result '+i,url:'https://soundcloud.com/example/track-'+i}));
    let started=0, aborted=0;
    const result=resolve('test',async(_file,args,opts)=>{
        if (args.includes('--flat-playlist')) return {stdout:JSON.stringify({entries})};
        return new Promise((_,reject)=>{
            started++;
            opts.signal.addEventListener('abort',()=>{aborted++; reject(new Error('aborted'));},{once:true});
            if (started===3) queueMicrotask(()=>ac.abort());
        });
    },ac.signal,{searchOnly:true,provider:'soundcloud'});
    await assert.rejects(result,{name:'AbortError'});
    assert.equal(started,3);
    assert.equal(aborted,3);
});

test('detail response for different track cannot overwrite metadata', async () => {
    const url='https://soundcloud.com/example/original';
    const result=await resolve('example',async(_file,args)=>({stdout:JSON.stringify(args.includes('--flat-playlist')
        ? {entries:[{title:'Original title',url}]}
        : {title:'Wrong detail',url:'https://soundcloud.com/example/other',artist:'Wrong artist',duration:123,thumbnail:'https://i1.sndcdn.com/artworks-other-original.jpg'})}), undefined,{searchOnly:true});
    assert.equal(result.tracks[0].title,'Original title');
    assert.equal(result.tracks[0].artist,'');
    assert.equal(result.tracks[0].thumbnail,'');
});

test('explicit collection preview keeps 200 ordered tracks, count and title instead of five', async () => {
    const entries=Array.from({length:201},(_,i)=>({
        title:'Track '+i, url:'https://soundcloud.com/artist/song-'+i,
        artist:'Artist',duration:100,thumbnail:'https://i1.sndcdn.com/artworks-test-original.jpg'
    }));
    let calls=0;
    const input='https://soundcloud.com/artist/sets/list';
    const result=await resolve(input,async(_file,args)=> {
        calls++; assert.ok(args.includes('1:201')); assert.equal(args.at(-1),input);
        return {stdout:JSON.stringify({title:'Collection',uploader:'Owner',playlist_count:350,entries})};
    }, undefined,{searchOnly:true,provider:'youtube'});
    assert.equal(calls,1);
    assert.equal(result.tracks.length,200);
    assert.equal(result.tracks.at(-1).title,'Track 199');
    assert.equal(result.collection.title,'Collection');
    assert.equal(result.collection.creator,'Owner');
    assert.equal(result.collection.count,200);
    assert.equal(result.collection.totalCount,350);
    assert.equal(result.collection.truncated,true);
    assert.equal(result.collection.skipped,0);
    assert.equal(result.collection.thumbnail,entries[0].thumbnail);
});

test('flat collection fallback hydrates only first five and retains ordered URL-only rows', async()=>{
    const entries=Array.from({length:20},(_,i)=>({url:'https://soundcloud.com/artist/song-'+i}));
    let details=0;
    const result=await resolve('https://soundcloud.com/artist/sets/example',async(_file,args)=>{
       if(args.includes('--flat-playlist')) return {stdout:JSON.stringify({title:'Example',entries})};
       details++; return {stdout:JSON.stringify({url:args.at(-1),title:'Detail '+args.at(-1).split('-').at(-1)})};
    },undefined,{searchOnly:true});
    assert.equal(details,5);
    assert.equal(result.tracks.length,20);
    assert.equal(result.tracks[4].title,'Detail 4');
    assert.equal(result.tracks[5].title,'Трек — название недоступно');
    assert.equal(result.tracks[19].url,entries[19].url);
    assert.equal(result.collection.truncated,false);
});

test('private SoundCloud playlist token never reaches downloader',async()=>{
    for(const input of ['https://soundcloud.com/artist/sets/list/s-private',
                        'https://soundcloud.com/artist/sets/list?secret_token=s-private']) {
        let calls=0;
        await assert.rejects(resolve(input,async()=>{calls++;},undefined,{searchOnly:true}), /открытые плейлисты/);
        assert.equal(calls,0);
    }
});

test('colon search text remains ordinary text, only exact HTTPS public media hosts are accepted',()=>{
    assert.equal(normalizedInput('Artist: a song'),'ytsearch1:Artist: a song');
    const {trackUrl}=require('./resolver.cjs');
    for(const url of ['http://soundcloud.com/artist/track','https://unknown.soundcloud.com/artist/track',
        'https://soundcloud.com/artist/track?secret_token=s-private','https://soundcloud.com/artist/track/s-private']) {
        assert.equal(trackUrl(url),null);
        assert.throws(()=>normalizedInput(url));
    }
    assert.equal(trackUrl('https://www.soundcloud.com/artist/track?si=123&utm_source=foo').href,
        'https://soundcloud.com/artist/track');
});

test('unsupported provider routes and encoded private components stay outside the downloader',()=>{
    for(const url of ['https://www.youtube.com/unsupported','https://www.youtube.com/watch?v=bad',
        'https://www.soundcloud.com/artist/track/%73-private','https://soundcloud.com/artist%2Ftrack',
        'https://soundcloud.com/artist/track?SECRET_TOKEN=dummy']) assert.throws(()=>normalizedInput(url));
    assert.equal(normalizedInput('https://music.youtube.com/watch?v=A0000000000&si=abc&unexpected=xyz'),
        'https://music.youtube.com/watch?v=A0000000000');
});


test('public thumbnails store only the CDN path, including fallback variants', () => {
    const {thumbnailUrl}=require('./resolver.cjs');
    for (const image of ['https://i1.sndcdn.com/artworks-test-t500x500.jpg','https://i.ytimg.com/vi/A0000000000/hq720.jpg']) {
        const signed=image+'?Signature=fixture&expires=100&tracking=example#fixture';
        assert.equal(thumbnailUrl({thumbnail:signed}),image);
        assert.equal(thumbnailUrl({thumbnails:[{url:signed}]}),image);
        assert.equal(normalizeEntry({title:'Test',url:'https://youtu.be/A0000000000',thumbnail:signed}).thumbnail,image);
    }
});

test('duplicate video/playlist ids are rejected before metadata lookup', async () => {
    for(const input of ['https://youtube.com/watch?v=A0000000000&v=B0000000000',
        'https://youtube.com/playlist?list=PLfixture&list=bad!',
        'https://youtu.be/A0000000000?list=PLfixture&%6Cist=PLother']) {
        let called=false;
        await assert.rejects(resolve(input, async()=>{ called=true; }), /публичные ссылки/);
        assert.equal(called,false);
    }
    assert.equal(normalizedInput('https://youtu.be/A0000000000?v=B0000000000&list=PLok&extra=1'),
        'https://youtu.be/A0000000000?list=PLok');
    assert.equal(normalizedInput('https://youtube.com/watch?list=PLok&v=A0000000000'),
        'https://youtube.com/watch?v=A0000000000&list=PLok');
});

test('short YouTube links with or without trailing slash yield the same track', () => {
    const {trackUrl}=require('./resolver.cjs');
    for (const url of ['https://youtu.be/A0000000000/', 'https://youtu.be/A0000000000']) {
        assert.equal(trackUrl(url).href, 'https://www.youtube.com/watch?v=A0000000000');
        assert.equal(normalizeEntry({title:'Test',url}).url,trackUrl(url).href);
    }
});
