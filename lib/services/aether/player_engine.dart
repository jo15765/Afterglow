// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../models/channel.dart';
import '../../utils/desktop_platform.dart' show isAppleTv, isIosTarget;
import 'aether_player.dart';

enum PlayerEngineChoice {

  automatic('auto'),

  aether('aether'),

  mpv('mpv');

  const PlayerEngineChoice(this.id);
  final String id;

  static PlayerEngineChoice parse(String? id) =>
      values.firstWhere((c) => c.id == id,
          orElse: () => PlayerEngineChoice.automatic);
}

class PlayerEngine {
  PlayerEngine._();

  static bool _available = false;
  static String _why = 'not checked';
  static String _version = '';
  static Future<void>? _checking;

  static bool get aetherAvailable => _available;

  static String get aetherWhy => _why;

  static String get aetherVersion => _version;

  static PlayerEngineChoice choice = PlayerEngineChoice.automatic;

  static Future<void> check() => _checking ??= _check();

  static Future<void> _check() async {
    if (!(isAppleTv || isIosTarget)) {
      _why = 'not an iPhone, iPad or Apple TV';
      return;
    }
    try {
      final answer = await AetherChannel.invoke('available', const {});
      final map = answer is Map ? answer : const {};
      _available = map['ok'] == true;
      _why = '${map['why'] ?? 'no answer'}';
      _version = '${map['version'] ?? ''}';
      debugPrint('PlayerEngine: AetherEngine '
          '${_available ? 'ready ($_version)' : 'not used ($_why)'} on '
          '${isAppleTv ? 'tvOS' : 'iOS'} ${map['os'] ?? '?'} · choice '
          '${choice.id}');
    } catch (e) {
      _available = false;
      _why = 'plugin missing ($e)';
      debugPrint('PlayerEngine: AetherEngine not used ($_why)');
    }
  }

  @visibleForTesting
  static void debugSet({required bool available, String why = 'test'}) {
    _available = available;
    _why = why;
    _checking = Future.value();
  }

  @visibleForTesting
  static void debugReset() {
    _available = false;
    _why = 'not checked';
    _version = '';
    _checking = null;
    choice = PlayerEngineChoice.automatic;
    _failedHere.clear();
  }

  static final Set<String> _failedHere = {};

  static bool useAetherFor(Channel channel) {
    if (!_available || choice == PlayerEngineChoice.mpv) return false;
    if (choice == PlayerEngineChoice.automatic &&
        _failedHere.contains(_key(channel))) {
      return false;
    }
    return true;
  }

  static bool shouldFallBack(AetherFailure failure) =>
      choice == PlayerEngineChoice.automatic && !failure.providerRefused;

  static void noteFailed(Channel channel) => _failedHere.add(_key(channel));

  static String _key(Channel channel) => channel.url;

  static Player? newAetherPlayer(Channel channel,
      {String tag = 'full screen'}) {
    if (!useAetherFor(channel)) return null;
    final platform = AetherPlayer(tag: tag);
    debugPrint('PlayerEngine: ${channel.name} plays with AetherEngine '
        '(${channel.isLive ? 'live' : 'movie / episode'}, choice ${choice.id})');
    return Player(platformPlayer: platform);
  }
}

bool isAetherPlayer(Player player) => player.platform is AetherPlayer;

AetherPlayer? aetherOf(Player player) {
  final p = player.platform;
  return p is AetherPlayer ? p : null;
}

NativePlayer? mpvOf(Player player) {
  final p = player.platform;
  return p is NativePlayer ? p : null;
}
