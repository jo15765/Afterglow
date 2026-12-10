# Sports helper add-on (2026-12-03, `work/espn-refused`)

Reddit (vpnify on a Fire Stick / Pixel) and Discord (AlaskanAxeman, NordVPN): Sports Trak loads nothing with the VPN on,
fine with it off. ESPN (Akamai) answers 403 to most VPN servers' addresses (our VPS, a data-centre address, gets 200: not
every data centre is blocked). Owner: no proxy of ours ("bypassing ESPN protection services would probably break their
TOS"), then "The helper and ... let people use external players" (the external player option: `work/external-player`).

## What it is
- A tiny separate Android app, **VesperTV Sports helper** (`android/sportshelper`, package
  `com.nox.nox_iptv.sportshelper`, signed with VesperTV's key). VPN apps split traffic per app (per Android UID), so a
  second screen inside VesperTV could never leave the VPN on its own: it has to be another app.
- The viewer leaves the helper out of the VPN; VesperTV and its streams stay in. Sports Trak's score requests go through
  the helper = the viewer's own connection, the same as turning the VPN off for Sports Trak alone.
- `FetchProvider` (ContentProvider, read-only): `content://com.nox.nox_iptv.sportshelper.fetch/get?u=<https link>` ->
  a pipe with `<HTTP status> <Retry-After or ->` on the first line, then the body (8 MB cap). Answers only
  `com.nox.nox_iptv` with a matching signature (signature permission `com.nox.nox_iptv.permission.SPORTS_FETCH`, declared
  by both apps so install order doesn't matter, plus a `checkSignatures` caller check) and only `https` GETs to
  `HelperRules.ALLOWED` (ESPN `site.api` / `site.web.api`, TheSportsDB, the CFL's two hosts): never an open proxy.
  `HelperRulesTest` (2).
- `InfoActivity`: a launcher entry (LAUNCHER + LEANBACK_LAUNCHER, VesperTV's banner) saying what to do. VPN apps' split
  tunneling lists often show launchable apps only.

## VesperTV side
- `SportsHelperLink.kt` (channel `vespertv/sports_helper`: `status`, `fetch` on a 4-thread pool), manifest permission +
  `<queries>` package.
- `lib/services/sports_helper.dart`: `SportsHelper` (status cache: `refresh()` at start and when Sports Trak opens;
  `routes(url)`; `fetch`; `install()` = `RemoteKeys.installAddonFrom(addonUrl)`, the remote buttons add-on's download +
  install) and `SportsHelperClient` (an `http.BaseClient` around SportsService's client: allowed hosts through the helper
  when installed, any failure = asked directly; `lastViaHelper`). Logos (`a.espncdn.com`, image cache) are not routed.
- Messages (`SportsService._refusedText`): refused through the helper = "leave VesperTV Sports helper out of the VPN";
  Android without it = "... or add the Sports helper (Settings > Sports Trak) and leave it out of the VPN"; elsewhere =
  "try another VPN server or turn the VPN off".
- Settings > Sports Trak > **Scores with a VPN** (Android only): Add the Sports helper (download + Android's installer) /
  Sports helper installed (OK = the reminder). 8 strings x 8 languages.
- Also on this branch: `EspnBackoffException.status` / `refused`, `EspnBackoff.probeIfRefused` (one request when Sports
  Trak opens after a 403 pause; a 200 ends it; 429 never shortened). Tests: espn_backoff_test (+3), sports_helper_test (7).

## Publishing
- `docs/addons/VesperTV-sports-helper.apk` = `https://vespertv.app/addons/VesperTV-sports-helper.apk` (GitHub Pages, on the
  push to main). Never attach it to a GitHub release (the updater installs a release's first `.apk`).
- Build: `flutter build apk --config-only` once, then from `android/`: `./gradlew :sportshelper:assembleRelease` ->
  `build/sportshelper/outputs/apk/release/`; verify the signature (NOTES.md §5), copy over the docs file, bump
  `versionCode` in its build.gradle.kts on any change.
- Not tested on a device with a VPN yet.
