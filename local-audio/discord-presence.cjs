'use strict';
// Desktop Discord RPC transport; no Discord login, web requests or account token.
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const MAX = 64 * 1024;
const validId = id => typeof id === 'string' && /^[1-9][0-9]{16,19}$/.test(id)
    && BigInt(id) <= 18446744073709551615n;

function socketPaths(runtime, uid) {
    const out = [];
    if (!runtime || !path.isAbsolute(runtime)) return out;
    function safeDirectory(dir) {
        try {
            const st = fs.lstatSync(dir);
            return st.isDirectory() && st.uid === uid && !(st.mode & 0o022) && fs.realpathSync(dir) === path.resolve(dir);
        } catch { return false; }
    }
    if (!safeDirectory(runtime)) return out;
    for (const sub of ['', 'app/com.discordapp.Discord']) {
        const dir = path.join(runtime, sub);
        if (sub && (!safeDirectory(path.join(runtime, 'app')) || !safeDirectory(dir))) continue;
        for (let i = 0; i < 10; i++) {
            const file = path.join(dir, 'discord-ipc-' + i);
            try {
                const st = fs.lstatSync(file);
                if (st.uid === uid && st.isSocket()) out.push(file);
            } catch { /* Not installed/running at this path. */ }
        }
    }
    return out;
}

function metadata(value) {
    if (typeof value !== 'string') return '';
    const cleaned = value.replace(/[\u0000-\u001f\u007f]/gu, ' ').trim();
    // Providers occasionally fall back to a URL or a local path as the title.
    if (/(?:[a-z][a-z\d+.-]*:\/\/|www\.|(?:^|\s)(?:\/|~\/|[a-z]:\\))/iu.test(cleaned)) return '';
    let out = '', bytes = 0;
    for (const ch of cleaned) {
        const n = Buffer.byteLength(ch);
        if (bytes + n > 128) break;
        bytes += n; out += ch;
    }
    return out;
}

// Only canonical public provider artwork paths on exact CDN hosts.
function publicCover(value) {
    if (typeof value !== 'string' || value.length > 1500) return '';
    try {
        const u = new URL(value);
        if (u.protocol !== 'https:' || u.username || u.password || u.port) return '';
        const isSC = ['i1.sndcdn.com','i2.sndcdn.com','i3.sndcdn.com','i4.sndcdn.com'].includes(u.hostname)
            && /^\/artworks-[A-Za-z0-9_-]{4,180}-(?:original|large|t[0-9]{2,4}x[0-9]{2,4})\.(?:jpg|jpeg|png|webp)$/i.test(u.pathname);
        const isYT = ['i.ytimg.com','i1.ytimg.com','i2.ytimg.com','i3.ytimg.com','i4.ytimg.com','img.youtube.com'].includes(u.hostname)
            && /^\/(?:vi|vi_webp)\/[A-Za-z0-9_-]{11}\/(?:[0-9]|default|mqdefault|hqdefault|sddefault|maxresdefault|hq720)\.(?:jpg|webp)$/i.test(u.pathname);
        if (!isSC && !isYT) return '';
        u.search = ''; u.hash = '';
        return u.href;
    } catch { return ''; }
}

// RPC accepts epoch seconds (not Gateway's epoch milliseconds). Updating an
// unchanged reference point would needlessly reset the Discord progress bar.
function makeActivity(c, previous, sameTrack, now = Date.now()) {
    const title = metadata(c?.title), artist = metadata(c?.artist);
    if (c?.action !== 'play' || !title) return null;
    const next = {type:2, status_display_type:0, details:title, ...(artist ? {state:artist} : {})};
    const cover = publicCover(c.cover);
    if (cover) next.assets = {large_image:cover};
    const {position, duration} = c;
    if (Number.isFinite(position) && Number.isFinite(duration)
            && duration >= 1 && duration <= 7*86400 && position >= -1 && position < duration + 2) {
        const elapsed = Math.min(duration, Math.max(0, position));
        const start = Math.round(now/1000 - elapsed);
        const end = start + Math.max(1, Math.round(duration));
        if (start >= 0 && end > Math.floor(now/1000)) {
            const old = previous?.timestamps;
            next.timestamps = sameTrack && previous?.details === next.details && previous.state === next.state && old
                && old.end - old.start === end - start && Math.abs(old.start - start) <= 2
                ? old : {start,end};
        }
    }
    return next;
}

function frame(op, data) {
    const b = Buffer.from(JSON.stringify(data));
    const h = Buffer.alloc(8);
    h.writeUInt32LE(op); h.writeUInt32LE(b.length, 4);
    return Buffer.concat([h, b]);
}

function run(id) {
    if (!validId(id) || typeof process.getuid !== 'function') { process.exitCode = 2; return; }
    const uid = process.getuid(), runtime = process.env.XDG_RUNTIME_DIR || '/run/user/' + uid;
    let sock = null, ready = false, closing = false, desired = null, sent = 'null', track = '';
    let retry, timeout, defer, ackTimer, backoff = 1000, seq = 0, tried = 0, latest = '', lastTrack = 0, lastStatus;
    function status(s) {
        if (lastStatus !== s && !closing) { lastStatus = s; process.stdout.write(s + '\n'); }
    }
    function push() {
        clearTimeout(defer);
        if (!ready || !sock || closing) return;
        const sig = JSON.stringify(desired);
        if (sig === sent) return;
        const wait = desired ? Math.max(0, 5000 - (Date.now() - lastTrack)) : 0;
        if (wait) { defer = setTimeout(push, wait); return; }
        sent = sig;
        if (desired) lastTrack = Date.now();
        latest = String(++seq);
        sock.write(frame(1, {cmd:'SET_ACTIVITY', args:{pid:process.pid, activity:desired}, nonce:latest}));
        clearTimeout(ackTimer);
        const connection = sock;
        ackTimer = setTimeout(() => connection.destroy(), 6000);
    }
    function connect() {
        if (closing) return;
        status('waiting');
        const paths = socketPaths(runtime, uid);
        if (!paths.length) { later(); return; }
        const s = net.createConnection({path: paths[tried++ % paths.length]});
        sock = s; let buf = Buffer.alloc(0);
        timeout = setTimeout(() => s.destroy(), 3500);
        s.on('connect', () => s.write(frame(0, {v:1, client_id:id})));
        s.on('error', () => s.destroy());
        s.on('close', () => {
            clearTimeout(timeout); clearTimeout(defer); clearTimeout(ackTimer);
            latest = ''; ready = false; sock = null; sent = 'null'; lastTrack = 0;
            if (!closing) { status('waiting'); later(); }
        });
        s.on('data', chunk => {
            if (closing) return;
            const bytes = Buffer.concat([buf, chunk]);
            let offset = 0;
            while (bytes.length - offset >= 8) {
                const op = bytes.readUInt32LE(offset), size = bytes.readUInt32LE(offset + 4);
                if (size > MAX) return s.destroy();
                if (bytes.length - offset < size + 8) break;
                let msg;
                try { msg = JSON.parse(bytes.toString('utf8', offset + 8, offset + 8 + size)); }
                catch { return s.destroy(); }
                offset += 8 + size;
                if (op === 2) return s.destroy();
                if (op === 3) { s.write(frame(4, msg)); continue; }
                if (op === 4) continue;
                if (op !== 1 || !msg || typeof msg !== 'object') return s.destroy();
                if (!ready && msg.cmd === 'DISPATCH' && msg.evt === 'READY') {
                    clearTimeout(timeout); ready = true; backoff = 1000; status('connected'); push();
                } else if (ready && msg.cmd === 'SET_ACTIVITY' && msg.nonce === latest) {
                    clearTimeout(ackTimer);
                    if (msg.evt === 'ERROR') status('rejected');
                    else status(sent !== 'null' ? 'shared' : 'connected');
                }
            }
            buf = Buffer.from(bytes.subarray(offset));
        });
    }
    function later() {
        retry = setTimeout(connect, backoff);
        backoff = Math.min(30000, backoff * 2);
    }
    function stop() {
        if (closing) return;
        closing = true;
        clearTimeout(retry); clearTimeout(timeout); clearTimeout(defer); clearTimeout(ackTimer);
        process.stdin.pause();
        if (!sock) { process.exit(0); }
        if (ready && sent !== 'null') sock.end(frame(1, {cmd:'SET_ACTIVITY', args:{pid:process.pid, activity:null}, nonce:String(++seq)}));
        else sock.end();
        const timer = setTimeout(() => process.exit(0), 300);
        sock.once('close', () => {clearTimeout(timer); process.exit(0);});
    }
    let partial = '';
    process.stdin.setEncoding('utf8');
    process.stdin.on('data', chunk => {
        const lines = (partial + chunk).split('\n');
        partial = lines.pop();
        if (partial.length > 4096) return stop();
        for (const line of lines) {
            if (closing) break;
            let c;
            try { if (line.length > 4096) return stop(); c = JSON.parse(line); } catch { return stop(); }
            if (c?.action === 'stop') return stop();
            const nextTrack = typeof c?.track === 'string' ? c.track.slice(0,64) : '';
            desired = makeActivity(c, desired, track === nextTrack);
            track = desired ? nextTrack : '';
            push();
        }
    });
    process.stdin.on('end', stop);
    process.stdin.on('error', stop);
    process.stdout.on('error', stop);
    process.once('SIGTERM', stop);
    process.once('SIGINT', stop);
    connect();
}
module.exports = {socketPaths, frame, metadata, validId, publicCover, makeActivity};
if (require.main === module) run(process.argv[2]);
