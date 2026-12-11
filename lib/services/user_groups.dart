import 'dart:convert';

import '../models/channel.dart';
import 'saved_live_channels.dart';

class UserGroups {
  List<String> groups = [];
  Map<String, String> moves = {};
  Map<String, List<String>> order = {};

  Map<String, String> pmoves = {};

  Map<String, List<String>> copies = {};

  Map<String, List<String>> porder = {};

  void load(String? json) {
    groups = [];
    moves = {};
    order = {};
    pmoves = {};
    copies = {};
    porder = {};
    if (json == null || json.isEmpty) return;
    try {
      final d = jsonDecode(json) as Map<String, dynamic>;
      groups = [
        for (final g in (d['groups'] as List? ?? const [])) g as String
      ];
      moves = {
        for (final e in ((d['moves'] as Map?) ?? const {}).entries)
          e.key as String: e.value as String,
      };
      order = {
        for (final e in ((d['order'] as Map?) ?? const {}).entries)
          e.key as String: [for (final id in e.value as List) id as String],
      };
      pmoves = {
        for (final e in ((d['pmoves'] as Map?) ?? const {}).entries)
          if (GroupRef.decode(e.value) != null)
            e.key as String: e.value as String,
      };
      for (final e in ((d['copies'] as Map?) ?? const {}).entries) {
        final refs = [
          for (final r in e.value as List)
            if (GroupRef.decode(r) != null) r as String
        ];
        if (refs.isNotEmpty) copies[e.key as String] = refs;
      }
      porder = {
        for (final e in ((d['porder'] as Map?) ?? const {}).entries)
          if (GroupRef.decode(e.key) != null)
            e.key as String: [for (final id in e.value as List) id as String],
      };
    } catch (_) {
      groups = [];
      moves = {};
      order = {};
      pmoves = {};
      copies = {};
      porder = {};
    }
  }

  String toJson() => jsonEncode({
        'groups': groups,
        'moves': moves,
        'order': order,
        if (pmoves.isNotEmpty) 'pmoves': pmoves,
        if (copies.isNotEmpty) 'copies': copies,
        if (porder.isNotEmpty) 'porder': porder,
      });

  bool contains(String title) => groups.contains(title);

  String? groupOf(String channelId) => moves[channelId];

  String create(String name, {Set<String> taken = const {}}) {
    var title = name;
    for (var n = 2; groups.contains(title) || taken.contains(title); n++) {
      title = '$name $n';
    }
    groups = [title, ...groups];
    return title;
  }

  void move(String channelId, String? title) {
    final from = moves[channelId];
    if (from != null) order[from]?.remove(channelId);
    pmoves.remove(channelId);
    if (title == null) {
      moves.remove(channelId);
      return;
    }
    if (!groups.contains(title)) groups = [title, ...groups];
    moves[channelId] = title;

    removeCopy(channelId, GroupRef.own(title));
  }

  void delete(String title) {
    groups = [...groups]..remove(title);
    moves.removeWhere((_, g) => g == title);
    order.remove(title);
    final gone = GroupRef.own(title);
    for (final id in copies.keys.toList()) {
      removeCopy(id, gone);
    }
  }

  void rename(String from, String to) {
    final at = groups.indexOf(from);
    if (at < 0 || from == to) return;
    groups = [...groups]..[at] = to;
    moves.updateAll((_, g) => g == from ? to : g);
    if (order.remove(from) case final ids?) order[to] = ids;
    renameRef(GroupRef.own(from), GroupRef.own(to));
  }

  void renameRef(GroupRef from, GroupRef to) {
    final a = from.encode(), b = to.encode();
    if (a == b) return;
    pmoves.updateAll((_, r) => r == a ? b : r);
    for (final refs in copies.values) {
      final at = refs.indexOf(a);
      if (at < 0) continue;
      if (refs.contains(b)) {
        refs.removeAt(at);
      } else {
        refs[at] = b;
      }
    }
    if (porder.remove(a) case final ids?) porder.putIfAbsent(b, () => ids);
  }

  GroupRef? providerMoveOf(String channelId) =>
      GroupRef.decode(pmoves[channelId]);

  List<GroupRef> copiesOf(String channelId) => [
        for (final r in copies[channelId] ?? const <String>[])
          if (GroupRef.decode(r) case final g?) g
      ];

  bool get hasPlacements => pmoves.isNotEmpty || copies.isNotEmpty;

  List<String> idsInto(GroupRef ref) {
    final enc = ref.encode();
    return [
      for (final e in pmoves.entries)
        if (e.value == enc) e.key,
      for (final e in copies.entries)
        if (e.value.contains(enc)) e.key,
    ];
  }

  bool ordersHere(GroupRef ref) =>
      porder.containsKey(ref.encode()) || idsInto(ref).isNotEmpty;

  Set<String> get placedIds => {...pmoves.keys, ...copies.keys};

  void moveToProvider(String channelId, GroupRef dest) {
    final from = moves.remove(channelId);
    if (from != null) order[from]?.remove(channelId);
    pmoves[channelId] = dest.encode();
    removeCopy(channelId, dest);
  }

  void addCopy(String channelId, GroupRef dest) {
    final list = copies[channelId] ??= [];
    final enc = dest.encode();
    if (!list.contains(enc)) list.add(enc);
  }

  void removeCopy(String channelId, GroupRef dest) {
    final list = copies[channelId];
    if (list == null) return;
    list.remove(dest.encode());
    if (list.isEmpty) copies.remove(channelId);
  }

  void clearPlacement(String channelId) {
    move(channelId, null);
    copies.remove(channelId);
  }

  Set<String> get channelIds => {...moves.keys, ...pmoves.keys, ...copies.keys};

  void renameId(String from, String to) {
    if (moves.remove(from) case final g?) moves.putIfAbsent(to, () => g);
    if (pmoves.remove(from) case final r?) pmoves.putIfAbsent(to, () => r);
    if (copies.remove(from) case final refs?) {
      final list = copies[to] ??= [];
      for (final r in refs) {
        if (!list.contains(r)) list.add(r);
      }
    }
    for (final ids in [...order.values, ...porder.values]) {
      final at = ids.indexOf(from);
      if (at < 0) continue;
      if (ids.contains(to)) {
        ids.removeAt(at);
      } else {
        ids[at] = to;
      }
    }
  }

  void renameIds(Map<String, String> ids) {
    if (ids.isEmpty) return;
    moves = SavedLiveChannels.followKeys(moves, ids);
    pmoves = SavedLiveChannels.followKeys(pmoves, ids);
    if (copies.keys.any(ids.containsKey)) {
      final out = <String, List<String>>{
        for (final e in copies.entries)
          if (!ids.containsKey(e.key)) e.key: e.value,
      };
      for (final e in copies.entries) {
        final to = ids[e.key];
        if (to == null) continue;
        final list = out[to] = [...?out[to]];
        for (final r in e.value) {
          if (!list.contains(r)) list.add(r);
        }
      }
      copies = out;
    }
    for (final orders in [order, porder]) {
      for (final e in orders.entries.toList()) {
        final next = SavedLiveChannels.followList(e.value, ids);
        if (!identical(next, e.value)) orders[e.key] = next;
      }
    }
  }

  int? moveGroup(String title, int delta) {
    final from = groups.indexOf(title);
    if (from < 0) return null;
    final to = (from + delta).clamp(0, groups.length - 1);
    groups = [...groups]
      ..removeAt(from)
      ..insert(to, title);
    return to;
  }

  List<Channel> ordered(String title, List<Channel> channels) =>
      _inOrder(order[title], channels);

  List<Channel> orderedIn(GroupRef ref, List<Channel> channels) =>
      _inOrder(porder[ref.encode()], channels);

  static List<Channel> _inOrder(List<String>? ids, List<Channel> channels) {
    if (ids == null || ids.isEmpty) return channels;
    final byId = {for (final c in channels) c.id: c};
    return [
      for (final id in ids)
        if (byId.remove(id) case final c?) c,
      ...channels.where((c) => byId.containsKey(c.id)),
    ];
  }

  int? moveChannel(
          String title, String channelId, int delta, List<Channel> shown) =>
      _move(shown, channelId, delta, (ids) => order[title] = ids);

  int? moveChannelIn(
          GroupRef ref, String channelId, int delta, List<Channel> shown) =>
      _move(shown, channelId, delta, (ids) => porder[ref.encode()] = ids);

  static int? _move(List<Channel> shown, String channelId, int delta,
      void Function(List<String>) save) {
    final ids = [for (final c in shown) c.id];
    final from = ids.indexOf(channelId);
    if (from < 0) return null;
    final to = (from + delta).clamp(0, ids.length - 1);
    ids
      ..removeAt(from)
      ..insert(to, channelId);
    save(ids);
    return to;
  }
}

class GroupRef {
  const GroupRef.own(this.title) : playlistId = null;
  const GroupRef.provider(String this.playlistId, this.title);

  final String? playlistId;
  final String title;

  bool get isOwn => playlistId == null;

  String encode() => isOwn ? 'o:$title' : 'p:$playlistId\u0000$title';

  static GroupRef? decode(Object? raw) {
    if (raw is! String || raw.length < 3) return null;
    if (raw.startsWith('o:')) return GroupRef.own(raw.substring(2));
    if (raw.startsWith('p:')) {
      final at = raw.indexOf('\u0000');
      if (at < 3 || at == raw.length - 1) return null;
      return GroupRef.provider(raw.substring(2, at), raw.substring(at + 1));
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is GroupRef &&
      other.playlistId == playlistId &&
      other.title == title;

  @override
  int get hashCode => Object.hash(playlistId, title);
}
