# AetherEngine: the second player on Apple (iOS / tvOS 18+)

Owner, 2026-12-02, after seeing Lume's engine list: "a more proficient player for
newer OS and keep the ability to run on older OS (our mpv player) having the app
switch automatically and even let the users try to force one or the other". Then
"build the whole code just don't build an IPA for now".

[AetherEngine](https://github.com/superuser404notfound/AetherEngine) (LGPL-3.0 with
an App Store exception, by Vincent Herbst): FFmpeg opens the stream, VideoToolbox
decodes, Apple's own AVPlayer presents. Unlike mpv on Apple it keeps Apple's HDR
path: Dolby Vision / HDR10 / HLG switch the TV's mode (Match Content), and E-AC-3
Atmos passes through to a receiver. Its own benchmark (M1 Mac, 4K HDR MKV) puts
mpv at more than 20 times its GPU power. Used by about 25 apps, Lume and Silo's
Apple client among them. Pinned to **7.78.0** (`engine/Package.swift`, exact).

## What plays with what

| Device | Full screen | Preview, mini player, Multiview, trailers |
| --- | --- | --- |
| Apple TV / iPhone / iPad on tvOS / iOS 18+, engine in the build | AetherEngine (Settings > Playback > Video player) | mpv |
| Older systems, simulator, a build without the engine | mpv | mpv |
| Android, computers | unchanged | unchanged |

Settings > Playback > **Video player** (only where the engine can run; device-only
key `vesper_player_engine`, kept by a backup, never transferred):

- **Automatic** (default): AetherEngine; a stream that fails to open there (before
  its first picture, not a provider refusal) plays with mpv in the same screen
  at the same place, and that link stays on mpv for the rest of the run
  (`PlayerEngine.noteFailed`).
- **AetherEngine**: no switch to mpv (for testing what fails).
- **mpv**: as before.

Every full screen AetherEngine can play uses it (owner, 2026-12-03, after 1160
played every live channel on mpv: "aether should be used in every fullscreen when
selected"). A live channel taken over from the guide's or Home's preview: the
preview's mpv player lets its stream go (`DesktopLiveRecovery.disposePlayerAndWait`,
one connection, up to 3 s) and the full screen opens the channel with AetherEngine
(log `PlayerEngine: <channel>: the preview (mpv) lets go, full screen opens it with
AetherEngine`), so going full screen costs a reopen (~1-2 s) and the preview's
buffer. A catch-up taken from the preview stays on mpv. Back from an AetherEngine
live channel reopens it in the guide's preview with mpv once the engine let go of
the stream, a catch-up or a movie just ends.

## Pieces

- `third_party/vesper_aether/engine/` (Swift package, product `VesperAetherEngine`,
  dynamic, iOS / tvOS 18): `VesperAetherBridge.swift`, an `@objc` class
  (`VesperAetherBridge`) that takes and gives dictionaries, one `AetherEngine` +
  `AetherPlayerView` per player id. Swift 5 language mode, everything
  `@MainActor`. Written against the documented API (docs/api.md of 7.78); values
  whose exact type the docs leave open go out as `Any` and optionals through
  `opt(_:)`, so a field being optional or not doesn't break the build.
- `third_party/vesper_aether/{ios,tvos}/Classes/VesperAetherPlugin.swift` (one file,
  `test/aether_plugin_sources_test.dart` keeps the copies equal and the selectors
  matching the bridge's): loads the framework, forwards the `vesper/aether`
  channel, and shows each player's view behind the transparent Flutter view
  (`AetherPlane`, like the Apple TV mpv plane `VesperVideoPlane`; each keeps the
  Flutter view see-through while the other's picture shows).
- Dart: `lib/services/aether/aether_player.dart` (`AetherPlayer`, a media_kit
  `PlatformPlayer`: `Player(platformPlayer: AetherPlayer())` takes the same calls
  and gives the same `state` / `stream` as mpv, so `DesktopPlayerScreen` keeps its
  code), `player_engine.dart` (`PlayerEngine`: availability, the choice, the
  Automatic switch; `isAetherPlayer`, `aetherOf`, `mpvOf`), `aether_timeshift.dart`,
  `lib/widgets/aether_video.dart` (the hole + where it is).

### Embedded, never linked

The app's minimum stays iOS 15 / tvOS 15. A framework the app links is loaded at
launch, and the engine's iOS 18 symbols would stop the app on an older system. So:

1. CI builds the engine (`tools/apple/build_aether_engine.sh <ios|tvos> <dir>`,
   device slice only; an installed Xcode 27 is used for it when the runner has one)
   into `third_party/vesper_aether/<platform>/Frameworks/*.xcframework`
   (`VesperAetherEngine` with AetherEngine's resource bundle inside, plus FFmpeg's
   `AetherLib*` frameworks). Not committed; cached by the engine's sources.
2. The podspec vendors them; CocoaPods copies and signs them into the app.
3. The Podfiles' `post_integrate` removes their `-framework` flags from every
   xcconfig CocoaPods wrote: copied, not linked.
4. `VesperAetherPlugin` loads `Frameworks/VesperAetherEngine.framework` with
   `Bundle.load` only after `#available(iOS 18, tvOS 18)`, finds
   `VesperAetherBridge` with `NSClassFromString` and calls it through the
   `VesperAetherCalls` @objc protocol (`unsafeBitCast`).

Two FFmpegs in one app: mpv's is inside `Mpv.framework`, which exports only
`mpv_*`; the engine's are its own dynamic `AetherLib*` frameworks (two-level
namespace). AetherEngine's installation.md says that setup needs nothing more.

App Store: an embedded framework whose minimum is ABOVE the app's is reported to
pass Apple's check (ITMS-90208 is about one below it). Not tried yet: run one
validation before the first TestFlight with the engine.

A failed engine build step (`continue-on-error`) leaves the app on mpv with a
warning; Settings then has no Video player row.

## Channel `vesper/aether`

Dart -> native: `available`, `create {id}`, `open {id, url, headers, start, live,
dvr, autoplay, audioLanguages, audioDelay}` (answers after the load: `{ok}` or
`{ok: false, kind, message, domain, code}` or `{cancelled}`), `play`, `pause`,
`seek {seconds}`, `liveEdge`, `rate`, `volume {0..1}`, `audioDelay {seconds}`,
`audioTrack {index}`, `subtitleTrack {index | -1}`, `stop`, `dispose`,
`frame {id, x, y, w, h}` (window points), `hide`.

Native -> Dart: `event {id, type, ...}`: `state` (engine state + playback phase),
`time` (4 Hz: pos, dur, buf, live, edge, lo, hi, behind), `tracks`, `video` (size,
pixel aspect, format, sourceFormat, dvProfile, codec, fps, bitrate, decoders,
route, audioDelivery, container), `firstFrame`, `sub {lines}` (10 Hz: the cues at
the picture's time, picture subtitles read as text with
`recognizesBitmapSubtitleText`), `error` (a session that died after its load),
`ended`, `log`. And `log [lines]`: the engine's own log, once a second, at most 60
lines, links removed on the Dart side (`AetherChannel.withoutLinks`).

## How the app's features map

- **Picture modes**: the bridge sets `videoGravity = .resize`; `AetherVideo` sizes
  the hole with `VideoFit.sizeIn` (the engine's source size x pixel aspect) and the
  view fills it; the screen edge crops. Its `OverflowBox` is loose both ways (a
  tight parent's minimum stretched a fitted box back to the whole pane).
- **Subtitles**: the app's `SubtitleView` from the engine's lines (Subtitle style
  applies). `maximumSubtitleAdvanceSeconds = 0` (no second read of a remote MKV).
- **Audio / subtitle tracks**: media_kit tracks with the engine's ids; a pick
  costs the engine a session-preserving reload (its rule).
- **Audio delay**: in the open (`audioDelaySeconds`), a change through
  `setAudioDelay` (`DesktopAudio`).
- **Live pause & rewind**: `dvrWindowSeconds` = Settings' minutes at the open;
  `DesktopTimeshift` runs unchanged on `AetherTimeshiftMpv`, which answers its
  `demuxer-cache-state` reads from the engine's `seekableLiveRange` / live edge.
  No copy file: its size limit never applies (the engine keeps at most a quarter
  of the free space, 2 GB).
- **Reconnects**: the engine's own; `liveSourceReset` -> back off, ask it to renew
  the source (`retryLiveSourceRecovery`); refused or 4 in a minute -> `ended`, and
  `DesktopLiveRecovery` (waits, backup servers, copies) reopens. mpv's freeze
  guard is skipped (`nativeVideoFrameRecovery` on live).
- **Badges / Data pool / overlay**: from the `video` event (HDR10 / Dolby Vision /
  HLG badge, Atmos for an Atmos track; the Data pool rows under mpv's names,
  `DesktopStreamStats.aetherValues`). No network counters: the overlay's download
  lines stay empty. **Rebuffers** (GitHub #32): `AetherPlayer.rebuffers`, mpv's
  `RebufferCount` rules fed from the engine's phases (`_feedRebuffers`, changes
  only: phase `playing` = not idle, `rebuffering` / `stalled(...)` = cache wait,
  `seeking`, not playing = paused); `_openAether` calls `beginRebuffers(channel.id)`
  (another channel = 0, a reopen carries on) and attaches it to the media_kit
  Player (`RebufferCount.attach`), where the overlay's AetherPlayer branch and the
  card read it. Assumes the engine reports a stall as `rebuffering` /
  `stalled(...)` after `playing`: check the Send log's phases on a real stall.
- **tvOS display**: the engine writes the HDR / frame-rate criteria itself
  (`displayCriteriaOwner .engine`), `matchContentEnabled` = the Apple TV's own Match
  Content switch. The app's `AppleTvDisplayMatch` only acts on mpv players.
- **Background**: tvOS drops a video session in the background, iOS a paused one
  after its grace window; back on screen the bridge reloads at the place
  (`needsForegroundVideoRestore`), live channels reopen through
  `AppleTvComeback` as before.
- **PiP (iPhone)**: as with mpv: the engine stops, `IosPip` floats the link.
- **Radio screen (2026-12-03):** `DesktopRadioLayer` sits over `AetherVideo` too
  and reads the engine: `RadioDetect.aetherAudioOnly` = no first frame, no video codec
  or height in the `video` facts, an audio track (3 readings, `RadioWatch`).
- **Quality tags (2026-12-03):** a live channel's size / fps / codec from the `video`
  facts go to `PlaylistManager.recordMeasured` (`_noteAetherMeasure`,
  `AetherVideoInfo.codecLabel`): the Stream sources drawer's tags.
- **Atmos with heights (owner, 2026-12-03: option 1 "and we can test a next build if it
  passes Testflight review"):** Krampus' TrueHD Atmos reached his receiver as E-AC-3 5.1
  (`AudioBridge mode=surroundCompat`, objects mixed into the floor). The engine package
  depends on AetherEngine with the `TrueHDObjectAudio` + `DTSXObjectAudio` traits
  (engine/Package.swift; LibTrueHD, MIT + Apache-2.0, comes in), and the bridge loads
  with `objectAudioRendering = .render(.l714)`: TrueHD Atmos / DTS:X rendered into a
  7.1.4 bed the Apple TV sends to an Atmos receiver as Dolby MAT (OS 26+, 48 kHz).
  Every other TrueHD / DTS-HD: `audioBridgeMode = .lossless` (7.1 PCM) when
  `AVAudioSession.maximumOutputNumberOfChannels` >= 8, else `.surroundCompat`
  (E-AC-3 5.1 for a soundbar on ARC); log `audio: objects 7.1.4, bridge X (output
  takes N channels)`. The engine's docs: these components may be subject to
  third-party patent licensing, the app shipping them is responsible (owner's call;
  App Store: see if TestFlight review passes). LibTrueHD's / AetherEngine's / libdovi's
  LICENSE + NOTICE files go inside the framework (`Licenses/`, build_aether_engine.sh).
- **Xcode 26 (2026-12-03):** GitHub's runners have Xcode 26.6 at most and AetherEngine
  7.x builds with 27: 26.6 refused two spots in `Diagnostics/PerFrameBenchmark.swift`
  (type-check time, a key path "sending" race; tvos run 47185181258, engine check
  47189406109). `tools/apple/aether_xcode26_fixes.py` rewrites them as loops after
  `-resolvePackageDependencies`; the build then runs with `-skipPackageUpdates`. A fix
  whose text is gone (another engine version) is skipped with a warning.
- Not on AetherEngine: mpv properties of any kind, `StreamOpenCheck` (the engine's
  failure carries the HTTP status: `sourceRefused (403)` in Send log), the
  Apple TV render-size steps, the guide's preview / Multiview.

## Send log

`PlayerEngine: AetherEngine ready (AetherEngine 7.78.0) on tvOS 26.x · choice auto`
or `... not used (needs iOS / tvOS 18 ...)` / `(not in this build)`;
`PlayerEngine: <channel> plays with AetherEngine (...)`; `PlayerEngine: <channel>
did not open with AetherEngine: <kind>: mpv plays it`; `Aether[full screen]: ...`
(open failures, ended, resets, session errors); `AetherEngine: ...` (the engine's
own lines); `AetherVideo: at WxH x,y (...)`.

## Checked / not checked yet

- **Apple TV 1160 on Game Room (2026-12-03, LOG-2WYQKG):** the engine compiled
  (Xcode 26.6 + the fixes), loaded on tvOS 26.6.1 (`AetherEngine ready`), and played
  Krampus 4K Dolby Vision (P7 -> 8.1 native route): the TV switched to Dolby Vision at
  24 Hz; two provider 403s mid-file, the engine reconnected each in 1 s. Owner: "everything
  else is flawless". Live channels all stayed on mpv then (preview hand-over, fixed above).
- **1164 (LOG-L4NRG6 / LOG-HA4QAM):** Atmos with heights worked (TrueHD Atmos regressed onto
  7.1.4, ipcm, LFE + 11 objects). Live channels open on AetherEngine from the preview. The
  first live PQ master (ESPN 2 4K) came back `-11868` and the engine latched the refusal for
  the process (`panelRefusedHDRMaster`): every later title, Dolby Vision included, was served
  SDR until the app left the screen (AE#588 clears it on a foreground return; AE#887 withdraws
  it on an HDR headroom reading, which this panel never gives: EDR stays 1.00).
- **1167 (LOG-7CW3VU):** the bridge sets `panelIsInHDRMode = matchContentEnabled &&
  AVPlayer.eligibleForHDRPlayback`, so a refusal is never latched (`shouldLatchPanelRefusal`
  skips host-asserted panels): "the process does not latch the refusal (#887)". Every live
  4K HDR10 master (50 / 59.94 fps) is still refused `-11868` within ms and falls back to the
  media playlist, which AVPlayer tone-maps (looks flat); DV films (24 fps) are accepted. The
  owner's Apple TV output was 4K Dolby Vision 60 (Match Content on, HDMI check passed, the
  TV offers 4K HDR / DV 60): next test = output 4K HDR, live HDR10 again. His "bland HDR10"
  was the Sony Bravia's HDR10 picture preset (fixed in the TV), not the app.
- **Telemetry (1167+):** the bridge forwards `LiveTelemetry` (`telemetry` event,
  `AetherTelemetry`): bitrate, buffer, dropped frames, and the provider's bytes
  (`demuxerBytesFetched` -> download speed from the deltas, `_withDownloadRate`).
  `networkThroughputMbps` on the engine's own routes is AVPlayer reading the loopback server
  (1167 overlay: 1731.7 Mbps on a 1 Gbit/s box), so it is only used on the remote-HLS bypass.
- **Not yet:** live HDR10 accepted (above), the iPhone (plane behind Flutter, iPhone 8 / iOS 16
  never loading the framework), Rebuffers from the engine's phases (#32 assumes `rebuffering` /
  `stalled(...)`), one App Store validation.
