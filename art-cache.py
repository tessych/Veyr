#!/usr/bin/env python3
"""Private standalone artwork cache. It accepts only images, never audio."""
import hashlib
import io
import json
import os
import stat
import sys
import tempfile
import time
import urllib.request
from pathlib import Path
from urllib.parse import unquote, urlsplit

from PIL import Image

MAX_BYTES = 8 * 1024 * 1024
MAX_CACHE = 96 * 1024 * 1024
MAX_AGE = 7 * 86400
MAX_ENTRIES = 256
DENIED = {
    '764a730860c5b8a7bbee690ee5a443672ae37dc8',
    'e41a2265fb57a79a93f93c971d18ca6de076cd75',
    '1a0e138f1c6817d0b68f43d4ff3f8ba64b2ce001',
}


# Public provider artwork CDNs only. Subdomain matching is boundary-aware;
# unknown URLs are refused before DNS or any network I/O.
ALLOWED_CDN = ('ytimg.com', 'sndcdn.com', 'scdn.co', 'mzstatic.com', 'googleusercontent.com')


def remote_url(url):
    try:
        if len(url) > 4096 or any(ord(c) < 32 for c in url):
            return False
        parts = urlsplit(url)
        host = parts.hostname or ''
        if parts.scheme != 'https' or parts.port not in (None, 443) or parts.username is not None or parts.password is not None:
            return False
        return host == 'img.youtube.com' or any(host == domain or host.endswith('.' + domain) for domain in ALLOWED_CDN)
    except ValueError:
        return False


class HttpsOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not remote_url(newurl):
            raise ValueError('invalid artwork redirect')
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def read_local(path):
    info = os.lstat(path)
    if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_BYTES:
        raise ValueError('invalid artwork file')
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    with os.fdopen(fd, 'rb') as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_BYTES:
            raise ValueError('invalid artwork file')
        return stream.read(MAX_BYTES + 1)


def fetch(url):
    parts = urlsplit(url)
    if parts.scheme == 'file' and parts.netloc in ('', 'localhost') and not parts.query and not parts.fragment:
        path = unquote(parts.path, errors='strict')
        if not path.startswith('/'):
            raise ValueError('invalid path')
        # MPRIS metadata can arrive shortly before the file is written.
        for _ in range(15):
            try:
                return read_local(path)
            except FileNotFoundError:
                time.sleep(.15)
        raise ValueError('artwork file missing')
    if not parts.scheme and url.startswith('/'):
        return read_local(url)
    if not remote_url(url):
        raise ValueError('invalid artwork URL')
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), HttpsOnly())
    request = urllib.request.Request(url, headers={'User-Agent': 'DuxMediaStandalone/1', 'Accept': 'image/*'})
    with opener.open(request, timeout=5) as response:
        if response.headers.get_content_type() not in ('image/jpeg', 'image/png', 'image/webp', 'image/gif', 'image/avif', 'application/octet-stream'):
            raise ValueError('unsupported artwork type')
        return response.read(MAX_BYTES + 1)


def inspect(data):
    if not data or len(data) > MAX_BYTES or hashlib.sha1(data).hexdigest() in DENIED:
        raise ValueError('artwork refused')
    with Image.open(io.BytesIO(data)) as image:
        if image.format not in ('JPEG', 'PNG', 'WEBP', 'GIF', 'AVIF'):
            raise ValueError('unsupported image format')
        w, h = image.size
        if w < 1 or h < 1 or max(w, h) > 4096 or w * h > 16_777_216:
            raise ValueError('invalid artwork dimensions')
        image.verify()
        return max(w, h)


def normalized_image(data, max_side=2048):
    inspect(data)
    with Image.open(io.BytesIO(data)) as image:
        # Fully decode once, then strip metadata and active/animated formats.
        image.load()
        mode = 'RGBA' if image.mode in ('RGBA', 'LA') or 'transparency' in image.info else 'RGB'
        picture = image.convert(mode)
        picture.info.clear()
        picture.thumbnail((max_side, max_side))
        while True:
            result = io.BytesIO()
            picture.save(result, format='PNG', optimize=False)
            if result.tell() <= MAX_BYTES:
                return result.getvalue(), max(picture.size)
            picture.thumbnail((max(1, picture.width // 2), max(1, picture.height // 2)))


def prune(cache, keep):
    cutoff = time.time() - MAX_AGE
    items = []
    for item in cache.iterdir():
        if item.name.startswith('.tmp-'):
            try:
                if item.lstat().st_mtime < time.time() - 60:
                    item.unlink()
            except FileNotFoundError:
                pass
            continue
        if not item.name.startswith(('remote_', 'art_')):
            continue
        try:
            info = item.lstat()
            if not stat.S_ISREG(info.st_mode):
                continue
            if item != keep and info.st_mtime < cutoff:
                item.unlink()
            else:
                items.append((info.st_mtime, info.st_size, item))
        except FileNotFoundError:
            continue
    size = sum(item[1] for item in items)
    count = len(items)
    for _, length, item in sorted(items):
        if size <= MAX_CACHE and count <= MAX_ENTRIES:
            break
        if item == keep:
            continue
        try:
            item.unlink()
            size -= length
            count -= 1
        except FileNotFoundError:
            pass


def save(cache, url, thumbnail=False):
    if thumbnail and not remote_url(url):
        raise ValueError("unsupported thumbnail")
    max_side = 256 if thumbnail else 2048
    os.umask(0o077)
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    if cache.is_symlink():
        raise ValueError('invalid cache')
    cache.chmod(0o700)
    remote = remote_url(url)
    path = cache / ('remote_' + hashlib.sha256(f'normalized-v3:{max_side}:'.encode() + url.encode()).hexdigest()) if remote else None
    if path and path.is_file() and not path.is_symlink():
        try:
            if path.stat().st_mtime >= time.time() - MAX_AGE:
                side = inspect(read_local(path))
                path.chmod(0o600)
                prune(cache, path)
                return path, side
        except (ValueError, OSError):
            pass
    if not thumbnail and remote and url.startswith('https://img.youtube.com/vi/'):
        # Retain original preference for large YouTube artwork.
        stem, _, _ = url.rpartition('/')
        try:
            data = fetch(stem + '/maxresdefault.jpg')
            data, side = normalized_image(data, max_side)
        except (ValueError, OSError):
            data = fetch(stem + '/mqdefault.jpg')
            data, side = normalized_image(data, max_side)
    else:
        data = fetch(url)
        data, side = normalized_image(data, max_side)
    if path is None:
        path = cache / ('art_' + hashlib.sha256(data).hexdigest())
    fd, temp = tempfile.mkstemp(prefix='.tmp-', dir=cache)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(data)
        os.replace(temp, path)
    finally:
        try:
            os.unlink(temp)
        except FileNotFoundError:
            pass
    prune(cache, path)
    return path, side


def read_request(stream):
    raw = stream.readline(32769)
    if len(raw) > 32768 or not raw.endswith(b'\n'):
        raise ValueError('invalid request')
    request = json.loads(raw)
    if not isinstance(request, dict):
        raise ValueError('invalid request')
    url = request.get('url')
    thumbnail = request.get('thumbnail', False)
    if not isinstance(url, str) or not url or len(url.encode()) > 8192 or type(thumbnail) is not bool:
        raise ValueError('invalid request')
    return url, thumbnail


if __name__ == '__main__':
    try:
        if len(sys.argv) != 2:
            raise ValueError('invalid arguments')
        url, thumbnail = read_request(sys.stdin.buffer)
        path, side = save(Path(sys.argv[1]), url, thumbnail)
        print(json.dumps({'url': path.as_uri(), 'side': side}))
    except Exception:
        # Do not log private URLs or local paths.
        sys.exit(1)
