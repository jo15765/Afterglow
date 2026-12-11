// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/stream_drm.dart';
import '../widgets/top_notice_overlay.dart';
import 'live_stream_format.dart';
import 'playback_service.dart';
import 'player_user_agent.dart';
import 'playlist_user_agent.dart';
import 'storage_service.dart';
import 'tuliprox.dart';
import 'watch_tracker.dart';

enum ExternalPlayerMode {
  off,
  live,
  vod,
  all;

  static ExternalPlayerMode fromName(String? name) =>
      values.where((m) => m.name == name).firstOrNull ?? off;

  bool takes(ExternalPlayKind kind) => switch (this) {
        off => false,
        live => kind == ExternalPlayKind.live,
        vod => kind == ExternalPlayKind.vod,
        all => true,
      };
}

enum ExternalPlayKind { live, vod }

class ExternalPlayerApp {
  const ExternalPlayerApp(this.package, this.label);

  final String package;
  final String label;
}

class ExternalPlayResult {
  const ExternalPlayResult(
      {this.code,
      this.position,
      this.duration,
      this.endBy,
      this.vlcRefused = false});

  factory ExternalPlayResult.from(Map<String, Object?>? map) {
    Duration? ms(Object? v) =>
        v is num && v > 0 ? Duration(milliseconds: v.toInt()) : null;
    return ExternalPlayResult(
      code: map?['code'] as int?,
      position: ms(map?['position']),
      duration: ms(map?['duration']),
      endBy: map?['endBy'] as String?,
      vlcRefused: map?['vlc'] == 'refused',
    );
  }

  final bool vlcRefused;

  final int? code;
  final Duration? position;
  final Duration? duration;

  final String? endBy;

  bool get completed => endBy == 'playback_completion';
}

class ExternalPlayer {
  ExternalPlayer._();

  static final instance = ExternalPlayer._();

  static const methodChannel = MethodChannel('vespertv/external_player');

  static const vlcPackage = 'org.videolan.vlc';

  static bool Function() onAndroid = () => Platform.isAndroid;

  StorageService? _storage;
  PlaybackService? _playback;

  void attach(StorageService storage, PlaybackService? playback) {
    _storage = storage;
    _playback = playback;
  }

  @visibleForTesting
  void reset() {
    _storage = null;
    _playback = null;
    _apps = null;
    _opening = false;
  }

  static bool takesLiveTv(StorageService storage) =>
      onAndroid() &&
      ExternalPlayerMode.fromName(storage.getExternalPlayerMode())
          .takes(ExternalPlayKind.live);

  static bool inUse(StorageService storage) =>
      onAndroid() &&
      (storage.externalPlayerAppChosen() ||
          ExternalPlayerMode.fromName(storage.getExternalPlayerMode()) !=
              ExternalPlayerMode.off);

  static bool showsPlayerButton(Channel channel, StorageService storage) =>
      inUse(storage) && kindOf(channel) != null;

  bool showsPlayerButtonFor(Channel channel) {
    final storage = _storage;
    return storage != null && showsPlayerButton(channel, storage);
  }

  bool canOpen(Channel channel) =>
      _storage != null && onAndroid() && kindOf(channel) != null;

  static ExternalPlayKind? kindOf(Channel channel) {

    if (channel.transientPlayback) return null;

    if (Channel.isRecordingId(channel.rawId)) return null;

    if (channel.httpHeaders.containsKey(StreamDrm.headerKey)) return null;
    final url = channel.url;
    final hubLive = Channel.isHubLiveId(channel.rawId);

    if (url.isEmpty && !hubLive) return null;
    if (url.isNotEmpty && !_networkLink(url)) return null;
    if (channel.isLive || hubLive || Channel.isCatchupId(channel.rawId)) {
      return ExternalPlayKind.live;
    }
    return ExternalPlayKind.vod;
  }

  static bool _networkLink(String url) {
    if (url.startsWith('/')) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    if (const {'file', 'content', 'asset'}.contains(uri.scheme)) return false;
    final host = uri.host.toLowerCase();
    return host != '127.0.0.1' && host != 'localhost' && host != '::1';
  }

  static bool shouldHandle(Channel channel, ExternalPlayerMode mode,
      {required bool android}) {
    if (!android || mode == ExternalPlayerMode.off) return false;
    final kind = kindOf(channel);
    return kind != null && mode.takes(kind);
  }

  bool wants(Channel channel) {
    final storage = _storage;
    return storage != null &&
        shouldHandle(channel,
            ExternalPlayerMode.fromName(storage.getExternalPlayerMode()),
            android: onAndroid());
  }

  static Map<String, String> headersFor(Channel channel, {String? userAgent}) {
    final headers = {
      ...StreamDrm.withoutDrm(
          PlaylistUserAgent.instance.channelHeaders(channel))
    };
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      final agent = userAgent ?? PlayerUserAgent.value;
      if (agent.isNotEmpty) headers['User-Agent'] = agent;
    }
    return headers;
  }

  List<ExternalPlayerApp>? _apps;

  List<ExternalPlayerApp>? get apps => _apps;

  Future<List<ExternalPlayerApp>> loadApps() async {
    if (!onAndroid()) return _apps = const [];
    try {
      final raw =
          await methodChannel.invokeListMethod<Object?>('apps') ?? const [];
      return _apps = [
        for (final a in raw)
          if (a is Map && a['package'] is String)
            ExternalPlayerApp(a['package'] as String,
                (a['label'] as String?) ?? a['package'] as String),
      ];
    } on PlatformException catch (e) {
      debugPrint('ExternalPlayer: apps failed (${e.code})');
    } on MissingPluginException {

    }
    return _apps = const [];
  }

  bool _opening = false;

  Future<bool> handOff(Channel channel,
      {bool force = false, Duration? from}) async {
    final storage = _storage;
    if (storage == null || !(force ? canOpen(channel) : wants(channel))) {
      return false;
    }

    if (_opening) return true;
    _opening = true;
    try {
      return await _handOff(channel, storage, from);
    } finally {
      _opening = false;
    }
  }

  Future<bool> _handOff(
      Channel channel, StorageService storage, Duration? startAt) async {
    final playback = _playback;
    var ch = channel;

    if (ch.url.isEmpty) {
      final resolve = playback?.resolveLive;
      final resolved = resolve == null ? null : await resolve(ch);
      if (resolved == null || resolved.url.isEmpty) return false;
      ch = resolved;
    }
    final kind = kindOf(ch);
    if (kind == null) return false;
    final app = storage.getExternalPlayerApp();
    final url = LiveStreamFormat.urlFor(ch.url);

    try {
      await methodChannel
          .invokeMethod<void>('check', {'url': url, 'package': app});
    } on PlatformException catch (e) {
      _notice(e.code, storage);
      return false;
    } on MissingPluginException {
      return false;
    }

    final confirm = PlaybackService.confirmOpen;
    if (confirm != null && !await confirm(ch)) return true;
    final catchup = Channel.isCatchupId(ch.rawId);
    var from = startAt ?? Duration.zero;

    if (startAt == null && catchup && playback?.currentChannel?.id == ch.id) {
      final c = playback!.controller;
      if (c != null && c.value.isInitialized) from = c.value.position;
    }

    if (playback != null &&
        (playback.currentChannel != null || playback.controller != null)) {
      await playback.stop();
    }
    if (startAt == null && kind == ExternalPlayKind.vod) {
      final saved = storage.getLastPosition(ch.id);

      if (saved > 0 && !storage.isResumeFraction(ch.id)) {
        from = Duration(milliseconds: saved);
      }
    }

    if (playback?.pendingResumeChannel != null) {
      playback!.setPendingResumeChannel(null);
    }

    final openUrl = LiveStreamFormat.urlFor(
        await PlaybackService.openUrlFor?.call(ch) ?? ch.url);
    debugPrint('ExternalPlayer: ${kind.name}${catchup ? ' (catch-up)' : ''} '
        'to ${app ?? 'the chooser'}${from > Duration.zero ? ' from ${from.inSeconds} s' : ''}');
    final Map<String, Object?>? closed;
    try {
      closed = await methodChannel.invokeMapMethod<String, Object?>('open', {
        'url': openUrl,
        'title': ch.name,
        'headers': headersFor(ch),
        'position': from.inMilliseconds,
        'package': app,
        'chooserTitle': tr('Play with'),
      });
    } on PlatformException catch (e) {
      _notice(e.code, storage);
      return false;
    } on MissingPluginException {
      return false;
    }
    final result = ExternalPlayResult.from(closed);
    debugPrint('ExternalPlayer: back (code ${result.code}, '
        'position ${result.position?.inSeconds}, '
        'duration ${result.duration?.inSeconds}, end ${result.endBy})');
    await _afterPlay(ch, kind, catchup, result, storage, playback);

    if (result.vlcRefused &&
        kind != ExternalPlayKind.live &&
        !storage.getExternalPlayerVlcTold()) {
      await storage.setExternalPlayerVlcTold();
      TopNotice.show(tr(
          'Afterglow TV couldn\'t see where VLC stopped. To keep your place, allow VLC\'s storage access (Android Settings > Apps > VLC > Permissions).'));
    }
    return true;
  }

  void _notice(String code, StorageService storage) {
    debugPrint('ExternalPlayer: not opened ($code)');
    final name = storage.getExternalPlayerAppLabel() ??
        storage.getExternalPlayerApp() ??
        '';
    TopNotice.show(switch (code) {
      'APP_GONE' when name.isNotEmpty => tr(
          '{app} is not installed any more. Playing in Afterglow TV.',
          {'app': name}),
      'CANT_OPEN' when name.isNotEmpty =>
        tr('{app} can\'t open this link. Playing in Afterglow TV.', {'app': name}),
      _ => tr('No other app can play this. Playing in Afterglow TV.'),
    });
  }

  Future<void> _afterPlay(
      Channel ch,
      ExternalPlayKind kind,
      bool catchup,
      ExternalPlayResult result,
      StorageService storage,
      PlaybackService? playback) async {
    if (catchup) return;
    await playback?.recordWatched(ch);
    if (kind == ExternalPlayKind.live) {
      await storage.setLastChannelId(ch.id);
      return;
    }

    final fraction = storage.isResumeFraction(ch.id);
    var duration = result.duration;
    if (duration == null && !fraction) {
      final known = storage.getLastDuration(ch.id);
      if (known > 0) duration = Duration(milliseconds: known);
    }

    final position = result.completed ? duration : result.position;
    if (position == null || position <= Duration.zero) return;
    if (fraction && duration == null) return;
    await storage.setLastPosition(ch.id, position.inMilliseconds);
    if (duration == null || duration <= Duration.zero) return;
    await storage.setLastDuration(ch.id, duration.inMilliseconds);
    if (fraction) await storage.clearResumeFraction(ch.id);
    unawaited(Tuliprox.instance
        .noteVodProgress(ch, position, duration, done: true)
        .catchError((Object _) {}));

    unawaited(() async {
      try {
        await WatchTracker.instance.startedChannel(ch);
        await WatchTracker.instance.stopped(ch.id, position, duration!);
      } catch (_) {}
    }());
  }
}
