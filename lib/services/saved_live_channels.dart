import 'dart:convert';

import '../models/channel.dart';

class SavedLiveKey {
  const SavedLiveKey(this.stream, this.name, this.group);

  final String stream;

  final String name;

  final String group;

  factory SavedLiveKey.of(Channel c) =>
      SavedLiveKey(streamKeyOf(c), c.sourceName, c.group);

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

  static bool isLineId(String rawId) {
    if (rawId.length < 4 || !rawId.startsWith('ch_')) return false;
    for (var i = 3; i < rawId.length; i++) {
      final u = rawId.codeUnitAt(i);
      if (u < 0x30 || u > 0x39) return false;
    }
    return true;
  }

  static String parkedId(SavedLiveKey k) =>
      'gone:${k.stream}:${SavedLiveChannels._norm(k.name)}';

  static bool isParkedId(String rawId) => rawId.startsWith('gone:');

  static bool isFollowedId(String rawId) =>
      isLineId(rawId) || isParkedId(rawId);

  bool sameName(Channel c) =>
      SavedLiveChannels._norm(c.sourceName) == SavedLiveChannels._norm(name);

  bool sameNameOtherStream(Channel c) {
    if (stream.isEmpty || !sameName(c)) return false;
    final s = streamKeyOf(c);
    return s.isNotEmpty && s != stream;
  }

  bool mayNotBe(Channel c) {
    if (SavedLiveChannels._norm(c.sourceName) ==
        SavedLiveChannels._norm(name)) {
      return false;
    }
    final s = streamKeyOf(c);
    return stream.isEmpty || s.isEmpty || s != stream;
  }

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

  static Set<String> followSet(Set<String> set, Map<String, String> moves) =>
      moves.isEmpty || !set.any(moves.containsKey)
          ? set
          : {for (final id in set) moves[id] ?? id};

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
