#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
local_bin="$HOME/.local/share/brackenward/toolchain/4.7.2/Godot.app/Contents/MacOS/Godot"
if [ ! -x "$local_bin" ]; then local_bin=godot; fi
exec "${GODOT_BIN:-$local_bin}" --path . "$@"
