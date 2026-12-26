# Veyr portable library v1

Open the side drawer → **Library backup** (RU: **Резервная копия**). Export creates a new `*.veyr.json` file; select a fresh name for each snapshot. Backups are plaintext: track links, names and favorites are visible to anyone with the file.

Import only previews a file. **Merge** appends new canonical track URLs to each exactly matching playlist name, preserving local metadata and order on collisions. Favorites are merged by canonical URL. **Replace** requires a second confirmation and restores the file's lists (including ordered duplicate playlist entries) and favorites. Neither action alters the live queue or starts playback. A concurrent library change requires a fresh preview. Current queue, files/audio, artwork, account data, settings, lyrics and provider credentials are not backed up.

Schema: UTF‑8 JSON object with exactly `format: "veyr-library"`, `version: 1`, `playlists: [{name, tracks}]` and `favorites: [track]`. Each track has exactly `url, title, artist, album, duration`; use canonical public HTTPS track URLs. Reference limits: 16 MiB, 40 named playlists, 200 entries per playlist, 200 unique favorites. Invalid files are rejected as a whole. Artwork is not restored; the provider name is derived from the public URL.

Offline test commands (from the project root):

    node --test tests/test-library-backup.cjs
    node tests/test-library-journal.cjs
