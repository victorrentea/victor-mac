#!/bin/bash
# 👤 Measure what Zoom really composites in "As background", from Zoom's own "My screen" view.
#
# Needs: a Zoom meeting sharing the Retina in "As background", the meeting window shown
# (press "Show full meeting window", then the "My screen" tab — `./ax press "My screen"`),
# Victor in front of the camera, Victor Mac running. Puts a magenta screen on the Retina
# for ~2 s (it is shared — run it in a test meeting), captures Zoom's window, dumps our
# own camera mask at the same moment, then prints:
#   - the strip under Victor (`below person`, px of the share's height — want 0),
#   - the frame fitted to Zoom's cut-out, as fractions of Zoom's 16:9 canvas, and the
#     overlap (IoU) of our mask with Zoom's cut-out, unmirrored vs mirrored.
# Compare the fractions with `/test/face-shadow` → frame. Usage: ./measure.sh [tag]
set -e
cd "$(dirname "$0")"
OUT=${TMPDIR:-/tmp}/zoom-composite; mkdir -p "$OUT"
[ -x "$OUT/wl" ] || swiftc -O wl.swift -o "$OUT/wl"
[ -x "$OUT/ax" ] || swiftc -O ax.swift -o "$OUT/ax"
T=${1:-m}
WID=$("$OUT/wl" | awk '/ Zoom Meeting on=1/ {print $1; exit}')
[ -n "$WID" ] || { echo "no visible 'Zoom Meeting' window — show the full meeting window first"; exit 1; }
rm -f "$OUT/mask-$T.png"
curl -s 'http://127.0.0.1:55123/test/face-shadow?pattern=ff00ff' >/dev/null; /bin/sleep 1.8
curl -s "http://127.0.0.1:55123/test/face-shadow?dumpMask=$OUT/mask-$T.png" >/dev/null
screencapture -x -o -l "$WID" "$OUT/cal-$T.png"
curl -s 'http://127.0.0.1:55123/test/face-shadow?pattern=0' >/dev/null; /bin/sleep 0.4
cd "$OUT"
python3 "$OLDPWD/analyze.py" "cal-$T.png" "mask-$T.png"
python3 "$OLDPWD/fit.py" "mask-$T.png"
echo "captures in $OUT"
