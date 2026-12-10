#!/bin/bash
# Runs every measured configuration of the native-player prototype, one after another.
set -u
# Build first with Scripts/build-app.sh under a bundle ID of its own (here .debug-yt-native-proto),
# never the release one: the run kills and relaunches the app at $APP.
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="${APP:-$(git -C "$HERE" rev-parse --show-toplevel)/.build/app/Specto.app}"
C="${CONTAINER:-$HOME/Library/Containers/com.czubaker.Specto.debug-yt-native-proto}"
OUT="${OUT:-$PWD/results}"
mkdir -p "$OUT"
VOD="https://www.youtube.com/watch?v=dQw4w9WgXcQ"
LIVE="https://www.youtube.com/watch?v=36YnV9STBqc"
FALLBACK="https://www.youtube.com/watch?v=aircAruvnKk"
MUSIC="https://music.youtube.com/watch?v=dQw4w9WgXcQ"
m() { label=$1; shift; pkill -f "$APP/Contents/MacOS/Specto"; sleep 4; python3 -I "$HERE/measure.py" --label "$label" --app "$APP" --container "$C" --out "$OUT/$label.json" "$@" > "$OUT/$label.log" 2>&1; echo "$label done: $(grep -c . "$OUT/$label.log") lines"; }
m idle --env SPECTO_PROTO_TRACE=1 --fixed-first 12 --window 30 --stop-at 30 --after-stop 0
m vod-native-1 --env SPECTO_PLAYER=native --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$VOD" --env SPECTO_PROTO_SCRIPT=seek@70,stop@100
m vod-web-1 --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$VOD" --env SPECTO_PROTO_SCRIPT=seek@70,stop@100
m vod-native-2 --env SPECTO_PLAYER=native --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$VOD" --env SPECTO_PROTO_SCRIPT=seek@70,stop@100
m vod-web-2 --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$VOD" --env SPECTO_PROTO_SCRIPT=seek@70,stop@100
m vod-web-3 --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$VOD" --env SPECTO_PROTO_SCRIPT=seek@70,stop@100
# The web player decodes 720p in this window: the same height, natively.
m vod-native-cap --env SPECTO_PLAYER=native --env SPECTO_PROTO_MAX_HEIGHT=720 --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$VOD" --env SPECTO_PROTO_SCRIPT=seek@70,stop@100
m live-native --env SPECTO_PLAYER=native --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$LIVE" --env SPECTO_PROTO_SCRIPT=stop@100
m live-web --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$LIVE" --env SPECTO_PROTO_SCRIPT=stop@100
m fallback-native --env SPECTO_PLAYER=native --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$FALLBACK" --env SPECTO_PROTO_SCRIPT=stop@70 --window 30 --stop-at 70
m audio-native --env SPECTO_PLAYER=native --env SPECTO_PROTO_TRACE=1 --env SPECTO_PROTO_AUDIO=dQw4w9WgXcQ --env SPECTO_PROTO_SCRIPT=stop@100
m music-web --env SPECTO_PROTO_TRACE=1 --env "SPECTO_PROTO_URL=$MUSIC" --fixed-first 25 --stop-at 70 --after-stop 0
pkill -f "$APP/Contents/MacOS/Specto"
echo series finished
