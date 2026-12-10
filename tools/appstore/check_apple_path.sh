#!/usr/bin/env bash
# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# The App Store word check (check_binary.py) on what an iPhone / Apple TV
# build holds, without a Mac. The local check compiles for Android, where
# Platform.isIOS is a constant false: the compiler then drops Apple's own
# paths (V-Musik fed by a V-Musik server, MusicPlayer.serverOnly) and the
# check never reads them. This forces serverOnly on for the build and puts
# the file back afterwards, whatever happens. dev-notes/apple-platforms.md.
#
# Usage (Git Bash, from anywhere): tools/appstore/check_apple_path.sh
set -u
cd "$(dirname "$0")/../.." || exit 2
F=lib/services/music/music_player.dart
B=$(mktemp)
cp "$F" "$B"
restore() { cp "$B" "$F"; rm -f "$B"; }
trap restore EXIT INT TERM
python -I - "$F" <<'PY'
import re, sys
p = sys.argv[1]
t = open(p, encoding='utf-8').read()
t2, n = re.subn(r"static bool get serverOnly =>\s*!supported && Platform\.isIOS;",
                "static bool get serverOnly => !supported;", t)
if n != 1:
    sys.exit('serverOnly not found: update this script')
open(p, 'w', encoding='utf-8', newline='').write(t2)
PY
rm -rf build/aot_check
# VkVTUEVSX0FQUFNUT1JFPXRydWU= = base64 of VESPER_APPSTORE=true.
flutter assemble --no-version-check -dTargetPlatform=android-arm64 \
  -dBuildMode=release -dTreeShakeIcons=false \
  "-dDartDefines=VkVTUEVSX0FQUFNUT1JFPXRydWU=" \
  --output=build/aot_check android_aot_bundle_release_android-arm64 || exit 2
restore
trap - EXIT INT TERM
python -I tools/appstore/check_binary.py build/aot_check/arm64-v8a/app.so
status=$?
# Hosts V-Musik's sign-in and sound use: not words check_binary reads.
python -I - <<'PY'
import sys
data = open('build/aot_check/arm64-v8a/app.so', 'rb').read()
if data.count(b'x-emby-token') == 0:
    print('warning: the Apple V-Musik path is not in this build (check the script)')
found = 0
for word in [b'accounts.google.com', b'googlevideo', b'WEB_REMIX']:
    if data.count(word):
        found = 1
        print(f'found {word.decode()} x{data.count(word)}')
sys.exit(found)
PY
[ $? -eq 0 ] || status=1
exit $status
