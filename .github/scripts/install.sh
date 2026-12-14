#!/usr/bin/env bash
set -euo pipefail

# Disposable x86_64 Linux runner. Store only the editor, two template files and
# cargo-ndk in the tool cache, not SDKs, project binaries or signing material.
cache="$HOME/.cache/afterlight"
mkdir -p "$cache"
rustup toolchain install 1.98.1 --profile minimal --target aarch64-linux-android
rustup default 1.98.1
if [[ ! -x "$cache/bin/cargo-ndk" ]]; then
    cargo install --locked --version 4.1.2 --root "$cache" cargo-ndk
fi
echo "$cache/bin" >> "$GITHUB_PATH"
ndk=28.2.13676358
"$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" 'platform-tools' 'platforms;android-36' \
    'build-tools;36.1.0' "ndk;$ndk"
echo "ANDROID_NDK_HOME=$ANDROID_HOME/ndk/$ndk" >> "$GITHUB_ENV"

version=4.7.2
release="https://github.com/godotengine/godot-builds/releases/download/$version-stable"
fetch() {
    curl -fsSL --retry 3 "$release/$1" -o "$RUNNER_TEMP/$1"
    echo "$2  $RUNNER_TEMP/$1" | sha256sum --check
}

if [[ ! -x "$cache/godot" ]]; then
    editor="Godot_v${version}-stable_linux.x86_64"
    fetch "$editor.zip" cadd3204e728a35d3f13adb7fd0d7902636b79f6b95c40c265eb73b6c35329e4
    unzip -p "$RUNNER_TEMP/$editor.zip" "$editor" > "$cache/godot"
    chmod +x "$cache/godot"
fi
if [[ ! -s "$cache/templates/android_release.apk" || ! -s "$cache/templates/version.txt" ]]; then
    archive="Godot_v${version}-stable_export_templates.tpz"
    fetch "$archive" f298490b8d44d934be425a5a65a51bf15f422428b229a06a6e11d9ffea248011
    unzip -qo "$RUNNER_TEMP/$archive" templates/version.txt templates/android_release.apk -d "$cache"
    rm "$RUNNER_TEMP/$archive"
fi
templates="$HOME/.local/share/godot/export_templates"
mkdir -p "$templates" "$HOME/.config/godot"
ln -sfnT "$cache/templates" "$templates/$version.stable"
cat > "$HOME/.config/godot/editor_settings-4.7.tres" <<SETTINGS
[gd_resource type="EditorSettings" format=3]

[resource]
export/android/android_sdk_path = "$ANDROID_HOME"
export/android/java_sdk_path = "$JAVA_HOME"
SETTINGS
"$cache/godot" --version
echo "GODOT_BIN=$cache/godot" >> "$GITHUB_ENV"
