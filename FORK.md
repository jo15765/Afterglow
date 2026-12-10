# Afterglow TV — a fork of VesperTV

**Afterglow TV is a fork of [VesperTV](https://github.com/NoXqc/VesperTV)
by NoXqc and contributors.** It is not VesperTV, it is not an official
VesperTV release, and it is not endorsed by the VesperTV project. The
name, icon and branding here are this fork's own, as upstream's
[trademark terms](TRADEMARKS.md) require of forks. Where this app says
"based on VesperTV", that is the truth of where the code came from —
all credit for the player itself belongs upstream.

- Upstream source: https://github.com/NoXqc/VesperTV (GPL-3.0)
- Upstream site: https://vespertv.app — **not** this fork's site.
  This fork has no website and claims no part of that domain
  (`docs/CNAME` was removed so this repo can never take it over).
- Licence: GPL-3.0, same as upstream (`LICENSE`). Upstream copyright
  notices are kept throughout the tree.

*Why "Afterglow"? A vesper is the evening star; the afterglow is what
stays in the sky once it's gone. Same dusk, own light.*

The full list of later changes — the Dispatcharr live catalog, `_Favorites`, device setup, and Jellyseerr — is in [README.md](README.md). The items below are the original fork boundary.

## What this fork changes

1. **Name and identity.** "Afterglow TV" in the launcher, settings and
   client-identity strings; its own crescent-and-star icon and TV
   banner (generated artwork in `assets/icon/`); its own Android
   applicationId (`app.afterglow.tv`), so it installs beside official
   VesperTV instead of colliding with it. Internal identifiers that
   name your saved data (preference keys, the Dart package name) keep
   their upstream `vesper`/`nox` forms on purpose — renaming them would
   orphan existing installs' settings, the same call upstream made
   when it renamed NoXPlayer to VesperTV.
2. **Eastern Time, 12-hour, US English — always.** Every clock,
   programme and game time is shown in US Eastern Time
   (America/New_York: EST in winter, EDT in summer) on a 12-hour dial
   with AM/PM, and the UI language is fixed to US English. Upstream's
   language picker and 24-hour toggle are removed: this fork does not
   offer choices it would then ignore. See `lib/utils/eastern_time.dart`
   and `lib/utils/time_format.dart`. (Times that a *server* reports in
   its own zone for scheduling, e.g. Dispatcharr recordings, still use
   that server's zone internally — only the display is Eastern.)
3. **Nothing phones upstream.** A fork silently using upstream's
   infrastructure would be both against its terms and a privacy
   surprise, so these are repointed to non-resolving `.invalid`
   placeholders and fail closed until whoever distributes this fork
   runs their own:
   - the pairing/transfer/sync/log relay (`pair.vespertv.app`) —
     deploy `tools/pair_relay/` and set `kPairRelayBase`;
   - the update checker (it pointed at upstream's GitHub releases —
     an upstream APK is a different app signed with a different key);
   - the sports-helper and remote-buttons add-on APK downloads;
   - the device-defaults and group-styles feeds.
   Local features, including Wi-Fi pairing, are unaffected.
4. **A credential security audit** of the inherited codebase:
   `SECURITY_AUDIT.md`.

## Building

Same as upstream: Flutter, `flutter build apk --release`. Before any
distributed build, run `dart run flutter_launcher_icons` so the
generated launcher assets are refreshed from `assets/icon/`, and set
the endpoints listed in (3) to your own infrastructure (or leave them
disabled).
