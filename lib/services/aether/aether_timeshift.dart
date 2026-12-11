// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:media_kit/media_kit.dart';

import '../desktop_timeshift.dart';
import 'aether_player.dart';

class AetherTimeshiftMpv implements TimeshiftMpv {
  AetherTimeshiftMpv(this.player);

  final Player player;
  final Map<String, String> _values = {};

  AetherPlayer? get _aether {
    final p = player.platform;
    return p is AetherPlayer ? p : null;
  }

  @override
  Future<String> get(String name) async {
    if (name == 'demuxer-cache-state') {
      return cacheState(_aether?.liveRange.value);
    }
    return _values[name] ?? '';
  }

  @override
  Future<void> set(String name, String value) async => _values[name] = value;

  @override
  Future<void> seek(Duration to) => player.seek(to);

  @override
  Future<void> play() => player.play();

  @override
  Duration get position => player.state.position;

  @override
  bool get playing => player.state.playing;

  @override
  Stream<PlayerLog> get logs => player.stream.log;

  static String cacheState(AetherLiveRange? range) {
    final start = range?.start, end = range?.end;
    if (range == null || start == null || end == null || end < start) {
      return '{}';
    }
    double s(Duration d) => d.inMicroseconds / 1e6;
    final edge = range.edge;
    return jsonEncode({
      'seekable-ranges': [
        {'start': s(start), 'end': s(end)}
      ],
      'cache-end': s(edge != null && edge > end ? edge : end),
    });
  }
}
