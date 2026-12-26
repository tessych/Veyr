#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/dist"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out" "$tmp/Veyr"
(cd lyrics-backend && go test ./... && CGO_ENABLED=0 go build -trimpath -o "$tmp/Veyr/lyrics-bridge" .)
node local-audio/resolver.test.cjs
git archive HEAD app icons launch art-cache.py migrate-offsets.py local-audio README.md docs/technical-notes.md LICENSE DCOMMON-LICENSE LYRICS-BACKEND-LICENSE | tar -x -C "$tmp/Veyr"
test -x "$tmp/Veyr/launch"
tar -C "$tmp" -czf "$out/Veyr-linux-$(uname -m).tar.gz" Veyr
