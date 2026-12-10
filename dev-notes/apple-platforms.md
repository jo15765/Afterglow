# Apple platforms (macOS, iPhone/iPad, Apple TV)

Notes from 2026-11-06 (owner + Maintainer). Nothing here is built or decided yet.

## macOS: prototype exists (outside contributor)

- PR #3 (`gmtherien`, branch `macos-host-tests`): the test suite passes on a
  macOS host, plus a narrow Android guide preview fix. Merges into main
  cleanly (1378 tests, analyze 16). One change asked before merging: keep
  the 284 px guide preview on TV and cap it to half the row only on
  phones/tablets. On a Formuler (960 logical px) with the tabs column open,
  the row is ~540 px, so the video would shrink to ~270 px and resize every
  frame while the columns slide. The `owned()` symlink fix in
  `local_playlist_files.dart` is macOS-only in effect: `/data/user/0` is not
  a link on the Formuler.
- Fork branch `macos-desktop-prototype` (not a PR yet): macOS reuses the
  Windows media_kit stack via `isDesktop` (Windows or macOS) at the 83
  `Platform.isWindows` sites that meant "a computer". It includes
  `media_kit_libs_macos_video`, CocoaPods, sandbox entitlements and no
  update offers on macOS. The owner has a screenshot of it playing live TV
  with the Timeline guide. As of 2026-11-06 it is 102 commits behind main,
  conflicts in 4 files (tv_home_screen, guide_settings, sports_channels,
  startup_profile), and main now has 88 `Platform.isWindows` sites to
  re-audit. Its own notes list Multiview, trailers, subtitles, backup and
  transfer as not checked.
- To ship outside the App Store: Apple Developer account (~$99/year),
  signing + notarization (otherwise Gatekeeper says the app can't be
  opened), a Mac release asset, and `app_update_service.dart` taught to
  pick it.

## iPhone / iPad: separate, bigger project

- Player: media_kit (mpv) runs on iOS. Apple's own AVPlayer can't play raw
  MPEG-TS (`.ts`) live streams, which most IPTV providers send, so not
  `video_player`'s iOS backend.
- Layout: the phone/tablet touch screens are shared Dart. iOS needs those
  screens on the media_kit player, while the macOS prototype uses the desktop
  screens. Split the check in two: which player stack (media_kit:
  Windows/macOS/iOS) and which layout (desktop/touch/TV).
- Android-only (Kotlin / vendored ExoPlayer) features that would need
  redoing or dropping:
  - native video surface
  - recording (an Android foreground service)
  - Notify me with the app closed
  - picture-in-picture
  - Match frame rate
  - surround passthrough
  - Data pool stats
- No self-update: App Store / TestFlight only (a few EU alternative stores
  aside). The GitHub updater must be off.

## Apple TV

Flutter has no official tvOS support; the community flutter-tvos engine
does. Plan and status: `dev-notes/apple-tv.md`.

## App Store rules that matter

- Apple reviews the binary and the store listing, never the git repository.
  One repo for every platform is normal (most Flutter apps). A separate
  repo doesn't help and would double every fix.
- In the iOS app and its listing, never mention Android, APKs, Fire TV
  sideloading or the Downloader code.
- No in-app updater, no downloading of executable code, no pointing users
  to sideloading.
- Review needs a working demo login with clean content (see below).
- App Review is inconsistent: nothing here guarantees approval.

## GPL-3.0 vs the App Store

The App Store's terms conflict with the GPL; VLC was pulled in 2011 for
this. The owner, as copyright holder, can add an App Store exception for his
own code. Outside contributors' code (e.g. `gmtherien`) needs their
agreement. If iOS becomes a real plan, get contributors to agree early (a
line in CONTRIBUTING or a CLA), before more outside code lands. Check
dependencies' licences too, e.g. the libmpv build that media_kit ships.

## Legit Media Hub sources

The app ships no content and recommends none, the same position as VLC and
Infuse: we can't control what users add. Keep it that way: no default
sources, and no piracy add-on names in screenshots or docs (already a rule).
Legit sources to point to:

1. The user's own Jellyfin / Emby / Plex server (already supported): the
   strongest case, the same pitch as Infuse.
2. Public-domain films: the Internet Archive's feature-films collection
   (public API). Could become a recommended add-on or a built-in demo source.
3. Jellyfin's public demo server: a ready review demo for the Media Hub.
4. IPTV: free channels that broadcasters stream themselves. The iptv-org
   list mixes sources of varying legitimacy, so don't use it as the review
   demo.

On an Apple build, leave out the debrid-specific parts: Debrid accounts,
the torrent-hash Ready check and the "being downloaded" clip handling
(`ArchiveReadyWatch`, `DebridApi`). They openly serve torrent add-ons and
are what a reviewer would most likely object to.

## App Store binary (2026-12-03)

App Review rejected Apple TV 1.0.71 (921) and 1.0.72 (929) on 2026-11-24
under Guideline 2.5.19 (hidden features), "based on code in the submitted
binary and not on a specific screen": torrent-based streaming / content
aggregation (921), streaming that integrates torrent and debrid services
(929). `appStoreBuild` only hid those features at run time, so every iPhone
and Apple TV binary still carried them, with every text in 8 languages.

Since 2026-12-03 every Apple release build is compiled with
`--dart-define=VESPER_APPSTORE=true` (ios-build.yml both paths,
tvos-build.yml both paths, the sideload .ipa too) and that code is left out
by the compiler:

- `kAppStoreBinary` (lib/utils/app_store.dart) is the const. `appStoreBuild`
  starts with it (`kAppStoreBinary || (debugAppStoreBuild ?? Platform.isIOS)`),
  so every existing `appStoreBuild` gate is already folded away by the
  compiler on those builds. New code gates on the const itself
  (`if (!kAppStoreBinary)`, `kAppStoreBinary ? .. : ..`): an `if` on a
  getter is only dropped when the compiler happens to see through it.
- Texts: an entry whose English key or translation names a torrent / debrid
  / usenet / Stremio / AIOStreams / Cinemeta service lives in the language's
  Streams map (`kFrStreams`, ..., 27 keys x 8 languages), read by `tr()` only
  when `!kAppStoreBinary`. test/appstore_binary_test.dart fails when a main
  map names one, or the Streams maps' keys differ.
- Left out: Debrid accounts + `DebridApi` (Ready tag's torrent check),
  torrent / usenet counting and the "Torrents only" / "Usenet only" chips and
  messages (`leftOutLinks`, lib/services/archive_left_out.dart; the session
  keeps a neutral `ArchiveLeftOut`), `UsenetStreams` (start, play, leave;
  `LinkOpenFailed` is the neutral error the playback catches), the
  `nzbUrl` reading, Stremio import + `stremio://` links + add-on links in a
  storage import or the phone's Media Hub page, subtitle add-ons
  (OpenSubtitles v3) and their Stremio ids, the community collections pack
  (a Stremio setup's), AIOStreams' Jellyfin API handling (an AIOStreams
  "server" plays as a plain Jellyfin item: one link, no versions list),
  Cinemeta's catalog rows / switch, YouTube's own trailer files
  (`YouTubeStreams`, `/youtubei/`).
- Kept on purpose: Cinemeta as a metadata service
  (`v3-cinemeta.strem.io`): Trakt / Simkl title pages, the trailer fallback
  and episode air dates on Apple come from it. Its host is the only
  Stremio-related string left (allowed in check_binary.py). Dropping it too
  needs another metadata source for Trakt / Simkl titles (owner's call).

**YouTube and Spotify (2026-12-07).** Owner: "We never mention YouTube" in
V-Musik on Apple. The build passed the check above and still held "YouTube
Music" 358 times (V-Musik's account, import and settings texts, the AI music
tool and its help, log lines, class names). Now:

- 64 keys naming YouTube or Spotify live in the Streams maps (every language).
- The AI `music` tool, its vesper_help topic and the `open` tool's wording,
  Android Auto's `musicCarMain` (an entry point keeps all it reaches unless it
  says `if (kAppStoreBinary) return;`) and the Spotify import's progress row
  are gated.
- A log line or a class name shared with the V-Musik server path must not name
  the service (`MusicAudioStream`, was `YouTubeAudioStream`).
- The one exception: the trailers' player on iPhone is YouTube's embedded one.
  Its code names, hosts and three texts ("Open in YouTube"...) are the only
  "youtube" allowed (`TRAILER_CODE` / `TRAILER_TEXTS` in check_binary.py). A
  new text or name there fails the check until it is added on purpose.

**Proof:** `tools/appstore/check_binary.py <Runner.app>` reads the app's
Dart code (App.framework/App), executable, Info.plists and Flutter text
assets and fails on torrent, debrid, TorBox, Premiumize, usenet, NZB,
Easynews, Stremio, AIOStreams, infoHash, `magnet:?`, `/youtubei/`, YouTube
(except the trailer player) or Spotify. `tools/appstore/check_apple_path.sh`
builds the V-Musik server path Apple really takes and runs the same check. The
workflows run it after each release build and before any TestFlight upload.
Without a Mac (the same Dart compiler and tree shaking, 40 s):

```
flutter assemble --no-version-check -dTargetPlatform=android-arm64   -dBuildMode=release -dTreeShakeIcons=false   -dDartDefines=VkVTUEVSX0FQUFNUT1JFPXRydWU= --output=build/aot_check   android_aot_bundle_release_android-arm64
python tools/appstore/check_binary.py build/aot_check/arm64-v8a/app.so
```

(`VkVTUEVSX0FQUFNUT1JFPXRydWU=` = base64 of `VESPER_APPSTORE=true`.) On
2026-12-03: 0 words with the define (APK 1148's code: 342), the same build
without it keeps all of them (Android unchanged).

**Apple's own paths** (2026-12-06, the V-Musik server: dev-notes/vmusik-server.md): that check compiles for
Android, where `Platform.isIOS` is a constant false, so code only an iPhone / Apple TV reaches (`MusicPlayer.serverOnly`:
V-Musik's screens fed by a V-Musik server in Media Hub) is dropped before the words are read.
`tools/appstore/check_apple_path.sh` forces that path on for the build (and puts the file back): on 2026-12-06 it held
the V-Musik screens and the server client (`x-emby-token`, "no music server") and still none of `/youtubei/`,
`music.youtube.com`, `accounts.google.com`, `googlevideo`, `WEB_REMIX`, `open.spotify.com`. The YouTube Music client
(`YtmClient`), V-Musik's Google sign-in, Use your phone, Import from Spotify, Watch the video and the equalizer are
behind `kAppStoreBinary` at every entry (`MusicCatalog.current`, `resolveMusicAudio`, music_settings_screen.dart,
music_tabs.dart). A `const bool.fromEnvironment` define to do the same was tried and never reached the compiler there.

