# Channel numbers: the provider's own + the number keys

di5cord20 (Discord #suggestions, 2026-12-02, Android TV box): "Ability to use remote keypad to select channel numbers (old
school) ... honour channel numbers from providers. In my case, I updated Tuliprox channel numbers per my preferences and
would prefer to key them in to change channels". Owner: "Check my Tuliprox then build it. Also add a toggle for it so
people that don't want channel numbers can keep them hidden / off by default".

## What the providers send (checked 2026-12-02)
- The owner's Tuliprox (read-only, on the VPS, credentials never printed): every live row of the Xtream output
  (`player_api.php?action=get_live_streams`) has an integer `num`, distinct within a target, with gaps where channels
  were filtered out (trex_1: 17,320 rows, 81 -> 454 -> ... ; strong_1 starts at 7199, up to 5 digits). Its M3U output
  (`get.php?type=m3u_plus`) has **no** `tvg-chno`.
- Xtream `num` is a standard field of `get_live_streams` (Dispatcharr's Xtream output sends its channel numbers there).
- M3U: `tvg-chno` is the usual attribute (Dispatcharr / playlist tools). Not checked against a real Dispatcharr here.

## Files
- `models/channel.dart`: `Channel.number` (int?, live only), `Channel.numberFrom` (whole numbers > 0), carried by
  `copyWith` / `toJson` / `fromJson` (the saved live list).
- `services/xtream_api_service.dart` `_buildLiveChannels`: `num`. `services/m3u_parser.dart`: `tvg-chno` (never on
  movies / episodes).
- `services/channel_numbers.dart`:
  - `ChannelNumbers.shown` = the number before a guide row: setting on = the channel's own number, a list with no numbers
    at all counts its rows (so the number shown is the number to type); setting off = the old row count (Channel
    numbers) or nothing. `widestDigits` sizes the number's box (`_ChannelLabel.numberDigits`, only with the setting on).
  - `ChannelNumbers.find(n, shown, all, playlistId)`: the list on screen by its own numbers (or by place when it has
    none), then every visible live channel (`PlaylistManager.visibleChannels(category: 'tv')`: hidden groups, hidden
    channels and Kids limits apply), the playing playlist's first when two playlists use one number.
  - `ChannelNumberKeys`: a `FocusManager` early key handler (like `RemoteButtons`, installed in main.dart): digits /
    numpad digits go to the newest registered `ChannelNumberTarget` that `takesNumbers`; a box at the top right
    (`widgets/channel_number_overlay.dart`, in main.dart's overlay stack) shows the digits and the channel they name;
    2 s after the last digit (or OK, or 6 digits) the target's `playNumbered` runs; "No channel N" for 2 s when nothing
    has it; Back forgets the digits (taken), any other key forgets them and does what it does. Keys pass through while a
    text field has the cursor, while Remote buttons learns or has the key learned, or before the app is ready.
- Targets: `PlayerScreen` (Android full screen, live or its catch-up: `_zapTo`), `DesktopPlayerScreen` (computers,
  iPhone, Apple TV: `_switchTo`), `TvHomeScreen` (Live TV tab, nothing being moved: `_selectChannel` = full screen;
  `zapList` = the group on screen when the channel is in it, else the players fall back to its own group). Not
  Multiview, Home, Sports Trak, Media Hub.
- Setting: Settings > Appearance > Live TV > **Your provider's channel numbers** (`vesper_provider_channel_numbers`, per
  viewer, **off**); Vesper AI `settings` key `provider_channel_numbers`. Turning it on runs
  `PlaylistManager.refreshLiveNumbers`: an Xtream live list saved before (no channel with a number) is fetched again once;
  an M3U list gets its numbers at its next update.

## Limits
- The Siri Remote and Fire TV remotes have no number keys (a computer keyboard or a remote with a keypad).
- The live list view (Guide: Live) shows no numbers, as before; the Timeline guide does.
- Sub-channel numbers ("5.1") are not read.

## Tests
`test/channel_numbers_test.dart` (15: parsing, saved list, find / shown, the key flow incl. the real key path where the
focused widget never sees the digits or the OK), `test/tv_channel_numbers_test.dart` (2: Timeline guide numbers off / on,
typing from the Live TV tab).
