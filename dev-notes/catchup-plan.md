# Catch-up — plan (Maintainer, 2026-10-27)

Owner decisions (2026-10-27):
- **Pause on a catch-up channel = timeshift**: Play resumes from where it was paused, via the archive.
- **Programme end = keep playing** into the next programme of that channel; when the playhead
  reaches now, switch to live.
- **Windows in the same release**: Codex ports it from Task C4 after Android lands.
- Probe account: the owner provides one (Phase 0).

Mapped from the code on 2026-10-27 (three explore passes). Nothing exists today. Only a comment
in `epg_database.dart:23` and `constants.dart:515` anticipates it. **Naming:** "Archive" already
means Media Hub (`arc_*`, `keyArchive*`, `_isArchiveKey` in transfer). Everything here is
**`catchup`**: never put "archive" in a key, id or class name.

---

## 1. Core model (read this before any task)

### The playhead is a wall-clock time, not a file position
A catch-up session is **one channel + an absolute time `T`** (DateTime, UTC). Programmes are only
markers on that timeline. This is why the owner's "keep playing" is free: when a request's stream
ends, we request again from `T`, and the next programme simply follows.

- Displayed position = `requestStart + controller.position`.
- Scrub bar = the **programme at T** (start..stop in clock times), not the request.
- Seek to time X:
  1. If X is inside the current request **and** the controller reports a seekable duration > 0,
     use native `seekTo(X - requestStart)`.
  2. Otherwise open a new request at X. **This is the fallback that always works**: it is how
     TiviMate seeks on Xtream panels that stream timeshift through ffmpeg (no Content-Length,
     not seekable).
- Xtream URLs have **minute** granularity. A seek lands on the minute floor; the bar shows the
  real position after the jump (no fake seconds).
- Request span = `min(now - X, 6 h)`, rounded up to whole minutes. When the stream ENDS:
  `T = requestStart + position`. If `now - T < 90 s` → **go live** (normal live channel),
  otherwise request again from T.
- Back to live = play the live `Channel` normally. Never seek "forward to the end".

### Identity
The playing `Channel` for catch-up is synthesised:
`rawId = 'cu_<liveRawId>_<requestStartEpochSeconds>'`, same `playlistId`, `url` = archive URL,
`transientPlayback: true`.
- `Channel.isCatchupId(rawId)` (prefix `cu_`) and `isLiveId` returns **false** for it.
  - Without a unique id, `_playChannel`'s same-id no-op (`playback_service.dart:431`) makes it
    play nothing.
  - Without it, the recording tap (`main.dart:335`) swaps in the live recording.
  - Without it, History/Recall would store the archive URL under the live channel.
- `transientPlayback` keeps it out of history, resume saves and WatchTracker. **Recent channels
  get the live channel** (Recall must return to live), recorded once when the session starts.
- `setLastChannelId` stays the **live** id.
- `PlaybackService.catchup` (a `CatchupSession?`) holds `liveChannel`, `requestStart`, the
  programme list, and `pausedAt`. UI asks `playback.catchup != null`, never parses ids.

### Live channel ⇒ "has catch-up"
A `Channel` gets three new fields:
- `catchupDays` (int, 0 = none)
- `catchupKind` (enum `xc`, `default`, `append`, `shift`, `flussonic`, `flussonicTs`)
- `catchupSource` (String?, the template)

Plus `streamId` for Xtream live channels (not recoverable today when `epg_channel_id` is set).

### Native rules (vendored ExoPlayer, §9)
- Today, an error on a non-live source runs `seekToDefaultPosition(); prepare()`
  (`ExoPlayerEventListener.java:237`) — a catch-up glitch would restart the request from 0.
- On texture players (Multiview, Compatibility video) an ENDED with unknown duration reconnects
  forever (`reconnectWhenLiveEnds`).
- **Fix:** a per-player **recovery mode** set over a new method on the existing `vespertv/stats`
  channel (or a new `vespertv/playback` channel): `reportOnly` = no in-place recovery, no
  reconnect-on-end, no frozen-video restart. Errors and ENDED go to Dart, and `CatchupSession`
  re-requests from `T`. It is set for every catch-up controller and reset on dispose.

---

## 2. Phases and owners

| # | Task | Owner | Depends on |
|---|------|-------|------------|
| 0 | Provider probe + decide URL/time rules | Maintainer | done (§6) |
| C1 | Data fields: Channel, Xtream, M3U, server time offset | Maintainer | **done** `02a0778` |
| C2 | `CatchupUrlBuilder` pure Dart + tests | **Codex** | **done** `381e445` |
| C3 | EPG past retention for catch-up channels | Maintainer | **done** `5be757b`, `941355a` |
| 3 | `CatchupSession` in PlaybackService + native recovery mode | Maintainer | **done** `0887bcc`, `40f0549` |
| 4 | Timeline guide: past window, styling, OK/hold, Back-to-now | Maintainer | **done** `e073b1e`, `66c07cf` |
| 5 | Player bar catch-up mode + pause-live timeshift + Live ⏩ | Maintainer | **done** `67eb860` |
| C4 | Windows port (desktop player + mini player) | Maintainer (Codex if time is short) | 3-5 merged |
| C5 | Strings (ES/IT/EL), remote tips page, README/site line | **Codex** (later) | 4-5 |
| 6 | Device test pass (Formuler + Fire Stick), release | Maintainer + owner | Formuler OK (+461); Fire Stick +462 pending |

Owner, 2026-10-27: Codex has limited usage, so **Codex does only C2 now and C5 at the end**.
Maintainer does the rest. The C1/C3 specs stay below as Maintainer's checklist.

---

## 3. Phase 0 — provider probe (Maintainer)
Read-only, credentials never printed or saved in the repo; the script lives in the scratchpad.
1. `player_api.php` auth → record `server_info` (`timezone`, `time_now`, `timestamp_now`,
   `server_protocol`, ports).
2. `get_live_streams` → count `tv_archive==1`, histogram of `tv_archive_duration`.
3. For 2 archive channels, `get_simple_data_table&stream_id=` → do past programmes come back with
   `has_archive=1`? What timezone are `start`/`end` in?
4. Request one programme from 3 h ago, both forms:
   - `/timeshift/u/p/{dur}/{Y-m-d:H-M}/{id}.ts`
   - `/streaming/timeshift.php?...`

   For each, record status, redirects, Content-Type, **Content-Length, Accept-Ranges**, whether a
   Range request returns 206, the first bytes (TS `0x47` or `#EXTM3U`), and whether the start
   matches the EPG (check with server-local time **and** UTC to settle the timezone question).
5. Through Tuliprox too (does it pass `/timeshift/`?).

Output: §6 of this file filled in (facts table), which picks the default URL form and confirms
the time rule. **C1/C2 must not hard-code a timezone rule before this is written.**

---

## 4. Codex task specs

General rules for every Codex task (from NOTES.md; Codex forgets these):
- Branch `codex/catchup-<task>` from `main`.
- `flutter analyze` stays at the **16** baseline. `dart format` only on files you edit.
- `git checkout` the generated plugin files after `flutter pub get`.
- Every user-visible string goes through `tr()` with an entry in `fr.dart`, `es.dart`, `it.dart`
  and `el.dart`.
- No new settings unless the spec says so.
- No version bump, no build/install/push/release.
- Update `HANDOFF.md`. Add a short dated bullet under NOTES.md §13 (at most 6 lines).
- Never name anything "archive" (see the naming note above).

### C1 — Catch-up data fields
**Files:** `lib/models/channel.dart`, `lib/services/xtream_api_service.dart`,
`lib/services/m3u_parser.dart`, `lib/models/playlist_profile.dart` (only if persisting the offset),
tests `test/catchup_data_test.dart`.

1. `Channel` gets:
   - `final int catchupDays;` (default 0)
   - `final CatchupKind? catchupKind;`
   - `final String? catchupSource;`
   - `final String? streamId;`
   - getter `bool get hasCatchup => isLive && catchupDays > 0 && catchupKind != null;`

   `enum CatchupKind { xc, defaultKind, append, shift, flussonic, flussonicTs }`, in a new file
   `lib/models/catchup.dart`.

   **Thread the four fields through ALL of:** the constructor, `copyWith`
   (`channel.dart:255-289`), `toJson`/`fromJson` (absent key ⇒ 0/null; old caches must load),
   `withUniqueIds` / `_withUniqueRawId` (`channel.dart:240-253`) and `M3uParser.withCatalogType`.
   A test must round-trip a channel through every one of these and assert the fields survive.
   **This is the step that gets forgotten.**
2. `Channel.isCatchupId(String rawId)`: prefix `cu_`, `static const catchupPrefix = 'cu_'`.
   `isLiveId` returns false for it. Test it.
3. Xtream `_buildLiveChannels` (`xtream_api_service.dart:457`):
   - Read `tv_archive` (int or "1" string) and `tv_archive_duration` (int or string days).
   - `catchupDays = tv_archive==1 ? clamp(duration, 0, 30) : 0`, `catchupKind = CatchupKind.xc`
     when days > 0.
   - `streamId = stream_id.toString()` **always** (also when there is no archive).
   - Bad values (null, "", "abc") give 0.
4. Xtream `authenticate()` (`:103`):
   - Read `server_info` → store `serverTimeOffset` (a `Duration?`) on `XtreamApiService`:
     `DateTime.parse('${time_now}Z') - DateTime.fromMillisecondsSinceEpoch(timestamp_now*1000, isUtc: true)`,
     **rounded to the nearest 15 min**.
   - Missing or unparsable fields give null. Also keep `timezone` (String?) for the log line.
   - The first line of the method must stay the same throw behaviour.
   - Expose both through `PlaylistSession` (getter only).
   - Persist on `PlaylistProfile` as `serverTimeOffsetMinutes` (int?, JSON key
     `serverTimeOffsetMinutes`, absent ⇒ null) so playback works before re-auth.
   - Log once: `Catchup: server tz=<tz> offset=<+hh:mm>`. **Never the URL.**
5. M3U parser (`m3u_parser.dart:95`):
   - Capture `#EXTM3U` header attributes into `_headerAttrs` with the same regex. Today
     `#EXTM3U` hits the "ignore" branch, so handle it **before** the generic `#` branch.
   - Per channel: the `#EXTINF` attr wins, else the header attr.
   - Keys: `catchup`, `catchup-type` (alias of `catchup`), `catchup-days`, `catchup-source`,
     `tvg-rec` (days, alias), `timeshift` (days, alias).
   - Kind mapping (lowercase):
     - `default` → `defaultKind`
     - `append` → `append`
     - `shift` → `shift`
     - `flussonic`, `flussonic-hls`, `fs` → `flussonic`
     - `flussonic-ts`, `fs-ts` → `flussonicTs`
     - `xc` → `xc`
     - unknown → null
   - Days present but no kind:
     - URL matches `/<a>/<b>/<digits>(\.ts|\.m3u8)?$` (Xtream-style) → `xc`.
     - `catchup-source` present → `defaultKind`.
     - Otherwise `shift` (Kodi's behaviour).
   - Kind present but no days → `catchupDays = 7`, per Kodi.
   - Clamp days to 0..30. **Only for `!onDemand` channels.**
6. Tests (`test/catchup_data_test.dart`) — fixtures inline:
   - Xtream JSON with `tv_archive` int, string and missing.
   - Auth with `server_info` at +02:00, -05:00 and missing.
   - M3U header-level `catchup="flussonic" catchup-days="3"` inherited by entries.
   - An entry overriding the header.
   - `tvg-rec="5"` alone on an Xtream-style URL → xc/5.
   - A VOD group entry with catchup attrs → `catchupDays 0`.
   - JSON round-trip of an old-cache channel without the keys.
   - `withUniqueIds` keeps the fields.

**Done when:** analyze 16, all tests pass, no UI changes.

### C2 — `CatchupUrlBuilder` (pure Dart)
**Files:** `lib/models/catchup.dart` (**C2 creates it**: only the `CatchupKind` enum from C1 §1,
plus a doc comment; C1 imports it), `lib/services/catchup_url.dart`, tests
`test/catchup_url_test.dart`.
**No dependency on `Channel`** (C1 is being written in parallel). Plain arguments only:
`String? catchupUrl({required CatchupKind kind, required String liveUrl, String? catchupSource, String? streamId, required DateTime start, required Duration span, required DateTime now, Duration? serverOffset, String? xtreamServer, String? user, String? pass, String ext = 'm3u8'})`
returns null when it can't be built (e.g. xc without a stream id, or without credentials and a
liveUrl that doesn't parse as `/u/p/id`).
- **xc** (Xtream playlist, or an M3U xc URL `scheme://host[:port]/u/p/id[.ext]`):
  - Extra named argument `String ext = 'm3u8'` (only `m3u8` or `ts`).
  - URL: `{server}/timeshift/{u}/{p}/{minutes}/{YYYY-MM-DD:HH-MM}/{streamId}.{ext}`.
  - Also expose `catchupPhpUrl(...)` for the `timeshift.php?username=&password=&stream=&start=&duration=`
    form (same time rule). Phase 3 doesn't use it by default; it's there as a fallback.
  - `minutes = ceil(span)`, at least 1.
  - The start is formatted in **server-local** time, `start.toUtc() + serverOffset` (offset null →
    UTC + log a warning once).
  - Phase 0 may change this rule; keep it in one function `_xcLocal(start, offset)`.
- **defaultKind**: substitute placeholders in `catchupSource` (absolute, or relative = appended to
  the channel URL).
- **append**: channel URL + substituted `catchupSource`.
- **shift**: channel URL + (`?` or `&`) + `utc={startEpoch}&lutc={nowEpoch}`.
- **flussonic** (HLS): `http://h/name/index.m3u8?token` or `.../mono.m3u8` →
  `http://h/name/index-{startEpoch}-{spanSeconds}.m3u8?token`; `.../video.m3u8` →
  `video-{start}-{dur}.m3u8`.
- **flussonicTs**: `http://h/name/mpegts?token` → `http://h/name/timeshift_abs-{startEpoch}.ts?token`.
- Placeholders. All epoch values are UTC seconds. Date parts use UTC unless the placeholder
  says local:
  - `{utc}`, `${start}`, `{start}` = start epoch
  - `{utcend}`, `${end}`, `{end}` = start + span
  - `{lutc}`, `${now}`, `${timestamp}`, `{now}` = now epoch
  - `{duration}` = span seconds; `{duration:N}` = span seconds ÷ N, integer
  - `{offset:N}` = (now − start) seconds ÷ N
  - `{Y}`, `{m}`, `{d}`, `{H}`, `{M}`, `{S}` = zero-padded start parts in UTC
  - `{utc:FMT}`, `${start:FMT}`, `{end:FMT}`, `{now:FMT}` where FMT uses the letters
    `Y m d H M S` (e.g. `Y-m-d:H-M`)
  - Unknown placeholders are left untouched.
- Credentials in the URL must never be logged. Add one helper `catchupUrlForLog` that returns
  only the scheme, kind and placeholder names.
- Tests: one golden URL per kind, xc at offsets +02:00/−05:00/null, DST-independent (the offset is
  a fixed Duration), a span of 59.5 min → 60, a token query preserved for flussonic, `{duration:60}`,
  a relative template, an unknown placeholder kept.

**Done when:** analyze 16, tests pass. Nothing calls it yet (Maintainer wires it in Phase 3).

### C3 — EPG past retention for catch-up channels
**Files:** `lib/services/epg_service.dart`, `lib/utils/constants.dart`, `lib/main.dart`
(EpgSource build ~742), tests.
1. `EpgSource` gains `Map<String,int> catchupDaysById` (normalised EPG id → days). Fill it in
   `main.dart` from each enabled playlist's live channels with `hasCatchup` (key =
   `Channel.epgId` normalised exactly as `epg_service.dart:27` does).
2. Parser drop rule (`epg_service.dart:424`): keep a programme if `stop > now - 2h`, **or** it
   belongs to a catch-up id and `stop > now - min(days, 7)d`. The 7-day cap is the constant
   `AppConstants.catchupEpgMaxDays = 7`.
3. Pruning (`:263`): the `deleteEndedBefore(now-2h)` call must keep catch-up ids' rows to their
   own horizon. Add `EpgDatabase.deleteEndedBeforeExcept(cutoff, Map<id, cutoffForId>)`, or
   delete twice. **One transaction, no whole-table load.**
4. Loading: `_loadPending` (`:707`) loads from `now - catchupHorizon(id)` for catch-up ids.
   `_withData` / `channelIdsWithData(now)` (`:190`) must also include ids that have **past** rows
   inside their horizon (a channel whose feed has only past rows is "no data" today).
5. New sync getter `List<EpgProgram> programsBetween(String epgId, DateTime from, DateTime to)`
   served from `_full` (empty + queue a load when missing, like `getPrograms`). Signal through
   `guideRowsLoaded`, **never `notifyListeners`** (NOTES.md §10).
6. Keep `epgPastRetention` = 2 h for everything else. Do NOT widen it globally.
7. Measure: log the parse duration and row count before/after (`EPG: parsed n rows in Xms`
   already exists? if not, add one line). Note numbers in HANDOFF.md.
8. Tests: the parse fixture with a catch-up id keeps 3-day-old rows, a non-catch-up id drops them;
   prune keeps them; `programsBetween` returns past rows; the 7-day cap.

**Done when:** analyze 16, tests pass. **Don't touch** the Timeline guide (Maintainer, Phase 4).

### C4 — Windows port (after Maintainer merges 3-5; Maintainer writes the exact spec then)
Placeholder. Scope: `desktop_player_screen.dart` catch-up bar (same layout as Android),
`DesktopMiniPlayer` + desktop `Player` opened **without** `reconnect_at_eof`/`reconnect_streamed`
for catch-up (they would loop a finished request), Completed → `CatchupSession` advance instead of
`_reload`, and the guide OK/hold paths in the Windows branch of `_previewOrOpenChannel`.

### C5 — Strings + docs (after 4-5)
All `tr()` strings added in 3-5 → `es/it/el` (Maintainer writes EN + FR). `docs/remote.html`:
- a Guide entry: Left into the past, OK on a past programme, hold menu, Back = now
- a Player entry: catch-up bar, Live ⏩, pause = timeshift

Then regenerate `tools/discord_help_bot/guide.json`. README + `docs/index.html` features line.

2026-10-27 cdx: docs and bot index prepared on `codex/catchup-help` (66 entries),
including guide/player navigation, pause/timeshift and Android/provider limits.
Strings were already translated. Website/bot deployment status is in root HANDOFF.md.

---

## 5. Maintainer phases — design notes

### Phase 3: `CatchupSession` (`lib/services/catchup_session.dart`) + PlaybackService
- `PlaybackService.playCatchup(Channel live, DateTime at, {bool fromPause=false})`:
  - Builds the URL (C2) and the synthetic channel.
  - Goes through the normal `_playChannel`, so its teardown, switching flag and spinner are reused.
  - **Never** the native live zap (`_reuseNativeLive` requires `isLive` on both, and the cu_
    channel is not live; check).
- `backToLive()` = `play(liveChannel)`.
- Set the native `reportOnly` recovery mode on every catch-up controller (vendored plugin, both
  players + texture).
- On error:
  - HTTP 404/410/400 within 3 s of open → "This programme isn't in the provider's catch-up".
    Blcktv answers a missing window with `404 {"message":"no archive for the requested window"}`.
    For xc, retry once with `.ts` first, then `timeshift.php`.
  - Remember per playlist which xc form worked (in memory), so the next request uses it first.
  - Otherwise re-request from T, at most 3 times per 60 s, then the error screen.
- Not reachable in catch-up: `reloadCurrentChannel`, the restart-loop reload and backup-server
  retry. Make the guards explicit.
- **Pause timeshift:** on pause of a live channel with `hasCatchup`, store `pausedAt = now`.
  - On Play, if more than 5 s paused, `playCatchup(live, pausedAt)`.
  - If not catch-up capable → today's behaviour.
- **Hooks that must learn about catch-up:**
  - `_parkLiveChannel` (tv_home:1158): park it too.
  - Preview show/hide (tv_home:2707, 4449).
  - `LiveResumeHint._canResume`: resume live.
  - Multiview button hidden.
  - `PlayerSidePanel` and CH± leave catch-up for live.
  - `Real4kChannels.record`: skip.
  - Recording conflict popup: unchanged (unique id).

### Phase 4: Timeline guide (`tv_home_screen.dart` `_TimelineGuideState`)
- **Movable window instead of a wider one** (cells are non-lazy per row; 7 days × 6 px/min =
  60k px):
  - `_windowStart` / `_windowEnd` become mutable.
  - Left past the edge, on a row whose channel `hasCatchup` and while the target is still inside
    its archive, shifts the window by −3 h: `setState`, `jumpTo` the same visual slot, then
    focus. Same for Right back towards now.
  - Rows that have no catch-up keep today's −1 h floor, so Left falls to the groups column as
    today (no extra presses for non-catch-up users).
- **Fast moves:**
  - CH−/CH+ or Rewind/FastForward in the guide = ±1 day (clamped).
  - **Back while the window is not at now = jump back to now** (`jumpToNow`, `_cursorSlot=null`).
    The next Back walks to groups as today.
  - A gold "Now ▸" chip on the ruler while scrolled away (touch/mouse tap = the same).
- **Styling:**
  - Ended programmes are dimmed.
  - On catch-up rows, ended programmes inside the archive get a small ⟲ glyph before the title.
    Past the archive they get no glyph.
  - The channel label corner `Row` gets a `CatchupTag` (`⟲ 7d` GoldTag compact), following the
    `Real4kTag` pattern; it never takes width from the name.
- **Select on a past programme:**
  - Thread the `EpgProgram` through `onOpen` (`_ProgramBlock` → row → guide).
  - Past + replayable → `_previewOrOpenCatchup(channel, program)`: the first OK plays it in the
    preview, the second OK goes full screen (compare `catchup.programStart`, not the channel id).
  - Past + not replayable → toast "No catch-up for this programme" and play live (today's
    behaviour).
  - The now programme keeps live.
- **Hold OK on a programme:** existing channel menu + programme rows at the top:
  - "Watch from the start" (now programme on a catch-up channel)
  - "Play this programme" (past)
  - "Back to live"
- **Description card:** for ended programmes, "Ended · Catch-up available until <date>" or "Ended".
- **Return from full screen in catch-up:** `restoreFocusToProgram(channelId, programStart)` moves
  the window there instead of resetting to now (`didPopNext` → today it calls
  `restoreFocusToChannel`, which resets `_cursorSlot`).
- **Live list (non-timeline) and the phone layout:** hold menu gets "Watch from the start" only.
  The past is reached through the guide.
- Keep every rule in §10: explicit dispatch, `jumpTo`, the block registry keys, `guideRowsLoaded`,
  the stale-window remount (it must not snap a scrolled-back window to now — skip the stale check
  while the window is shifted).

### Phase 5: Player (`player_controls.dart`, `player_screen.dart`)
- `isLive` stays false in catch-up, so the VOD scrub bar and ±skip appear. Feed them a
  **virtual** position/duration from `CatchupSession` (programme-relative), not the controller's.
  `_ScrubBar.seekTo` goes through `CatchupSession.seekTo`.
- **Bar:**
  - A gold `CATCH-UP` tag before the title.
  - Clock times (`20:14 / 21:00`) and "−1:23 behind live".
  - Buttons: ⏮ previous programme, ±skip, Play/Pause, ⏭ next programme, **Live ⏩** (gold), and
    "Start" (restart programme).
  - Media FastForward key → Live, Rewind → previous programme start.
- Left side panel and CH± are allowed; they leave for live.
- `_LiveRemainingLabel`, `_ZapInfoCard` and the top `EpgGuide` read the **playhead** time
  (`catchup.playheadTime`), not `DateTime.now()`.
- Back from the player keeps catch-up playing in the preview (like live), not stop
  (`player_screen.dart:598` stops non-live: add the catch-up exception).
- **Pause on live (catch-up channel):** Play/Pause stays visible on live for these channels.
  - Pause → the frame freezes and the bar shows "Paused · Play resumes from here".
  - Play → catch-up at `pausedAt`.
  - Left on the live bar (scrub focused) → rewind into catch-up: −30 s steps target a time; OK
    plays from it.

---

## 6. Provider facts (Phase 0, probed 2026-10-27 on the owner's Blcktv Xtream account)
| Fact | Value |
|------|-------|
| server_info | `timezone: UTC`, `time_now` == `timestamp_now` → offset 0. **The server-local vs UTC rule can't be settled on this account** (both are UTC). Keep the offset rule; log it. |
| tv_archive | 741 of 26,837 live channels; `tv_archive_duration` 2 (698) or 1 (43). `tv_archive` comes back as an int. Mostly USA Entertainment/Sports/Movies, CA Français, UK, CA Sports, NFL Teams. |
| Real archive depth | **Deeper than declared:** a 50 h-old request still played with duration 2. Trust the declared days for the UI; don't probe deeper. |
| URL forms | `/timeshift/u/p/{min}/{Y-m-d:H-M}/{id}.ts`, the same with **`.m3u8`**, and `timeshift.php` all return 200. Each 302s to an `arc2.cdnbp.net` CDN with a tokenised path. |
| `.ts` | `video/mp2t`, **Content-Length + `Accept-Ranges: bytes`, Range → 206**, so ExoPlayer can seek natively. Length ≈ 8.3 Mbit/s × the span that exists (a 6 h request = 22 GB). |
| `.m3u8` | `#EXT-X-PLAYLIST-TYPE:VOD` + `#EXT-X-ENDLIST`, 10 s segments, **`#EXT-X-PROGRAM-DATE-TIME`** on the first segment, about 7-10 s before the requested minute. Static, precisely seekable; the manifest is fetched once (no Tuliprox-style mid-session refetch risk). |
| On-air programme | Request from now−10 min for 60 min: the m3u8 holds **only what has aired** (640 s, ENDLIST), and the .ts length is the aired part. So "keep playing" = re-request from T at ENDED: each chunk is (now − T) long. |
| Future window | `404 {"message":"no archive for the requested window"}`. |
| Start alignment | The requested UTC minute matches the EPG `start_timestamp` (both UTC). |
| EPG past depth | xmltv.php (101 MB, 385k programmes, all `+0000`) reaches back only **~12 h**. `get_simple_data_table` returns the same ~13 h (`has_archive: 1` on every past row, titles base64). **The archive goes back 2 days, but the guide only knows the last 12 h.** |
| Tuliprox | Not probed (the owner's Tuliprox accounts mostly allow 1 connection). Check in Phase 6. |

**Decisions from the probe:**
- **xc uses `.m3u8` first** (exact start from PDT, cheap precise seeks, finite VOD = no reconnect
  loops), then falls back to `.ts` once on a playback error. C2's builder takes an `ext` argument.
- Native seek is the normal path. The re-request seek stays as the fallback for providers without
  ranges or HLS.
- Phase 4: past slots on a catch-up row that have **no EPG data** (older than the guide's ~12 h)
  are still playable by time: placeholder blocks per hour labelled "Catch-up 14:00", OK plays from
  that hour. Otherwise days 1-2 of the archive would be unreachable on this provider.
- C3's retention matters (2 h → about 12 h of real data here); the DB growth is small because only
  catch-up ids keep extra rows (741 channels × ~10 h).

## 7. Risks to test on devices
- **Formuler:** shifting the guide window repeatedly (jank/ANR), and EPG DB size with 7 days of
  catch-up rows (parse time on the UI isolate).
- **Fire Stick:** memory (BufferBudget) on long catch-up requests.
- **1-connection accounts:** catch-up uses the same single connection as live, so the switch
  must fully stop live first (`_playChannel` teardown does).
- **Compatibility video / texture:** the `reportOnly` mode must stop the ENDED reconnect loop.
- **DST:** offset taken from `server_info` at each auth; persisted value can be 1 h stale after
  a DST change until the next re-auth (accept; log it).

## Slow `.m3u8` panels and Dispatcharr (+898, 2026-11-19)
Andrew12345 (Fire TV, LOG-76X9CH): catch-up took 12.6 s and 44 s to start (the second: a 30 s read timeout,
then 13 s), live TS channels started normally and TiviMate is "instant". The player was ready in 0.1 s; the
wait was the panel answering the `.m3u8` (it builds the HLS archive on demand). TiviMate most likely asks `.ts`.
Dispatcharr 0.34.1 `/timeshift/` only takes `.ts` (`.m3u8` = 404 "Channel not found", checked on the test
container). `services/catchup_format.dart` (`CatchupFormat`, shared by `PlaybackService` and `DesktopCatchup`):
`.ts` for a playlist saved in `vesper_catchup_ts_playlists` or a channel on the signed-in Dispatcharr, else
`.m3u8` first. Android: no picture (controller not initialized) after `hlsPatience` (4 s) = the same request as
`.ts`, saved for the playlist (`_watchCatchupStart`); a refused `.m3u8` saves it too (was per launch only).
Desktop / iOS: same choice; a `.m3u8` that fails to open retries as `.ts` (none before); no 4 s check there
(media_kit keeps the old picture size while a new file opens). Send log: `Catchup: ready after X s (.ts)`,
`Catchup: this playlist asks .ts from now on (why)`.

**+899 back buffer:** LOG-EVPPYN (same Fire TV, `.ts`): +10 came back in 0.1-0.25 s (already downloaded: ~100 s
kept ahead), -10 froze 17 s and 11.9 s (nothing kept behind the playhead: the slow panel was asked again, one
`ProtocolException` on the way). Catch-up links (`CatchupFormat.isArchiveLink`, path contains `timeshift`) now
create the player with `backBufferDurationMs` 30 s (`streamController`, ExoPlayer `setBackBuffer(.., true)`):
-10 within the last 30 s replays from memory. Larger jumps back still ask the panel. `test/catchup_back_buffer_test.dart`.

**+900:** (1) `FrameRateProbe.fromTimes` = 1 s over the AVERAGE gap of the first 16 frames, gaps outside 0.6-1.6x the
median left out (was the median gap: Andrew's 50 fps H.264 channel showed "59 FPS" on the bar while the Data pool
counted 49.77 shown/s; Match frame rate reads the same number). `ptsGaps` in StatsBridge, added to the
`DisplayMatch:` line. `FrameRateProbeTest` (4). (2) `PlaybackService` skips the 250 ms wait before `play()` when the
native surface is on (the player was attached before prepare): ~0.3 s off every catch-up / movie start; needs a box
check (the wait was for the Formuler platform-view black frame). (3) `StreamStats` records each player's first 8
network requests (sent / answered / bytes); `Catchup: server requests ...` after ready, to see whether a slow `.ts`
start is the first request or the end-of-file length read (media3 TsExtractor reads the last PCR, then seeks back).
Native suite 252 pass.

## Carry on where it was left (`CatchupResume`, 2026-11-30)

Owner: "is there a way for the player to remember its last position when resuming on that catch-up", then "Another
progress line colour maybe ?" (gold is the focus and the replay mark).

- **Store:** `lib/services/catchup_resume.dart`. Key `liveChannelId|programmeStartEpochSec` -> `[playhead, programme
  end, noted]` (epoch seconds) under `vesper_catchup_places` per viewer (`_vk`). Device-only: in
  `_transferSkipPrefixes` (never synced, transferred or backed up: it is rewritten every 15 s while catch-up plays, like
  the goal checkpoint that froze the remote on every sync upload). Pruned after 15 days, at most 150 places.
- **Noting:** `CatchupResume.noteSession(session, guide, playhead)`. Android `PlaybackService._noteCatchupPlace`: the 5 s
  position timer, `stop()` (before the session is dropped) and `_teardown` (channel change, Back to now, a new
  request); skipped until the player reached the request's start offset. Computers / iPhone / Apple TV
  `DesktopCatchup._notePlace`: its position stream every 5 s, `play()` (the old request), `_goLive`, `dispose`;
  skipped for a request's first 5 s (mpv still reports the previous stream's position). Writes: a moving place every
  15 s, leaving always, an unchanged one never.
- **Forgotten:** under 1 min in, the last 2 min / 5 % (watched), the playhead within 3 min of now (catch-up caught up
  with live: the rest played live), and a session stopped at its programme end (`until`): that programme is watched,
  the grace minutes past it give the next one no place.
- **Reopening:** only a programme picked in the Timeline guide (`_previewOrOpenCatchup(resume: true)`, both players)
  or in the player's Channel schedule (Android `PlayerScreen`, `DesktopPlayerScreen`): `CatchupResume.reopen` = the
  place + TopNotice "Resumed at {time}". Watch from the start, previous / next programme, skips, rewinds and Vesper's
  "go back N seconds" start where they ask. The guide's second OK (full screen) still compares the block's own start.
- **Guide line:** `_ProgramBlock._withPlaceLine` on replayable (ended, in the archive) blocks: `CatchupPlaceLine`, a 3 px
  light-blue (`0xFF4FC3F7`) bar on a faint track along the block's bottom, as far as it was watched; a
  `ValueListenableBuilder` on `CatchupResume.changes` per replayable block (repaints the line only).
- Tests: `test/catchup_resume_test.dart` (rules), `test/catchup_resume_playback_test.dart` (Android player),
  `test/catchup_guide_test.dart` (line + OK carries on). The desktop path has no test (a real libmpv `Player`).

## Skips past what is loaded start a new request (GitHub #31, 2026-12-02)
jnelsonus (Shield, LOG-5C67GR): a 4 min fast forward in a `.ts` catch-up took 18.3 s; other players 4.4-5.5 s. media3
finds a time in a long TS file by reading it at one place after another (TsBinarySearchSeeker, 112,800 B a guess), each a
new request: ~1.6 s on a panel answering in 1.2-1.5 s. Owner: "Yes fix the catch-up skip".
- `PlaybackService.seekPlayer(controller, target)`: every Android seek from the player (bar skips and scrub bars via
  `player_controls.dart` `_seekOn`, the remote's `PlayerScreen._commitSkip`, Vesper AI `seek`). In a `.ts` catch-up
  (not `CatchupFormat.isHls`, no `m3u8`, not an HLS host) it reads StatsBridge `bufferedMs` and
  `CatchupFormat.seekInMemory` decides: a target up to `bufferedMs` - 1 s ahead or within `backBuffer` - 2 s behind
  seeks (instant, from memory); else `playCatchup(live, session.playhead(target), toProgrammeEnd: session.until != null)`
  = one request from that minute + the seek to the seconds (`startOffset`), like other players. `bufferedMs` unknown =
  seek. HLS catch-up keeps seeking (one segment). `statsOf` is a test hook.
- Not changed: computers / iPhone / Apple TV (`DesktopCatchup.seekTo` seeks in the request through mpv / ffmpeg, which
  searches TS differently; not measured on a slow panel).
- test/catchup_skip_test.dart (8): the reported jump, ahead / back limits, unknown, `.ts` new request (16:04 +11.904 s),
  inside = seek, `.m3u8` = seek.
## Go to a day and time (the Catch-up group's day button, 2026-12-02)
Owner: "Is it possible to add some way for a user to filter the catch-up group by time/days? Something that is
user-friendly" -> chose the day + time jump. Before it, the only way back was Left, six hours a window.
- **Button:** in the Catch-up group (Timeline guide only), the cell above the channel names holds the search button
  (narrowed to `_rulerHeight + 12`) and `_CatchupDayButton` (= `_TimelineFilterButton` with a calendar icon, the label
  and a ▾ when it is 120 px wide or more). The label is the day on screen (`_catchupDayLabel`: `_guideAnchor` or now:
  Today / Yesterday / Tomorrow / "Sun 29", like Sports Trak's day chip). Remote: Up from the first row = search
  (`onReachedTop`), Right = the day button (`_handleTimelineRight`), Left = search again (`_handleTimelineLeft`), Down
  = the guide (`focusEntry`), Up with the top pill = the pill. `_TimelineGuide.dayFocusNode` / `dayLabel` /
  `onPickDay` are null in every other group.
- **Menus** (`_openCatchupDays`, `showRollDownMenu`): "Go to a day" = Now (Back to live, only while in the past),
  then today back to the oldest day any of the group's channels reaches into, each with "{n} channels" reaching into
  it; then "{day}: pick a time" = each hour that has begun, from where the oldest catch-up starts (that start first
  when it is not on the hour), with a time-of-day icon. It opens on the time on screen when that is the day, else
  the same hour as now (today: an hour back) (`showRollDownMenu(focusValue:)`, new). Back in the times = the days
  again; Back in the days = nothing changes.
- **Jump:** `_goToCatchupTime` sets `_catchupJump` (the time + when it was picked) and calls
  `_TimelineGuideState.jumpTo` = `onShiftWindow(_anchorFor(time), row 0, cursor time, scrollTop 0)`: the usual remount
  on a window around that time, the remote on the first row at that time. Log `CatchupDays: go to <time> (N of M
  channels reach it)`.
- **Filter:** while `_catchupJump` is set, the guide is anchored and the group is Catch-up,
  `_filteredLiveChannelsForGuide` keeps `CatchupDays.reaching` (the channels whose catch-up floor, counted like
  `_catchupFloor` at the moment of the pick, is at or before the picked time). Fixed to the pick, not the window:
  rows disappearing as Left / Right move the window would move the remote to another channel. Any shift back to the
  usual window (Back, Now, the Now chip, Right back to now) clears it (`onShiftWindow` with a null anchor).
- Logic in `services/catchup_days.dart` (`CatchupDays`: floorOf, days, times, suggested, reaching, offsetOf,
  dayLabel). Shared Dart: Android, iPhone and Apple TV (computers have no Catch-up group yet). The live list view
  (Guide: Live) has no time axis and no day button.
- 2 strings x 8 languages ("Go to a day", "{day}: pick a time"); remote.html "Go to a day and time in catch-up" +
  guide.json. Tests: `test/catchup_days_test.dart` (6), `test/catchup_days_guide_test.dart` (4: no button elsewhere,
  day + time keeps only the channels reaching it and Back brings them all back, Back in the times = the days, remote
  Up / Right / Left / OK / Down).
