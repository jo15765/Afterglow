# Usenet streams (Media Hub)

**Asked by:** di5cord20 (Discord, LOG-ZY594F, 2026-12-01): AIOStreams with usenet worked in Nuvio, VesperTV said "No
playable stream for this title." (`ArchiveStreamResponse ... raw=9 urls=0 torrents=0 accepted=0`). Owner: "We can't
read Usenet? It's getting more popular", then "Nuvio is open source", then "Yes build it".

## What the add-on sends

Stremio's own usenet streaming: a stream with no `url`, but `nzbUrl` (the NZB file), `servers` (the viewer's usenet
servers as `nntps://user:pass@host:563/<connections>`), and optionally `fileIdx` / `fileMustInclude` (which file of
the release). AIOStreams calls it "Stremio NNTP"; the Stremio NZB add-on sends the same. Usenet services that hand back
an HTTP link instead (TorBox, Easynews, NzbDAV, AltMount, StremThru Newz) were always playable.

## How VesperTV plays it

The **Nuvio usenet engine** (https://github.com/NuvioMedia/nuvio-usenet-engine, Go, **GPL-3.0** like VesperTV; it
adapts AltMount's article model, MIT): pipelined NNTP connections, SIMD yEnc decoding, lazy RAR / 7z handling, file and
episode selection, an in-memory article cache, a 14-day NZB metadata cache. It turns NZB + servers into a seekable
HTTP stream on 127.0.0.1; ExoPlayer opens that link like any other.

- **Packaging** (android/usenet, README there): the pinned release's ARM executables (`arm64-v8a`, `armeabi-v7a`,
  ~11 MB each) are downloaded by the `fetchUsenetEngine` Gradle task on the first build, SHA-256-checked against
  `manifest.json`, packaged as `lib/<abi>/libnuvio_usenet.so` (`useLegacyPackaging` + `extractNativeLibs`: Android
  only runs executables from the extracted native library folder) with `keepDebugSymbols` (never stripped). The
  engine's licenses ship in the APK under `assets/usenet-licenses/`; `engine-source.json` names the source commit.
- **`UsenetEngine.kt`** (channel `vespertv/usenet`): protocol 1 as NuvioTV's `UsenetSidecar` - stdin bootstrap
  (random token, Android's trusted CA certificates, memory target 144 MiB / 96 MiB under 2.5 GB RAM, NZB cache in
  cacheDir/usenet-nzb), stdout readiness `{"protocol":1,"port":N}` (15 s), `POST /sessions` (NuvioTV's default config:
  balanced / low-memory profile, cacheNzb, fastNzbFetch, fastMkvStartup, no private networks, no hole filling) ->
  `{id, path, filename, size}`, `DELETE /sessions/<id>`. One worker thread. An open keeps the playing session
  (`keepSessionId`); 30 s with nothing open stops the engine; stdin EOF (app killed) ends it. stderr drained unread.
  Log tag `VesperUsenet` (sizes only, never links or logins).
- **Dart** `services/usenet_streams.dart` (`UsenetStreams`): `supported` = Android with the engine (an x86 APK has
  none; `init()` asks at startup), `open(stream, episode:)` -> local link, `leave(url)` closes a session the player
  left (`PlaybackService`: 5 s after a switch, after teardown on stop). `ArchiveStream` gained `nzbUrl`, `servers`,
  `fileIdx`, `fileMustInclude`, `isUsenet`, `linkKey` (identity / Resume hash). `resolveArchiveOption(..., episode:)`
  opens a usenet stream (TopNotice "Opening the usenet file…"); it is fresh each play (`_freshEachPlay`); Resume
  doesn't probe it. A failure (`UsenetOpenFailed`: articles gone, compressed archive, server refused) = "This link
  failed at the provider. Choose another stream." and the picker again. Downloads skip it (no `url`).
- **Elsewhere** (iPhone, Apple TV, computers): Apple doesn't let an app start another program, so usenet streams are
  counted and left out; the chip says **Usenet only** and the empty list says what to do
  (`ArchiveStreamSession.usenetOnly`, `usenetOnlyMessage`). Computers could run the engine's desktop builds later.

Send log: `ArchiveStreamResponse ... nzb=N`, `Usenet: engine ready`, `Usenet: opened in N ms, N MB, N server(s)`,
`Usenet: open failed (scope) after N ms: <engine message>`, native `VesperUsenet`.

## Not done yet

- The engine's subtitle files from the release (`subtitles` in the open answer) aren't shown.
- No Settings page (connections, memory profile): the add-on's `servers` and NuvioTV's defaults.
- Confirmed: di5cord20's AIOStreams usenet ("Stremio NNTP") plays on 1127 (2026-12-01). Not tried here with a real
  usenet account; the engine started on the owner's Homatics (armeabi-v7a).

Tests: test/usenet_streams_test.dart (5), android UsenetEngineTest (4).
