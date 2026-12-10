import 'dart:convert';

import '../models/channel.dart';

/// Live channels the viewer saved (Favourites, own groups) are kept by
/// [Channel.id], and a live channel's id is the provider's EPG id
/// (`epg_channel_id` / `tvg-id`), else `xt_live_<stream id>` or an M3U
/// line's position (`ch_<n>`), plus a `#<stream id>` when copies share an
/// EPG id ([Channel.withUniqueIds]). A provider changes all of these: a
/// channel that gets an EPG id, loses one or gains a copy, an M3U line
/// added above it. The saved id then matched nothing and the channel
/// quietly left Favourites: Discord (Kal-el23, 2026-11-16) lost their
/// favourite channels after every update and re-added them by hand.
///
/// So each saved channel's identity ([SavedLiveKey]: stream, name, group)
/// is kept beside its id, and after a live list load a saved id the list
/// no longer has is looked up by it ([rescue]). Nothing is dropped when no
/// match is found: the provider may bring the channel back. An M3U line id
/// still in the list can name another channel ([SavedLiveKey.isLineId]):
/// it is looked up the same way (MattTheTekie, 2026-12-06).
class SavedLiveKey {
  const SavedLiveKey(this.stream, this.name, this.group);

  /// [streamKeyOf]; empty = none.
  final String stream;

  /// The provider's name ([Channel.sourceName], not an editor rename).
  final String name;

  /// The provider's group.
  final String group;

  factory SavedLiveKey.of(Channel c) =>
      SavedLiveKey(streamKeyOf(c), c.sourceName, c.group);

  /// The stream behind a channel: the Xtream stream id, else the link's
  /// file name without its extension (`.../123.ts` -> `123`, which an M3U
  /// from an Xtream panel has too). A file name without a digit
  /// (`index.m3u8`, `playlist.m3u8`) names no channel: none. Plain string
  /// steps, no Uri / RegExp: [SavedLiveChannels.rescue] runs it on every
  /// channel of a list (350k on one user's M3U).
  static String streamKeyOf(Channel c) {
    final id = c.streamId;
    if (id != null && id.isNotEmpty) return id;
    final url = c.url;
    var end = url.length;
    final query = url.indexOf('?');
    if (query >= 0) end = query;
    final hash = url.indexOf('#');
    if (hash >= 0 && hash < end) end = hash;
    if (end == 0) return '';
    final start = url.lastIndexOf('/', end - 1) + 1;
    final dot = url.lastIndexOf('.', end - 1);
    if (dot > start) end = dot;
    for (var i = start; i < end; i++) {
      final u = url.codeUnitAt(i);
      if (u >= 0x30 && u <= 0x39) return url.substring(start, end);
    }
    return '';
  }

  /// An M3U line's id ([Channel.rawId] `ch_<n>`: the line's place among the
  /// file's entries, for a line without a tvg-id). The one id another
  /// channel takes over: a line added or removed above hands it to the
  /// channel one line up or down. MattTheTekie (Discord, 2026-12-06,
  /// LOG-5KKYAS) sorted his Japanese group A-Z; the provider's next file
  /// moved its lines and the saved order landed on other channels.
  static bool isLineId(String rawId) {
    if (rawId.length < 4 || !rawId.startsWith('ch_')) return false;
    for (var i = 3; i < rawId.length; i++) {
      final u = rawId.codeUnitAt(i);
      if (u < 0x30 || u > 0x39) return false;
    }
    return true;
  }

  /// Where what was saved on a line waits when its channel is gone and
  /// another one took the line (`PlaylistManager._checkSavedLive`): an id
  /// no channel has, followed like a line id and found again when the
  /// channel is back.
  static String parkedId(SavedLiveKey k) =>
      'gone:${k.stream}:${SavedLiveChannels._norm(k.name)}';

  static bool isParkedId(String rawId) => rawId.startsWith('gone:');

  /// A rawId whose saved state must follow its channel: a line id or a
  /// parked one.
  static bool isFollowedId(String rawId) =>
      isLineId(rawId) || isParkedId(rawId);

  /// [c] has this key's name.
  bool sameName(Channel c) =>
      SavedLiveChannels._norm(c.sourceName) == SavedLiveChannels._norm(name);

  /// [c] has this key's name but another stream (both known): the same
  /// channel renumbered, or a same-named copy that moved onto the line.
  bool sameNameOtherStream(Channel c) {
    if (stream.isEmpty || !sameName(c)) return false;
    final s = streamKeyOf(c);
    return s.isNotEmpty && s != stream;
  }

  /// [c] may be another channel than the one this key names: another name,
  /// and no stream both share to say it is the same channel renamed.
  bool mayNotBe(Channel c) {
    if (SavedLiveChannels._norm(c.sourceName) ==
        SavedLiveChannels._norm(name)) {
      return false;
    }
    final s = streamKeyOf(c);
    return stream.isEmpty || s.isEmpty || s != stream;
  }

  /// [c] is surely another channel: another name and another stream.
  bool clearlyNot(Channel c) {
    if (stream.isEmpty) return false;
    final s = streamKeyOf(c);
    return s.isNotEmpty &&
        s != stream &&
        SavedLiveChannels._norm(c.sourceName) != SavedLiveChannels._norm(name);
  }

  @override
  bool operator ==(Object other) =>
      other is SavedLiveKey &&
      other.stream == stream &&
      other.name == name &&
      other.group == group;

  @override
  int get hashCode => Object.hash(stream, name, group);
}

class SavedLiveChannels {
  /// `{Channel.id: [stream, name, group]}`.
  static Map<String, SavedLiveKey> decode(String? json) {
    if (json == null || json.isEmpty) return {};
    try {
      final d = jsonDecode(json) as Map<String, dynamic>;
      return {
        for (final e in d.entries)
          if (e.value case [String s, String n, String g])
            e.key: SavedLiveKey(s, n, g),
      };
    } catch (_) {
      return {};
    }
  }

  static String encode(Map<String, SavedLiveKey> keys) => jsonEncode({
        for (final e in keys.entries)
          e.key: [e.value.stream, e.value.name, e.value.group],
      });

  static String _norm(String name) => name.trim().toLowerCase();

  /// [list] with the ids in [moves] replaced, all at once (two ids trading
  /// places both land right); an id moved onto one the list still has
  /// unmoved keeps that one's place. The same list when nothing moves.
  static List<String> followList(List<String> list, Map<String, String> moves) {
    if (moves.isEmpty || !list.any(moves.containsKey)) return list;
    final staying = {
      for (final id in list)
        if (!moves.containsKey(id)) id
    };
    final seen = <String>{};
    final out = <String>[];
    for (final id in list) {
      final to = moves[id];
      if (to == null) {
        if (seen.add(id)) out.add(id);
      } else if (!staying.contains(to) && seen.add(to)) {
        out.add(to);
      }
    }
    return out;
  }

  /// [map] with its keys in [moves] replaced, all at once; a key moved onto
  /// one the map still has unmoved leaves that one's value. The same map
  /// when nothing moves.
  static Map<String, V> followKeys<V>(
      Map<String, V> map, Map<String, String> moves) {
    if (moves.isEmpty || !map.keys.any(moves.containsKey)) return map;
    final out = <String, V>{
      for (final e in map.entries)
        if (!moves.containsKey(e.key)) e.key: e.value,
    };
    for (final e in map.entries) {
      final to = moves[e.key];
      if (to != null) out.putIfAbsent(to, () => e.value);
    }
    return out;
  }

  /// [set] with the ids in [moves] replaced. The same set when nothing
  /// moves.
  static Set<String> followSet(Set<String> set, Map<String, String> moves) =>
      moves.isEmpty || !set.any(moves.containsKey)
          ? set
          : {for (final id in set) moves[id] ?? id};

  /// Saved ids [live] (one playlist's live channels) no longer has, matched
  /// to the channel that took their place: old id -> that channel. Tried in
  /// turn, each only when it points at exactly one channel:
  /// 1. the same stream with the same name or group (a stream id alone could
  ///    be another channel after the provider renumbered them);
  /// 2. the same name in the same group;
  /// 3. the same name, when the saved group is gone from the list (renamed).
  /// Two saved ids never take the same channel. [missing] maps each missing
  /// id to its saved identity.
  static Map<String, Channel> rescue(
      Map<String, SavedLiveKey> missing, Iterable<Channel> live) {
    if (missing.isEmpty) return const {};
    final streams = {
      for (final k in missing.values)
        if (k.stream.isNotEmpty) k.stream
    };
    final names = {for (final k in missing.values) _norm(k.name)};
    final groups = {for (final k in missing.values) k.group};
    final byStream = <String, List<Channel>>{};
    final byName = <String, List<Channel>>{};
    final groupsHere = <String>{};
    for (final c in live) {
      if (groups.contains(c.group)) groupsHere.add(c.group);
      final stream = streams.isEmpty ? '' : SavedLiveKey.streamKeyOf(c);
      if (stream.isNotEmpty && streams.contains(stream)) {
        (byStream[stream] ??= []).add(c);
      }
      final name = _norm(c.sourceName);
      if (names.contains(name)) (byName[name] ??= []).add(c);
    }
    Channel? only(Iterable<Channel> list) =>
        list.length == 1 ? list.first : null;
    final found = <String, Channel>{};
    final taken = <String, int>{};
    for (final e in missing.entries) {
      final k = e.value;
      final name = _norm(k.name);
      final sameName = byName[name] ?? const <Channel>[];
      final inGroup = sameName.where((c) => c.group == k.group);
      final c = only(k.stream.isEmpty
              ? const <Channel>[]
              : (byStream[k.stream] ?? const <Channel>[]).where(
                  (c) => _norm(c.sourceName) == name || c.group == k.group)) ??
          only(inGroup) ??
          (inGroup.isEmpty && !groupsHere.contains(k.group)
              ? only(sameName)
              : null);
      if (c == null) continue;
      found[e.key] = c;
      taken[c.id] = (taken[c.id] ?? 0) + 1;
    }
    found.removeWhere((_, c) => taken[c.id]! > 1);
    return found;
  }
}
