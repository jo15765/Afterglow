part of 'vesper_tools.dart';

// `vesper_help`: the manual an AI reads before using a tool in depth. It is
// served by the app, so it always matches what this TV's version can do.
// Keep each topic in step with its tool. English only (it's for the model).

// App Store builds have no V-Musik tool, and never name its service.
const _overviewMusic = kAppStoreBinary
    ? ''
    : '''
- music: V-Musik, the music tab (YouTube Music): search, play songs /
  albums / artists / playlists, pause / next, the queue, likes, the
  viewer's own playlists, including making one ("a 30-song road trip
  playlist like Zach Bryan"), and saving albums / artists to the Library
  (many at once, from a backup too). Read topic "music" first for
  playlists and saving.
''';

/// Topic -> manual text (public for the docs-in-step test).
const vesperHelpTopics = <String, String>{
  'overview': '''
Afterglow TV tools act on the viewer's TV right now.
- search / play / guide / now_playing / player / open / recent / favorites /
  watchlist / sports_today / play_game / show_message: watching.
- groups: list a tab's groups, list one live group's channels with their
  guide (action channels), or hide / show whole groups by words in their
  names (simple, quick).
- my_groups: the viewer's own live groups ("make a Sports group with my
  sports favourites"): create, add / remove channels, delete, order the
  channels in a group, move a group or a channel up / down.
- collections: the Media Hub's rows of tiles (Streaming: Netflix,
  Disney+…): turn one on / off, show it on Home, order them, add / remove
  the add-on catalogs a tile opens, make or rename tiles. Only catalogs the
  add-ons already have (action catalogs lists them).
- hub_rows: hide / show / pin / move / rename the Media Hub tab's rows
  (add-on catalogs, Continue watching…), like Customize Media Hub.
- favorites: also move one favourite or set the whole favourites order.
- game_channel: save which channel a Sports Trak game card plays. Read
  topic "sports" first.
- profiles / parental: viewer profiles, kids profiles and the parental PIN.
  Read topic "profiles" first.
- playlist_editor: finer playlist clean-up (single channels, rules, renames,
  fallbacks), every change undoable. Read topic "playlist_editor" first.
- epg_matching: fill in missing TV guide data: add an XMLTV guide link (or
  another playlist's guide) to a playlist, then link the channels without
  guide data to it; add, remove and reorder a playlist's guides (more
  guides per playlist, loaded in order), every change undoable. Read topic
  "epg_matching" first.
- sources: the player's Sources for the live channel playing (quality
  copies, fallbacks, other playlists, Dispatcharr streams): list / play.
  Add one for good with playlist_editor add_fallback. A fallback's
  playlist ends in "Fallback"; quality is what the source really played
  at when it was measured (stream test, Multiview, full screen), else
  what its name claims.
- network_folder: the shared folder (SMB) for recordings and downloads:
  get / set (tested before saving) / clear; the password is never shown.
$_overviewMusic- settings: read or change the app's settings (playback, startup, look and
  language, guide, tabs, Sports Trak); clear histories (searches and
  channels, Continue Watching, Media Hub, the watch list); update_guide
  reloads the TV guide. action list first: only its keys can be set, with
  set's changes array for several at once (one OK on the TV).
Changes asked by an AI app may need the viewer to press OK on the TV; if
they say no, the tool returns an error saying so. Kids / restricted profiles
cannot change playlists or settings, or clear history.''',
  'playlist_editor': '''
PLAYLIST EDITOR (tool playlist_editor)

What it edits: the TV's editor layer over each playlist (the same one as
Settings > Playlists & sources > Playlist editor on the TV and its phone/PC
page). The provider's playlist is never changed. Live TV channels only (not
movies / shows). Edits are per viewer profile. Not here: a playlist's TV
guides (EPG links, More guides and their order, channel guide links) are
tool epg_matching; moving or copying channels into another group (own or
any playlist's) is tool my_groups.

Always:
1. Look first: action "list" (rules, counts, fallbacks, recent AI changes)
   or "find_channels" (ids you need for single-channel actions).
2. For anything that hides or renames many channels, run it with
   preview: true, tell the viewer the counts and a few examples, then run
   the same call without preview.
3. Every change returns change_id. Tell the viewer it can be undone.

Ids: channel ids look like "playlistId::rawId" (from find_channels). A ref
from the search tool ("l12") also works. "playlist" = playlist name or id;
omitted, bulk actions apply to every enabled playlist.

Actions
- list [playlist]: per playlist: live_channels, hidden_by_editor_now,
  hidden_on_tv (the TV's own Hide channel list, not editable here),
  rules (numbered n), fallbacks, group_renames, hide_lower_copies,
  hide_separators, measured_dead; plus ai_changes (latest 10, with ids).
- find_channels query [only] [playlist]: up to 30 matches with id, name,
  provider_name (when renamed), group (the group the TV lists it in:
  renamed, merged or moved to), provider_group (when that differs),
  moved (true: moved there with my_groups), also_in (groups it was copied
  into), hidden_by (tv / editor / combine_playlists), has_guide, test (last
  stream test: picture and audio, "4K 50fps HEVC · 5.1 E-AC-3"),
  fallbacks. only = hidden | visible | no_guide | dead (query may be empty
  with only).
- hide_no_guide [playlist]: hides visible channels that have no guide data
  right now. A one-time snapshot: channels added later are not hidden.
  Refused while the guide updates or when none is loaded; a playlist whose
  channels all lack guide data is skipped (its guide is not loaded).
- hide_dead [playlist]: hides channels a stream test or real playback
  measured dead in the last 30 days. It does not run tests (the viewer runs
  them from the editor page: they use the provider connection).
- hide_channels channel_ids[]: hides those channels by hand (at most
  2000 per call).
- show_channels channel_ids[]: shows them again, also over rules / copy
  collapsing ("always shown"). Channels hidden on the TV itself
  (hidden_by "tv") are not shown by this; the viewer does that in Settings.
- add_rule rule_type find [replace] [regex] [field] [playlist]: re-applied
  on every content update, so new channels follow it too.
    * hide: hides every channel whose name (field "name", default) or group
      (field "group") contains find.
    * replace: in channel names (field "name", default) or live group
      names (field "group"), every match of find becomes replace ("" deletes
      it). Spaces are tidied after; a name that would become empty keeps the
      provider's name. Hand renames (rename / rename_group) win over rules.
      Groups a rule gives the same name merge into one; a retitled group
      keeps its place, star, colour and hidden state.
  find is case-insensitive, at most 300 characters. regex: true = a
  Dart/JavaScript-style regular expression (unicode, case-insensitive);
  otherwise plain text. A hide rule that would hide every channel of a
  playlist is refused. At most 100 rules per playlist.
- remove_rule rule_index (n from list; needs playlist when several) or
  find (removes rules with exactly that find text, all playlists).
- rename channel_id new_name, or renames: [{channel_id, new_name}] (at
  most 500). Empty new_name = back to the provider's name.
- rename_group group new_name, or renames: [{group, new_name}]: live
  groups, named as the TV shows them (a merged group renames as one) or by
  a provider group's own name. Groups given the same name merge into one.
  Empty = original (a merged group splits back into its provider groups).
  A merged group stays shown when any of its groups was shown.
  A channel already in a group (renamed into it, or moved) can't be moved
  there again with my_groups: check its group in find_channels first.
- add_fallback channel_id fallback_id: when channel_id fails to play, the
  TV tries its fallbacks in order (at most 10), before the automatic copies
  of the same channel. The fallback may be in another playlist.
- remove_fallback channel_id [fallback_id]: one, or all of them.
- set_option option value: hide_lower_copies (keep only the best quality
  copy of a channel visible; the others stay as automatic fallbacks) or
  hide_separators (hide "##### SPORTS #####"-style divider rows).
- undo [change_id]: takes back one AI change (default: the latest). Parts
  the viewer or a later change touched since are left as they are now
  (reported as kept). preview: true works here too.

Examples
- "Hide every channel without EPG": hide_no_guide preview:true, report,
  then hide_no_guide.
- "Remove all CA affixes": find_channels query "CA" to see how they look,
  then add_rule rule_type "replace", regex true, find
  "^\\s*CA\\s*[:|\\-]+\\s*|\\s*[\\[(]\\s*CA\\s*[\\])]|\\s+CA\\s*\$", replace "",
  preview:true first (check rename_examples for false hits such as
  "CANAL+" or "CARTOON"; anchor the pattern so it only hits the affix).
- "Use channel A as fallback for channel B": find_channels for both, ask
  which copy if several match (4K / FHD / HD, other playlists), then
  add_fallback channel_id <B id> fallback_id <A id>.
- "Merge DOCUMENTARY into ENTERTAINMENT": rename_group group "DOCUMENTARY"
  new_name "ENTERTAINMENT" (the names as the TV shows them): one group with
  both groups' channels.
- "Copy the Documentary channels into Entertainment" (both groups stay):
  my_groups action add from_group "DOCUMENTARY" group "ENTERTAINMENT"
  playlist <that playlist> copy true.
- "Remove USA from my group names": groups list to see how they look, then
  add_rule rule_type "replace" field "group" find "USA | " replace ""
  preview:true first (two groups that end up with the same name merge).
- "Hide the French groups": add_rule rule_type "hide" field "group" find
  "FR|" (or the groups tool to hide whole groups once).
- "Undo that": undo.
- "Move all the US groups to the top": the groups tool, action move, tab
  tv, prefix "US" ("US| ESPN", "|US| News", not "USA"); to bottom, or
  before / after a target group; contains for words, group for one name.
  (The playlist_editor tool doesn't order groups.)

groups tool vs playlist_editor: groups hides whole groups once (Settings >
Playlists list); playlist_editor rules keep working on new content and
work on single channels. A new group of hand-picked channels (from any
playlist) is my_groups, not a rename here.''',
  'epg_matching': '''
EPG MATCHING (tool epg_matching)

What it does: fills in TV guide (EPG) data for live channels that have
none. A channel shows the programmes of the guide channel (XMLTV
<channel id>) it is linked to; normally that is the provider's own id,
which is missing or spelled differently on many channels. A link here is
the same as Settings > EPG > channel matching on the TV (per playlist, the
same for every viewer). The provider's playlist is never changed.

Guides: each playlist has its own guide (n 1, "Main guide") and up to five
extra guides ("Extra guide 1".."5", the TV's Settings > EPG > More guides).
An XMLTV link the viewer pastes (EPG providers give one, .xml or .xml.gz)
is added with add_guide, at the end. Links can only point at a channel of
the playlist's guides; link adds another playlist's guide by itself when a
link needs it.

Order = priority: the guides load in status order and a channel the first
guide fills keeps that guide's programmes; a later guide only fills the
channels still empty (no mixing of two schedules on one row). So a better
guide for channels that already have (poor or wrong) data goes above the
guide that fills them now: move_guide. status shows filled = how many
channels each guide gave programmes to in the last update. The playlist's
own guide always loads first; when it is the poor one, link those channels
to the extra guide's ids instead (link).

Typical request: "here is my EPG link, fill in the missing guide on
playlist XYZ":
1. status playlist "XYZ": its guides, live_channels, without_guide.
2. add_guide playlist "XYZ" url "<link>" (the viewer may need to press OK
   on the TV). It waits up to about 30 s for the download. If
   guide_updated is false, call status until guide_updating is false.
   Or from_playlist "ABC" instead of url: borrow playlist ABC's guide(s).
3. suggest playlist "XYZ": counts (without_guide, sure, unsure, no_match)
   and the unsure channels with up to 3 suggestions each (guide_id, name,
   guide, score 0..1, now = what that guide channel airs right now).
4. link playlist "XYZ" sure true preview true -> tell the viewer the count
   and a few examples -> link playlist "XYZ" sure true.
5. Go through the unsure ones (suggest offset/next_offset): pick the
   suggestion that is really the same channel (same network, same region,
   same number: TSN 1 is not TSN 2, ESPN is not ESPN 2 or ESPN+, East is
   not West). Use what you know (FS1 = Fox Sports 1, Nat Geo = National
   Geographic) and find_guide query "<words>" for names the suggestions
   missed. Skip a channel when nothing is really it; a wrong link shows the
   wrong programmes. Then link links [{channel_id, guide_id}, ...] (up to
   3000 per call; preview true first for many).
6. Tell the viewer how many were linked, that the guide reloads in the
   background (a few minutes on a big guide), and that it can be undone.

Actions
- status [playlist]: guide_updating, guide_updated, per playlist: guides
  (n, name, host, channels = how many channels that guide lists; 0 = not
  loaded in this app run yet, filled = channels it gave programmes to in
  the last update), live_channels, without_guide, linked,
  linked_automatically; ai_changes (latest 10, with ids).
- suggest playlist [from_playlist] [group] [query] [show] [offset] [limit]:
  channels shown in Live TV with no guide data now (dividers and dated
  event channels left out). show = unsure (default) | sure | none | all.
  linked_now = the channel's current link (it gives no data now).
  from_playlist adds that playlist's guides and the names of its channels
  that have guide data. Refused while the guide updates.
- find_guide playlist query [from_playlist]: guide channels whose name or
  id has the words (up to 30), with now.
- add_guide playlist (url | from_playlist): adds extra guide(s) and
  updates the guide. At most 15 extra guides per playlist.
- remove_guide playlist guide: removes extra guide n (from status). The
  playlist's own guide (n 1) can't be removed here.
- move_guide playlist guide to [steps]: moves extra guide n to top,
  bottom, up / down (steps) or a position n (2 = right after the own
  guide). The guide reloads with the new order about 20 s later.
- link playlist sure true [group] [query] [from_playlist]: links every sure
  suggestion. link links [{channel_id, guide_id}]: those (guide_id from
  suggest / find_guide of that playlist, or of from_playlist). Channels
  already linked that way are skipped; skipped lists refused ones.
- unlink channel_ids[]: back to the provider's own guide id.
- undo [change_id]: takes back one AI guide change (default: the latest):
  links and the guides it added or removed. Links changed again since are
  kept. preview: true works on every change.
- free_guides playlist [countries] [remove]: free guides by country from
  epgshare01 (a free site, its list read now): 69 countries plus network and
  sports guides (beIN, US local channels...). Without countries: suggested
  (the countries the playlist's groups name, with channels without a guide),
  added, available, room (15 extra guides at most; a country with two files
  takes two), running / last_result. With countries ["UK", "US"] (key or
  name): adds them after the playlist's guides, links the channels without a
  guide that surely match (the rest: suggest / link), and loads them, in
  the background (minutes on a TV box): call free_guides again for
  last_result. remove: true takes them off with the links they made. Use it
  when the viewer has no guide link of their own ("fill my UK channels").

Notes
- A link shows data only after the next guide update (it starts by itself
  about 20 s after the last change).
- channel ids are the same as playlist_editor's ("playlistId::rawId").
- has_guide in playlist_editor find_channels and hide_no_guide use the same
  guide data: link first, hide what is still empty after.''',
  'sports': '''
SPORTS TRAK (tools sports_today, play_game, game_channel)

Sports Trak shows the games of the leagues the viewer added (Sports Trak >
Edit leagues; a league that is not there cannot be asked for). Each card
plays the channel Sports Trak matched to it, or the one the viewer (or you,
with game_channel) picked.

sports_today [league] [team] [day] [state] [no_channel] [page]: games with a
ref ("g4"), start time
(the TV's local time), state, networks (the TV networks the league lists,
e.g. "ESPN", "TNT", "NBA TV", "MSGB") and the matched channel with
matched_by:
- viewer_pick: the viewer chose it. Never replace it unless they ask.
- guide / channel_name: the guide or the channel's name names this game
  (evidence says what it read). Usually right.
- guide_series_guess, name_guess, team_channel_guess, network_guess: only
  the league, a team's channel or a broadcaster matched, not the game. These
  are the ones worth checking.
No channel (no_channel: true) = nothing matched.
Live games come first, then upcoming, then finished. state live / upcoming
(pre) / finished (post) lists only those; no_channel true lists only the games without a
channel; counts gives the day's totals (live, live_without_channel,
upcoming, upcoming_without_channel, finished). 60 games per answer: when
note_more says so, ask page 2, 3... A busy day (NCAA) has more than 60.
Which live games have no channel: sports_today state live no_channel true
(league "NCAA" for one league), then look for each with groups / search
and save the sure ones with game_channel.
Each channel also has quality (8K / 4K / FHD / HD / SD from its name or
group; quality_measured: the TV saw it play in 4K) and the guide's
programme: on_at_game_time for a game that has not started (what that
channel shows at the start time), on_now once it is live. A title there
that names another game means the channel is not this game's.
state is the GAME's: pre (not started), live, post (over).

play_game team [list: true]: every channel Sports Trak found for a team's
game today, best first, without playing when list is true.

groups action channels group "<name>": the live channels of one group with
the guide's now / next (title, day, start, end). Use it for a provider's
event group ("NBA League Pass", "NHL Center Ice", "PPV"). Event channels
are often renamed with the game ("NBA 03: Celtics vs. Knicks @ 7:30 PM
ET"); Sports Trak reads those names, so they are usually matched already.

game_channel picks [{game, channel}] (at most 40, one OK on the TV): saves
the channel for those games, like the viewer's own pick. It lasts about a
week. Rules:
1. Only pick a channel whose name, group or guide (now / next, at the game's
   time) names that game or both teams, or a channel of a network the game
   lists (networks) when the viewer has it.
2. Feeds named only by a number ("NBA LP 07") with no guide say nothing
   about the game: do not guess. Say which games stay unmatched instead.
3. A web search (if you have one) can tell which network shows a game; it
   cannot tell which numbered feed of the viewer's provider carries it.
4. Times in the guide and in sports_today are the TV's local time; channel
   names often say ET.
5. Tell the viewer what you saved and what you could not match.

Example "match every NBA game tonight with League Pass":
sports_today league "NBA" -> groups action channels group "NBA League Pass"
-> for each game without a viewer_pick / guide / channel_name match, find
the feed whose name or guide names both teams -> game_channel with those
picks -> report.''',
  if (!kAppStoreBinary)
    'music': '''
V-MUSIK (tool music)

V-Musik is the app's music tab: songs from YouTube Music, played on this
device (Android and computers, not Apple). Music stops the live channel; a
channel starting pauses the music. Kids profiles get YouTube's Restricted
Mode and no music videos.

search query [kind songs / albums / artists / playlists]: refs "t3" (a
song) and "c2" (an album, an artist or a YouTube Music playlist).
play ref (or query = the best match):
- a song: it plays, then a radio of songs like it;
- an album / a playlist: in order (shuffle: true = random order);
- an artist: their radio (their songs and similar artists');
- ref "liked": the viewer's liked songs; a "p" ref: one of their playlists.
show: true also opens Now playing on the TV.
pause / resume / next / previous. now_playing: the song, playing or paused,
where it is, and the next 10 with refs.
queue refs / songs / query [next: true = right after this song, else at the
end]. like [ref] (default the song playing; liked: false takes it away).

The viewer's own playlists (V-Musik > Library): playlists lists them ("p"
refs) and how many liked songs there are.

create_playlist name count (1-100, default 25) songs artists [only_artists]
[play_now]:
- songs: YOUR picks for what the viewer described (a mood, a decade, a
  genre, "like X"), each "Artist - Title". Pick real, well-known recordings
  and give a few more than count: one that isn't on YouTube Music comes back
  in not_found. Your picks go first, in your order.
- artists: reference artists. After your songs the playlist is filled up to
  count from their top songs and YouTube Music's radio of each (songs like
  theirs, other artists too), one artist after the other. only_artists: true
  = only those artists' own songs ("only Taylor Swift").
- One of the two is enough; both is best: for "a 30-song road trip playlist
  like Zach Bryan and Tyler Childers", pick about 20 songs yourself and pass
  both as artists to fill the rest.
- The same song twice is left out, also as another version of it (a
  remaster, a live or acoustic take, a "feat." or "(Taylor's Version)" one:
  the same title and artist).
- refs: songs from search / now_playing go in too.
The TV may ask the viewer to OK it. Then tell the viewer the playlist's
name, how many songs it got and which of yours weren't found; play_now:
true starts it.

add_to_playlist ref (or name) songs / refs / artists [count]: the same,
added at the end of one of their playlists; songs already in it are left
out; count = how many to add (default: as many as you gave, 10 with only
artists).

Example "make me a chill evening playlist, 20 songs, Norah Jones vibes":
create_playlist name "Chill evening" count 20 songs ["Norah Jones - Don't
Know Why", "Norah Jones - Come Away With Me", "Bon Iver - Holocene", ...]
artists ["Norah Jones"] -> tell the viewer what was made.

Saved albums and artists (V-Musik > Library: the Albums and Artists the
viewer saved):
- save albums / artists / refs: albums are "Artist - Album" (the artist
  makes the match sure: an album is only saved when the title and the
  artist agree), artists are names; each is looked up on YouTube Music.
  Up to 100 names and refs per call: a whole backup goes in a few calls.
  Answer: saved, already_saved (left where they were), not_found (try
  again with the exact names, or search and pass refs).
- unsave: the same, taken out of the Library (looked up in the Library,
  no search).
- saved [kind albums / artists / playlists]: what is saved, newest first,
  with refs (play one; unsave refs).
The TV may ask the viewer to OK each save / unsave call.''',
  'profiles': '''
PROFILES AND PARENTAL CONTROLS (tools profiles, parental)

Each viewer profile has its own favourites, history, hidden groups and
Sports Trak teams. Main always exists and cannot be deleted. A kids profile
(kids: true, fixed when created) sees ONLY the groups allowed to it: a new
kids profile sees nothing until groups are allowed. One parental PIN (4
digits) guards every kids profile.

The PIN: you never see, ask for, say or type it. When it is needed the TV
shows its own PIN pad and the viewer types it there (2 minutes, then it is
cancelled). Never ask the viewer to tell you the PIN. There is no way to
remove the PIN or to turn a kids profile into a normal one.

When the TV asks for the PIN:
- On a kids profile (the one on screen): every change, switching away
  included.
- From any profile: allowing groups to a kids profile, deleting a kids
  profile, changing the PIN.
- Not for: listing, switching INTO a kids profile, blocking groups from a
  parent's profile, creating a normal profile from a parent's.
If the PIN is not entered, the tool says nothing changed: tell the viewer.

profiles
- list: the profiles (kids, main, active) and pin_set.
- switch profile: the TV changes viewer (what plays stops).
- create name [kids]: a kids profile needs a PIN; when none is set the TV
  asks for a new one. Then allow groups to it (parental allow_groups).
- rename profile name.
- delete profile: never Main or the one on screen; always asked on the TV.

parental
- status: pin_set, each kids profile and its allowed groups.
- allow_groups profile contains [tab] [preview]: allows the groups whose
  names hold contains (e.g. "Kids", "Disney", "Cartoon") to that kids
  profile. Run with preview: true first and show the viewer the list: a
  word can catch adult groups ("Adult Cartoons", "XXX Disney" names exist).
  Leave out anything that looks adult.
- block_groups profile contains [tab] [preview]: takes groups back.
- change_pin: the TV asks the current PIN, then a new one twice.

Example "make a profile for Emma that only sees the kids channels":
profiles create name "Emma" kids true -> parental allow_groups profile
"Emma" contains "kids" preview true -> show the list, drop doubtful ones by
using more precise words -> allow_groups without preview (PIN on the TV).''',
};

final _vesperHelpTool = VesperTool(
  name: 'vesper_help',
  description: 'The manual for Afterglow TV\'s tools: what they can do, their '
      'rules and limits, with examples. Topics: "overview", '
      '"playlist_editor", "epg_matching", "sports", "music", "profiles". '
      'Read the topic before playlist_editor, epg_matching, game_channel, '
      'profiles, parental or making music playlists.',
  schema: {
    'type': 'object',
    'properties': {
      'topic': {
        'type': 'string',
        'enum': vesperHelpTopics.keys.toList(),
      },
    },
    'required': ['topic'],
  },
  run: (box, args, caller) async {
    final topic = _str(args, 'topic');
    final text = vesperHelpTopics[topic];
    if (text == null) {
      return {
        'error': 'Unknown topic. Topics: ${vesperHelpTopics.keys.join(', ')}.'
      };
    }
    return {'topic': topic, 'manual': text};
  },
);
