'use strict';

const fs = require('node:fs');
const path = require('node:path');
const {fileURLToPath} = require('node:url');
const {randomUUID} = require('node:crypto');
const {trackUrl, MAX_TRACKS} = require('./resolver.cjs');

const FORMAT = 'veyr-library';
const LIMIT = 16 * 1024 * 1024;
const NAMES = ['library.json', 'favorites.json'];
const keyset = (value, keys) => value && typeof value === 'object' && !Array.isArray(value)
    && Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key));
const fail = (msg) => { throw new Error(msg); };
const bad = () => fail('Некорректная или несовместимая копия.');
const cap = () => fail('Копия превышает лимиты библиотеки.');
const validText = (value, max) => typeof value === 'string' && value.length <= max
    && value === value.trim() && !/[\x00-\x1f\x7f]/.test(value)
    // Some older Qt labels use AutoText. Imported metadata must never become markup.
    && !/<\s*[!?/]?\s*[a-z][^>]*>/i.test(value);

function createBackup({home, readStore, syncDirectory, safeTrack, validPlaylistName, trackIdentity}) {
    const fields = ['url', 'title', 'artist', 'album', 'duration'];
    const location = fs.realpathSync(home);
    const pending = path.join(home, '.restore-pending-v1');

    function portable(t, strict) {
        if ((strict && !keyset(t, fields)) || !t || !validText(t.title, 300) || !t.title
            || !validText(t.artist, 300) || !validText(t.album, 300)
            || !Number.isFinite(t.duration) || t.duration < 0 || t.duration > Number.MAX_SAFE_INTEGER) bad();
        const u = trackUrl(t.url);
        if (!u || (strict && u.href !== t.url)) bad();
        return {url:u.href, title:t.title, artist:t.artist, album:t.album, duration:t.duration};
    }
    function list(tracks, strict) {
        if (!Array.isArray(tracks)) bad();
        if (tracks.length > MAX_TRACKS) cap();
        return tracks.map(t => {
            const info = portable(t, strict);
            if (!strict) return info;
            return safeTrack({...info, source:new URL(info.url).hostname.includes('soundcloud.com') ? 'SoundCloud' : 'YouTube'});
        });
    }
    function checkName(name) {
        if (!validText(name, 80) || !validPlaylistName(name)) bad();
    }
    function pack(playlists, favorites) {
        const entries = Object.entries(playlists);
        if (entries.length > 40) cap();
        return {format:FORMAT, version:1, playlists:entries.map(([name, tracks]) => {
            checkName(name);
            return {name, tracks:list(tracks, false)};
        }), favorites:list(favorites, false)};
    }
    function parse(bytes) {
        let obj;
        try { obj = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes)); } catch { bad(); }
        if (!keyset(obj, ['format','version','playlists','favorites']) || obj.format !== FORMAT
            || obj.version !== 1 || !Array.isArray(obj.playlists)) bad();
        if (obj.playlists.length > 40) cap();
        const playlists = Object.create(null);
        for (const entry of obj.playlists) {
            if (!keyset(entry, ['name','tracks'])) bad();
            checkName(entry.name);
            if (Object.hasOwn(playlists, entry.name)) bad();
            playlists[entry.name] = list(entry.tracks, true);
        }
        const favorites = list(obj.favorites, true);
        if (new Set(favorites.map(trackIdentity)).size !== favorites.length) bad();
        return {playlists, favorites};
    }

    // Pin the selected parent directory for the full operation. The final file is
    // never followed; exports use a hard link as an atomic, no-overwrite commit.
    function withFile(input, writing, use) {
        const error = writing ? 'Выбери новый файл с расширением .veyr.json.' : 'Не удалось открыть копию.';
        let dirFd;
        try {
            if (typeof input !== 'string' || input.length > 4096 || /[\x00-\x1f]/.test(input)) fail(error);
            let file = input;
            if (input.startsWith('file:')) {
                const url = new URL(input);
                if (url.host || url.search || url.hash) fail(error);
                file = fileURLToPath(url);
            }
            if (!path.isAbsolute(file) || /[\x00-\x1f]/.test(file) || !file.endsWith('.veyr.json')) fail(error);
            const parent = path.dirname(file);
            const actual = fs.realpathSync(parent);
            if (actual !== path.resolve(parent) || actual === location || actual.startsWith(location + path.sep)) fail(error);
            dirFd = fs.openSync(actual, fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW);
            const pinned = '/proc/self/fd/' + dirFd;
            if (fs.realpathSync(pinned) !== actual) fail(error);
            return use(path.join(pinned, path.basename(file)), pinned, dirFd);
        } catch (e) {
            if (e.message === error || e.message === 'Копия превышает лимиты библиотеки.'
                || e.message === 'Некорректная или несовместимая копия.') throw e;
            if (writing && e.code !== 'EEXIST') fail('Не удалось сохранить копию.');
            fail(error);
        } finally { if (dirFd !== undefined) fs.closeSync(dirFd); }
    }
    function exportFile(file, playlists, favorites) {
        const bytes = Buffer.from(JSON.stringify(pack(playlists, favorites)));
        if (bytes.length > LIMIT) cap();
        return withFile(file, true, (dest, parent, dirFd) => {
            const tmp = path.join(parent, '.veyr-' + randomUUID() + '.tmp');
            const fd = fs.openSync(tmp, 'wx', 0o600);
            try {
                try { fs.writeFileSync(fd, bytes); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
                fs.linkSync(tmp, dest);
                fs.fsyncSync(dirFd);
            } finally { fs.unlinkSync(tmp); }
        });
    }
    function readFile(file) {
        return withFile(file, false, dest => parse(readStore(dest, LIMIT)));
    }
    function appendUnique(local, incoming) {
        const merged = local.slice();
        const ids = new Set(local.map(trackIdentity));
        for (const t of incoming) {
            const id = trackIdentity(t);
            if (!ids.has(id)) { merged.push(t); ids.add(id); }
        }
        if (merged.length > MAX_TRACKS) cap();
        return merged;
    }
    function merge(imported, playlists, favorites) {
        const next = Object.assign(Object.create(null), playlists);
        for (const [name, tracks] of Object.entries(imported.playlists))
            next[name] = appendUnique(next[name] || [], tracks);
        if (Object.keys(next).length > 40) cap();
        return {playlists:next, favorites:appendUnique(favorites, imported.favorites)};
    }
    function preview(imported, playlists, favorites) {
        const all = Object.entries(imported.playlists);
        let mergeAllowed = true;
        try { merge(imported, playlists, favorites); } catch { mergeAllowed = false; }
        return {token:randomUUID(), playlists:all.length, tracks:all.reduce((n, [, tracks]) => n + tracks.length, 0),
            favorites:imported.favorites.length, conflicts:all.filter(([name]) => Object.hasOwn(playlists,name)).length,
            localPlaylists:Object.keys(playlists).length, localFavorites:favorites.length, mergeAllowed};
    }

    // Two files belong to a single restore. Under the controller flock, persist
    // both originals (including absence) before the first replacement. Renaming
    // the journal out of its reserved name commits the pair. A crash before that
    // point always rolls both back on the next startup, before either is loaded.
    const noncePath = kind => path.join(home, '.restore-' + kind + '-' + randomUUID());
    function dispose(dir) {
        // Only remove known journal artifacts, never traverse arbitrary directories.
        for (const name of [...NAMES,'manifest']) {
            try { fs.unlinkSync(path.join(dir, name)); } catch (e) { if (e.code !== 'ENOENT') throw e; }
        }
        fs.rmdirSync(dir);
    }
    function finishJournal() {
        const done = noncePath('done');
        fs.renameSync(pending, done);
        // After rename, originals are kept if a directory fsync fails. Do not
        // report an ordinary failure and let the controller continue writing.
        try { syncDirectory(home); } catch (e) { e.restoreBlocked = true; throw e; }
        try { dispose(done); } catch {} // Not authoritative. Ignore cleanup errors.
    }
    function recover() {
        let info;
        try { info = fs.lstatSync(pending); } catch (e) { if (e.code === 'ENOENT') return; throw e; }
        if (!info.isDirectory()) throw new Error('Invalid restore journal');
        const manifest = JSON.parse(readStore(path.join(pending, 'manifest'), 256).toString('utf8'));
        if (!Array.isArray(manifest) || manifest.length !== 2 || !manifest.every(v => typeof v === 'boolean'))
            throw new Error('Invalid restore journal');
        for (let i = 0; i < NAMES.length; i++) {
            const prev = path.join(pending, NAMES[i]);
            if (manifest[i] && !fs.lstatSync(prev).isFile()) throw new Error('Invalid restore snapshot');
        }
        for (let i = 0; i < NAMES.length; i++) {
            const dst = path.join(home, NAMES[i]);
            if (manifest[i]) {
                const tmp = noncePath('old');
                try { fs.linkSync(path.join(pending, NAMES[i]), tmp); fs.renameSync(tmp, dst); }
                finally { try { fs.unlinkSync(tmp); } catch {} }
            } else {
                try { fs.unlinkSync(dst); } catch (e) { if (e.code !== 'ENOENT') throw e; }
            }
        }
        syncDirectory(home);
        finishJournal();
    }
    function commit(library, favorites, atomicStore) {
        // Both candidate stores must still be readable by the ordinary loader.
        const bytes = [Buffer.from(JSON.stringify(library)), Buffer.from(JSON.stringify({favorites}))];
        if (bytes[0].length > 64*1024*1024 || bytes[1].length > 4*1024*1024) cap();
        const tmp = noncePath('stage');
        fs.mkdirSync(tmp, {mode:0o700});
        let journal = false;
        try {
            const exists = NAMES.map(name => {
                const source = path.join(home, name);
                let stat;
                try { stat = fs.lstatSync(source); } catch (e) { if (e.code === 'ENOENT') return false; throw e; }
                if (!stat.isFile()) throw new Error('Invalid library file');
                fs.linkSync(source, path.join(tmp, name));
                return true;
            });
            const f = fs.openSync(path.join(tmp,'manifest'), 'wx', 0o600);
            try { fs.writeFileSync(f, JSON.stringify(exists)); fs.fsyncSync(f); } finally { fs.closeSync(f); }
            syncDirectory(tmp);
            fs.renameSync(tmp, pending);
            journal = true;
            syncDirectory(home);
            NAMES.forEach((name,i) => atomicStore(path.join(home, name), bytes[i]));
            finishJournal();
        } catch (e) {
            if (journal && !e.restoreBlocked) {
                try { recover(); } catch { e.restoreBlocked = true; }
            } else if (!journal) {
                try { dispose(tmp); } catch {}
            }
            throw e;
        }
    }
    return {exportFile, readFile, preview, merge, commit, recover};
}

module.exports = {createBackup};

