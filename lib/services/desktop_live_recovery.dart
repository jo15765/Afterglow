import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:media_kit/media_kit.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/playlist_profile.dart';
import 'aether/player_engine.dart' show isAetherPlayer;
import 'channel_copy_fallback.dart';
import 'desktop_audio.dart';
import 'desktop_stream_setup.dart';
import 'live_backup_servers.dart';
import 'mpv_freeze_guard.dart';
import 'playlist_edits.dart' show ProbeResult;
import 'playlist_user_agent.dart';
import 'stream_open_check.dart';

class DesktopLiveRecovery {
  DesktopLiveRecovery._(this.player) {
    _subs = [
      player.stream.completed.listen((done) {
        if (done) _trouble('ended');
      }),
      player.stream.error.listen(_onError),
      player.stream.buffering.listen(_onBuffering),
      player.stream.position.listen(_onPosition),
    ];
  }

  static final _byPlayer = Expando<DesktopLiveRecovery>();

  static DesktopLiveRecovery of(Player player) =>
      _byPlayer[player] ??= DesktopLiveRecovery._(player);

  static void disposePlayer(Player? player) =>
      unawaited(disposePlayerAndWait(player));

  static Future<void> disposePlayerAndWait(Player? player) async {
    if (player == null) return;
    _byPlayer[player]?.dispose();
    _byPlayer[player] = null;
    DesktopAudio.forget(player);
    await disposeDesktopPlayer(player);
  }

  static List<Channel> Function(Channel channel) copiesOf = (_) => const [];

  static PlaylistProfile? Function(String playlistId) playlistOf = (_) => null;

  static void Function(String playlistId, String server) rememberServer =
      (_, __) {};

  static void Function(Channel channel, ProbeResult measured) recordMeasured =
      (_, __) {};

  final Player player;
  late final List<StreamSubscription<Object?>> _subs;

  final status = ValueNotifier<String?>(null);

  Channel? _channel;
  Channel? _playing;
  final _fallback = ChannelCopyFallback();
  final _servers = BackupServerWalk();

  String? _server;
  bool _noServersNoted = false;
  int _attempt = 0;
  Timer? _retry;
  Timer? _bufferingTimer;
  Timer? _errorCheck;
  Timer? _dataCheck;
  final List<Timer> _measures = [];
  DateTime? _reopenedAt;
  DateTime? _troubleAt;
  bool _recovering = false;

  int _opens = 0;

  late final _freeze = MpvFreezeGuard(
    target: _freezeTarget,
    read: _readProperty,
    nudge: _nudge,
    reload: () async => _trouble('frozen'),
    noData: (_) => _trouble('no data'),
  );

  static const _waits = [2, 4, 8, 15, 30];

  static const quickWaits = [2, 2, 4, 8, 15, 30];
  static const quickReasons = {'no data', 'open failed'};

  static const noDataAfter = Duration(seconds: 6);
  static const noDataBytes = 256 * 1024;
  static const _giveUpAfter = 8;

  static const serverWaitSeconds = 3;

  static bool quickFirstReopenAfterEnd = Platform.isIOS;

  @visibleForTesting
  static int waitFor(String reason, int attempt,
      {required bool quick, bool server = false}) {
    if (server) return serverWaitSeconds;
    if (quick && attempt == 1 && reason == 'ended') return 0;
    final waits = quickReasons.contains(reason) ? quickWaits : _waits;
    return waits[(attempt - 1).clamp(0, waits.length - 1)];
  }

  @visibleForTesting
  static ({Channel target, String? server, Channel? copy}) pickTarget({
    required Channel channel,
    required Channel? playing,
    required int attempt,
    required BackupServerWalk servers,
    required PlaylistProfile? profile,
    required bool lastWasServer,
    required Channel? Function(Channel failed) nextCopy,
  }) {
    var target = playing ?? channel;
    if (attempt < 3) return (target: target, server: null, copy: null);
    final server = servers.next(profile, target.url);
    if (server != null) {
      return (
        target: channel.copyWith(
            url: LiveBackupServers.swapOrigin(channel.url, server)),
        server: server,
        copy: null,
      );
    }

    if (lastWasServer) target = channel;
    final copy = nextCopy(target);
    if (copy != null) {
      return (

        target: channel.copyWith(
            url: copy.url,
            httpHeaders: PlaylistUserAgent.instance.channelHeaders(copy)),
        server: null,
        copy: copy,
      );
    }
    return (target: target, server: null, copy: null);
  }

  @visibleForTesting
  static String serverRole(PlaylistProfile? profile, String server) {
    if (profile == null) return 'unknown';
    final backup = profile.backupServers.indexOf(server);
    final role = server == profile.xtreamServer
        ? 'primary'
        : backup >= 0
            ? 'backup ${backup + 1} of ${profile.backupServers.length}'
            : 'other';
    return server == profile.lastWorkingServer ? '$role, last worked' : role;
  }

  void watch(Channel? channel) {
    _retry?.cancel();
    _bufferingTimer?.cancel();
    _errorCheck?.cancel();
    _dataCheck?.cancel();
    _cancelMeasures();
    _attempt = 0;
    _recovering = false;
    _channel = channel != null && channel.isLive && !channel.transientPlayback
        ? channel
        : null;
    _playing = _channel;
    _servers.reset();
    _server = null;
    _noServersNoted = false;
    _troubleAt = null;
    _opens++;
    status.value = null;
    if (_channel != null) {
      _freeze.start();
      _scheduleMeasures();
    } else {
      _freeze.stop();
    }
  }

  void stop() => watch(null);

  void _onBuffering(bool buffering) {
    _bufferingTimer?.cancel();
    if (!buffering || _channel == null || _recovering) return;

    _bufferingTimer = Timer(const Duration(seconds: 25), () {
      if (player.state.buffering) _trouble('stalled');
    });
  }

  void _onError(String error) {
    if (_recovering &&
        _reopenedAt != null &&
        error.startsWith('Failed to open')) {
      _nextTry('open failed');
      return;
    }
    if (_channel == null || _recovering || (_errorCheck?.isActive ?? false)) {
      return;
    }
    final at = player.state.position;
    _errorCheck = Timer(const Duration(seconds: 6), () {
      if (_channel == null || _recovering) return;
      if (player.state.position > at && !player.state.completed) return;
      _trouble('error');
    });
  }

  void _onPosition(Duration position) {
    if (!_recovering || _reopenedAt == null) return;
    if (position < const Duration(seconds: 1)) return;

    final took = DateTime.now().difference(_reopenedAt!).inMilliseconds;
    final since = _troubleAt == null
        ? ''
        : ', ${_secondsSinceTrouble()} s since it stopped';
    debugPrint('DesktopLive: playing again after try $_attempt '
        '(${(took / 1000).toStringAsFixed(1)} s$since)');
    final channel = _channel;
    final server = _server;
    if (channel != null && server != null) {
      final profile = playlistOf(channel.playlistId);
      debugPrint('BackupServer: "${channel.name}" plays on server '
          '${_servers.tried} of ${_servers.total} '
          '(${serverRole(profile, server)}) after try $_attempt, '
          'tried first next time for this playlist');
      rememberServer(channel.playlistId, server);
    }
    _server = null;
    _servers.reset();
    _recovering = false;
    _attempt = 0;
    _troubleAt = null;
    _retry?.cancel();
    _dataCheck?.cancel();
    status.value = null;
    _scheduleMeasures();
  }

  void _nextTry(String reason) {
    final channel = _channel;
    if (channel == null || !_recovering) return;
    _retry?.cancel();
    _retry = null;
    _dataCheck?.cancel();
    _trouble(reason);
  }

  void _trouble(String reason) {

    _errorCheck?.cancel();
    final channel = _channel;
    if (channel == null || (_retry?.isActive ?? false)) return;
    _attempt++;
    _recovering = true;
    _troubleAt ??= DateTime.now();
    final failed = (_playing ?? channel).url;
    final profile = playlistOf(channel.playlistId);
    final toServer = _attempt >= 3 && _servers.hasNext(profile, failed);
    final wait = waitFor(reason, _attempt,
        quick: quickFirstReopenAfterEnd, server: toServer);

    final played = reason == 'ended'
        ? ' after ${_seconds(player.state.position)} s'
            ' (length ${_seconds(player.state.duration)} s)'
        : '';
    final on = _server == null
        ? ''
        : ' on server ${_servers.tried} of ${_servers.total}';
    final next = _attempt < 3
        ? 'the same address'
        : toServer
            ? 'server ${_servers.tried + 1} of ${_servers.total}'
            : 'another copy or its own address';
    debugPrint('DesktopLive: $reason$played$on, reconnect $_attempt in '
        '$wait s (next: $next)');

    status.value = StreamOpenCheck.viewerMessageFor(player) ??
        (_attempt > _giveUpAfter
            ? tr('The channel stopped. Still trying to reconnect...')
            : tr('Reconnecting...'));
    _retry = Timer(Duration(seconds: wait), () => _reopen(channel));
  }

  Future<void> _reopen(Channel channel) async {
    if (_channel?.id != channel.id) return;
    final profile = playlistOf(channel.playlistId);
    final lastWasServer = _server != null;
    final pick = pickTarget(
      channel: channel,
      playing: _playing,
      attempt: _attempt,
      servers: _servers,
      profile: profile,
      lastWasServer: lastWasServer,
      nextCopy: (failed) => _fallback.next(failed, copiesOf(channel)),
    );
    final server = pick.server;
    _server = server;
    if (server != null) {
      debugPrint('BackupServer: try $_attempt on "${channel.name}": server '
          '${_servers.tried} of ${_servers.total} '
          '(${serverRole(profile, server)})');
      status.value = tr(
          'Trying to reconnect on backup servers ({p}/{candidates})...',
          {'p': _servers.tried, 'candidates': _servers.total});
    } else if (_attempt >= 3) {
      if (lastWasServer) {
        debugPrint('BackupServer: none of the ${_servers.total} other '
            'server(s) played "${channel.name}", back to its own address');
      } else if (_servers.total == 0 && !_noServersNoted) {
        _noServersNoted = true;
        debugPrint('BackupServer: no other server for "${channel.name}" '
            '(${profile == null ? 'playlist not found' : !profile.isXtream ? 'M3U playlist' : 'no backup servers added'})');
      }
      final copy = pick.copy;
      if (copy != null) {
        debugPrint('DesktopLive: trying another copy (${copy.name})');
        status.value = tr('Trying another copy: {name}', {'name': copy.name});
      }
    }
    _playing = pick.target;
    _reopenedAt = null;
    _opens++;
    final openedAt = DateTime.now();
    final what = server != null
        ? 'server ${_servers.tried} of ${_servers.total}'
        : pick.copy != null
            ? 'copy ${pick.copy!.name}'
            : _attempt >= 3 && pick.target.url == channel.url
                ? 'its own address'
                : 'the same address';
    try {
      await openDesktopStream(player, pick.target);
      debugPrint('DesktopLive: try $_attempt opened ($what) in '
          '${DateTime.now().difference(openedAt).inMilliseconds} ms, '
          'waiting up to 15 s for the picture');
    } catch (e) {
      debugPrint('DesktopLive: reopen failed (${e.runtimeType}), try '
          '$_attempt ($what)');
    }

    _reopenedAt = DateTime.now();
    final opens = _opens;

    _retry = Timer(const Duration(seconds: 15), () {
      if (_recovering && _channel?.id == channel.id) _trouble('no video');
    });

    _dataCheck?.cancel();
    _dataCheck = Timer(noDataAfter, () async {
      if (!_recovering || _opens != opens || _channel?.id != channel.id) {
        return;
      }
      final bytes = await _cachedBytes();
      if (!_recovering || _opens != opens || bytes == null) return;
      if (bytes < noDataBytes) {
        debugPrint('DesktopLive: try $_attempt brought ${bytes ~/ 1024} KB '
            'in ${noDataAfter.inSeconds} s, next try');
        _nextTry('no data');
      }
    });
  }

  Future<int?> _cachedBytes() async {
    try {
      final text = await _readProperty('demuxer-cache-state');
      if (text.isEmpty) return null;
      final map = jsonDecode(text);
      return map is Map ? (map['fw-bytes'] as num?)?.toInt() : null;
    } catch (_) {
      return null;
    }
  }

  void _scheduleMeasures() {
    _cancelMeasures();
    final opens = _opens;
    for (final s in const [5, 20]) {
      _measures.add(Timer(Duration(seconds: s), () => _measure(opens)));
    }
  }

  void _cancelMeasures() {
    for (final t in _measures) {
      t.cancel();
    }
    _measures.clear();
  }

  Future<void> _measure(int opens) async {
    final channel = _playing ?? _channel;
    if (channel == null || _recovering || _opens != opens) return;
    final h = int.tryParse((await _readProperty('video-params/h')).trim());
    final w = int.tryParse((await _readProperty('video-params/w')).trim());
    if (h == null || h < 240 || _recovering || _opens != opens) return;
    final fps =
        double.tryParse((await _readProperty('container-fps')).trim()) ??
            double.tryParse((await _readProperty('estimated-vf-fps')).trim());
    final codec = codecLabel(await _readProperty('video-codec'));
    if (_recovering || _opens != opens) return;
    recordMeasured(
        channel,
        ProbeResult(
            ok: true,
            at: DateTime.now(),
            width: w,
            height: h,
            fps: fps != null && fps > 1 ? fps : null,
            codec: codec));
  }

  @visibleForTesting
  static String? codecLabel(String mpvCodec) {
    final c = mpvCodec.trim().toLowerCase();
    if (c.isEmpty) return null;
    if (c.startsWith('hevc') || c.startsWith('h265')) return 'HEVC';
    if (c.startsWith('h264') || c.startsWith('avc')) return 'H.264';
    if (c.startsWith('av1')) return 'AV1';
    if (c.startsWith('vp9')) return 'VP9';
    if (c.startsWith('mpeg2')) return 'MPEG-2';
    return c.split(RegExp(r'[\s(]')).first.toUpperCase();
  }

  MpvFreezeTarget? _freezeTarget() {
    final channel = _channel;
    if (channel == null || _recovering) return null;

    if (isAetherPlayer(player)) return null;
    final life = SchedulerBinding.instance.lifecycleState;
    if (life == AppLifecycleState.hidden || life == AppLifecycleState.paused) {
      return null;
    }
    return (
      key: '$_opens',
      label: channel.name,
      playing: player.state.playing,
      buffering: player.state.buffering,
    );
  }

  Future<String> _readProperty(String name) async {
    final native = player.platform;
    if (native is! NativePlayer) return '';
    return native.getProperty(name);
  }

  Future<void> _nudge() async {
    await player.pause();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (_channel == null || _recovering) {
      debugPrint('LiveFreeze: no Play after the pause '
          '(channel left or reconnecting)');
      return;
    }
    await player.play();
  }

  String _secondsSinceTrouble() =>
      (DateTime.now().difference(_troubleAt!).inMilliseconds / 1000)
          .toStringAsFixed(1);

  static String _seconds(Duration d) =>
      (d.inMilliseconds / 1000).toStringAsFixed(1);

  void dispose() {
    _freeze.stop();
    _retry?.cancel();
    _bufferingTimer?.cancel();
    _errorCheck?.cancel();
    _dataCheck?.cancel();
    _cancelMeasures();
    for (final s in _subs) {
      s.cancel();
    }
    status.dispose();
  }
}
