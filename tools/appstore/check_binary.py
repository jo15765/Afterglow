#!/usr/bin/env python3
# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Fails when an App Store build still names torrent / debrid / usenet /
Stremio-add-on services, YouTube's own player API, YouTube or Spotify.

V-Musik on Apple never names the services it comes from (owner,
2026-12-06: "We never mention YouTube"). The one exception is the trailers'
player on iPhone, which is YouTube's own embedded one: its code names and its
three texts are allowed, nothing else.

App Review rejected Apple TV 921 and 929 (Guideline 2.5.19, 2026-11-24)
"based on code in the submitted binary": the iPhone / Apple TV builds only
hid those features. Since 2026-12-03 they are compiled with
`--dart-define=VESPER_APPSTORE=true` and the code is left out
(`kAppStoreBinary`, lib/utils/app_store.dart). This reads the strings of the
built app the way a binary scan does and lists any that are left.

Usage:
  python3 tools/appstore/check_binary.py <Runner.app | App.framework/App |
      app.so | VesperTV.apk> ...

A .app is checked through its Dart code (Frameworks/App.framework/App), its
main executable, its Info.plist files and Flutter's text assets. Images and
other frameworks (libmpv, FFmpeg) are not read: their compressed bytes match
short words by chance. Exit 1 when a word is found, 2 when nothing to read.

Local check without a Mac (the same Dart compiler and tree shaking): from the
repo, `flutter assemble --no-version-check -dTargetPlatform=android-arm64
-dBuildMode=release -dTreeShakeIcons=false
-dDartDefines=VkVTUEVSX0FQUFNUT1JFPXRydWU= --output=build/aot_check
android_aot_bundle_release_android-arm64`, then check
build/aot_check/arm64-v8a/app.so (dev-notes/apple-platforms.md).
"""
import os
import plistlib
import re
import sys
import zipfile

# Case-insensitive unless noted. "nzb" only as a word in one case: three
# letters turn up by chance in compiled data ("nZbQ").
WORDS = [
    ('torrent', re.compile(r'torrent', re.I)),
    ('debrid', re.compile(r'debrid', re.I)),
    ('torbox', re.compile(r'torbox', re.I)),
    ('premiumize', re.compile(r'premiumize', re.I)),
    ('usenet', re.compile(r'usenet', re.I)),
    ('nzb', re.compile(r'(?<![A-Za-z])(?:nzb|NZB|Nzb)(?![a-z])')),
    ('easynews', re.compile(r'easynews', re.I)),
    ('stremio', re.compile(r'stremio', re.I)),
    ('aiostreams', re.compile(r'aiostreams', re.I)),
    ('infohash', re.compile(r'info_?hash', re.I)),
    ('magnet link', re.compile(r'magnet:\?', re.I)),
    ('youtube player api', re.compile(r'/youtubei/', re.I)),
    ('youtube music', re.compile(r'youtube[ _-]?music|music\.youtube', re.I)),
    ('youtube', re.compile(r'youtube', re.I)),
    ('spotify', re.compile(r'spotify', re.I)),
]

# The trailers' own player (YouTube's embedded one, allowed on the App
# Store): taken out of a string before it is read for "youtube" alone.
TRAILER_CODE = re.compile(
    r'_?YouTube(?:EmbedDocument|PlatformView(?:State)?|PlayerScreen(?:State)?'
    r'|Streams|TrailerStream|Event)'
    r'|onYouTubeIframeAPIReady|playYouTubeVideo|Invalid YouTube video id'
    r'|Trailer: file failed, YouTube player instead'
    r'|(?<![\w.])(?:www\.|m\.)?youtube(?:-nocookie)?\.com'
    r'|youtube_(?:embed|playback|player_screen|streams|platform_view)\.dart'
    r'|_local/youtube\.html|youtube-remote|youtube_trailer|youtube_webview'
    r'|youtube file|_youtube@\d+|(?:TrailerService|TrailerVideoState)\._youtube'
    # A local build's own folder name.
    r'|file:///\S*dart_plugin_registrant\.dart'
    r'|^(?:youtube|YOUTUBE)$')

# The trailer player's texts, in English and every language (read from the
# l10n maps, so a translation can't drift from this list).
TRAILER_TEXTS = (
    'YouTube playback needs Android System WebView or Microsoft Edge WebView2.',
    'YouTube could not play this video ({code}).',
    'Open in YouTube',
)

# Kept on purpose: Cinemeta, the public movie / show metadata service behind
# the Trakt / Simkl title pages on Apple (no streams, no add-on). Owner's
# call to drop it too (dev-notes/apple-platforms.md "App Store binary").
ALLOWED = ['v3-cinemeta.strem.io']

TEXT_ASSETS = ('.html', '.json', '.js', '.txt', '.plist', '.strings')


def strings_of(data):
    for m in re.finditer(rb'[\x20-\x7e]{4,}', data):
        yield m.group().decode('ascii')
    for m in re.finditer(rb'(?:[\x20-\x7e]\x00){4,}', data):
        yield m.group().decode('utf-16le')


def trailer_text_bytes():
    """[TRAILER_TEXTS] and their translations as a binary holds them, the
    longest first."""
    texts = set(TRAILER_TEXTS)
    l10n = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        '..', '..', 'lib', 'l10n')
    literal = r'''(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')'''
    for name in sorted(os.listdir(l10n)) if os.path.isdir(l10n) else []:
        with open(os.path.join(l10n, name), encoding='utf-8') as f:
            source = f.read()
        for key in TRAILER_TEXTS:
            m = re.search(r'["\']%s["\']\s*:\s*((?:%s\s*)+),'
                          % (re.escape(key), literal), source)
            if m:
                texts.add(''.join(
                    re.sub(r'\\(.)', r'\1', part[1:-1])
                    for part in re.findall(literal, m.group(1))))
    out = set()
    for text in texts:
        for encoding in ('utf-8', 'latin-1', 'utf-16le'):
            try:
                out.add(text.encode(encoding))
            except UnicodeEncodeError:
                pass
    return sorted(out, key=len, reverse=True)


def files_of(path):
    """(label, bytes) for each part of [path] worth reading."""
    if path.endswith('.apk'):
        with zipfile.ZipFile(path) as z:
            yield path + '!libapp.so', z.read('lib/arm64-v8a/libapp.so')
        return
    if not os.path.isdir(path):
        with open(path, 'rb') as f:
            yield path, f.read()
        return
    app = path.rstrip('/')
    found = False
    dart = os.path.join(app, 'Frameworks', 'App.framework', 'App')
    if os.path.isfile(dart):
        found = True
        with open(dart, 'rb') as f:
            yield dart, f.read()
    info = os.path.join(app, 'Info.plist')
    if os.path.isfile(info):
        with open(info, 'rb') as f:
            raw = f.read()
        yield info, raw
        try:
            exe = plistlib.loads(raw).get('CFBundleExecutable')
        except Exception:  # noqa: BLE001 - a binary plist we can't read
            exe = None
        if exe and os.path.isfile(os.path.join(app, exe)):
            found = True
            with open(os.path.join(app, exe), 'rb') as f:
                yield os.path.join(app, exe), f.read()
    for root, _, names in os.walk(app):
        for name in names:
            full = os.path.join(root, name)
            if name == 'Info.plist' and full != info:
                with open(full, 'rb') as f:
                    yield full, f.read()
            elif 'flutter_assets' in full and name.endswith(TEXT_ASSETS):
                with open(full, 'rb') as f:
                    yield full, f.read()
    if not found:
        raise FileNotFoundError('no App.framework/App or executable in ' + app)


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    hits = []
    read = 0
    allowed_texts = trailer_text_bytes()
    for path in paths:
        try:
            for label, data in files_of(path):
                read += 1
                seen = set()
                for allowed in allowed_texts:
                    data = data.replace(allowed, b'\x01')
                for s in strings_of(data):
                    text = s
                    for ok in ALLOWED:
                        text = text.replace(ok, '')
                    for word, pattern in WORDS:
                        read_as = (TRAILER_CODE.sub('', text)
                                   if word == 'youtube' else text)
                        if pattern.search(read_as) and (word, s) not in seen:
                            seen.add((word, s))
                            hits.append((label, word, s))
        except (OSError, KeyError) as e:
            print('check_binary: cannot read %s: %s' % (path, e))
            return 2
    if not read:
        print('check_binary: nothing to read')
        return 2
    if not hits:
        print('check_binary: %d file(s), none names a torrent / debrid / '
              'usenet / add-on service, YouTube or Spotify' % read)
        return 0
    print('check_binary: words an App Store build must not hold:')
    for label, word, s in hits[:200]:
        print('  %s: [%s] %s' % (os.path.basename(label), word, s[:160]))
    print('%d string(s). Leave that code out of App Store builds with '
          'kAppStoreBinary (lib/utils/app_store.dart).' % len(hits))
    return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
