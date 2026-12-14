#!/bin/bash
# Build an optimized sideload APK. Default signing is local development only.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
./tools/native.sh desktop
./tools/native.sh android
./tools/godot.sh --headless --import
if [ -z "${GODOT_ANDROID_KEYSTORE_RELEASE_PATH:-}" ]; then
    key="$HOME/.local/share/brackenward/toolchain/4.7.2/editor_data/keystores/debug.keystore"
    if [ ! -f "$key" ]; then key="$HOME/Library/Application Support/Godot/keystores/debug.keystore"; fi
    if [ ! -f "$key" ]; then key="$HOME/.android/debug.keystore"; fi
    export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$key"
    export GODOT_ANDROID_KEYSTORE_RELEASE_USER=androiddebugkey
    export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=android
fi
./tools/godot.sh --headless --export-release Android build/Afterlight.apk
