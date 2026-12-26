'use strict';

const { execFile } = require('node:child_process');
const path = require('node:path');
const { promisify } = require('node:util');
const exec = promisify(execFile);
// The Python helper execs the actual downloader and requests a parent-death signal.
function ownedExec(file, args, options) {
    return exec('python3', [path.join(__dirname, 'pdeath-exec.py'), file, ...args], options);
}
const MAX_TRACKS = 200;
const MAX_INPUT = 2000;
const youtubeHosts = new Set(['youtube.com','www.youtube.com','m.youtube.com','music.youtube.com','youtu.be']);
const soundcloudHosts = new Set(['soundcloud.com','www.soundcloud.com','m.soundcloud.com','on.soundcloud.com','api.soundcloud.com','api-v2.soundcloud.com']);
const privateParam = key => /^(secret_token|access_token|oauth_token|auth_token|token)$/i.test(key);

function sourceUrl(input) {
    if (!input || typeof input !== 'string' || input.length > MAX_INPUT || /[\x00-\x1f\x7f]/.test(input)) return null;
    let url;
    try { url = new URL(input); } catch { return null; }
    if (url.protocol !== 'https:' || url.username || url.password || url.port) return null;
    const host = url.hostname.toLowerCase();
    if (!youtubeHosts.has(host) && !soundcloudHosts.has(host)) return null;
    if ([...url.searchParams.keys()].some(privateParam)) return null;
    if (youtubeHosts.has(host)) {
        const pathname = url.pathname;
        if (url.searchParams.getAll('v').length > 1 || url.searchParams.getAll('list').length > 1) return null;
        const video = url.searchParams.get('v');
        const list = url.searchParams.get('list');
        const id = /^[a-zA-Z0-9_-]{11}$/;
        const collection = /^[a-zA-Z0-9_-]{1,150}$/;
        const safeRoute = host === 'youtu.be' ? /^\/[a-zA-Z0-9_-]{11}\/?$/.test(pathname) :
            (pathname === '/watch' && id.test(video || '')) ||
            (pathname === '/playlist' && collection.test(list || '')) ||
            /^\/(shorts|live|embed)\/[a-zA-Z0-9_-]{11}\/?$/.test(pathname);
        if (!safeRoute) return null;
        url.search = '';
        if (pathname === '/watch') url.searchParams.set('v', video);
        if (list && collection.test(list)) url.searchParams.set('list', list);
    } else {
        // SoundCloud public permalinks use these path segments; encoded separators and
        // private sharing path components are never accepted by this adapter.
        const parts = url.pathname.split('/').filter(Boolean);
        const safe = parts.every(part=>/^[a-zA-Z0-9_-]{1,200}$/.test(part) && !/^s-[a-z0-9]+$/i.test(part));
        if (!safe || !parts.length ||
            (host === 'on.soundcloud.com' && parts.length !== 1) ||
            (['api.soundcloud.com','api-v2.soundcloud.com'].includes(host) && !(parts.length === 2 && parts[0] === 'tracks' && /^\d+$/.test(parts[1]))) ||
            (!['on.soundcloud.com','api.soundcloud.com','api-v2.soundcloud.com'].includes(host) &&
             !(parts.length <= 2 || (parts.length === 3 && parts[1] === 'sets')))) return null;
        url.search = '';
    }
    url.hash = '';
    return url;
}

function normalizedInput(input) {
    input = String(input ?? '').trim();
    if (!input || input.length > MAX_INPUT || /[\r\n\u0000]/.test(input)) {
        throw new Error('Введите ссылку или название песни (не более 2000 символов).');
    }
    if (/^[a-z][a-z0-9+.-]*:\/\//i.test(input) || /^(?:https?|file|ftp|data|javascript|mailto|ssh|sftp|ytsearch\d*|scsearch\d*):/i.test(input)) {
        const url = sourceUrl(input);
        if (!url) throw new Error('Поддерживаются публичные ссылки YouTube и SoundCloud, включая открытые плейлисты.');
        return url.href;
    }
    if (!/\s/.test(input)) {
        const candidate = sourceUrl('https://' + input);
        if (candidate) return candidate.href;
        if (/^(?:[a-z0-9-]+\.)*(?:soundcloud\.com|youtube\.com|youtu\.be)(?:[/:?#]|$)/i.test(input))
            throw new Error('Поддерживаются только публичные HTTPS-ссылки.');
    }
    return 'ytsearch1:' + input;
}

function clean(text, max = 300) {
    return typeof text === 'string' ? text.replace(/[\x00-\x1f\x7f]/g, ' ').trim().slice(0, max) : '';
}

function firstText(...values) {
    for (const value of values) {
        const text = clean(Array.isArray(value) ? value.filter(item => typeof item === 'string').join(', ') : value);
        if (text) return text;
    }
    return '';
}
function thumbnailUrl(info) {
    const variants = Array.isArray(info.thumbnails) ? info.thumbnails.slice().reverse().map(item => item?.url) : [];
    for (const candidate of [info.thumbnail, ...variants]) {
        if (typeof candidate !== 'string' || candidate.length > 2000) continue;
        try {
            const u = new URL(candidate);
            if (u.protocol !== 'https:' || u.username || u.password || u.port) continue;
            const host = u.hostname.toLowerCase();
            if (!(host === 'i.ytimg.com' || host.endsWith('.ytimg.com') ||
                  host === 'img.youtube.com' || host.endsWith('.sndcdn.com') ||
                  host === 'sndcdn.com')) continue;
            // Supported CDNs encode public artwork sizes in the path. Do not retain
            // provider signatures, tracking parameters, or fragments in saved tracks.
            u.search = '';
            u.hash = '';
            return u.href;
        } catch {}
    }
    return '';
}

// Resolver inputs may be collections; the actual MPV queue may contain only tracks.
function trackUrl(value) {
    const url = sourceUrl(value);
    if (!url) return null;
    const host = url.hostname.toLowerCase();
    if (host === 'youtu.be' || host === 'youtube.com' || host.endsWith('.youtube.com')) {
        let id = host === 'youtu.be' ? url.pathname.split('/')[1] : '';
        if (host !== 'youtu.be' && url.pathname === '/watch') id = url.searchParams.get('v') || '';
        if (!id && host !== 'youtu.be') {
            const match = url.pathname.match(/^\/(?:shorts|live|embed)\/([a-zA-Z0-9_-]{11})\/?$/);
            id = match?.[1] || '';
        }
        if (!/^[a-zA-Z0-9_-]{11}$/.test(id)) return null;
        return new URL('https://www.youtube.com/watch?v=' + id);
    }
    // The direct SoundCloud track path is artist/track, or the API's tracks/id.
    // Short share links and set/profile routes must resolve to an actual track before playback.
    if (host === 'on.soundcloud.com' || host === 'snd.sc') return null;
    const parts = url.pathname.split('/').filter(Boolean);
    if (parts.length !== 2) return null;
    if (['discover','search','charts','stream','you','sets'].includes(parts[0].toLowerCase()) ||
        ['sets','tracks','albums','likes','reposts','followers','following','popular-tracks'].includes(parts[1].toLowerCase())) {
        return null;
    }
    if (['api.soundcloud.com','api-v2.soundcloud.com'].includes(host)) {
        if (parts[0] !== 'tracks' || !/^\d+$/.test(parts[1])) return null;
        return new URL('https://api.soundcloud.com/tracks/' + parts[1]);
    }
    if (!['soundcloud.com','www.soundcloud.com','m.soundcloud.com'].includes(host)) return null;
    return new URL('https://soundcloud.com' + url.pathname.replace(/\/$/, ''));
}

function normalizeEntry(info, options = {}) {
    if (!info || typeof info !== 'object' || Array.isArray(info.entries) ||
        ['playlist','multi_video'].includes(info._type)) return null;
    let url = trackUrl(info.webpage_url) || trackUrl(info.original_url) || trackUrl(info.url);
    if (!url && /^([a-zA-Z0-9_-]{11})$/.test(info.id || info.url || '') &&
        /youtube/i.test(info.extractor_key || info.ie_key || info.extractor || '')) {
        url = trackUrl('https://www.youtube.com/watch?v=' + (info.id || info.url));
    }
    if (!url) return null;
    // Display the complete public result title, not merely the embedded song tag.
    const title = options.fullTitle ? firstText(info.title, info.track) : firstText(info.track, info.title);
    if ((!title && !options.allowMissingTitle) || ['[Private video]', '[Deleted video]'].includes(title) ||
        ['[Private video]', '[Deleted video]'].includes(info.title)) return null;
    return {
        url: url.href,
        title,
        artist: firstText(info.artist, info.artists, info.creator, info.uploader, info.channel),
        album: clean(info.album),
        duration: Number.isFinite(info.duration) && info.duration > 0 ? Math.round(info.duration) : 0,
        thumbnail: thumbnailUrl(info),
        source: url.hostname.includes('soundcloud.com') ? 'SoundCloud' : 'YouTube'
    };
}

function sameTrackUrl(first, second) {
    const a = trackUrl(first), b = trackUrl(second);
    if (!a || !b) return false;
    if (a.href === b.href) return true;
    // SoundCloud's resolved canonical page may omit non-track sharing parameters or a trailing slash.
    return a.hostname.endsWith('soundcloud.com') && b.hostname.endsWith('soundcloud.com') &&
        a.hostname.replace(/^(?:www|m)\./, '') === b.hostname.replace(/^(?:www|m)\./, '') &&
        a.pathname.replace(/\/$/, '') === b.pathname.replace(/\/$/, '');
}

async function hydrateSearchTracks(tracks, customExec, signal) {
    const pending = tracks.map((track, index) => ({track, index}))
        .filter(({track}) => !track.title || !track.artist || !track.thumbnail || !track.duration);
    let next = 0;
    // At most three metadata-only lookups in flight; normal complete results use none.
    const hydrate = async () => {
        while (next < pending.length) {
            signal?.throwIfAborted();
            const {track, index} = pending[next++];
            try {
                const args = [
                    '--ignore-config', '--no-plugin-dirs', '--no-cache-dir',
                    '--no-warnings', '--skip-download', '--no-playlist', '--no-check-formats',
                    '--socket-timeout', '5', '--retries', '0', '--extractor-retries', '0',
                    '--dump-single-json', '--', track.url
                ];
                const result = await customExec('yt-dlp', args, {
                    timeout: 8_000, killSignal: 'SIGKILL', maxBuffer: 4 * 1024 * 1024, signal
                });
                signal?.throwIfAborted();
                const detail = normalizeEntry(JSON.parse(result.stdout), {fullTitle: true, allowMissingTitle: true});
                if (!detail || !sameTrackUrl(track.url, detail.url)) continue;
                tracks[index] = {
                    ...track,
                    title: track.title || detail.title,
                    artist: track.artist || detail.artist,
                    album: track.album || detail.album,
                    thumbnail: track.thumbnail || detail.thumbnail,
                    duration: track.duration || detail.duration
                };
            } catch (error) {
                // A provider can withhold details. Keep fields already supplied by search.
                signal?.throwIfAborted();
            }
        }
    };
    await Promise.all(Array.from({length: Math.min(3, pending.length)}, hydrate));
    signal?.throwIfAborted();
}

function publicSetUrl(input) {
    const url = sourceUrl(input);
    if (!url || !['soundcloud.com','www.soundcloud.com','m.soundcloud.com'].includes(url.hostname) ||
        !/^\/[^/]+\/sets\/[^/]+\/?$/.test(url.pathname) || url.searchParams.has('secret_token')) return '';
    url.search = '';
    return url.href;
}

async function resolve(input, customExec = ownedExec, signal = undefined, options = {}) {
    let query = normalizedInput(input);
    const searchOnly = options.searchOnly === true;
    const textSearch = query.startsWith("ytsearch1:");
    if (textSearch) {
        const prefix = options.provider === "soundcloud" ? "scsearch" : "ytsearch";
        query = prefix + (searchOnly ? "5:" : "1:") + query.slice("ytsearch1:".length);
    }
    const args = [
        '--ignore-config', '--no-plugin-dirs', '--no-cache-dir',
        '--no-warnings', '--skip-download', '--flat-playlist',
        '--playlist-items', searchOnly && textSearch ? '1:5' : searchOnly ? '1:201' : '1:200', '--socket-timeout', '12',
        '--retries', '1', '--extractor-retries', '1', '--dump-single-json', '--', query
    ];
    let info;
    let setMeta = false;
    const runPublicSet = async (url) => {
        const result = await customExec('python3', [path.join(__dirname, 'soundcloud-public-set.py'), url], {
            timeout: 40_000, killSignal: 'SIGKILL', maxBuffer: 4 * 1024 * 1024, signal
        });
        const data = JSON.parse(result.stdout);
        if (!Array.isArray(data?.entries)) throw new Error('Invalid collection data');
        return data;
    };
    const source = !textSearch ? sourceUrl(query) : null;
    if (source?.hostname.endsWith('soundcloud.com') &&
        (source.searchParams.has('secret_token') || /^\/[^/]+\/sets\/[^/]+\/[^/]+/.test(source.pathname))) {
        throw new Error('Поддерживаются только открытые плейлисты.');
    }
    const set = !textSearch && publicSetUrl(query);
    // Use a public metadata batch for direct sets. Tests may supply CLI-shaped fixtures;
    // the adapter accepts the same JSON structure and needs no network itself in tests.
    if (set && customExec === ownedExec) {
        try { info = await runPublicSet(set); setMeta = true; } catch { signal?.throwIfAborted(); }
    }
    if (!info) {
        let result;
        try {
            result = await customExec('yt-dlp', args, { timeout: 55_000, killSignal: 'SIGKILL', maxBuffer: 8 * 1024 * 1024, signal });
        } catch {
            signal?.throwIfAborted();
            throw new Error('Не удалось получить трек или плейлист. Проверь ссылку, доступность треков и подключение.');
        }
        try { info = JSON.parse(result.stdout); } catch { throw new Error('Сервис не вернул корректные данные.'); }
        // Redirected public short links can resolve a set URL.
        const canonicalSet = !textSearch && !set && publicSetUrl(info?.webpage_url);
        if (canonicalSet && customExec === ownedExec) {
            try { info = await runPublicSet(canonicalSet); setMeta = true; } catch { signal?.throwIfAborted(); }
        }
    }
    signal?.throwIfAborted();
    const collection = !textSearch && Array.isArray(info?.entries);
    const limit = searchOnly && textSearch ? 5 : MAX_TRACKS;
    const entries = Array.isArray(info?.entries) ? info.entries : [info];
    const selected = entries.slice(0, limit);
    let tracks = selected
        .map(entry => normalizeEntry(entry, {fullTitle: searchOnly || collection, allowMissingTitle: searchOnly || collection})).filter(Boolean);
    if (collection) {
        // Only first results can require extra extraction; SC batch adapter normally supplies complete metadata.
        if (!setMeta && searchOnly) {
            const first = tracks.slice(0, 5);
            await hydrateSearchTracks(first, customExec, signal);
            tracks.splice(0, first.length, ...first);
        }
        // A flat result may contain only a stable public URL. Keep its ordered entry,
        // but label absent metadata honestly rather than inventing a title.
        tracks = tracks.map(track => track.title ? track : {...track, title:'Трек — название недоступно'});
    } else if (searchOnly) {
        await hydrateSearchTracks(tracks, customExec, signal);
        tracks = tracks.filter(track => track.title);
    }
    if (!tracks.length) throw new Error('В доступной части ссылки не найдено воспроизводимых треков.');
    const knownCount = Number.isInteger(info?.playlist_count) && info.playlist_count >= selected.length ? info.playlist_count : null;
    const skipped = (setMeta ? Math.min(MAX_TRACKS, info.original_count || entries.length) : selected.length) - tracks.length;
    const title = collection ? clean(info.title, 100) : '';
    const preview = collection ? {
        title: title || 'Плейлист',
        creator: firstText(info.creator, info.uploader, info.channel, info.album_artist),
        thumbnail: thumbnailUrl(info) || tracks.find(track => track.thumbnail)?.thumbnail || '',
        count: tracks.length, totalCount: knownCount,
        truncated: entries.length > limit || (knownCount !== null && knownCount > limit),
        skipped: Math.max(0, skipped),
        source: tracks[0].source,
        input: query
    } : null;
    return { tracks, title, skipped: Math.max(0, skipped), collection: preview };
}

module.exports = { resolve, normalizeEntry, normalizedInput, sourceUrl, trackUrl, thumbnailUrl, MAX_TRACKS };
