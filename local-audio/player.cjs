'use strict';

const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const {createHash,randomUUID} = require('node:crypto');
const { spawn, spawnSync, execFile } = require('node:child_process');
const { promisify } = require('node:util');
const { resolve, trackUrl, thumbnailUrl, MAX_TRACKS } = require('./resolver.cjs');
const exec = promisify(execFile);
const wait = ms => new Promise(r => setTimeout(r, ms));
const testing = process.env.DUX_LOCAL_TEST === '1';
const home = path.resolve(process.env.DUX_LOCAL_STATE_DIR || path.join(process.env.DUX_MEDIA_STATE_DIR || path.join(__dirname, '..', 'state'), 'local-audio'));
fs.mkdirSync(home, { recursive: true, mode: 0o700 });
// flock uses the inherited open file description; the kernel releases the lock on exit
// even after abrupt termination. Do not unlink the lock inode.
const lockFd = fs.openSync(path.join(home, 'storage.lock'), fs.constants.O_CREAT | fs.constants.O_RDWR | fs.constants.O_NOFOLLOW, 0o600);
if (!fs.fstatSync(lockFd).isFile()) throw new Error('Invalid library lock file');
const lock = spawnSync('flock', ['-n', '3'], {stdio:['ignore','ignore','ignore',lockFd]});
if (lock.status !== 0) {
    fs.writeSync(1,JSON.stringify({type:'state',storageLocked:true,message:'Библиотека уже открыта другим экземпляром или недоступна.'})+'\n');
    process.exit(73);
}
const storePath = path.join(home, 'library.json');
const favoritesPath = path.join(home, 'favorites.json');
function readStore(file, limit) {
    // No symlink/device/FIFO reads and no unbounded allocation on a damaged local store.
    const fd = fs.openSync(file,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW|fs.constants.O_NONBLOCK);
    try {
        const info = fs.fstatSync(fd);
        if (!info.isFile() || info.size > limit) throw new Error('Invalid or oversized library file');
        const bytes = Buffer.alloc(info.size + 1);
        let offset = 0;
        for (;;) {
            const n = fs.readSync(fd,bytes,offset,bytes.length-offset,null);
            offset += n;
            if (!n || offset === bytes.length) break;
        }
        if (offset !== info.size) throw new Error('Library changed while opening');
        return bytes.subarray(0,offset);
    } finally { fs.closeSync(fd); }
}
function syncDirectory(directory) {
    const fd = fs.openSync(directory,fs.constants.O_RDONLY | fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW);
    try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
}
function atomicStore(file, bytes, preserveExisting = false) {
    const temp = path.join(home,'.store-' + randomUUID());
    const fd = fs.openSync(temp,'wx',0o600);
    try {
        try { fs.writeFileSync(fd,bytes); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
        if (preserveExisting) {
            try { fs.linkSync(temp,file); }
            catch (error) {
                if (error.code !== 'EEXIST' || !readStore(file,bytes.length).equals(bytes)) throw error;
            }
        } else fs.renameSync(temp,file);
        syncDirectory(home);
    } finally { try { fs.unlinkSync(temp); } catch {} }
}
function preserveOriginal(file,raw) {
    const backup = file + '.recovery-' + createHash('sha256').update(raw).digest('hex') + '.bak';
    try {
        if (!readStore(backup,raw.length).equals(raw)) throw new Error('Unexpected backup contents');
    } catch (error) {
        if (error.code !== 'ENOENT') throw error;
        atomicStore(backup,raw,true);
    }
    return backup;
}
function cleanString(value, limit) {
    return typeof value === 'string' ? value.replace(/[\x00-\x1f\x7f]/g,' ').trim().slice(0,limit) : '';
}

function safeTrack(t) {
    if (!t || typeof t.title !== 'string' || !cleanString(t.title,300) || typeof t.url !== 'string') return null;
    const canonical = trackUrl(t.url);
    if (!canonical && !(testing && t.url.startsWith(path.join(__dirname, '..', 'test-')))) return null;
    return {
        url: canonical?.href || t.url, title: cleanString(t.title,300), artist: cleanString(t.artist,300),
        album: cleanString(t.album,300), thumbnail: thumbnailUrl({thumbnail: t.thumbnail}),
        duration: Number.isFinite(t.duration) ? Math.max(0, t.duration) : 0,
        source: cleanString(t.source,50)
    };
}
function safeTracks(list) {
    return Array.isArray(list) ? list.slice(0, MAX_TRACKS).map(safeTrack).filter(Boolean) : [];
}
function trackIdentity(track) {
    const url = trackUrl(track?.url);
    if (!url) {
        // Silent fixture tracks re-use an audio file; their titles distinguish test rows.
        return testing && typeof track?.url === 'string' ? 'test:' + track.url + ':' + track.title : '';
    }
    if (url.hostname.endsWith('soundcloud.com')) {
        // Public track sharing params never identify the underlying track.
        const host = url.hostname.replace(/^(?:www|m)\./, '');
        return 'https://' + host + url.pathname.replace(/\/$/, '');
    }
    return url.href;
}
function uniqueTracks(tracks) {
    const seen = new Set();
    return tracks.filter(track => {
        const key = trackIdentity(track);
        if (!key || seen.has(key)) return false;
        seen.add(key);
        return true;
    });
}
const portableLibrary = require('./library-backup.cjs').createBackup({
    home, readStore, syncDirectory, safeTrack, validPlaylistName, trackIdentity
});
try { portableLibrary.recover(); }
catch {
    fs.writeSync(1, JSON.stringify({type:'state',storageLocked:true,message:'Сначала устрани ошибку хранилища.'})+'\n');
    process.exit(74);
}
let pendingRestore = null;
let favorites = [];
let favoritesRevision = 0;
let favoritesRecoveryWarning = '';
let favoritesStorageWarning = '';
let favoritesBlocked = false;
try {
    const raw = readStore(favoritesPath, 4*1024*1024);
    const decoded = raw.toString('utf8');
    const data = JSON.parse(decoded);
    if (!data || !Array.isArray(data.favorites)) throw new Error('Invalid favorites format');
    const normalized = uniqueTracks(safeTracks(data.favorites));
    const recovered = !Buffer.from(decoded,'utf8').equals(raw) ||
        normalized.length !== data.favorites.length ||
        data.favorites.some(track => {
            const safe = safeTrack(track);
            return !safe || Object.keys(track).some(key => !Object.hasOwn(safe,key) || track[key] !== safe[key]);
        }) || Object.keys(data).some(key => key !== 'favorites');
    if (recovered) {
        try {
            const backup = preserveOriginal(favoritesPath,raw);
            favoritesRecoveryWarning = 'Часть записей избранного обработана; оригинал сохранён: ' + path.basename(backup);
        } catch {
            favoritesBlocked = true;
            favoritesRecoveryWarning = 'Нельзя создать резервную копию избранного; оригинал не будет перезаписан.';
        }
        favoritesStorageWarning = favoritesRecoveryWarning;
    }
    favorites = normalized;
} catch (error) {
    if (error.code !== 'ENOENT') {
        favoritesBlocked = true;
        favoritesRecoveryWarning = 'Не удалось открыть избранное; оригинал не будет перезаписан.';
        favoritesStorageWarning = favoritesRecoveryWarning;
    }
}
function saveFavorites() {
    if (favoritesBlocked) return false;
    try {
        atomicStore(favoritesPath,JSON.stringify({favorites}));
        favoritesStorageWarning = favoritesRecoveryWarning;
        return true;
    } catch {
        favoritesStorageWarning = [favoritesRecoveryWarning,'Не удалось сохранить избранное; изменения только в этом сеансе.'].filter(Boolean).join(' ');
        return false;
    }
}
let queue = [];
let searchResults = [];
let searchCollection = null;
let acceptedCollectionRevision = null;
let playlists = {};
let playlistRevision = 0;
let shuffle = false;
let shuffleOriginal = null;
let mpvEntries = [];
let startedId = null;
let loadedId = null;
let openingIntent = '';
let stopGeneration = 0;
let operationGeneration = 0;
let wakeLoadWaiter = null;
const failedIds = new Set();
let sourceName = '';
let loopMode = 'off';
let loopFile = 'no';
let loopPlaylist = 'no';
let updatingRepeat = false;
let storageWarning = '';
let recoveryWarning = '';
let storeBlocked = false;
function validPlaylistName(name) {
    return /^[^\x00-\x1f]{1,80}$/.test(name) && !['__proto__', 'prototype', 'constructor'].includes(name);
}
try {
    const raw = readStore(storePath, 64*1024*1024);
    const decoded = raw.toString('utf8');
    const data = JSON.parse(decoded);
    if (!data || typeof data !== 'object' || !Array.isArray(data.queue) ||
        (data.playlists != null && (typeof data.playlists !== 'object' || Array.isArray(data.playlists)))) {
        throw new Error('Invalid library format');
    }
    const nextQueue = safeTracks(data.queue);
    const allLists = Object.entries(data.playlists || {});
    const nextLists = allLists.slice(0, 40)
        .filter(([name, tracks]) => validPlaylistName(name) && Array.isArray(tracks))
        .map(([name, tracks]) => [name, safeTracks(tracks)]);
    const changedTrack = track => {
        const normalized = safeTrack(track);
        return !normalized || Object.keys(track).some(key => !Object.hasOwn(normalized, key) || track[key] !== normalized[key]);
    };
    const recoveredRows = !Buffer.from(decoded, 'utf8').equals(raw) ||
        nextQueue.length !== data.queue.length || data.queue.some(changedTrack) ||
        nextLists.length !== allLists.length ||
        nextLists.some(([name, tracks]) => tracks.length !== data.playlists[name].length ||
            data.playlists[name].some(changedTrack)) ||
        (data.sourceName != null && (typeof data.sourceName !== 'string' || data.sourceName.length > 100)) ||
        (data.loopMode != null && !['off', 'queue', 'song'].includes(data.loopMode)) ||
        Object.keys(data).some(key => !['queue', 'playlists', 'sourceName', 'loopMode'].includes(key));
    if (recoveredRows) {
        // Never silently overwrite a syntactically valid library containing rows this version
        // cannot understand. Preserve original bytes before allowing any normalized writes.
        try {
            const backup = preserveOriginal(storePath,raw);
            recoveryWarning = 'Некорректные или устаревшие записи библиотеки обработаны. Исходные данные: ' + path.basename(backup);
        } catch {
            storeBlocked = true;
            recoveryWarning = 'Некорректные или устаревшие записи библиотеки обработаны; резервную копию создать не удалось, оригинал не будет перезаписан.';
        }
        storageWarning = recoveryWarning;
    }
    queue = nextQueue;
    loopMode = ['off','queue','song'].includes(data.loopMode) ? data.loopMode : 'off';
    sourceName = typeof data.sourceName === 'string' ? data.sourceName.slice(0, 100) : '';
    playlists = Object.fromEntries(nextLists);
} catch (e) {
    if (e.code !== 'ENOENT') {
        storeBlocked = true;
        recoveryWarning = 'Не удалось открыть сохранённую библиотеку; оригинальный файл оставлен без изменений.';
        storageWarning = recoveryWarning;
    }
}
let child = null;
let socket = null;
let socketDir = '';
let mprisBusName = '';
let seq = 0;
let pos = -1;
let paused = false;
let idle = true;
let busy = false;
let message = '';
let requests = new Map();
let streamBuffer = '';
let disposed = false;
let operations = Promise.resolve();
let currentResolve = null;
let resolveGeneration = 0;
let localPlaySerial = 0;
let queueMutation = false;
let queueRevision = 0;
let resultsRevision = 0;
let ackRequestId = 0;
let termination = Promise.resolve();
// Opt-in, bounded timing samples. Only relative milliseconds reach stderr;
// track names, input, URL, IDs and provider data are never included.
const timingEnabled = process.env.VEYR_PLAYBACK_TIMING === '1';
let openTiming = null;
let operationReceivedAt = null;
function timingReport(stage) {
    if (!openTiming || process.stderr.writableNeedDrain) return;
    const sample = {stage, commandMs: Math.round(performance.now() - openTiming.commandAt)};
    if (openTiming.receivedAt !== null) sample.requestMs = Math.round(performance.now() - openTiming.receivedAt);
    process.stderr.write('VEYR_TIMING ' + JSON.stringify(sample) + '\n');
}
function beginOpenTiming() {
    if (!timingEnabled) return;
    openTiming = {commandAt:performance.now(), receivedAt:operationReceivedAt, started:false, loaded:false};
    timingReport('command');
}

function collectionInQueue() {
    if (!searchCollection || !searchResults.length || searchResults.length > queue.length) return false;
    const counts = new Map();
    for (const track of queue) {
        const key = trackIdentity(track);
        counts.set(key,(counts.get(key)||0)+1);
    }
    return searchResults.every(track => {
        const key = trackIdentity(track), count = counts.get(key)||0;
        if (!key || !count) return false;
        counts.set(key,count-1);
        return true;
    });
}
const offline = require('./offline.cjs')(home, trackIdentity);
let savingCopies = false;
function publicTrack(track) { return {...track,identity:trackIdentity(track),offline:!!offline.local(track)}; }
function refreshCopies(){
    queueRevision++;
    playlistRevision++;
    favoritesRevision++;
    publish();
}
// Revisions are authoritative. Build canonical identities once per structural change,
// not for every MPV position/idle/repeat observation and command acknowledgement.
const publicQueueCache = { revision:-1, value:[] };
const publicResultsCache = { revision:-1, value:[] };
let savedPlaylistsCache = { revision: -1, value: {} };
const publicFavoritesCache = { revision:-1, value:[] };
const membershipCache = { queueRevision:-1, resultsRevision:-1, value:false };
let lastPublished = '';
let outputBlocked = false;
let playlistDeltas = false;
let sentPlaylistRevision = -1;
let deferredSnapshot = null;
let protocolError = 0;
const deferredAcks = [];
function flushAcks(representedId) {
    // The snapshot itself carries its most recent exact acknowledgement. Any earlier
    // request not represented by that snapshot receives a small reliable ACK frame.
    if (representedId) {
        const index = deferredAcks.lastIndexOf(representedId);
        if (index >= 0) deferredAcks.splice(index,1);
    }
    while (!outputBlocked && deferredAcks.length) {
        const id = deferredAcks.shift();
        if (!process.stdout.write(JSON.stringify({type:'ack',requestId:id})+'\n')) {
            outputBlocked = true;
            process.stdin.pause();
        }
    }
}
function sendSnapshot(encoded, representedId=ackRequestId, fullRevision=null) {
    if (outputBlocked) {
        deferredSnapshot = {encoded,representedId,fullRevision};
        return;
    }
    if (!process.stdout.write(encoded+'\n')) {
        outputBlocked = true;
        process.stdin.pause();
    }
    if (fullRevision !== null) sentPlaylistRevision = fullRevision;
    flushAcks(representedId);
}
process.stdout.on('drain',()=>{
    outputBlocked = false;
    const pendingSnapshot = deferredSnapshot;
    deferredSnapshot = null;
    if (pendingSnapshot && !disposed) sendSnapshot(pendingSnapshot.encoded,pendingSnapshot.representedId,pendingSnapshot.fullRevision);
    else if (!disposed) flushAcks();
    if (!outputBlocked && !disposed) process.stdin.resume();
});
function cachedTracks(cache, revision, tracks) {
    if (cache.revision !== revision) {
        cache.value = tracks.map(publicTrack);
        cache.revision = revision;
    }
    return cache.value;
}
function cachedMembership() {
    if (membershipCache.queueRevision !== queueRevision || membershipCache.resultsRevision !== resultsRevision) {
        membershipCache.value = collectionInQueue();
        membershipCache.queueRevision = queueRevision;
        membershipCache.resultsRevision = resultsRevision;
    }
    return membershipCache.value;
}
function publish() {
    if (disposed || queueMutation) return;
    const queueView = cachedTracks(publicQueueCache, queueRevision, queue);
    const resultsView = cachedTracks(publicResultsCache, resultsRevision, searchResults);
    const favoritesView = cachedTracks(publicFavoritesCache, favoritesRevision, favorites);
    const searchCollectionInQueue = cachedMembership();
    if (savedPlaylistsCache.revision !== playlistRevision) {
        savedPlaylistsCache = {revision:playlistRevision,value:Object.fromEntries(Object.entries(playlists).map(([name,tracks])=>[name,tracks.map(publicTrack)]))};
    }
    const searchCollectionAccepted = !!searchCollection && acceptedCollectionRevision === resultsRevision;
    const data = { type: 'state', queue:queueView, searchResults:resultsView, backupPreview:pendingRestore?.view ?? null,
        favorites:favoritesView, favoritesRevision, favoriteKeys:favoritesView.map(t=>t.identity),
        searchCollection, searchCollectionInQueue, searchCollectionAccepted,
        searchCollectionHidden:searchCollectionAccepted && searchCollectionInQueue, playlists: Object.keys(playlists), playlistRevision, playlistDeltasSupported:true, shuffle, sourceName, pos,
        current: pos >= 0 && queueView[pos] ? queueView[pos] : null, mprisBusName, paused, idle, busy, loopMode,
        running: !!socket, openingTrack: !!openingIntent || (!!socket && startedId != null && loadedId !== startedId && !failedIds.has(startedId)),
        openingTrackTitle: openingIntent || (startedId != null && loadedId !== startedId && !failedIds.has(startedId) ? queue[mpvEntries.indexOf(startedId)]?.title || '' : ''),
        resolverBusy: currentResolve?.phase === 'resolve',
        committing: currentResolve?.phase === 'commit', resolveAction: currentResolve?.action || '',
        queueRevision, resultsRevision, ackRequestId, protocolError,
        localPlaySerial, storageWarning: [storageWarning,favoritesStorageWarning].filter(Boolean).join(' '), message };
    const status = JSON.stringify(data);
    if (status === lastPublished) { if (!outputBlocked) flushAcks(); return; }
    lastPublished = status;
    if (!playlistDeltas || sentPlaylistRevision !== playlistRevision) {
        data.savedPlaylists = savedPlaylistsCache.value;
        sendSnapshot(JSON.stringify(data),ackRequestId,playlistRevision);
    } else sendSnapshot(status);

}
function save() {
    if (storeBlocked) return false;
    try {
        atomicStore(storePath, JSON.stringify({queue,sourceName,playlists,loopMode}));
        storageWarning = recoveryWarning;
        return true;
    } catch (e) {
        storageWarning = [recoveryWarning, 'Не удалось сохранить библиотеку; изменения действуют только в этом сеансе.'].filter(Boolean).join(' ');
        return false;
    }
}
function clearRequests() {
    for (const entry of requests.values()) {
        clearTimeout(entry.timeout);
        entry.reject(new Error('Воспроизведение остановлено.'));
    }
    requests.clear();
}
function cleanupSocket() {
    openTiming = null;
    const previousSocket = socket;
    socket = null;
    previousSocket?.destroy();
    clearRequests();
    if (socketDir) {
        try { fs.rmSync(socketDir, { recursive: true, force: true }); } catch {}
        socketDir = '';
    }
    mprisBusName = '';
    streamBuffer = '';
    mpvEntries = []; startedId = loadedId = null; failedIds.clear(); shuffle = false; shuffleOriginal = null;
    updatingRepeat = false;
    pos = -1;
    idle = true;
    paused = false;
    wakeLoadWaiter?.();
}
function ipc(command) {
    if (!socket || socket.destroyed) return Promise.reject(new Error('Локальный проигрыватель не запущен.'));
    if (requests.size >= 128) return Promise.reject(new Error('Слишком много операций.'));
    const request_id = ++seq;
    if ((command[0] === 'loadfile' && command[2] === 'replace') ||
        ['playlist-play-index','playlist-next','playlist-prev'].includes(command[0])) beginOpenTiming();
    else if (command[0] === 'stop') openTiming = null;
    return new Promise((resolve, reject) => {
        const timeout = setTimeout(() => {
            requests.delete(request_id);
            reject(new Error('Проигрыватель не ответил.'));
        }, 10_000);
        requests.set(request_id, { resolve, reject, timeout });
        socket.write(JSON.stringify({ command, request_id }) + '\n');
    });
}
function onData(data) {
    streamBuffer += data;
    if (streamBuffer.length > 4 * 1024 * 1024) { socket?.destroy(); return; }
    let end, playbackChanged = false;
    while ((end = streamBuffer.indexOf('\n')) >= 0) {
        const line = streamBuffer.slice(0, end);
        streamBuffer = streamBuffer.slice(end + 1);
        let event;
        try { event = JSON.parse(line); } catch { continue; }
        if (!event || typeof event !== 'object' || Array.isArray(event)) continue;
        if (Number.isSafeInteger(event.request_id)) {
            const request = requests.get(event.request_id);
            if (request) {
                requests.delete(event.request_id);
                clearTimeout(request.timeout);
                event.error === 'success' ? request.resolve(event.data) : request.reject(new Error('MPV: ' + event.error));
            }
        }
        if (event.event === 'property-change') {
            if (event.name === 'playlist') {
                if (!queueMutation && !idle) reconcileEntries(event.data);
            }
            if (event.name === 'playlist-pos') pos = Number.isInteger(event.data) ? event.data : -1;
            if (event.name === 'pause') paused = !!event.data;
            if (event.name === 'idle-active') { idle = !!event.data; if (idle) pos = -1; }
            if (event.name === 'loop-file') { loopFile = event.data; syncRepeat(); }
            if (event.name === 'loop-playlist') { loopPlaylist = event.data; syncRepeat(); }
            playbackChanged = true;
        } else if (event.event === 'start-file') {
            startedId = event.playlist_entry_id;
            loadedId = null;
            if (openTiming && !openTiming.started) {
                openTiming.started = true;
                openTiming.entry = startedId;
                timingReport('start-file');
            } else openTiming = null;
            playbackChanged = true;
        } else if (event.event === 'end-file') {
            if (event.reason === 'error') {
                failedIds.add(event.playlist_entry_id);
                message = 'Трек не удалось воспроизвести; MPV перейдёт к следующему доступному.';
            }
            // External controllers can stop/skip before file-loaded. That
            // specific entry can no longer satisfy our transactional waiter.
            if (queueMutation && event.reason === 'stop' && startedId === event.playlist_entry_id && loadedId !== startedId)
                failedIds.add(event.playlist_entry_id);
            if (openTiming?.started && openTiming.entry === event.playlist_entry_id) openTiming = null;
            if (startedId === event.playlist_entry_id) startedId = loadedId = null;
            playbackChanged = true;
        } else if (event.event === 'client-message' &&
                   Array.isArray(event.args) && event.args.length === 2 &&
                   event.args[0] === 'veyr-resolver-ready' &&
                   openTiming?.started && !openTiming.loaded && !openTiming.resolverReady &&
                   openTiming.entry === startedId && event.args[1] === String(startedId)) {
            openTiming.resolverReady = true;
            timingReport('resolver-ready');
        } else if (event.event === 'file-loaded') {
            loadedId = startedId;
            if (openTiming?.started && openTiming.entry === startedId && !openTiming.loaded) {
                openTiming.loaded = true;
                timingReport('file-loaded');
            }
            message = '';
            playbackChanged = true;
        } else if (event.event === 'playback-restart' && openTiming?.loaded && openTiming.entry === startedId) {
            timingReport('playback-restart');
            openTiming = null;
        }
    }
    // MPV packs several related property notifications into a read. Publish
    // one coherent post-batch frame rather than serializing the full library
    // and forcing QML to process intermediate pause/position states.
    if (playbackChanged) { wakeLoadWaiter?.(); publish(); }
}
function terminateMpv(launched) {
    if (!launched || launched.exitCode !== null || launched.signalCode !== null) return Promise.resolve();
    return new Promise(resolve => {
        let timer;
        const done = () => { clearTimeout(timer); resolve(); };
        launched.once('exit', done);
        launched.once('error', done);
        launched.kill('SIGTERM');
        timer = setTimeout(() => {
            launched.kill('SIGKILL');
            resolve();
        }, 1000);
    });
}
function stopOwnedMpv() {
    const launched = child;
    child = null;
    cleanupSocket();
    termination = termination.then(() => terminateMpv(launched));
    return termination;
}
async function findBusName(pid) {
    for (let i = 0; i < 15 && !disposed && child?.pid === pid; i++) {
        try {
            const { stdout } = await exec('busctl', ['--user', '--no-legend', '--no-pager', 'list'], { timeout: 1500, maxBuffer: 1024 * 1024 });
            const row = stdout.split('\n').map(x => x.trim().split(/\s+/))
                .find(x => x[0]?.startsWith('org.mpris.MediaPlayer2.mpv') && Number(x[1]) === pid);
            if (row && !disposed && child?.pid === pid && socket) { mprisBusName = row[0]; publish(); return; }
        } catch {}
        await wait(250);
    }
}
async function connectIp(socketName) {
    for (let attempts = 0; attempts < 50; attempts++) {
        if (!child || disposed) throw new Error('MPV не запустился.');
        try {
            const candidate = await new Promise((resolve, reject) => {
                const s = net.createConnection(socketName);
                s.once('error', () => { s.destroy(); reject(new Error('IPC')); });
                s.once('connect', () => resolve(s));
            });
            candidate.on('error', () => {});
            candidate.on('close', () => {
                if (socket !== candidate) return;
                void stopOwnedMpv();
                message = 'Связь с проигрывателем потеряна; очередь сохранена.';
                publish();
            });
            candidate.setEncoding('utf8');
            candidate.on('data', onData);
            return candidate;
        } catch { await wait(100); }
    }
    throw new Error('Не удалось подключиться к MPV.');
}
function loopEnabled(v) {
    return v === 'inf' || v === 'yes' || v === 'force' || v === true || Number(v) > 1;
}
function syncRepeat() {
    if (updatingRepeat) return;
    const actual = loopEnabled(loopFile) ? 'song' : loopEnabled(loopPlaylist) ? 'queue' : 'off';
    if (actual !== loopMode) { loopMode = actual; save(); }
}
async function applyRepeat(mode, persist = true) {
    if (!['off','queue','song'].includes(mode)) throw new Error('Некорректный режим повтора.');
    loopMode = mode;
    if (persist) save();
    if (!socket) return;
    updatingRepeat = true;
    try {
        await ipc(['set_property','loop-file',mode === 'song' ? 'inf' : 'no']);
        await ipc(['set_property','loop-playlist',mode === 'queue' ? 'inf' : 'no']);
        loopFile = await ipc(['get_property','loop-file']);
        loopPlaylist = await ipc(['get_property','loop-playlist']);
    } finally {
        updatingRepeat = false;
        syncRepeat();
    }
}
function privateSocketDir() {
    const runtime = process.env.XDG_RUNTIME_DIR;
    const candidates = [];
    if (runtime && path.isAbsolute(runtime)) {
        try {
            const st = fs.lstatSync(runtime);
            if (st.isDirectory() && st.uid === process.getuid() && (st.mode & 0o077) === 0)
                candidates.push(runtime);
        } catch {}
    }
    // mkdtemp atomically creates a fresh 0700 directory in a sticky system temp dir.
    const tmp = fs.lstatSync('/tmp');
    if (tmp.isDirectory() && (tmp.mode & 0o1000) && tmp.uid === 0) candidates.push('/tmp');
    for (const base of candidates) {
        const prefix = path.join(base,'mpv-');
        if (Buffer.byteLength(prefix + 'XXXXXX/ipc') > 100) continue;
        try { return fs.mkdtempSync(prefix); } catch {}
    }
    throw new Error('Не удалось создать приватный каталог для связи с MPV.');
}
async function ensureMpv() {
    if (socket && !socket.destroyed) return;
    if (child || socket) await stopOwnedMpv();
    else await termination;
    if (disposed) throw new Error('Проигрыватель остановлен.');
    socketDir = privateSocketDir();
    const ipcPath = path.join(socketDir, 'ipc');
    if (Buffer.byteLength(ipcPath) > 100) { cleanupSocket(); throw new Error('Путь IPC слишком длинный.'); }
    const args = ['--no-config', '--no-terminal', '--idle=yes', '--no-video', '--force-window=no',
        '--audio-display=no', '--load-scripts=no',
        '--input-ipc-server=' + ipcPath, '--ytdl-format=ba/b',
        '--ytdl-raw-options=ignore-config=,no-plugin-dirs=,no-cache-dir=,no-playlist=',
        '--prefetch-playlist=no', '--cache-on-disk=no'];
    if (!testing || process.env.DUX_LOCAL_TEST_MPRIS === '1')
        args.push('--script=/usr/lib/mpv-mpris/mpris.so');
    if (timingEnabled) args.push('--script=' + path.join(__dirname, 'resolver-timing.lua'));
    if (testing) args.push('--ao=null');
    const launched = spawn('python3', [path.join(__dirname, 'pdeath-exec.py'), 'mpv', ...args], { stdio: ['ignore', 'ignore', 'ignore'] });
    child = launched;
    launched.on('error', () => { if (child === launched) { child = null; cleanupSocket(); message = 'MPV не найден или не запустился.'; publish(); } });
    launched.on('exit', () => { if (child === launched) { child = null; cleanupSocket(); publish(); } });
    try {
        socket = await connectIp(ipcPath);
        if (child !== launched || socket.destroyed || disposed) throw new Error('MPV не запустился.');
    } catch (e) {
        await stopOwnedMpv();
        throw e;
    }
    streamBuffer = '';
    const savedLoopMode = loopMode;
    updatingRepeat = true;
    try {
    await Promise.all([
        ipc(['observe_property', 1, 'playlist-pos']),
        ipc(['observe_property', 2, 'pause']),
        ipc(['observe_property', 3, 'idle-active']),
        ipc(['observe_property', 4, 'loop-file']),
        ipc(['observe_property', 5, 'loop-playlist']),
        ipc(['observe_property', 6, 'playlist'])
    ]);
    await applyRepeat(savedLoopMode, false);
    } catch (e) {
        await stopOwnedMpv();
        throw e;
    } finally { updatingRepeat = false; }
    void findBusName(launched.pid);
    publish();
}
async function addMpv(track, mode) {
    // The original media page URL is loaded lazily by mpv's yt-dlp hook. 
    // Force a user-visible track label, without shell interpolation.
    await ipc(['loadfile', offline.local(track) || track.url, mode, -1, {'force-media-title': track.title}]);
}
function idsOf(entries) {
    return Array.isArray(entries) ? entries.map(item=>item.id) : [];
}
function reconcileEntries(entries) {
    const ids = idsOf(entries);
    if (!mpvEntries.length || idle || queueMutation) return;
    if (ids.length !== mpvEntries.length || ids.some(id=>!mpvEntries.includes(id))) {
        // An out-of-band OpenUri / playlist edit cannot be mapped to local metadata.
        // Keep the last valid queue and rebuild it on the next play.
        void stopOwnedMpv();
        message = 'Очередь изменена вне приложения; сохранён локальный список.';
        return;
    }
    if (ids.every((id,i)=>id===mpvEntries[i])) return;
    const previous = mpvEntries;
    shuffleOriginal ||= previous.slice();
    shuffle = !ids.every((id,i)=>id===shuffleOriginal[i]);
    if (!shuffle) shuffleOriginal = null;
    queue = ids.map(id=>queue[previous.indexOf(id)]);
    mpvEntries = ids;
    queueRevision++;
    save();
}
async function syncExternalQueue() {
    if (socket && !idle && !queueMutation) reconcileEntries(await ipc(['get_property','playlist']));
}
async function refreshPlayback() {
    if (!socket) return;
    const [newIdle, newPaused] = await Promise.all([
        ipc(['get_property', 'idle-active']),
        ipc(['get_property', 'pause'])
    ]);
    idle = !!newIdle;
    paused = !!newPaused;
    const newPos = idle ? -1 : await ipc(['get_property', 'playlist-pos']);
    pos = Number.isInteger(newPos) ? newPos : -1;
}
async function appendMpv(tracks) {
    // mpv serializes command execution, but we need not serialize socket round
    // trips. Bounded batches leave capacity for property observations.
    for (let offset = 0; offset < tracks.length; offset += 24) {
        const responses = await Promise.allSettled(tracks.slice(offset, offset + 24).map(t => addMpv(t, 'append')));
        const failed = responses.find(result => result.status === 'rejected');
        if (failed) throw failed.reason;
    }
}
function awaitLoaded(expected) {
    return new Promise((resolve, reject) => {
        let timeout;
        const finish = error => {
            clearTimeout(timeout);
            if (wakeLoadWaiter === check) wakeLoadWaiter = null;
            error ? reject(error) : resolve();
        };
        const check = () => {
            if (operationGeneration !== stopGeneration) finish(new Error('Открытие трека отменено.'));
            else if (loadedId === expected) finish();
            else if (!socket || failedIds.has(expected) || disposed)
                finish(new Error('Выбранный трек не открылся.'));
        };
        wakeLoadWaiter = check;
        timeout = setTimeout(() => finish(new Error('Выбранный трек не открылся.')), testing ? 4000 : 45000);
        check();
    });
}
async function rebuild(index = 0, tracks = queue) {
    assertOpeningCurrent();
    await ensureMpv();
    assertOpeningCurrent();
    if (!tracks.length) { await ipc(['stop']); return; }
    index = Math.max(0, Math.min(tracks.length - 1, index));
    await ipc(['stop']);
    shuffle = false; shuffleOriginal = null;
    failedIds.clear(); startedId = loadedId = null;
    await ipc(['set_property', 'pause', true]);
    if (index === 0) {
        await addMpv(tracks[0], 'replace');
        await appendMpv(tracks.slice(1));
    } else {
        // 'append' alone leaves MPV idle: unlike replace, it never opens
        // the first item when a later item was explicitly selected.
        await ipc(['playlist-clear']);
        await appendMpv(tracks);
        await ipc(['playlist-play-index', index]);
    }
    const entries = await ipc(['get_property','playlist']);
    const expected = entries?.[index]?.id;
    if (expected == null) throw new Error('Не удалось поставить трек в очередь.');
    await awaitLoaded(expected);
    assertOpeningCurrent();
    await ipc(['set_property', 'pause', false]);
}
function assertOpeningCurrent() {
    if (operationGeneration !== stopGeneration || disposed) throw new Error('Открытие трека отменено.');
}
async function changeQueue(next, nextName, apply, opening = '') {
    if (opening) {
        assertOpeningCurrent();
        openingIntent = opening;
        publish();
    }
    queueMutation = true;
    try {
        if (apply) {
            await apply();
            if (socket) {
                await refreshPlayback();
                mpvEntries = idsOf(await ipc(['get_property','playlist']));
            }
        }
        if (opening) assertOpeningCurrent();
        if (queue !== next) queueRevision++;
        queue = next;
        if (mpvEntries.length !== queue.length) mpvEntries = [];
        if (shuffleOriginal && shuffleOriginal.length !== queue.length) { shuffleOriginal = null; shuffle = false; }
        sourceName = next.length ? nextName : '';
        save();
    } catch (e) {
        // A partial IPC transaction cannot be safely indexed any more.
        // Keep the last committed queue and stop our MPV, so the next Play rebuilds it.
        await stopOwnedMpv();
        throw new Error(String(e?.message || 'Ошибка проигрывателя.') + ' Предыдущая очередь сохранена.');
    } finally {
        queueMutation = false;
        if (opening) openingIntent = '';
    }
}
function noteLocalPlay() { localPlaySerial++; }
async function importTracks(tracks, name, append) {
    if (!tracks.length) throw new Error('Пустой список.');
    if (append) {
        const accepted = tracks.slice(0, MAX_TRACKS - queue.length);
        if (!accepted.length) throw new Error('Очередь заполнена (200 треков).');
        const wasActive = !!socket && !idle && pos >= 0;
        await changeQueue(queue.concat(accepted), sourceName || name || '', wasActive ? async () => {
            await appendMpv(accepted);
        } : null);
        message = 'Добавлено: ' + accepted.length + (accepted.length < tracks.length ? ' (лимит очереди)' : '');
    } else {
        const next = tracks.slice(0, MAX_TRACKS);
        await changeQueue(next, name || '', () => rebuild(0, next), next[0].title);
        noteLocalPlay();
        message = 'Загружено: ' + queue.length;
    }
}
async function moveTrack(from, to) {
    if (!Number.isInteger(from) || !Number.isInteger(to) || from < 0 || to < 0 ||
        from >= queue.length || to >= queue.length || from === to) return;
    const next = queue.slice();
    next.splice(to, 0, next.splice(from, 1)[0]);
    await changeQueue(next, sourceName, socket && !idle ? async () => {
        // mpv inserts before the original target entry, not at the final index.
        // Moving toward the end uses the index after the destination.
        if (from < to && to === queue.length - 1) {
            // Move the intervening entries in front of the original source. This avoids
            // relying on an out-of-range target index for the last slot.
            // Moving the source to index to happens as each next item moves before it.
            for (let index = from; index < to; index++) {
                await ipc(['playlist-move', index + 1, index]);
            }
        } else {
            await ipc(['playlist-move', from, from < to ? to + 1 : to]);
        }
    } : null);
}
function nameOf(value) {
    const name = String(value || '').trim();
    if (!validPlaylistName(name)) throw new Error('Название должно быть от 1 до 80 символов.');
    return name;
}
function acknowledge(id) {
    if (!Number.isSafeInteger(id) || id <= 0) return;
    ackRequestId = id;
    if (!deferredAcks.includes(id)) {
        if (deferredAcks.length >= 64) {
            // A stalled or invalid peer must not accumulate unbounded reliable replies.
            void shutdown();
            return;
        }
        deferredAcks.push(id);
    }
}
function cancelResolve(reason, onlyImport = false) {
    if (!currentResolve || (onlyImport && currentResolve.action !== 'import')) return false;
    // Once a resolver result starts the atomic MPV transaction, stop/cancel cannot
    // safely roll back it halfway. The UI shows an explicit applying stage instead.
    if (currentResolve.phase === 'commit') return false;
    const job = currentResolve;
    currentResolve = null;
    resolveGeneration++;
    busy = false;
    job.controller.abort();
    acknowledge(job.requestId);
    if (reason) message = reason;
    publish();
    return true;
}
let activeResolveJobs = 0;
async function startResolve(cmd) {
    if (activeResolveJobs >= 3) {
        message = 'Слишком много запросов поиска, подожди завершения.';
        acknowledge(cmd.requestId);
        publish();
        return;
    }
    if (currentResolve?.phase === 'commit') {
        acknowledge(cmd.requestId);
        publish();
        return;
    }
    cancelResolve('', false);
    const job = { controller: new AbortController(), generation: ++resolveGeneration, action: cmd.action, phase: 'resolve', requestId: cmd.requestId };
    currentResolve = job;
    activeResolveJobs++;
    busy = true;
    message = cmd.action === 'search' ? 'Поиск…' : 'Загрузка треков…';
    searchResults = [];
    searchCollection = null;
    acceptedCollectionRevision = null;
    resultsRevision++;
    publish();
    try {
        let customExec;
        if (testing && process.env.DUX_LOCAL_DELAY_RESOLVE === '1') {
            // Synthetic test only; no network requests.
            customExec = async (_file, _args, options) => {
                await new Promise((resolve, reject) => {
                    const t = setTimeout(resolve, 3000);
                    options.signal.addEventListener('abort', () => {
                        clearTimeout(t); reject(new Error('Aborted'));
                    }, { once: true });
                });
                if (/\/sets\//.test(cmd.input)) {
                    return {stdout:JSON.stringify({title:'Fixture playlist',uploader:'Fixture creator',playlist_count:8,
                        entries:Array.from({length:8},(_,i)=>({title:'Fixture track '+(i+1),
                            url:'https://soundcloud.com/test/track-'+(i+1),artist:'Fixture Artist',
                            duration:180+i,thumbnail:'https://i1.sndcdn.com/artworks-NyEalxeSoVu049IP-Ddo3VA-original.jpg'}))})};
                }
                if (cmd.action === 'search' && process.env.DUX_LOCAL_RICH_SEARCH_FIXTURE === '1') {
                    return { stdout: JSON.stringify({entries: [
                        {
                            title: 'Debussy: Clair de lune | Menahem Pressler, piano — long title layout test',
                            webpage_url: 'https://www.youtube.com/watch?v=-Bxpm0EmOMU',
                            uploader: 'DW Classical Music', duration: 327,
                            thumbnail: 'https://i.ytimg.com/vi/-Bxpm0EmOMU/hq720.jpg'
                        },
                        {
                            title: 'Clair de Lune - Debussy',
                            webpage_url: 'https://soundcloud.com/phil-best/claire-de-lune-by-debussy',
                            artist: 'Phil Best', duration: 276,
                            thumbnail: 'https://i1.sndcdn.com/artworks-NyEalxeSoVu049IP-Ddo3VA-original.jpg'
                        },
                        {
                            title: 'Claude Debussy Clair de Lune [HD]',
                            webpage_url: 'https://www.youtube.com/watch?v=wsvXfK72Znw',
                            uploader: 'tsif86', duration: 317,
                            thumbnail: 'https://i.ytimg.com/vi/wsvXfK72Znw/hq720.jpg'
                        }
                    ]}) };
                }
                return { stdout: JSON.stringify({
                    title: 'Fixture result', webpage_url: 'https://soundcloud.com/test/track',
                    artist: 'Fixture Artist', duration: 180,
                    thumbnail: 'https://i1.sndcdn.com/artworks-fixture-original.jpg'
                }) };
            };
        }
        const result = await resolve(cmd.input, customExec, job.controller.signal, {
            searchOnly: cmd.action === 'search', provider: cmd.provider
        });
        if (testing && process.env.DUX_LOCAL_DELAY_RESOLVE === '1' && result.collection &&
            process.env.DUX_LOCAL_COLLECTION_TEST_AUDIO?.startsWith(path.join(__dirname, '..', 'test-'))) {
            const audio = process.env.DUX_LOCAL_COLLECTION_TEST_AUDIO;
            if (fs.existsSync(audio)) result.tracks = result.tracks.map(track => ({...track,url:audio}));
        }
        if (disposed || currentResolve !== job || job.generation !== resolveGeneration) return;
        if (cmd.action === 'search') {
            searchResults = result.tracks;
            searchCollection = result.collection;
            resultsRevision++;
            message = 'Результаты: ' + searchResults.length;
        } else {
            await enqueue(async () => {
                if (disposed || currentResolve !== job || job.generation !== resolveGeneration) return;
                job.phase = 'commit';
                message = 'Применение очереди…';
                publish();
                if (testing && process.env.DUX_LOCAL_DELAY_COMMIT === '1') await wait(700);
                if (disposed) return;
                await importTracks(result.tracks, result.title, !!cmd.append);
                if (result.skipped) message += '; пропущено недоступных: ' + result.skipped;
            });
        }
    } catch (e) {
        if (currentResolve === job && !job.controller.signal.aborted)
            message = String(e?.message || 'Ошибка поиска.').slice(0, 300);
    } finally {
        activeResolveJobs--;
        if (currentResolve === job) {
            currentResolve = null;
            busy = false;
            acknowledge(job.requestId);
            publish();
        }
    }
}
function requireRevision(actual, expected, label) {
    if (!Number.isSafeInteger(actual) || actual !== expected)
        throw new Error(label + ' изменились. Повтори действие в обновлённом списке.');
}
function selectedTrack(cmd) {
    let tracks;
    if (cmd.source === 'queue') {
        requireRevision(cmd.queueRevision,queueRevision,'Записи очереди');
        tracks = queue;
    } else if (cmd.source === 'search') {
        requireRevision(cmd.resultsRevision,resultsRevision,'Результаты поиска');
        tracks = searchResults;
    } else if (cmd.source === 'favorites') {
        requireRevision(cmd.favoritesRevision,favoritesRevision,'Записи избранного');
        tracks = favorites;
    } else throw new Error('Не выбран источник трека.');
    if (!Number.isInteger(cmd.index) || cmd.index < 0 || cmd.index >= tracks.length)
        throw new Error('Трек не найден.');
    return tracks[cmd.index];
}
async function handle(cmd) {
    if (['remove','move','playIndex','shuffle','toggleFavorite','addTrackToPlaylist'].includes(cmd.action))
        await syncExternalQueue();
    switch (cmd.action) {
    case 'offlineCopies': {
        if(savingCopies)throw new Error('Загрузка уже идёт.');
        let tracks;
        const fromSearch=cmd.source==='search'||cmd.source==='collection';
        if(cmd.source==='collection'){
            requireRevision(cmd.resultsRevision,resultsRevision,'Результаты поиска');
            if(!searchCollection)throw new Error('Плейлист не выбран.');
            tracks=searchResults.slice();
        }else if(cmd.source==='playlist'){
            requireRevision(cmd.playlistRevision,playlistRevision,'Плейлисты');
            const name=nameOf(cmd.name);
            if(!Object.hasOwn(playlists,name))throw new Error('Плейлист не найден.');
            tracks=playlists[name].slice();
            if(Number.isInteger(cmd.index))tracks=[tracks[cmd.index]];
        }else tracks=[selectedTrack(cmd)];
        if(!tracks.length || !tracks[0])throw new Error('Нет треков для сохранения.');
        if(!fromSearch && Number.isInteger(cmd.index) && tracks.length===1 && offline.local(tracks[0])){
            offline.remove(tracks[0]);
            message='Копия удалена из кэша.';
            refreshCopies();
            return;
        }
        if(tracks.every(t=>offline.local(t))){message="Все треки уже доступны офлайн.";return;}
        const target=cmd.source==='collection' ? cleanString(searchCollection.title,60) : 'Офлайн';
        if(fromSearch && (storeBlocked||(!Object.hasOwn(playlists,target)&&Object.keys(playlists).length>=40)))
            throw new Error('Нет места для плейлиста. Сохрани из очереди.');
        savingCopies=true;
        void offline.save(tracks,i=>{
            message='Скачивание · '+i+' / '+tracks.length;
            publish();
        }).then(({done,skipped,errors})=>{
            message='Доступно офлайн: '+done+' из '+tracks.length+
                (skipped?' · Пропущено: '+skipped:'')+(errors?' · Ошибок: '+errors:'');
            if(fromSearch && done){
                const name=nameOf(target||'Офлайн');
                const old=Object.hasOwn(playlists,name)?playlists[name]:[];
                const added=uniqueTracks([...old,...tracks.filter(t=>offline.local(t))]);
                if(added.length<=MAX_TRACKS && (old.length||Object.keys(playlists).length<40)){
                    playlists[name]=added;
                    if(!save())message+=' · Не удалось сохранить список';
                    else message+=' · '+name;
                }else message+=' · Плейлист заполнен';
            }
            refreshCopies();
        }).catch(()=>{message='Не удалось сохранить треки.';})
          .finally(()=>{savingCopies=false;publish();});
        return;
    }
    case 'backupExport':
        if (storeBlocked || favoritesBlocked) throw new Error('Сначала устрани ошибку хранилища.');
        portableLibrary.exportFile(cmd.file, playlists, favorites);
        message = 'Копия библиотеки сохранена.';
        return;
    case 'backupCancel':
        pendingRestore = null;
        message = 'Импорт отменён.';
        return;
    case 'backupPreview': {
        pendingRestore = null;
        if (storeBlocked || favoritesBlocked) throw new Error('Сначала устрани ошибку хранилища.');
        const imported = portableLibrary.readFile(cmd.file);
        const view = portableLibrary.preview(imported, playlists, favorites);
        pendingRestore = {imported, view, playlistRevision, favoritesRevision};
        message = 'Проверь содержимое перед импортом.';
        return;
    }
    case 'backupApply': {
        if (storeBlocked || favoritesBlocked) throw new Error('Сначала устрани ошибку хранилища.');
        const current = pendingRestore;
        if (!current || current.view.token !== cmd.token || current.playlistRevision !== playlistRevision
            || current.favoritesRevision !== favoritesRevision) {
            if (current && current.view.token === cmd.token) pendingRestore = null;
            throw new Error('Библиотека изменилась. Открой копию заново.');
        }
        if (cmd.mode !== 'replace' && cmd.mode !== 'merge') throw new Error('Некорректная или несовместимая копия.');
        const next = cmd.mode === 'merge' ? portableLibrary.merge(current.imported, playlists, favorites) : current.imported;
        try { portableLibrary.commit({queue,sourceName,loopMode,playlists:next.playlists}, next.favorites, atomicStore); }
        catch (error) {
            if (error.restoreBlocked) {
                storeBlocked = favoritesBlocked = true;
                storageWarning = 'Сначала устрани ошибку хранилища.';
            }
            throw new Error('Не удалось восстановить библиотеку.');
        }
        playlists = next.playlists;
        favorites = next.favorites;
        ++playlistRevision; ++favoritesRevision;
        pendingRestore = null;
        storageWarning = recoveryWarning;
        favoritesStorageWarning = favoritesRecoveryWarning;
        message = 'Библиотека восстановлена.';
        return;
    }
    case 'toggleFavorite': {
        requireRevision(cmd.favoritesRevision,favoritesRevision,'Записи избранного');
        const track = selectedTrack(cmd);
        const key = trackIdentity(track);
        const index = favorites.findIndex(item=>trackIdentity(item)===key);
        const removing = index >= 0;
        if (removing) favorites = favorites.filter((_,i)=>i!==index);
        else {
            if (favorites.length >= MAX_TRACKS) throw new Error('Избранное заполнено (200 треков).');
            const safe = safeTrack(track);
            if (!safe || !key) throw new Error('Нельзя сохранить этот трек.');
            favorites = [...favorites,safe];
        }
        favoritesRevision++;
        const saved = saveFavorites();
        message = (removing ? 'Удалено из избранного' : 'Добавлено в избранное') +
            (saved ? '.' : ' только в текущем сеансе; сохранить на диск не удалось.');
        return;
    }
    case 'addTrackToPlaylist': {
        const track = selectedTrack(cmd);
        const name = nameOf(cmd.name);
        const key = trackIdentity(track);
        const existing = Object.hasOwn(playlists,name) ? playlists[name] : null;
        if (existing?.some(item=>trackIdentity(item)===key)) {
            message = 'Трек уже есть в плейлисте: ' + name;
            return;
        }
        if (!existing && Object.keys(playlists).length >= 40)
            throw new Error('Достигнут лимит сохранённых плейлистов (40).');
        if (existing?.length >= MAX_TRACKS) throw new Error('Плейлист заполнен (200 треков).');
        const safe = safeTrack(track);
        if (!safe || !key) throw new Error('Нельзя сохранить этот трек.');
        playlists[name] = [...(existing||[]),safe]; playlistRevision++;
        message = save() ? 'Добавлено в плейлист: ' + name :
            'Добавлено только в текущем сеансе; сохранить на диск не удалось: ' + name;
        return;
    }
    case 'selectFavorite':
        await importTracks([selectedTrack({...cmd,source:'favorites'})], '', !!cmd.append);
        return;
    case 'loadFavorites':
        requireRevision(cmd.favoritesRevision,favoritesRevision,'Записи избранного');
        await importTracks(favorites.map(t=>({...t})), 'Избранное', !!cmd.append);
        return;
    case 'selectSearchResult': {
        requireRevision(cmd.resultsRevision, resultsRevision, 'Результаты поиска');
        const index = cmd.index;
        if (!Number.isInteger(index) || index < 0 || index >= searchResults.length) throw new Error('Трек не найден.');
        await importTracks([searchResults[index]], '', !!cmd.append);
        return;
    }
    case 'selectSearchCollection': {
        requireRevision(cmd.resultsRevision, resultsRevision, 'Результаты поиска');
        if (!searchCollection) throw new Error('Плейлист не выбран.');
        const revision = resultsRevision;
        await importTracks(searchResults, searchCollection.title, !!cmd.append);
        // Search never accepts a collection merely because its tracks are already queued.
        // Only a successful explicit action can collapse this exact preview.
        if (resultsRevision === revision && searchCollection)
            acceptedCollectionRevision = revision;
        return;
    }
    case 'clearSearch':
        if (currentResolve?.action === 'search') cancelResolve('');
        searchResults = []; searchCollection = null; acceptedCollectionRevision = null; resultsRevision++; return;
    case 'playIndex': {
        requireRevision(cmd.queueRevision, queueRevision, 'Записи очереди');
        const index = cmd.index;
        if (!Number.isInteger(index) || index < 0 || index >= queue.length) throw new Error('Трек не найден.');
        if (!socket || idle || offline.local(queue[index])) {
            await changeQueue(queue, sourceName, () => rebuild(index), queue[index].title);
        }
        else { await ipc(['playlist-play-index', index]); await ipc(['set_property', 'pause', false]); }
        noteLocalPlay();
        return;
    }
    case 'toggle':
        if (socket && !idle) {
            const wasPaused = paused;
            await ipc(['cycle', 'pause']);
            if (wasPaused) noteLocalPlay();
        } else if (queue.length) {
            await changeQueue(queue, sourceName, () => rebuild(Math.max(0, pos)), queue[Math.max(0, pos)].title);
            noteLocalPlay();
        }
        return;
    case 'next':
        if (socket && !idle) await ipc(['playlist-next', 'force']);
        else if (queue.length) { await changeQueue(queue, sourceName, () => rebuild(0), queue[0].title); noteLocalPlay(); }
        return;
    case 'prev':
        if (socket && !idle) await ipc(['playlist-prev', 'force']);
        return;
    case 'shuffle':
        if (!socket || idle || queue.length < 2) return;
        await ipc([shuffle ? 'playlist-unshuffle' : 'playlist-shuffle']);
        await syncExternalQueue();
        return;
    case 'repeat':
        await applyRepeat(loopMode === 'off' ? 'queue' : loopMode === 'queue' ? 'song' : 'off');
        return;
    case 'stop':
        // mpv may emit an empty playlist before idle-active. That is the
        // expected result of our Stop, not an out-of-band playlist mutation.
        if (socket) {
            queueMutation = true;
            try {
                await ipc(['stop']);
                mpvEntries = []; startedId = loadedId = null;
                idle = true; pos = -1; paused = false;
            } finally { queueMutation = false; }
        }
        return;
    case 'clear':
        if (Object.hasOwn(cmd,'queueRevision')) requireRevision(cmd.queueRevision,queueRevision,'Записи очереди');
        await changeQueue([], '', socket ? async () => {
            await ipc(['stop']); await ipc(['playlist-clear']);
        } : null);
        pos = -1;
        return;
    case 'remove': {
        requireRevision(cmd.queueRevision, queueRevision, 'Записи очереди');
        const i = cmd.index;
        if (!Number.isInteger(i) || i < 0 || i >= queue.length) throw new Error('Трек не найден.');
        if (i === pos && !idle) throw new Error('Сначала пропусти или останови текущий трек.');
        const next = queue.slice();
        next.splice(i, 1);
        await changeQueue(next, sourceName, socket && !idle ? () => ipc(['playlist-remove', i]) : null);
        return;
    }
    case 'move':
        requireRevision(cmd.queueRevision, queueRevision, 'Записи очереди');
        if (!Number.isInteger(cmd.from) || !Number.isInteger(cmd.to)) throw new Error('Некорректный индекс трека.');
        await moveTrack(cmd.from,cmd.to);
        return;
    case 'savePlaylist': {
        const name = nameOf(cmd.name);
        if (!queue.length) throw new Error('Очередь пуста.');
        if (Object.hasOwn(playlists, name)) throw new Error("Плейлист с таким названием уже существует.");
        if (Object.keys(playlists).length >= 40) throw new Error('Достигнут лимит сохранённых плейлистов (40).');
        playlists[name] = queue.map(t => ({...t})); playlistRevision++; sourceName = name;
        message = save() ? 'Список сохранён: ' + name :
            'Список добавлен только в текущем сеансе; сохранить на диск не удалось: ' + name;
        return;
    }
    case 'loadPlaylist': {
        if (!cmd.append && Object.hasOwn(cmd,'queueRevision')) requireRevision(cmd.queueRevision,queueRevision,'Записи очереди');
        const name = nameOf(cmd.name);
        if (!Array.isArray(playlists[name])) throw new Error('Плейлист не найден.');
        if (cmd.playlistRevision != null) requireRevision(cmd.playlistRevision,playlistRevision,'Плейлисты');
        await importTracks(playlists[name].map(t => ({...t})), name, !!cmd.append);
        return;
    }
    case 'renamePlaylist':
    case 'deletePlaylist':
    case 'removePlaylistTrack': {
        requireRevision(cmd.playlistRevision,playlistRevision,'Плейлисты');
        const name = nameOf(cmd.name);
        if (!Object.hasOwn(playlists,name)) throw new Error('Плейлист не найден.');
        if (cmd.action === 'renamePlaylist') {
            const nextName = nameOf(cmd.newName);
            if (Object.hasOwn(playlists,nextName)) throw new Error('Плейлист с таким названием уже существует.');
            playlists = Object.fromEntries(Object.entries(playlists).map(([key,value]) => [key===name ? nextName : key,value]));
            if (sourceName === name) sourceName = nextName;
        } else if (cmd.action === 'deletePlaylist') {
            delete playlists[name];
            if (sourceName === name) sourceName = '';
        } else {
            if (!Number.isInteger(cmd.index) || cmd.index < 0 || cmd.index >= playlists[name].length)
                throw new Error('Трек не найден.');
            playlists[name] = playlists[name].filter((_,i)=>i!==cmd.index);
        }
        playlistRevision++;
        message = save() ? 'Плейлист обновлён.' : 'Изменения только в текущем сеансе.';
        return;
    }
    case 'testImport':
        if (!testing) throw new Error('Неизвестная команда.');
        await importTracks(safeTracks(cmd.tracks), 'Synthetic test', !!cmd.append);
        return;
    case 'shutdown':
        shutdown(); return;
    default: throw new Error('Неизвестная команда.');
    }
}
async function shutdown() {
    if (disposed) return;
    disposed = true;
    cancelResolve('');
    save();
    await stopOwnedMpv();
    process.exit(0);
}
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
process.stdout.on('error', shutdown);
process.stdin.on('end', shutdown);
process.stdin.on('error', shutdown);
let pending = 0;
function enqueue(fn, requestId) {
    if (pending >= 20) {
        const err = new Error('Слишком много команд; подожди завершения.');
        message = err.message;
        acknowledge(requestId);
        publish();
        return Promise.reject(err);
    }
    pending++;
    // Stop supersedes every earlier queued open as well as a live file-loaded
    // waiter. Mutations without playback retain their normal FIFO behavior.
    const generation = stopGeneration;
    const result = operations.then(async () => {
        if (disposed) return;
        operationGeneration = generation;
        return fn();
    });
    operations = result.catch(e => {
        message = String(e?.message || 'Ошибка воспроизведения.').slice(0, 300);
    }).finally(() => {
        pending--;
        acknowledge(requestId);
        publish();
    });
    return result;
}
function handleLine(line) {
    if (disposed) return;
    let cmd;
    if (line.length > 32_000) {
        // Commands have small schema. Recover the request ID without applying anything.
        // For very large garbage safely reset the client via a protocolError snapshot.
        try { if (line.length <= 2_000_000) cmd = JSON.parse(line); } catch {}
        acknowledge(cmd?.requestId);
        if (!Number.isSafeInteger(cmd?.requestId) || cmd.requestId <= 0) protocolError++;
        message = 'Команда слишком длинная (максимум 32000 символов).';
        publish();
        return;
    }
    try { cmd = JSON.parse(line); } catch { protocolError++; message = 'Некорректная команда.'; publish(); return; }
    if (!cmd || typeof cmd !== 'object' || Array.isArray(cmd)) {
        protocolError++; message = 'Некорректная команда.'; publish(); return;
    }
    if (cmd.action === 'shutdown') { void shutdown(); return; }
    if (cmd.action === 'subscribePlaylistDeltas' || cmd.action === 'resyncPlaylists') {
        if (cmd.action === 'subscribePlaylistDeltas') playlistDeltas = true;
        sentPlaylistRevision = -1;
        lastPublished = '';
        publish();
        return;
    }
    if (cmd.action === 'cancelResolve') {
        cancelResolve('Поиск отменён.');
        acknowledge(cmd.requestId);
        publish();
        return;
    }
    if (cmd.action === 'search' || cmd.action === 'import') { void startResolve(cmd); return; }
    if (cmd.action === 'stop' || (cmd.action === 'clear' && (!Object.hasOwn(cmd,'queueRevision') || cmd.queueRevision === queueRevision))) {
        stopGeneration++;
        cancelResolve('', true);
        if (openingIntent) {
            wakeLoadWaiter?.();
            // Interrupt outstanding IPC/connect stages too. The transaction's
            // catch retains the last committed local queue (never a half-open one).
            void stopOwnedMpv();
        }
    }
    if (cmd.action === 'clearSearch' && currentResolve?.action === 'search') cancelResolve('');
    const receivedAt = timingEnabled ? performance.now() : null;
    void enqueue(async () => {
        if (!currentResolve) message = '';
        operationReceivedAt = receivedAt;
        try { await handle(cmd); }
        finally { operationReceivedAt = null; }
    }, cmd.requestId).catch(() => {});
}
// readline buffers a whole line before enforcing its limit; cap input while receiving,
// keep enough for a valid oversized request's acknowledgement, then discard until newline.
const MAX_RECOVERY_LINE = 2_000_000;
let inputLine = '';
let droppingLine = false;
process.stdin.setEncoding('utf8');
process.stdin.on('data', chunk => {
    let offset = 0;
    while (offset < chunk.length && !disposed) {
        const end = chunk.indexOf('\n',offset);
        const fragment = chunk.slice(offset,end === -1 ? chunk.length : end);
        if (!droppingLine && inputLine.length+fragment.length > MAX_RECOVERY_LINE) {
            inputLine = '';
            droppingLine = true;
        }
        if (!droppingLine) inputLine += fragment;
        if (end === -1) break;
        if (droppingLine) {
            protocolError++;
            message = 'Команда превышает допустимый размер.';
            publish();
        } else {
            handleLine(inputLine.endsWith('\r') ? inputLine.slice(0,-1) : inputLine);
        }
        droppingLine = false;
        inputLine = '';
        offset = end+1;
    }
});
publish();
