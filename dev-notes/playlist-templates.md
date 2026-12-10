# Playlist templates: carry a customized playlist to another one (idea, 2026-12-04, not started)

Owner: a user customized a playlist with the playlist editor and wants to move to Tuliprox "so they don't have to
start over again and keep the format they have now in vesper". Two routes came up; the owner keeps both for later
("Not yet keep it in dev notes").

## A. Save as template / Apply template (in VesperTV, any server)
Owner's idea: the user adds the Tuliprox playlist (the same lineup as the original) and applies a template saved
from the original. Works on any Tuliprox version, Dispatcharr, a new account on the same provider, M3U <-> Xtream.

**What a template carries** (everything stored per playlist, with channel ids made portable):
- Editor layer `PlaylistEdits` (services/playlist_edits.dart, keyed by `Channel.rawId`): channel `names`, `logos`,
  `hidden` / `shown`, `fallbacks` (backup links), `rules` (`EditRule`), `groupNames` (renames, merges),
  `hideLowerCopies`, `hideSeparators`. Not `probes` (measured per stream, redo).
- TV side (storage_service.dart): hidden groups `getHiddenGroups(pl)` (titles), hidden channels
  `getHiddenChannels(pl)` (ids), group order `getGroupOrder(pl, type)` (titles, per tab), channel order
  `getChannelOrder(pl)` (title -> ids), group colours / styles `getGroupColors(scope)`, starred groups, per-tab hidden
  groups `getHiddenPlaylistGroups`.
- Own groups `UserGroups` (`nox_my_groups`: `moves`, `pmoves`, `copies`, `porder` with `GroupRef` `p:<playlist>\0<title>`):
  only the refs and ids of this playlist.
- Favourites (`nox_favorites`) and guide links (manual EPG overrides) of its channels; maybe watch history.

**Channel identity**: Xtream live `rawId` = `epg_channel_id`, else `xt_live_<stream_id>`
(xtream_api_service.dart `_buildLiveChannels`); M3U = `tvg-id`, else `ch_<n>` (m3u_parser.dart); duplicates get a
suffix from `Channel.withUniqueIds` (list order). Tuliprox passes the guide ids through (unless its target clears
invalid EPG ids or a mapper changes them), so most channels keep the same `rawId`; the others renumber. Template keys
per channel: rawId, provider group title, name, occurrence of that name in the group, guide id. Match in order:
(1) same rawId and name, (2) same group + name + occurrence, (3) same name + occurrence anywhere; else unmatched.

**Flow**: Playlist Manager > a playlist > **Save as template** (per viewer, synced like the other lists); on another
playlist **Apply template...**: preview "1,236 of 1,250 channels matched" + the unmatched list (group / name), then
write everything under the new playlist's ids (replace its own edits, or merge). The user turns the old playlist off.
Same id-remap idea as sync's `matchSyncPlaylists` / sync_merge.dart (which maps playlist ids, not channel ids).

**Limits**: what the server renamed / regrouped doesn't match by itself (the preview says which); the layout stays in
VesperTV (other apps on that Tuliprox don't see it).

## B. Write the edits into Tuliprox as its playlist overrides
Tuliprox's "manual item overrides" (euzu/tuliprox docs/src/configuration/playlist-overrides.md; in the changelog's
Unreleased section after 3.3.0 = develop builds only, 2026-12-04):
- Override files `overrides/input/<input>.yml` / `overrides/target/<target>.yml` (`schema_version: 1`, sections
  `live` / `vod` / `series`, keyed by the provider stream id; M3U `urlhash-v1:<blake3>`). Fields: name, title, group,
  logo; live: logo_small, epg_channel_id, chno, parent_code, audio_track, time_shift, rec. No hide, no position.
- REST (JWT from `POST /auth/token`): `GET /api/v1/playlist/items?fields=override_id`, `POST /api/v1/playlist/overrides`
  (`scope`, `name`, `base_revision`, `patches[{input, kind, id, patch{field: {op: set|clear|reset}}}]`, 409 on a stale
  revision), `GET/PUT /api/v1/playlist/group_order` (writes the target's first group sort rule in source.yml),
  `POST /api/v1/playlist/update` applies.
- Mapping: renames / logos / guide links / numbers -> fields; moves, copies, merges, own groups -> `group`; group
  order -> group_order; hidden -> a "Hidden" group + one target filter line; channel order -> a `channel` sort rule
  with a `sequence` of exact titles.
- (1) "Send to Tuliprox" with the admin login VesperTV already has (Settings > Tuliprox; needs playlist.write +
  source.write); (2) the same as downloadable files from the phone editor. Fallback for 3.3.0: an M3U export (a frozen
  copy: no new channels, no catch-up / movie info, logins in the links).
- Owner, 2026-12-04: "I like the idea of 1 and 2 I'll ask Uzu before we build". Questions for Uzu: `hidden: true` in
  overrides, a position for channel order, release timing, bulk saves, override id = Xtream `stream_id`.
