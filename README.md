# Veyr — standalone media player

Original Dux Shell source, tag **v2.2.1** (commit 52f8e6d44ec9b71078787df55e31fa548709e003).
Dux QML Common submodule commit e34fbea8972dfa64049ffc4cfd009d94cde0ee9e.

Start from applications: Veyr, or `./launch`.
Control SoundCloud / Spotify / any MPRIS-enabled media in another app, or use the independent local playback and queue drawer below.

The complete media dashboard QML (`Modules/DDash/MediaPlayerTab.qml`, `Modules/DDash/Media/`), MPRIS controller, art service, theme formulas, widgets, assets and bundled fonts derive from upstream. The original MediaPlayerTab and media chrome are preserved; the lyrics overlay/controller have scoped timing, sync adjustment and cancellation adaptations; the MPRIS and art services gain a scoped metadata fallback for the private local MPV instance only. `shell.qml` is a standalone Qt window. Adaptations isolate settings, theme system integrations, DMS backend and desktop services, route audio controls via PipeWire, and use upstream JS spring math when the stock Quickshell runtime lacks the Dux-native spring API. No DMS daemon/bar/desktop session is started. Runtime data is isolated inside the per-user XDG config/cache/state/data directories under `dux-media-standalone/`. On first migration, only known, bounded regular files are copied if the destination group does not exist: DMS settings/plugin settings and non-hidden JSON fragments, local library/favorites, and DMS session settings. Backups, arbitrary data files, symbolic links, special files and bulk caches are not copied. The original data is retained; temporary test state and caches are not migrated. Exit an older running instance normally before migrating. The launcher resolves symlinks and raises the existing window on the same display through Quickshell IPC; if the only instance is on another display or cannot be activated, it reports this and exits without claiming success or opening another writer. No global compositor or DMS preferences are changed. Audio controls only affect devices/media when the user interacts with them.

Lyrics: open the lyrics button in the original media panel. The standalone on-demand helper derives from the Dux v2.2.1 lyrics library pinned at dux-go commit fb41940152d7. Its local adaptations bound cache reads and finish cleanup before exit; requests pass over standard input so song metadata does not appear in process arguments. Only LRCLIB is enabled; it receives the playing track title, artist, album and duration on lookup after opening the lyrics panel (no accounts or credentials). Synced lyrics advance at cue time, with periodic read-only MPRIS position validation and per-recording manual ±0.5 s adjustment (positive delays the lyrics, click current delay to reset); where only plain lyrics or embedded text exist, they can be shown without synchronization. The panel is not automatically reopened at app startup. Already running windows must be closed/reopened to load the bridge environment. Enhanced Apple Music animated art playback and DMS-only Bluetooth remote control remain unavailable.

Upstream license notices: LICENSE, DCOMMON-LICENSE; bundled font notices remain in assets.

Tested on Arch with quickshell 0.3.2-1: WM showed only the dedicated standalone app; silent MPV fixture was recognized by original MPRIS controller and artwork resolved. Original media key handler successfully paused fixture; no runtime TypeError/ReferenceError on final run. Existing Quickshell package warns that it was built against Qt 6.12.0 rather than installed Qt 6.12.1; this is an upstream Arch package compatibility warning. No system packages were installed or changed.

Lyrics tests: exact upstream Go LRC parser passed synthetic timestamp test; original QML LyricsController passed seeking synthetic timestamps (indices 1, 2, 3 at seconds 5, 9, 13). Real LRCLIB lookup on fixed public test track succeeded with 37 synchronized lines. Tested without interrupting user's open player. LYRICS-BACKEND-LICENSE preserves upstream MIT license.


## Independent local playback

Open the right queue drawer using the top-right icon. Paste a public SoundCloud or YouTube track/playlist link and use Play (replace queue) or Add (append). For textual search select SoundCloud/YouTube and press Find, then Play/Add one of the top five results. Add never starts an idle queue. Drag the handle beside each track to reorder it (Up/Down keyboard alternative); order and current playback are preserved. Metadata search is cancellable without stopping ongoing playback. Import metadata is limited to 200 tracks; audio streams resolve lazily as MPV reaches them. The right drawer uses Dux theme colors/components and expressive animations; the original left media dashboard still controls external MPRIS playback as before. The WM owns the window geometry. The drawer animates within the actual surface: side-by-side on wide layouts, overlay on narrow layouts; the player can scroll in compact tiles.

The local Node controller in local-audio is a completely separate project; it does not import DiscordPlayBot or use Discord. It starts its own MPV only on demand, no global MPV or yt-dlp configuration, no credentials, no protected streams. It communicates via private per-process Unix socket and publishes MPRIS with the existing mpv-mpris plugin; local track metadata is used only if the MPRIS bus name belongs to that specific child. Repeat cycles off → playlist → one track, synchronized with actual MPV repeat options. Saving creates distinct named lists; existing names are preserved. Local queue and saved playlists live in `${XDG_STATE_HOME:-$HOME/.local/state}/dux-media-standalone/local-audio/library.json` when launched normally.

Internal baseline: resolver tests cover public supported URLs, unsafe or ambiguous URLs, ordered 200-item playlists and five-result SoundCloud search; public lookup metadata on both YouTube and SoundCloud verified. Synthetic silent MPV tested automatic next, idle at final track, play by index, pause/resume, repeat playlist/one/off, clear and save. Actual native Hyprland tiled drawer was checked expanded/collapsed with targeted Wayland clicks, avoiding stale resized surfaces. Private D-Bus integration with two real silent MPV MPRIS instances verified Add idle, explicit local source selection, moving a playing or paused track, cancellation, and persistence on restart. Lyrics request tests verify actual subprocess cancellation, timeout and successful output. Seven synthetic cue/seek assertions validate signed delay and reset. No audio from public streaming was tested to avoid interrupting the user's existing media session. The former standalone menu entry is retained as a hidden compatibility launcher; close/reopen once to load the changed launcher environment.

## Installation and artwork

Runtime requirements on Arch: Quickshell and compatible Qt, Node.js, Python 3 with Pillow (`python-pillow`), MPV with the mpv-mpris plugin, yt-dlp, PipeWire and the existing Dux runtime tools. The standalone source/resources may be installed read-only; the launcher creates private user-specific runtime directories. The local desktop entry still points to the current installation path; adjust it for a relocated installation.

The main player artwork cache accepts HTTPS only from supported public provider artwork CDNs (including redirect validation) and local file URLs (including percent-encoded Unicode and spaces), validates and normalizes raster images to static bounded PNGs, rejects images larger than 8 MiB, 4096 pixels on either side or 16 megapixels, and uses SHA-256 keys. It keeps at most 256 entries / 96 MiB, expires entries after seven days on the next cache operation, and uses private directory/file modes 0700/0600. A new track or a minimized window cancels the previous artwork process. Queue/search thumbnails now use the same bounded artwork helper through a deduplicating queue with at most two thumbnail workers. Artwork source metadata goes over standard input instead of process arguments. Re-encoded PNGs drop source metadata, including ICC profiles. Legacy lyric-offset keys are migrated as non-secret fingerprints, not raw recording URLs or paths; the old artwork cache is intentionally not copied or deleted; on migration its directory is made private if owned by the current user.

The player stores its library locally and requires no account or separate application server.

### Language / Язык
Use the **RU / EN** button by the queue or the tray menu to switch the interface immediately. The selection is saved in private session settings. Track names, artist names, playlist names and lyrics are left unchanged.


### Experimental: Discord Rich Presence (Linux)

In the queue sidebar open **Experimental → Discord Rich Presence**. Start Discord
Desktop, enter the **public Application ID** of an application registered in the
Discord Developer Portal (name the registered app Veyr), and choose **Enable for this session**. The app's name
in Discord comes from that registration. Do not enter a bot token, client secret
or user token. No Discord sign-in is implemented in Veyr.

Sharing is off at every launch. Only the public app ID is remembered. When opted
in, Veyr submits Listening activity with the title and artist from its **own**
active queue, genuine start/end timestamps from its own MPRIS playback when
available, and a public YouTube/SoundCloud cover URL if it matches a canonical
CDN artwork path. Query strings, fragments, local art and private URLs are
excluded. Discord controls activity visibility and layout (including progress
bar support); its client or proxy may fetch that public cover. Unknown duration
or unavailable artwork is omitted. Pause, stop, turn off sharing, or quit Veyr
to clear the activity. Track links, the rest of the queue and other apps'
playback are not submitted.

Uses desktop Discord's legacy local RPC protocol, not the Social SDK; compatibility
is experimental. The browser client and installations without a usable local
Discord IPC socket aren't supported. The toggle needs no additional packages
or network connection from Veyr's helper. Run `python3 tests/test_discord_presence.py`
for isolated IPC and headless UI tests (no account or music needed).


### Library backup and restore
Open the bottom of the queue sidebar → **Library backup**. Export to a new `.veyr.json` file or preview an existing backup. Merge combines saved playlists and favorites without duplicate tracks; Replace requires explicit confirmation. Invalid files, stale previews and over-limit imports are rejected. The backup contains public track metadata, saved playlists and favorites, not audio, credentials, artwork, or the active queue. Restoring does not start playback. See `local-audio/LIBRARY-BACKUP.md`.

### Responsive sizing
Standalone UI scale follows the available window geometry with bounded sizes; the system DPI and Dux desktop settings are unchanged.

### Optional playback timing diagnostics

Exit an existing instance normally, then launch with `VEYR_PLAYBACK_TIMING=1 ./launch`.
Terminal lines marked `VEYR_TIMING` report integer elapsed milliseconds from the
local controller's open command to MPV start-file, resolver-ready (when the built-in
resolver reports success), file-loaded and playback-restart. The optional diagnostic
script converts only the exact success signal inside MPV; raw logs are never relayed.
The marker is a completion proxy, not a measurement of individual network requests.
For queued UI commands, requestMs also starts when the backend receives the request
(not the physical click). An interrupted open may produce fewer stages.
Timing is disabled by default; samples contain only stage names and durations.
No tracks, URLs, tokens or network requests are added by diagnostics.

## Linux builds

From a committed checkout, run `./build-linux.sh` with Git, Go (see lyrics-backend/go.mod), Node.js and GNU tar. The archive uses the tracked runtime files from HEAD and a freshly compiled lyrics bridge. Extract the archive, install the runtime dependencies listed above plus FFmpeg (ffprobe), and run `./Veyr/launch`. The archive does not bundle Qt or Quickshell.

GitHub Actions builds on main, pull requests and manual runs. Push a v-prefixed version tag to publish the archive and checksum on GitHub Releases.
