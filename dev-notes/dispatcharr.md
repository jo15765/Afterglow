# Dispatcharr API (2026-11-18, `work/dispatcharr`, test +834)

AMD (Discord, 2026-11-17): the live Sources drawer (+813..+817) lists copies that exist as
separate channels, but Dispatcharr merges a channel's streams into ONE channel on the server:
its M3U / Xtream output has a single URL per channel and it switches sources behind it. The
other streams are only visible through its REST API.

## What it does
- **Settings > Playlists & sources > Dispatcharr** (`screens/settings/dispatcharr_screen.dart`):
  server address + user name + password, Connect. Shows "Connected to … as …", the Dispatcharr
  version, which playlists load from that server (same host / port), **Add as a playlist** (opens
  Add Playlist filled in: Xtream with the user's Dispatcharr XC password, else
  `/output/m3u` + `/output/epg`; `AddPlaylistScreen.prefill`) and Disconnect.
- **Connect adds the playlist itself (+888, 2026-11-19):** roman (LOG-G67D3G, iOS build on a
  Mac) connected and saw "no playlist/content/groups": Add as a playlist was a second step nobody
  expected. Now, when no playlist loads from that server yet, Connect opens Add Playlist with
  `autoSave: true`: it saves at once (same Xtream login check, rollback on failure, "Download
  content" question, guide refresh, back to the first page). A refused login leaves the form open
  with the error; Back = the Dispatcharr page with Add as a playlist (fills in, no auto-save).
  A server that already has a playlist (same host / port) adds nothing. Disconnect keeps the
  playlist. Send log: `Dispatcharr: adding its playlist (Xtream|M3U)`; the connect line says
  `xcLogin=yes/no` (it was `XC password=…`, which the log's redaction blanked).
- **Player > Sources** (`player_screen.dart _openLiveSources`): on a channel of that server, after
  the usual sources, one row per Dispatcharr stream: stream name, `Dispatcharr · <M3U account>`
  (account names only for admins: `/api/m3u/accounts/` is admin-only), and what Dispatcharr
  measured (`1080p · H.264 · 30 fps`, from `stream_stats`, null until Dispatcharr played it once).
  OK plays `/proxy/ts/stream/{stream_hash}`: Dispatcharr's own stream preview, **for this viewer
  only** (`change_stream` would switch the channel for everyone and is admin-only: not used).
  The drawer waits at most 4 s for the server; no answer = it opens without those rows.
- Android only (Windows has no live Sources drawer).

## Sign-in and what is stored
- `POST /api/accounts/token/` (JWT) once, then `GET /api/accounts/api-keys/`: **a user has ONE
  API key and `generate` replaces it**, so an existing key is reused and a new one is made only
  when there is none. Only `{server, apiKey, username}` is saved (`vesper_dispatcharr`,
  goes with Transfer, sync and backups (owner 2026-11-20); a backup or transfer without it keeps the
  device's own). Never the password.
- Afterwards every call sends `X-API-Key`. Bad key = 401 -> "refused the saved sign-in".
- Dispatcharr throttles sign-ins: a few quick tries give **HTTP 429** ("Too many tries. Wait a
  minute").

## Matching a playlist channel to Dispatcharr (`dispatcharrChannelRef`)
Same host (case-insensitive) and port (scheme may differ: an https proxy in front), then:
- Xtream `…/live/{user}/{pass}/{id}[.ts|.m3u8]` -> channel id (Dispatcharr's XC `stream_id` IS
  the channel id);
- M3U `…/proxy/ts/stream/{uuid}` -> `POST /api/channels/channels/by-uuids/` (cached per run).
A playlist added through a different hostname than the one signed in (LAN IP vs domain) won't
match: the Settings page lists "Playlists on this server" so that shows.

## Endpoints used (Dispatcharr 0.34.1)
`/api/core/version/` (no login), `/api/accounts/token/`, `/api/accounts/api-keys/` (+`generate/`),
`/api/accounts/users/me/` (`custom_properties.xc_password`, `user_level` 10 = admin),
`/api/channels/channels/by-uuids/`, `/api/channels/channels/{id}/streams/` (ordered as the channel
uses them), `/api/m3u/accounts/`, `/proxy/ts/stream/{hash}`.

## Tests
`test/dispatcharr_test.dart` (URL matching, sign-in reuses / makes the key, 401, not-Dispatcharr,
streams + caching + timeout; fixtures recorded from a real 0.34.1) and
`test/dispatcharr_screen_test.dart` (sign in, linked playlist, Add as a playlist prefill Xtream /
M3U, wrong password, drawer row). Live-checked against a throwaway Dispatcharr in Docker on the PC
(`vespertv-dispatcharr-test`, port 9191, public iptv-org lists, test channel 2 "VesperTV test (4
streams)"): both the Xtream and M3U paths list the 4 streams, a stream plays through the proxy.

## Box test
The Homatics (10.0.0.64) can't reach the PC (192.168.1.224): `adb reverse tcp:9191 tcp:9191`, then
address `127.0.0.1:9191` on the box.

## Not done
- ~~No server-side "switch for everyone" (admin `change_stream`).~~ Done +865, see below.
- No Dispatcharr Multiview plugin control (layouts are server-side; no client API).
- Windows / iOS players.

## +835 (2026-11-18, owner tested +834 against the test server: "Your test channel works")
- The Dispatcharr row is the LAST row of Playlists & sources (owner: few users run one).
- **From phone** beside Connect: `PairingKind.dispatcharr` (pair.html `#dispatcharr` = the
  Jellyfin form worded for Dispatcharr, same `{"mode":"server"}` payload, Wi-Fi only, no relay
  change).
- An account with no XC password shows an amber note: Add as a playlist would be M3U; give the
  user an XC password in Dispatcharr (Users > Edit) for an Xtream playlist (owner wants Xtream:
  M3U playlists were the unstable ones). Movies and shows: Dispatcharr's XC output has
  get_vod_streams / get_series (its VOD module, from Xtream-type provider accounts, per-user
  `vod_movies_enabled` / `vod_series_enabled`), so they come in through the Xtream playlist like any
  provider. The Sources drawer part is live only.
- Every floating Settings panel (this one, Jellyfin, Stream badges, Trakt...) drew a live
  BackdropFilter: 30-60 ms frames on the Homatics while a field's cursor blinked (logcat
  `Frames:` avgRaster 54-60 ms, builds 3-51 ms). `openSettingsPage` now takes a `GlassFrost`
  capture and `GlassPanel(blur: true)` paints it (+ the barrier dim). Test: no BackdropFilter
  under `SettingsFloating` (settings_categories_test).
- **API key instead of a password** (owner: "aren't they supposed to add their API key?"): an
  "Or your API key" field under the password; filled = `DispatcharrApi.withKey` (version check +
  users/me with `X-API-Key`), no token call, no password. Refused = "Dispatcharr refused this API
  key." The phone form (#dispatcharr) has the same field and sends `key` (`PairingResult.apiKey`;
  'server' accepts a key without a user name).

## +836 (2026-11-18, AMD's real server on a public https domain)
- AMD connected with his API key (Dispatcharr 0.34.0) but the user name + password said "Couldn't
  find a Dispatcharr server": `/api/accounts/token/` answers **403** when the server's network
  rules don't allow the web login ("UI" network access) from where the box comes in; API keys aren't
  under that rule. Now: token 403 -> `DispatcharrNetworkException` ("…only allows the password sign-in
  from some networks. Use your API key instead."), `/api/core/version/` failing -> `DispatcharrNotFound
  Exception` (the only "Couldn't find"), anything else -> "refused the sign-in (HTTP n)".
- **Correction after AMD's LOG-DJ39QW + his server log:** Dispatcharr logged "Login success" for
  aeriotv, so the 403 is the NEXT step, `/api/accounts/api-keys/` with the JWT. Dispatcharr's own
  check can't explain it (same `Authenticated` + per-user network rule passed on users/me with his key;
  a missing token gives 401), so most likely his reverse proxy in front of stream-api.blackbriar.tech
  blocks that path or the Bearer header. Now `DispatcharrKeyLookupException`: "Your password works,
  but your server refused to hand over your API key (HTTP n). Paste your API key instead." A refused
  lookup never falls through to `generate` (that would replace his key). Sign-in tokens live 30 min /
  refresh 1 day (SIMPLE_JWT), so the API key stays the thing to keep. Send log lines: `Dispatcharr:
  signed in to <host>` at start, `connected to <host> (API key|password), admin, XC password, playlists
  on it`, `password accepted, asking for the API key`, step + HTTP code on failures, and `"<channel>"
  plays from <host>, not <host>: no streams listed` (hosts only, never paths or keys).
- AMD's view: Dispatcharr should be a **playlist type** (API key, no XC password: he says XC isn't
  recommended for API users). Pending owner decision: full API playlist type vs relabel first.
- **Live Sources picks never switched (since +813, so also in 1.0.69):** owner photo, TVA Montreal,
  Blcktv -> AA TREX: log `source picked` then nothing. `playLiveSource` plays the same channel id with
  the source URL and `_playChannel`'s same-channel guard returned (only Media Hub ids were exempt).
  Now `play(..., switchSource: true)` from `playLiveSource`; the guide's OK on the playing channel is
  still a no-op. `test/live_source_switch_test.dart` (fails on the old code). Dispatcharr streams go
  through the same path, so +834/+835 only listed them.
- **Sources didn't offer the Trex copy** (`QC: TVA MONTREAL` vs `CA| TVA MONTREAL HD`, owner added it
  by hand): `channelCopyKey` keeps the region tag. Now one country = one tag (`_sameRegion`: QC/QUEBEC/
  CAFR/FRCA/CAEN = CA, USA = US, GB = UK; US vs CA stay apart) and accents don't count (`MONTRÉAL` =
  `MONTREAL`, `_plainUpper`). `channelCopyMayMatch` keeps accented names past the probe pre-filter
  (300k channels still ~48 ms). Also applies to Combine playlists, Multiview copies and Sports copies.
  `test/channel_copy_region_test.dart`.

## +865 (2026-11-18): same format + Dispatcharr switches the channel (clayts450)
clayts450 tested three settings pairs: a picked stream played in **Dispatcharr's** default format while the
channel played in **VesperTV's** (the Xtream link's `.ts` / `.m3u8` forces the format in `stream_xc`; the
preview link `/proxy/ts/stream/{hash}` had none), and a picked stream played **on its own** (Dispatcharr's
preview worker), so Dispatcharr's channel failover was off for it. His goal: Dispatcharr keeps control, same
format, a smooth "manual failover".
- **Format:** `dispatcharrOutputFormat(own.url)` (after `LiveStreamFormat.urlFor`) -> `?output_format=hls|mpegts|fmp4`
  on every Dispatcharr row (`_resolve_output_format` reads it; checked on the PC's server: hls = 302 to
  `/proxy/hls/{token}/index.m3u8`, mpegts = `video/mp2t`). Android's `_streamUsesHls` treats `output_format=hls`
  as HLS at once (before: a failed read, a sniff, a retry).
- **Admin = Dispatcharr switches:** `Dispatcharr.switchChannelTo` -> `POST /proxy/ts/change_stream/{channel uuid}`
  `{"stream_id"}` with `X-API-Key` (IsAdmin; DRF's ApiKeyAuthentication covers it). The player stays on the
  channel (since 2026-11-21 it reconnects a few seconds later, see the last section); a viewer on a preview
  goes back to the channel. **Switches the channel for everyone
  watching it on that server.** Checked on the PC's server: a 45 s curl of the channel kept receiving bytes
  through the switch, `/proxy/ts/status/{uuid}` then reported the new `stream_id`. Xtream refs need the uuid:
  `GET /api/channels/channels/{id}/` (cached). Admin = `users/me` `user_level >= 10`, asked once per sign-in.
  Not admin / refused / not playing on the server = the stream plays on its own, in the matched format.
- Sources marks the stream the channel plays now (`activeStreamOf`, admin, 2 s cap) when on the channel.
- Snack bar "Dispatcharr switched the channel to {stream}." (7 languages). Vesper AI `sources` play uses it too.
- **iOS / Windows / macOS / Linux:** `DesktopPlayerScreen` had no live Sources: `_openLiveSources` (same
  `liveSourceRows` + `playPickedLiveSource`), a Sources button in the computer bar (after Reload) and the
  iPhone top bar (live, no Media Hub sources). No "Add another source" row there. Not run on a device.
- Tests: `test/dispatcharr_switch_test.dart` (format rule, admin / non-admin / refused switch, active stream,
  pick helper). Analyze 16, 2139 tests.

## 2026-11-21: reconnect after the switch (AMD, LOG-HZQBLZ, `work/dispatcharr-switch-reconnect`)
AMD (admin, mpeg-ts, SEI Box R 4K Plus = S905X4, native surface on): a Sources pick took **29-42 s** to show
(15:27:42 -> 15:28:11, 15:48:05 -> 15:48:38, 15:57:20 -> 15:58:02). Since +865 an admin pick is
`change_stream` and the player keeps its connection: the new stream comes down it only after what
ExoPlayer buffered ahead (LiveBuffer 10-30 s, 51.7 s once), then the splice: "content time jumped 26814 ms
backwards", ~78 `Unexpected audio track timestamp discontinuity`, 2,000+ dropped frames, 1080p SDR eac3-joc
-> 4K HDR10 `hvc1.2.4.L153.B0`, freezes until a new player. Dispatcharr 0.34.1 stamps the TS
discontinuity_indicator on the new source's first packets (`input/ts_discontinuity.py`); ExoPlayer's
TsExtractor ignores it.
- **Fix:** `playPickedLiveSource(..., reconnect:)` -> `PlaybackService.reconnectAfterServerSwitch(after, name,
  hold)`: after `Dispatcharr.reconnectDelay()`, `Dispatcharr.holdChannel` opens one more viewer of the channel
  (a TS GET read and dropped, `dispatcharrTsUrl`), then the same player re-takes the stream
  (`_reuseNativeLive`, native surface, like a zap) or `play()` closes the old player and opens a new one;
  the hold is released when the new one is up (auto after 30 s). Skipped when the channel / URL / player
  changed, catch-up, the viewer paused (or wasn't playing), the channel plays from a recording, or the hold
  fails (no bytes within 4 s).
- **Why hold + close-first:** `channel_shutdown_delay` is 0 by default (`server.py` `handle_client_disconnect`
  stops the channel when the last client leaves), and the next client restarts it on its first stream (the
  switch is lost). Build-then-swap (`reloadCurrentChannel`) kept the channel but needs two decoders: the
  S905X4 has ONE 4K HEVC decoder (`c2.amlogic.hevc.decoder NO_MEMORY`, +949's Reload fix on
  `work/player-options-order`). `reloadCurrentChannel` is not touched here.
- **Delay** = proxy `new_client_behind_seconds` (5 by default; `GET /api/core/settings/` key `proxy_settings`,
  admin, once per sign-in, 3 s cap, 0-30) + 2 s for the new upstream's first chunk. A new client starts on the
  last chunk received `behind` seconds ago (`output/ts/generator.py` `find_chunk_index_by_time`,
  ZREVRANGEBYSCORE <= target); sooner, it starts in the old stream and meets the splice. Chunks are
  188 x 1361 B (~256 KB).
- User `stream_limit` + `terminate_oldest`: the hold ends the old player's connection, the new player ends
  the hold: fine. Rare: on a box without the native surface, `play()` asks `confirmOpen` (a recording on the
  same account can show its question).
- **Not changed:** `DesktopPlayerScreen` (iOS / computers / Apple TV) and a viewer on a stream played on its
  own (goes back to the channel at once).
- Send log: `SourceSwitch: Dispatcharr switched to X, reconnecting in N s`, `Dispatcharr: holding the channel
  while the player reconnects`, `SourceSwitch: reconnected (same player|new player)`, `... no reconnect` (why).
- Tests: `test/dispatcharr_switch_test.dart` (delay from the settings, reconnect only when switched on the
  channel, hold / release / refusal / time limit, TS URL), `test/dispatcharr_switch_reconnect_test.dart`
  (order hold -> dispose old -> open new -> release, channel change, pause, hold refused, not playing).
  Not device-tested.

## 2026-11-23: Redirect streams in Sources (cillfog, Discord, `work/dispatcharr-redirect-sources`)
"Live TV source changer seems to only work for proxied streams; redirects work as the primary channel stream but fail
to play when chosen by source change." Reproduced on the PC's 0.34.1 test server (default stream profile set to
Redirect, then restored):
- `GET /proxy/ts/stream/<channel uuid>` = 302 to the provider (plays: the channel row).
- `GET /proxy/ts/stream/<stream hash>` = 200 `video/mp2t`, 188 bytes, then nothing: `stream_ts` redirects only a
  `Channel` on a Redirect profile; a `Stream` on one goes down the proxy path, which can't run a Redirect profile.
- `...&skip_redirect=true` plays (proxied, through the locked Proxy profile), but only for a Standard / Admin user the
  request identifies: with VesperTV's `X-API-Key` header yes, without it Dispatcharr ignores the flag (188 bytes).
- Admins: `POST /proxy/ts/change_stream/<uuid>` on a Redirect channel = 404 "Channel not found" (nothing proxies it),
  so VesperTV fell back to the stream address above.
- A Standard user's `/api/channels/channels/{id}/streams/` and `/api/channels/streams/{id}/` leave `url` out; an
  admin's include it. `/api/core/streamprofiles/` and `/api/core/settings/` are readable by any user level.
- Dispatcharr's `is_redirect()` = `locked and name == "Redirect"`; a stream's profile = its own `stream_profile_id`,
  else `stream_settings.default_stream_profile` (the channel's profile doesn't apply to one stream).

Fix: `DispatcharrApi.streamProfiles` (Redirect ids + default, cached 10 min, unreadable = as before) ->
`streamsFor(...).redirects`. In `liveSourceRows` a Redirect stream plays the provider's own address when the login is
shown it (admins: what Dispatcharr's redirect hands out, without the M3U-profile URL rewriting; no `X-API-Key` to the
provider), else `streamUrl(..., skipRedirect: true)` with the key. Streamer-level users: skip_redirect is ignored for
them (no fix possible; they likely can't list streams either). `test/dispatcharr_redirect_test.dart`.

## 2026-12-03: DVR, "Record on the server" (`work/dispatcharr-dvr`)
Discord suggestion (tagged Planned), owner: "Dispatcharr DVR integration, similar to the existing Record on the server for
Tuliprox". Shared Dart, so every platform: Android, Apple TV, iPhone, computers.
- **What the viewer gets:** on a live channel of the signed-in Dispatcharr (`refOf`: same host / port, Xtream id or M3U
  uuid), the hold menu (Timeline guide / channel list, `TvHomeScreen._showChannelOptions`) and the player's Channel
  schedule (`programme_actions.dart`, both players) offer **Record on the server** (the show held or on now) and, when the
  server has a guide for the channel, **Record every episode on the server** (asks Every airing / New episodes only,
  `widgets/dispatcharr_record.dart`) and **Record weekly on the server** (asks For 1 month / For 3 months (focused) /
  For 6 months, each with its last day; owner 2026-12-03: "Yes add an end point"). An account whose DVR Access is View or
  None gets one line instead of the rows: "Recording on the Dispatcharr server needs DVR Access: Manage. Ask your
  Dispatcharr admin." (`DispatcharrNeedsManage`, not focusable; owner: "Yes add a line"), and the same line once at the
  top of Recordings > On the Dispatcharr server. Recordings gets **On the Dispatcharr server** (`RecordingsScreen
  ._dispatcharrSection`): series rules as cards (Every airing / New episodes only, N scheduled, Next), weekly rules as
  cards (name, Every {day} at {time} on this device's clock from its next recording, Until {date}, N scheduled; their
  recordings are on the card, not one by one; OK = Stop weekly recording), what records now
  (REC), one-off recordings to come, finished / stopped / interrupted / failed ones. OK on a finished one plays it; hold
  OK = Play (also while it records), Stop recording, Cancel recording (to come), Delete from the server; OK on a rule card
  = Stop series recording (the server also cancels its airings to come). The page re-reads every 30 s while something
  records, starts within 10 min or just ended. Every recording on the server (one-offs, series and weekly rules, from any
  device) gets one TopNotice when it's over (ready / stopped early / failed), see "Ready notices" below.
- **Apple TV / iPhone / Mac / Linux** (`RecordingService.serverRecordingsOnly`): the Recordings row / top-pill slot /
  Settings tab switch show once `DispatcharrDvr.serverDvr` is on (signed in, the account may view, a playlist of this
  profile plays from that server; `checkOnce` once a run, again after a sign-in change), like `Tuliprox.serverDvr`.
- **Code:** `services/dispatcharr_dvr.dart` (`part of` dispatcharr.dart): `DispatcharrDvrAccess`, `DispatcharrRecording`,
  `DispatcharrSeriesRule`, `DispatcharrDvrApi` (extension on `DispatcharrApi`), `DispatcharrDvr` (singleton: access once
  per sign-in, channel details + guide cached, `canRecordNow` / `canRecordSeriesNow` for menus that open at once,
  `needsWarm` / `warm` with a 900 ms cap before a menu, `recordOnce`, `recordSeries`, `serverRecordings`,
  `recordingChannel`, `delete` / `stop` / `deleteRule`, `weeklyPlanNow` / `recordWeekly` / `deleteWeekly`,
  `recordNeedsAccess`). `DispatcharrAccount.dvr` from users/me.
- **Endpoints (0.34.1, `apps/channels/api_views.py`), all `X-API-Key`:**
  - `POST /api/channels/recordings/` `{channel, start_time, end_time, custom_properties: {program: {title, description,
    tvg_id, epg_source_id, start_time, end_time}}}`, what Dispatcharr's own guide sends: a `program` dict = the server's DVR
    pre / post padding applies, and with the server's `tvg_id` + exact times the file is named from its guide (season /
    episode). Times in UTC. A past show = 400 "End time must be in the future." (-> "This show has already ended...").
  - `GET /api/channels/recordings/` (a plain list, no paging; scoped to the channels the user may watch). Status in
    `custom_properties.status`: none until it starts, `recording`, then `completed` / `stopped` (stop endpoint) /
    `interrupted` (`bytes_written`, `remux_success` at the end). Past its end with no status = it never ran (Failed).
  - `DELETE /api/channels/recordings/{id}/` (cancel one to come; one recording now is ended and deleted with its file),
    `POST .../{id}/stop/` (ends early, keeps what it recorded; status `stopped` comes before the MKV is made).
  - Series rules: `GET/POST /api/channels/series-rules/` `{tvg_id, title, title_mode: exact, mode: all|new, channel_id,
    epg_source_id}` (upsert by tvg_id + title + source; kept server-wide in CoreSettings, not per user), then `POST
    .../series-rules/evaluate/` `{tvg_id}` (synchronous, `scheduled` = how many it added now; the server also evaluates
    after guide updates). `DELETE .../series-rules/?tvg_id=&title=&epg_source_id=` removes the rule AND its airings to
    come. The guide channel: `GET /api/channels/channels/{id}/` `effective_epg_data_id` -> `GET /api/epg/epgdata/{id}/`
    `tvg_id` + `epg_source` (any standard user may read both). No guide on the server = no series row.
  - **Playback:** `GET /api/channels/recordings/{id}/file/` (the MKV, HTTP Range 206) and while it records (or just
    stopped, `remux_success` not there yet) `.../hls/index.m3u8` (EVENT playlist, 4 s segments as absolute URLs through
    the same route). `file/` on a recording in progress = 302 to the HLS, which ExoPlayer would open as a progressive
    file: the app picks the `.m3u8` itself (`DispatcharrDvrApi.recordingUrl`). Both need the key on EVERY request
    (`RECORDING_PLAYBACK_AUTHENTICATORS` = JWT header, `X-API-Key`, `?token=` JWT only): the recording `Channel` carries
    `httpHeaders: {'X-API-Key': key}`; ExoPlayer sends default request properties on segments, mpv / FFmpeg's HLS reader
    passes `headers` on to segments (checked with ffmpeg). No key = 403. Channel id `<playlist>::dsprec_<id>`, `onDemand`,
    the playlist of a channel on that server (PlaybackService refuses channels of a playlist that is off).
- **Who may do what** (`custom_properties.dvr_access`, `apps/channels/dvr_access.py`; Dispatcharr's user form "DVR
  Access": None / View / Manage): admins = manage; standard users = **view by default** (list + play), `manage` to record
  / delete / rules, `none`; streamers (level 0) never. Create / delete / stop / rules = `IsAdminOrDVRManager` (403
  otherwise). VesperTV shows the record rows and Stop / Cancel / Delete only for manage. Recordings belong to the server:
  every viewer sees every recording on channels they may watch (not "mine").
- **Weekly = Dispatcharr's Recurring rules** (`/api/channels/recurring-rules/`, list / create / delete = manage only; a
  View user gets 403 even on the list): `{channel, days_of_week: [0 = Monday], start_time, end_time ("HH:MM:SS"),
  start_date, end_date (both days included), name, enabled}`. The times are wall-clock on the **server's** clock
  (`_system_timezone()`: `/api/core/settings/` key `system_settings` `value.time_zone`, any user may read it; unset =
  UTC). Creating one makes every recording up to the end date at once (`sync_recurring_rule_impl`, status
  `scheduled`, `custom_properties.rule` `{id, type: recurring}`; the hourly `maintain_recurring_recordings` keeps it
  topped up); deleting it removes its recordings with `start_time >= now` (`purge_recurring_rule_impl`): **the ones still
  to come are cancelled, one recording now and the finished ones stay**. An end date is required by the API.
  - **The clock:** `package:timezone` (IANA rules, pure Dart, every platform; `latest_10y` data = 67 KB in the app,
    chosen over the offset-only fallback) turns the show's start / end into the server's day + times
    (`dispatcharrWeeklyPlan`). Each week up to the end date is compared with this device's clock (Dart's local
    DateTime: the OS's own rules on Android, Apple and computers): where the two zones change to or from summer time on
    different dates (a server on UTC, a viewer in Toronto), the server would record an hour off from then on, so the rule
    ends the week before (`clipped`; the choice shows that earlier day, Send log says why). Not even the first week
    matching, a server zone the IANA rules don't know, or settings that can't be read = no weekly row (logged once per
    show). "UTC" (Dispatcharr's default) maps to `tz.UTC` (the 10-year data has no plain "UTC" zone).
  - **Checked after creating:** the recordings the rule made must start on the show's weekday / hour / minute on this
    device's clock; any that don't = the rule is deleted again and the viewer reads "The server's clock doesn't match
    this device's, so a weekly recording would start at the wrong time." (a server whose workers use another zone than its
    setting, for one).
- **Not done:** Rules made in Dispatcharr's page with title contains / regex show as cards but their airings stay listed one by one (VesperTV
  matches exact titles). No live DVR events (Dispatcharr's WebSocket takes a sign-in token, not the API key): the
  Recordings page re-reads every 30 s while busy and the ready notices poll (below). No comskip / extend.
- **Ready notices** (owner on the live-events question: "do what you would recommend"; `DispatcharrDvr.checkRecordings`
  / `_observe`): one `GET /api/channels/recordings/` when the TV home starts (`checkOnce`), then one every 150 s
  (`pollEvery`) only while the app is on screen (lifecycle resumed / inactive; off screen = no request, looked at again
  later) AND something records or starts within 10 min; otherwise no request until 10 min before the next start (one
  timer), none at all when nothing is to come. A recording is followed once this device sees it recording or starting
  within 10 min, or asked it here; it's told about once (`_told`) when it leaves recording: completed / stopped = "is
  ready", interrupted = "stopped early", never ran = "failed". Never-seen ones (old finished ones at launch) are never
  told. View users are told too (they can play them); None = no looks. A recording still "recording" 30 min past its end
  stops the 150 s looks. The Recordings page's own reads and Record weekly's check feed it (no extra request). Send log:
  `DispatcharrDvr: recordings ended: <id> <status>, ...` only when a look finds one; nothing per idle look. Checked on
  the PC's server: a recording another user made, watched as the View user: one "is ready" when it completed, the old
  finished one silent.
- **Verified against a real Dispatcharr 0.34.1** (Docker on the PC, `vespertv-dispatcharr-dvr`, port 9192, test stream
  + XMLTV served inside the container; the old `vespertv-dispatcharr-test` container was left alone): with curl and with
  the app's own Dart code (a temporary test with real sockets, not committed): view user 403 on create / delete, plays
  the MKV (206) with its key, 403 without; manage user: one-off on an Xtream channel and on an M3U channel (by-uuids),
  past show = 400 -> "ended", cancel one to come, series rule (new) + evaluate (25 airings) + delete (its airings gone),
  `recording` status, HLS playlist + segment (TS sync byte) with the key while it records, stop -> `stopped`, the ready
  notice, the finished MKV with Range, delete. ffprobe / ffmpeg (mpv's readers) with the header: MKV and the live HLS
  play. Weekly (same way, the PC's own clock = Eastern): a View user is refused (403) on recurring rules and gets the
  line; server on America/Toronto: a Thursday 18:20 show for 1 month = rule `18:20:00`, 5 recordings all Thursday 18:20
  here, removed with the rule (all 5 gone); server switched to UTC (then back): 3 months = `23:20:00` until 3 March, 6
  months shortened to 11 March 2027 (Toronto moves its clocks on the 14th), 15 recordings all 18:20 here, removed. Not
  run in the app UI on a device (Android box, Apple TV, iPhone, computer).
- Send log: `DispatcharrDvr: this account may record|watch recordings|not use the DVR`, `record once channel N: M min,
  starts in K min`, `recording N scheduled`, `series rule on channel N (new|all): K scheduled`, `delete N`, `stop N`,
  `... refused (HTTP n)`, `Recordings page: ...`, `recording N ended (status)`. Ids and counts only, never the key or a
  path with a login.
- Tests: `test/dispatcharr_dvr_test.dart` (37: access levels, menu rows learn once, request bodies, M3U uuid, refusals,
  series rule + no guide, recordings / rules / names, playback URLs + header, delete / stop / rule delete, serverDvr,
  ready / stopped early / failed notices, the Recordings page section + hold menus per access + the View line + a weekly
  card, the programme menu rows + weekly choice + the View line, weekly plans (same zone 1 / 3 / 6 months, server on UTC
  shortened at the clock change, past midnight, short month, day-long show), the weekly row, the rule body and the
  after-check that removes a rule an hour off), ready notices (a weekly rule's recording recording -> completed = one
  notice, old finished ones at launch = none, None = no looks, asked here, stopped early / never ran) and how often it
  looks (nothing to come = one request in 2 h, one recording = every 150 s on screen and none off screen, the next one in
  an hour = nothing until 10 min before). `DispatcharrDvr.debugDeviceZone` / `debugForeground` pin the device clock and
  screen in tests.
