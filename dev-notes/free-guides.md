# Free guides by country + guide updates off the main thread (2026-11-30)

Owner: "fetch free EPG directly from the app ... fill EPG for UK channels ... The more countries the better", then
"Yes build it" (with up to 15 country guides per playlist and the guide reading moved off the main thread).

## The source: epgshare01

- `https://epgshare01.online/epgshare01/` is a plain nginx file list: `epg_ripper_<CODE>.xml.gz` + a `.txt` / `.pdf`
  of the ids in each. 2026-11-30: 69 countries (two-letter codes, a number: `UK1`, `US2`, `CA2`, `BR1` + `BR2`...) and
  network / service guides (`BEIN1`, `US_LOCALS1`, `US_SPORTS1`, `PEACOCK1`, `PLEX1`, `RAKUTEN1`, ...), all rebuilt
  daily at the same address. Sizes compressed: UK 2.9 MB, FR 3.2 MB, CA 6.4 MB, US 6.7 MB; `ALL_SOURCES1` ~200 MB
  (left out: `FreeGuides.maxBytes` 60 MB) and `DUMMY_CHANNELS` (left out).
- Its read-me: free, donation-supported (ko-fi), no usage rules. The page credits it ("a free site run on donations").
  Each device downloads its files itself, at its own guide updates; nothing goes through our VPS.
- No list of ours: `FreeGuides.fetchIndex` reads the site's list when the page opens (kept 30 min). If the site
  changes its list format, the page says the list didn't answer; another free site can be added the same way.

## Code

- `lib/services/free_guides.dart`:
  - `FreeGuide` (code, url, bytes, updated; `country`, `name`, `flag`), `FreeGuides.parseIndex` / `fetchIndex`,
    country names (English, not translated: proper nouns) and `countryOfGroup`.
  - `countryOfGroup` reads only the part of a group title before its first separator (`|`, `:`, `✦`, ` - `, `»`), or
    a leading flag. So `UK | Sports` = UK, `🇳🇿 New Zealand` = NZ and `Japan - 日本` = JP, while `Live | Serie A 🇮🇹`
    names no country. `AR` is never read as a country: in playlists it means Arabic, at the site Argentina.
  - `freeGuideChoices` builds one choice per country (its files together) or per network guide. Each counts the
    shown channels without a guide in its groups; suggested = most of those first.
  - `FreeGuideFill` (app-wide, `progress` ValueNotifier: the page can be left), in four steps:
    1. Adds the files to the playlist's extra guides (after its own).
    2. `EpgService.loadGuides` the new ones only. This captures their channel lists; nothing is stored yet, because
       no channel uses their ids.
    3. Links the shown channels without a guide whose best `GuideMatcher` suggestion `isSure`, against the
       playlist's guides + its channels with a guide (as the AI's `epg_matching link sure`;
       `setEpgIdOverridesBulk`). The links to a new guide are recorded in `vesper_free_guide_links`
       (device-only, `_transferSkipExact`).
    4. Loads the new guides again (and any guide a link needs that isn't loaded).
  - `remove(url)` takes the guide off and restores the recorded links that are still as it made them
    (`restoreEpgIdOverrides(null)`).
- `lib/screens/settings/free_guides_screen.dart`: Settings > TV guide (EPG) > More guides > **Free guides by
  country**. "Add the ticked guides (N)" is first (autofocus, so the remote is on it). Then four sections: Suggested
  (ticked as room allows), Added (OK = remove, asks), Countries A-Z, Networks and sports. While a fill runs: its step;
  then the result (linked, per guide, unsure → EPG Matching tab, not downloaded) + OK.
- AI: `epg_matching` action `free_guides`. Without countries it lists suggested / added / available / room /
  `last_result`; with `countries` (+ `remove`) it adds or removes, with the TV confirm. Adding runs on after the
  answer. Manual: `vesper_help` topic `epg_matching`.
- Extra guides cap 5 → **15** (`PlaylistProfile.maxExtraGuides`: settings, the editor page's API, the AI tool).

## Guide updates (same branch, owner's "Build 1-3")

1. **Filters after the lists load:** `PlaylistManager.guideFilters()` (url → shown guide ids; null = live list not
   loaded, empty = all hidden) is read by `EpgService.guideFilters` after `beforeRefresh`. A filter built before
   was empty = the whole guide was stored.
2. **Stall limit:** `EpgService.stallGuard` replaces the 10-minute cap. A download stops after 2 min without a
   chunk or a stored batch, or after 60 min in all. The stalled download's own cancel is not waited for:
   StreamIterator / `await for` deliver the error only after the cancel future.
3. **Log lines per guide:** `EpgService: guide <host>: N channel(s) asked`, then `... M programmes for K of T
   channel(s) in X s`, then `update took X s: n loaded, m failed`.
4. **Reading off the main thread:** `lib/services/xmltv_parser.dart` holds the parser, moved as it was. It runs as
   `parseXmltvInIsolate`:
   - The app keeps the download (with its stall guard) and the database.
   - The isolate asks for chunks (`more`), and the app sends them as `TransferableTypedData`.
   - It sends `('rows', batch)` and waits for the `ack` (written) before reading on.
   - The byte reader and the batch writes are answered separately: the reader can be asking for a chunk while a
     batch waits.
   - Exit or error of the isolate ends it.
   - `EpgService.readOffMainThread` (on) lets a test read on the UI isolate.
5. **Guides loaded on their own** (`loadGuides`, the retries) take the channels an earlier guide fills from the
   database after a restart (`EpgDatabase.channelIdsFromSource`). Without that, a guide loaded alone mixed its rows
   into those channels.

## Tests

- test/free_guides_test.dart (4): the list, names / flags, group countries, add → link → load → remove on a real M3U
  playlist with a mocked site.
- test/free_guides_screen_test.dart (2).
- test/epg_update_filter_test.dart (8).

## Not done / later

- Unchanged programmes are still rewritten at every update (4 B-trees per row). That's the remaining cost on a big
  guide.
- The matcher links sure matches only; a country guide's naming (`BBC One HD` vs `BBC One`) is handled, but regional
  variants (BBC One Scotland) stay unsure on purpose.
- More free sites (open-epg, epg.pw) the same way if epgshare01 goes.
