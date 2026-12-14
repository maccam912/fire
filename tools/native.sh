#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p bin
cd native
case "${1:-desktop}" in
  desktop)
    cargo build --locked --release
    case "$(uname -s)" in
      Darwin) cp target/release/libcinder.dylib ../bin/ ;;
      Linux) cp target/release/libcinder.so ../bin/libcinder-linux.so ;;
      *) echo "Expected macOS or Linux"; exit 1 ;;
    esac ;;
  android)
    export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/28.2.13676358}"
    env -i HOME="$HOME" PATH="$PATH" ANDROID_NDK_HOME="$ANDROID_NDK_HOME" cargo ndk -t arm64-v8a --platform 26 build --locked --release
    cp target/aarch64-linux-android/release/libcinder.so ../bin/ ;;
  *) echo "Expected desktop or android"; exit 1 ;;
esac
