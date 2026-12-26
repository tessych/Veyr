#!/usr/bin/env bash
set -euo pipefail
umask 077
export GOMODCACHE="${GOMODCACHE:-$(go env GOMODCACHE)}"
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d -t dux-oss-test.XXXXXXXX)"
trap 'rm -rf -- "$work"' EXIT
# Only explicit candidate source roots; don't clone a worktree's private state.
install="$work/install"
mkdir -p "$install" "$work/home" "$work/config" "$work/cache" "$work/state" "$work/data" "$work/run" "$work/gocache"
cp -a "$root"/{app,icons,local-audio,lyrics-backend,tests,launch,migrate-offsets.py,art-cache.py,test_art_cache.py,test_launch_migration.py,test_thumbnail_service.py} "$install/"
cd "$install"
export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache" XDG_STATE_HOME="$work/state" XDG_DATA_HOME="$work/data" XDG_RUNTIME_DIR="$work/run"
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software PIPEWIRE_REMOTE=unavailable-test
unset WAYLAND_DISPLAY DISPLAY DBUS_SESSION_BUS_ADDRESS DUX_LOCAL_STATE_DIR DUX_MEDIA_STATE_DIR
export GOPROXY=off GOSUMDB=off GOCACHE="$work/gocache" GOTOOLCHAIN=local
# Preserve an explicitly configured local module cache or locate it before invoking this script.
(cd lyrics-backend && go test ./... && go build -trimpath -o ../lyrics-bridge .)
# Pure silence only, generated for this temporary test run; no protected recordings.
for pair in 'test-local-a.ogg 1.5' 'test-local-b.ogg 1.8' 'test-silence.ogg 75'; do
    read -r name seconds <<< "$pair"
    ffmpeg -nostdin -v error -f lavfi -i anullsrc=r=44100:cl=mono -t "$seconds" -c:a libvorbis "$name"
done
ffmpeg -nostdin -v error -f lavfi -i anullsrc=r=44100:cl=mono -t 75 -c:a libmp3lame test-covered.mp3
node local-audio/resolver.test.cjs
for f in local-audio/test_{player,repeat,reliability,regressions,downloader_lifetime,storage_ipc,favorites,limits}.py; do
    dbus-run-session -- python3 -B "$f"
done
for f in test_art_cache.py test_launch_migration.py test_thumbnail_service.py tests/test_queue_ui.py; do
    python3 -B "$f"
done

node tests/test-library-backup.cjs
node tests/test-library-journal.cjs
for f in tests/test_backup_ui.py tests/test_discord_presence.py tests/test_responsive_layout.py tests/test_transition_ui.py tests/test_playback_opening.py tests/test_stop_ui.py tests/test_empty_queue_ui.py tests/test_favorites_geometry.py; do
    python3 -B "$f"
done

dbus-run-session -- bash tests/smoke-launch.sh
