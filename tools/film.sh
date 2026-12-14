#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build captures
./tools/godot.sh --write-movie build/cycle.avi --fixed-fps 30 --quit-after 1940 -- \
    --shots=30,190,361,582,802,947,1078,1189,1282,1589,1920 --tour --speed=12 --large
ffmpeg -loglevel error -y -i build/cycle.avi -vf format=yuv420p -c:v libx264 -preset fast -crf 19 -c:a aac -movflags +faststart captures/Afterlight.mp4
