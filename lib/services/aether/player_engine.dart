// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../models/channel.dart';
import '../../utils/desktop_platform.dart' show isAppleTv, isIosTarget;
import 'aether_player.dart';

/// Settings > Playback > Video player (iPhone / iPad / Apple TV on iOS /
/// tvOS 18+): which engine plays full screen.
enum PlayerEngineChoice {
  /// AetherEngine where the system has it, mpv when a stream won't open
  /// there (and on older systems).
  automatic('auto'),

  /// AetherEngine only: no switch to mpv when a stream won't open (for
  /// testing; older systems still play with mpv).
  aether('aether'),

  /// mpv only, as before AetherEngine.
  mpv('mpv');

  const PlayerEngineChoice(this.id);
  final String id;

  static PlayerEngineChoice parse(String? id) =>
      values.firstWhere((c) => c.id == id,
          orElse: () => PlayerEngineChoice.automatic);
}

/// The player engine on Apple (dev-notes/aether-engine.md). AetherEngine
/// (third_party/vesper_aether) plays the full-screen player on iOS / tvOS
/// 18+ when the build carries it; previews, the mini player, Multiview and
/// trailers stay on mpv (several pictures at once, Flutter textures).
class PlayerEngine {
  PlayerEngine._();

  static bool _available = false;
  static String _why = 'not checked';
  static String _version = '';
  static Future<void>? _checking;

  /// AetherEngine can play here (an Apple device on 18+, the engine in
  /// this build). False until [check] answered.
  static bool get aetherAvailable => _available;

  /// Why it can't (Send log, Settings' help line).
  static String get aetherWhy => _why;

  /// The engine's version line ("AetherEngine 7.78.0").
  static String get aetherVersion => _version;

  /// The viewer's choice (set at startup and by Settings).
  static PlayerEngineChoice choice = PlayerEngineChoice.automatic;

  /// Asks the plugin once (at startup on iPhone / iPad / Apple TV).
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

  /// Links that didn't open on AetherEngine this run (Automatic only): they
  /// open with mpv straight away next time.
  static final Set<String> _failedHere = {};

  /// Full screen for [channel]: AetherEngine?
  static bool useAetherFor(Channel channel) {
    if (!_available || choice == PlayerEngineChoice.mpv) return false;
    if (choice == PlayerEngineChoice.automatic &&
        _failedHere.contains(_key(channel))) {
      return false;
    }
    return true;
  }

  /// Automatic: an open that failed on AetherEngine goes to mpv, unless
  /// the provider itself refused (mpv would get the same answer).
  static bool shouldFallBack(AetherFailure failure) =>
      choice == PlayerEngineChoice.automatic && !failure.providerRefused;

  /// Remembers [channel] for mpv this run (after [shouldFallBack]).
  static void noteFailed(Channel channel) => _failedHere.add(_key(channel));

  static String _key(Channel channel) => channel.url;

  /// A new full-screen player: AetherEngine's or null (the caller makes an
  /// mpv one).
  static Player? newAetherPlayer(Channel channel,
      {String tag = 'full screen'}) {
    if (!useAetherFor(channel)) return null;
    final platform = AetherPlayer(tag: tag);
    debugPrint('PlayerEngine: ${channel.name} plays with AetherEngine '
        '(${channel.isLive ? 'live' : 'movie / episode'}, choice ${choice.id})');
    return Player(platformPlayer: platform);
  }
}

/// [player] plays through AetherEngine (not mpv).
bool isAetherPlayer(Player player) => player.platform is AetherPlayer;

/// [player]'s AetherEngine side, null for mpv.
AetherPlayer? aetherOf(Player player) {
  final p = player.platform;
  return p is AetherPlayer ? p : null;
}

/// mpv's side of [player], null for AetherEngine.
NativePlayer? mpvOf(Player player) {
  final p = player.platform;
  return p is NativePlayer ? p : null;
}
