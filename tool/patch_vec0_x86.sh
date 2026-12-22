#!/bin/bash
# sqlite-vec ships no Android x86_64 prebuilt (upstream gap), so the vector
# store cannot load on x86 emulators. We compile it once with the NDK and
# commit the output; this copies it into the pub-cache package's local-prebuilt
# override dir, which the native-assets hook prefers over downloads.
# Real phones are arm64 and unaffected.
set -e
DST="$HOME/.pub-cache/hosted/pub.dev/flutter_edge_ai_sqlite-2.3.1/native/sqlite_vec/prebuilt/android_x86_64"
mkdir -p "$DST"
cp "$(dirname "$0")/libvec0-android-x86_64.so" "$DST/libvec0.so"
echo "patched: $DST/libvec0.so"
