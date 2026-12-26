#!/usr/bin/env python3
"""Public-only playlist metadata adapter for yt-dlp's SoundCloud extractor.""" 
import json
import sys
from urllib.parse import urlsplit
from yt_dlp import YoutubeDL
from yt_dlp.extractor.soundcloud import SoundcloudSetIE


class PublicSet(SoundcloudSetIE):
    def _extract_set(self, playlist, token=None):
        if token or playlist.get('sharing') != 'public':
            raise ValueError('Only public playlists are supported')
        original = playlist.get('tracks') or []
        limited = original[:200]
        ids = [str(t['id']) for t in limited if t.get('id') and
               not all(t.get(k) for k in ('title', 'user', 'duration', 'permalink_url'))]
        details = {}
        # The API accepts batches of public IDs; no per-song extraction or audio resolution.
        for offset in range(0, len(ids), 50):
            try:
                fetched = self._call_api(
                    self._API_V2_BASE + 'tracks', str(playlist['id']),
                    'Downloading public track metadata',
                    query={'ids': ','.join(ids[offset:offset + 50]), 'playlistId': str(playlist['id'])},
                    headers=self._HEADERS)
                if isinstance(fetched, list):
                    details.update({str(t['id']): t for t in fetched if t.get('id')})
            except Exception:
                # Preserve entries already supplied by the public set.
                continue
        entries = []
        for original_track in limited:
            track = {**original_track, **details.get(str(original_track.get('id')), {})}
            if track.get('sharing') != 'public' or track.get('policy') == 'BLOCK':
                continue
            url = track.get('permalink_url')
            if not url:
                continue
            user = track.get('user') or {}
            metadata = track.get('publisher_metadata') or {}
            artist = metadata.get('artist') or user.get('username')
            duration = track.get('duration') or 0
            entries.append({
                'url': url, 'title': track.get('title'),
                'artist': artist, 'duration': duration / 1000,
                'thumbnail': track.get('artwork_url') or user.get('avatar_url'),
            })
        return {
            '_type': 'playlist', 'title': playlist.get('title'),
            'uploader': (playlist.get('user') or {}).get('username'),
            'thumbnail': playlist.get('artwork_url'),
            'playlist_count': playlist.get('track_count') or len(original),
            'original_count': len(original),
            'entries': entries,
        }


if __name__ == '__main__':
    url = sys.argv[1]
    parts = urlsplit(url)
    # Exact public set URL only, without secret token or sharing/auth parameters.
    if (parts.hostname not in ('soundcloud.com', 'www.soundcloud.com', 'm.soundcloud.com') or
            len(parts.path.strip('/').split('/')) != 3 or parts.path.strip('/').split('/')[1] != 'sets' or
            parts.query or parts.fragment or parts.username or parts.password or parts.port):
        raise ValueError('Not a public SoundCloud set URL')
    with YoutubeDL({'quiet': True, 'no_warnings': True, 'cachedir': False,
                    'socket_timeout': 8, 'retries': 0, 'extractor_retries': 0}) as ydl:
        result = PublicSet(ydl).extract(url)
    print(json.dumps(result, ensure_ascii=False))
