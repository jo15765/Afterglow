// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import 'playlist_user_agent.dart';
import '../widgets/top_notice_overlay.dart';

class ConnectionAccount {
  const ConnectionAccount({
    required this.key,
    required this.name,
    this.max,
    this.unlimited = false,
    this.status,
  });

  final String key;

  final String name;

  final int? max;

  final bool unlimited;

  final Future<({int? max, int? active})> Function()? status;

  bool get limited => status != null && !unlimited && (max ?? 0) > 0;
}

class _Seen {
  _Seen(this.active, this.max, this.mine, this.at);
  final int active;
  final int? max;
  final int mine;
  final DateTime at;
}

class ConnectionCheck {
  ConnectionCheck._();
  static final instance = ConnectionCheck._();

  bool Function() enabled = () => false;

  ConnectionAccount? Function(String playlistId) accountOf = (_) => null;

  List<Channel> Function(Channel channel) copiesOf = (_) => const [];

  Map<String, int> Function() myStreams = () => const {};

  bool Function(Channel channel) serverInMiddle = (_) => false;

  Duration timeout = const Duration(milliseconds: 300);
  static const cacheFor = Duration(seconds: 15);

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  final Map<String, _Seen> _seen = {};

  final Map<String, Future<({int active, int? max})?>> _asking = {};

  @visibleForTesting
  void reset() {
    _seen.clear();
    _asking.clear();
  }

  Future<Channel?> pick(Channel channel, {String? replacingPlaylist}) async {
    if (!enabled()) return null;
    if (!channel.isLive || channel.transientPlayback || channel.url.isEmpty) {
      return null;
    }
    final account = accountOf(channel.playlistId);
    if (account == null || !account.limited || serverInMiddle(channel)) {
      return null;
    }
    final copies = [
      for (final c in copiesOf(channel))
        if (accountOf(c.playlistId)?.key != account.key) c
    ];
    if (copies.isEmpty) return null;
    final watch = Stopwatch()..start();
    final room = await _room(account, replacingPlaylist);
    if (room == null) {
      debugPrint('ConnectionCheck: ${account.name} didn\'t answer in '
          '${watch.elapsedMilliseconds} ms: "${channel.name}" opens as usual');
      return null;
    }
    if (room.free > 0) {
      debugPrint('ConnectionCheck: ${account.name} ${room.text}: room for '
          '"${channel.name}" (${watch.elapsedMilliseconds} ms)');
      return null;
    }

    Channel? unknown;
    String? unknownName;
    for (final copy in copies) {
      final other = accountOf(copy.playlistId);
      if (other == null) continue;
      if (!other.limited || serverInMiddle(copy)) {
        if (other.unlimited && !serverInMiddle(copy)) {
          return _use(channel, copy, account, other.name, room, watch);
        }
        unknown ??= copy;
        unknownName ??= other.name;
        continue;
      }
      final otherRoom = await _room(other, replacingPlaylist);
      if (otherRoom != null && otherRoom.free > 0) {
        return _use(channel, copy, account, other.name, room, watch);
      }
    }
    if (unknown != null) {
      return _use(channel, unknown, account, unknownName!, room, watch);
    }
    debugPrint('ConnectionCheck: ${account.name} ${room.text} and no other '
        'playlist has room for "${channel.name}": opens as usual');
    return null;
  }

  Channel _use(Channel channel, Channel copy, ConnectionAccount full,
      String otherName, _Room room, Stopwatch watch) {
    debugPrint('ConnectionCheck: ${full.name} ${room.text}: "${channel.name}" '
        'plays from $otherName (${copy.name}, ${watch.elapsedMilliseconds} '
        'ms)');
    TopNotice.show(
        tr('{full} is full ({active} of {max} in use): playing from {other}', {
      'full': full.name,
      'active': room.active,
      'max': room.max,
      'other': otherName,
    }));

    return channel.copyWith(
        url: copy.url,
        httpHeaders: PlaylistUserAgent.instance.channelHeaders(copy));
  }

  int _mine(ConnectionAccount account) {
    var n = 0;
    for (final e in myStreams().entries) {
      if (accountOf(e.key)?.key == account.key) n += e.value;
    }
    return n;
  }

  Future<_Room?> _room(ConnectionAccount account, String? replacing) async {
    final mine = _mine(account);
    var seen = _seen[account.key];
    if (seen == null || now().difference(seen.at) > cacheFor) {
      final ask = account.status;
      if (ask == null) return null;
      try {
        final s = await ask().timeout(timeout);
        final active = s.active;
        if (active == null) return null;
        seen = _Seen(active, s.max, mine, now());
        _seen[account.key] = seen;
        _logAnswer(account, seen);
      } catch (_) {
        return null;
      }
    }
    final max = (seen.max ?? account.max) ?? 0;
    if (seen.max == 0) {
      return _Room(free: 1 << 20, active: seen.active, max: 0);
    }

    final others = (seen.active - seen.mine).clamp(0, 1 << 20);
    final leaving =
        replacing != null && accountOf(replacing)?.key == account.key ? 1 : 0;
    final usedHere = (mine - leaving).clamp(0, 1 << 20);
    return _Room(
        free: max - others - usedHere, active: others + usedHere, max: max);
  }

  Future<({int active, int? max})?> inUse(String playlistId,
      {Duration timeout = const Duration(seconds: 4)}) async {
    final account = accountOf(playlistId);
    final ask = account?.status;
    if (account == null || ask == null) return null;
    final seen = _seen[account.key];
    if (seen != null && now().difference(seen.at) <= cacheFor) {
      return _counted(account, seen);
    }
    final key = account.key;
    final asking = _asking[key];
    if (asking != null) return asking;
    Future<({int active, int? max})?> run() async {
      try {
        final s = await ask().timeout(timeout);
        final active = s.active;
        if (active == null) return null;
        final seen = _Seen(active, s.max, _mine(account), now());
        _seen[key] = seen;
        _logAnswer(account, seen);
        return _counted(account, seen);
      } catch (_) {
        return null;
      }
    }

    final future = run();
    _asking[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_asking[key], future)) _asking.remove(key);
    }
  }

  ({int active, int? max}) _counted(ConnectionAccount account, _Seen seen) {
    final others = (seen.active - seen.mine).clamp(0, 1 << 20);
    return (active: others + _mine(account), max: seen.max ?? account.max);
  }

  void _logAnswer(ConnectionAccount account, _Seen seen) {
    final max = seen.max ?? account.max;
    debugPrint('ConnectionCheck: ${account.name} answered ${seen.active} of '
        '${max == null || max == 0 ? 'no limit' : max} in use (this device: '
        '${seen.mine}: ${_mineText()})');
  }

  String _mineText() {
    final m = myStreams();
    if (m.isEmpty) return 'none';
    return [
      for (final e in m.entries)
        '${accountOf(e.key)?.name ?? e.key} x${e.value}',
    ].join(', ');
  }
}

class _Room {
  const _Room({required this.free, required this.active, required this.max});
  final int free;
  final int active;
  final int max;

  String get text => '$active of $max in use';
}
