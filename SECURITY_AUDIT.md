# Security audit — credential handling (Afterglow TV fork)

Scope: what this app does with the accounts you sign in with (IPTV /
Xtream, Jellyfin, Emby, Plex, Trakt/Simkl, add-on and helper services) —
whether anything logs them, stores them unsafely, sends them somewhere
unexpected, or could steal them. Method: full-text scan of `lib/` and
`android/` for credential fields, logging calls, HTTP endpoints, TLS
handling and persistence, then hand-tracing every hit. Line numbers are
from this fork's tree at audit time.

**Bottom line:** no analytics/tracker SDKs, no credential exfiltration
endpoint, no TLS validation bypass, and nothing sends your logins
anywhere except the servers you typed them for. The real risks are the
ordinary ones for this kind of app: credentials are stored **unencrypted
on the device**, and several sign-ins can travel over **plain HTTP**.
Both are inherited from upstream; fixes are listed per finding.

## What was checked and came back clean

- **No telemetry.** No Firebase/Sentry/PostHog/analytics dependency in
  `pubspec.yaml` or the Android build; the only "telemetry" in the tree
  is the local video-engine stats overlay. Matches the "no tracking"
  claim.
- **No TLS bypass.** Zero `badCertificateCallback` / bad-cert overrides
  in Dart or Kotlin. Certificate validation is the platform default plus
  two bundled Let's Encrypt roots for Android 7
  (`lib/services/extra_root_certs.dart`). No certificate pinning (normal
  for a bring-your-own-server app; noted for completeness).
- **Logs are not sent automatically.** The app keeps a local log file and
  only uploads when the user presses *Settings > Send log*
  (`lib/services/app_log.dart:355`). Before upload, `AppLog.redact`
  (`app_log.dart:293`) strips playlist usernames/passwords, server hosts,
  all URLs, emails, IPs and `password=`-/`token=`-style values.
- **Sync/transfer are end-to-end encrypted.** Cloud sync and device
  transfer use AES-256-GCM with keys derived on-device
  (`lib/services/cloud_sync.dart:305`, `device_transfer.dart:189-316`);
  the relay only ever holds ciphertext. WireGuard private keys are
  explicitly excluded from sync and backups
  (`storage_service.dart`, `_transferSkipPrefixes`).
- **Your AI keys go only to your AI provider.** The optional Vesper AI
  feature sends the user's own key to the endpoint of the provider they
  picked (Anthropic/OpenAI/Gemini defaults in
  `lib/services/vesper_ai/`), as upstream documents.
- **No embedded credentials or backdoor accounts** anywhere in the tree.

## Findings

### F1 — Account credentials are stored unencrypted on the device (Medium)

Playlists — including Xtream username/password (`lib/models/playlist_profile.dart:60`,
serialized at `toJson`) — are JSON-encoded into plain SharedPreferences
(`lib/services/storage_service.dart:434-440`). The same store holds the
Dispatcharr and Tuliprox sign-ins (`storage_service.dart:519,537`), the
Real-Debrid token and TorBox key (`:584,587`), TMDB key, and the Media
Hub sources JSON (Jellyfin/Emby session tokens). There is no
Keystore/EncryptedSharedPreferences layer anywhere in the app.

Risk: anyone who can read the app's private storage — a rooted device,
a physical attacker with an unlocked bootloader, another app on a
compromised device — gets every account in readable form. Android's
per-app sandbox is the only barrier. Backups exported by the user also
contain playlist passwords (noted in upstream's own comments,
`storage_service.dart` `_backupSkipExact`).

Fix (fork roadmap): move credential-bearing keys behind
`flutter_secure_storage` (Android Keystore) or encrypt the playlists
JSON with a Keystore-wrapped key, the way cloud sync already encrypts
its snapshots.

### F2 — Sign-ins can travel over plain HTTP (Medium)

A bare host typed for Jellyfin/Emby, Dispatcharr or Silo is upgraded to
`http://`, not `https://` (`lib/services/media_server_api.dart:49-57`,
`dispatcharr.dart:314-322`, `silo_api.dart:154-164`), and the manifest
permits cleartext traffic globally because most IPTV streams are plain
HTTP (`android/app/src/main/AndroidManifest.xml:60`,
`res/xml/network_security_config.xml:13`). Jellyfin/Emby logins POST the
password to `/Users/AuthenticateByName` (`media_server_api.dart:157`).

Risk: on `http://`, the password and the returned token cross the LAN
(or the internet, for a remote server) readable by anyone on the path.
This is partly the user's server setup, but the app chooses the insecure
default silently.

Fix: prefer `https://` when the server answers it, and warn when a
sign-in will be sent over plain HTTP, especially off the local network.

### F3 — Session tokens appear in stream URLs (Low)

Jellyfin/Emby playback URLs carry the access token as a query parameter
(`media_server_api.dart:376`) so external players can open them; Xtream
URLs similarly embed the account username/password by protocol design.
URLs leak more easily than headers: player logs, LAN observers on HTTP,
"recently played" lists, and this app's own log file if a URL is logged
before redaction.

Mitigations already present: Send-log redaction rewrites every URL to
`<url>` before anything leaves the device. Fix (roadmap): prefer header
auth for the built-in players and keep token-URLs only for external
players.

### F4 — Log redaction covers playlists, not every other secret (Low)

`AppLog.redact` builds its secret list only from playlist profiles
(`app_log.dart:293-314`). Jellyfin/Emby tokens, Trakt/Simkl tokens,
Real-Debrid/TorBox keys and user AI keys are redacted only if they
happen to match the generic `token=`/32+-character patterns. Today
nothing logs those values (verified by scan), so this is defence in
depth, not a live leak.

Fix: feed every stored secret (media-server tokens, tracker tokens,
service keys) into `redact`, the way playlist credentials already are.

### F5 — LAN helper servers use token-in-URL on plain HTTP (Low)

Phone pairing, playlist upload and the phone-mic page are served on the
LAN at `http://<tv-ip>:<port>/…/<token>` URLs
(`phone_pairing_service.dart`, `playlist_upload_server.dart`,
`vesper_ai/phone_mic_server.dart`). Anyone on the same Wi-Fi who obtains
the link while it is live can use it; that is the intended trade-off,
the tokens are random and short-lived, and the internet path is
AES-GCM-encrypted end to end. Keep these on trusted networks only.

### F6 — This fork must not inherit upstream's phone-home endpoints (handled)

Upstream builds fetch add-on APKs and defaults from `vespertv.app`,
check `NoXqc/VesperTV` releases for updates, and relay pairing/sync/logs
through `pair.vespertv.app` (whose operator would receive this fork's
users' redacted logs). Per upstream's trademark terms and basic fork
hygiene, this fork repoints all of those to non-resolving `.invalid`
placeholders so they fail closed (see `FORK.md`). "Send log" therefore
does nothing until the fork operator deploys their own relay.

## Fork changes made with this audit

- Removed the built-in path by which a distributed build could download
  and install upstream-signed executables (sports-helper / remote-buttons
  add-ons, update checker) — a supply-chain footgun for a fork.
- No new credential storage was added. Playlists and media servers are
  signed in by hand, so F1 applies to those logins exactly as it does
  to typing them in Settings.
