# Veyr

A Linux music player by [tessych](https://github.com/tessych). Search YouTube and SoundCloud, build playlists, and follow synced lyrics in a player that takes its colors from the cover art.

[**Скачать установщик Linux x86_64**](https://github.com/tessych/Veyr/releases/latest/download/Veyr-Install.run) · [Android](https://github.com/tessych/Veyr-Mobile) · [Архив для ручной установки](https://github.com/tessych/Veyr/releases/latest/download/Veyr-linux-x86_64.tar.gz)

## Установка на Linux

1. Нажми **Скачать установщик** выше. Из файлов релиза нужен только `Veyr-Install.run`.
2. Открой **Загрузки**, нажми на файл правой кнопкой и выбери **Свойства → Права доступа**. Включи **Разрешить выполнение как программы**.
3. Закрой старый Veyr, в том числе в трее. Дважды щёлкни по установщику и выбери **Запустить**, затем **Установить / обновить**.
4. Дождись сообщения об установке. Открой меню приложений, набери **Veyr** и нажми на значок. Установщик из «Загрузок» теперь можно удалить.

**Как обновить?** Снова запусти установщик. Он сам скачает свежий архив с GitHub, проверит его и обновит ярлык. Плейлисты, настройки и кэш останутся на месте. Файлы программы лежат в `~/.local/opt/veyr`. Пароль администратора для установки самого плеера не нужен.

**Если вместо окна открывается текстовый редактор**, выбери «Запустить как программу» в контекстном меню файла. Если такого пункта нет, открой терминал в папке загрузок и один раз выполни `python3 Veyr-Install.run --no-gui`. Дальше запускай Veyr из меню.

### Что должно быть установлено

Для окна установщика нужны Python 3.12+ и Tkinter (в Arch Linux пакет `tk`). Для работы плеера нужны Quickshell с совместимой Qt, Node.js, Python с Pillow, MPV с mpv-mpris, yt-dlp, FFmpeg и PipeWire. Если чего-то не хватает, установи эти пакеты через менеджер программ своего дистрибутива. Установщик Veyr не меняет системные пакеты.

### English

Download [Veyr-Install.run](https://github.com/tessych/Veyr/releases/latest/download/Veyr-Install.run), allow execution in file properties and double-click it. Click **Установить / обновить** and launch Veyr from the applications menu. Run the installer again to update. Requires Python 3.12+ and Tkinter, or use `python3 Veyr-Install.run --no-gui`. Runtime dependencies include Quickshell with compatible Qt, Node.js, Pillow, MPV with mpv-mpris, yt-dlp, FFmpeg and PipeWire.

## Listening

Open the queue in the top-right corner. Search by title or paste a track or playlist link. Choose **Play** to start listening or **Add** to keep the current track playing. Drag tracks to reorder them and save the queue as a playlist.

- Save favorites and download available tracks for offline playback.
- Open lyrics to look up the current track on LRCLIB. Adjust the timing in half-second steps.
- Control other MPRIS players and select an audio output through PipeWire.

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
Standalone UI scale follows the available window geometry with bounded sizes; the system DPI and desktop settings are unchanged.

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

Each successful push build on main publishes the archive and SHA-256 checksum to [GitHub Releases](https://github.com/tessych/Veyr/releases/latest). Version tags starting with v also publish releases. Pull requests and manual runs only build and test.

## Credits

[Technical notes and component origins](docs/technical-notes.md) · [License](LICENSE) · [UI components](DCOMMON-LICENSE) · [Lyrics backend](LYRICS-BACKEND-LICENSE)
