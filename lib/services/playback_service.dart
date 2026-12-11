import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:video_player_android/video_player_android.dart'
    show AndroidVideoPlayer, AndroidVideoPlayerOptions;
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    show VideoPlayerPlatform;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_profile.dart';
import '../models/stream_drm.dart';
import '../utils/app_store.dart';
import '../utils/constants.dart';
import '../widgets/native_video_hole.dart';
import 'perf_diagnostics.dart';
import 'playlist_edits.dart' show ProbeResult;
import 'playlist_manager.dart';
import 'm3u_parser.dart';
import 'real_4k_channels.dart';
import 'storage_service.dart';
import 'tuliprox.dart';
import 'audio_track_preferences.dart';
import 'catchup_format.dart';
import 'catchup_resume.dart';
import 'catchup_session.dart';
import 'archive_ready_watch.dart';
import 'device_memory_service.dart';
import 'display_match.dart';
import 'archive_service.dart';
import 'archive_playback_sources.dart';
import 'player_user_agent.dart';
import 'tracker_sync.dart';
import 'watch_tracker.dart';
import 'vod_buffering.dart';
import 'live_backup_servers.dart';
import 'live_stream_format.dart';
import 'live_comeback.dart';
import 'live_freeze_guard.dart';
import 'live_reconnect_log.dart';
import 'live_timeshift.dart';
import '../utils/skip_step.dart';
import 'subtitle_delay.dart';
import 'subtitle_tracks.dart';
import 'vod_stall_log.dart';
import 'channel_copy_fallback.dart';
import '../l10n/l10n.dart';
import '../widgets/top_notice_overlay.dart';
import 'silo_api.dart';
import 'usenet_streams.dart';
import 'connection_check.dart';
import 'music/music_player.dart';
import 'playback_speed.dart';
import 'playlist_dns.dart';
import 'playlist_user_agent.dart';

typedef ServerHold = Future<Future<void> Function()?> Function(Channel channel);

class PlaybackService extends ChangeNotifier {

  static Future<bool> Function(Channel channel)? confirmOpen;

  static Future<String?> Function(Channel channel)? openUrlFor;

  PlaybackService(this._storage, this._playlistManager) {
    try {
      unawaited(VodBuffering.setLiveBufferDefault(_storage.getLiveBufferMs()));
      VodBuffering.readAhead = _storage.getReadAhead();
      LiveTimeshift.minutes = _storage.getLiveRewindMinutes();
      SkipStep.seconds = _storage.getSkipSeconds();
    } catch (_) {

    }
    _reconnectLog.start();
    _vodStallLog.start();
    _freezeGuard.start();
    SubtitleDelay.instance.addListener(_subtitleDelayChanged);
  }

  Channel? _subDelayChannel;
  VideoPlayerHdrController? _subDelayController;
  String? _subDelayViewer;

  @override
  void notifyListeners() {
    _syncSubtitleDelay();
    super.notifyListeners();
  }

  void _syncSubtitleDelay() {
    final channel = currentChannel;
    final c = controller;
    final viewer = _storage.getActiveViewerId();
    if (identical(channel, _subDelayChannel) &&
        identical(c, _subDelayController) &&
        viewer == _subDelayViewer) {
      return;
    }
    _subDelayChannel = channel;
    _subDelayController = c;
    _subDelayViewer = viewer;
    int ms;
    try {
      ms = SubtitleDelay.instance.of(_storage, channel);
    } catch (_) {
      ms = 0;
    }
    if (ms != 0 && channel != null) {
      debugPrint('SubtitleDelay: ${SubtitleDelay.detail(ms)} for '
          '${channel.name}');
    }
    _applySubtitleDelay(ms);
  }

  void _applySubtitleDelay(int ms) {
    unawaited(SubtitleTracks.setDelay(ms));
    final c = controller;
    if (c == null) return;
    try {
      SubtitleDelay.applyToCaptions(c, ms);
    } catch (_) {

    }
  }

  void _subtitleDelayChanged() {
    final change = SubtitleDelay.instance.lastChange;
    if (change == null || SubtitleDelay.keyOf(currentChannel) != change.key) {
      return;
    }
    _applySubtitleDelay(change.ms);
  }

  late final _reconnectLog = LiveReconnectLog(() {
    final c = controller;
    return currentChannel?.isLive == true ? c : null;
  });

  late final _freezeGuard = LiveFreezeGuard(
    target: () {
      final c = controller;
      final ch = currentChannel;
      if (c == null ||
          ch == null ||
          !ch.isLive ||
          !c.value.isInitialized ||
          catchup != null ||
          _reloadingCurrentChannel ||
          _switchWatches > 0 ||
          SchedulerBinding.instance.lifecycleState !=
              AppLifecycleState.resumed) {
        return null;
      }
      return (
        player: c,
        key: '${identityHashCode(c)}|${ch.url}',
        playing: c.value.isPlaying,
        buffering: c.value.isBuffering,
      );
    },
    stats: (p) => _statsChannel.invokeMapMethod<Object?, Object?>('getStats',
        {'playerId': SubtitleTracks.playerIdOf(p as VideoPlayerHdrController)}),
    nudge: () async {
      final c = controller;
      if (c == null) return;

      if (_timeshiftPlayer == c && timeshift.value != null) {
        debugPrint('Timeshift: picture stuck, reloading at the same spot');
        await LiveTimeshift.jump(c, Duration.zero);
        return;
      }
      await c.pause();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (controller == c) await c.play();
    },
    reload: reloadCurrentChannel,
  );

  late final _vodStallLog = VodStallLog(() {
    final c = controller;
    final channel = currentChannel;
    return channel != null && VodBuffering.appliesTo(channel) ? c : null;
  }, connections: _readAheadConnections);

  int? _readAheadConnections() {
    final channel = currentChannel;
    if (channel == null) return null;
    if (channel.playlistId == ArchiveService.playlistId) return 3;
    for (final p in _playlistManager.profiles) {
      if (p.id == channel.playlistId) {
        return p.unlimitedConnections ? 3 : p.maxConnections;
      }
    }
    return null;
  }

  static const _recentlyPlayedCacheKey = 'recently_played';
  static const _maxRecentlyPlayed = 30;

  String get _recentlyPlayedCacheKeyForViewer {
    final viewerId = _storage.getActiveViewerId();
    return viewerId == AppConstants.mainViewerId
        ? _recentlyPlayedCacheKey
        : '${_recentlyPlayedCacheKey}_vp_$viewerId';
  }

  final StorageService _storage;
  final PlaylistManager _playlistManager;

  Channel? currentChannel;

  CatchupSession? catchup;
  CatchupSession? _pendingCatchup;

  List<EpgProgram> Function(Channel live)? catchupGuide;

  int _catchupGen = 0;

  int _playGen = 0;
  Future<void>? _playBusy;
  String? _playBusyId;

  int get playGeneration => _playGen;
  final _catchupErrors = <DateTime>[];

  late final catchupFormat = CatchupFormat(_storage);

  Timer? _catchupSlowStart;

  DateTime? _catchupAskedAt;

  @visibleForTesting
  void debugLearnCatchupTsOnly(String playlistId) =>
      catchupFormat.learnTs(playlistId, 'test');

  @visibleForTesting
  Future<Map<Object?, Object?>?> Function(VideoPlayerHdrController c) statsOf =
      DisplayMatch.statsOf;

  Channel? get liveChannel => catchup?.live ?? currentChannel;

  DateTime? get livePausedAt => _livePausedAt;
  DateTime? _livePausedAt;

  static const timeshiftAfter = CatchupSession.liveEdge;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  @visibleForTesting
  VideoPlayerHdrController Function(String url,
      {Future<ClosedCaptionFile>? closedCaptionFile,
      Map<String, String> httpHeaders}) createController = streamController;

  List<Channel>? zapList;

  Future<Channel?> Function(Channel channel)? resolveLive;
  VideoPlayerHdrController? controller;

  DateTime? playingSince;

  bool switching = false;
  Future<void>? initFuture;
  String? error;

  String? reconnectStatus;

  bool isFullscreenActive = false;

  void setFullscreenActive(bool value) {
    if (isFullscreenActive == value) return;
    isFullscreenActive = value;
    notifyListeners();
  }

  Channel? pendingResumeChannel;

  void setPendingResumeChannel(Channel? channel) {
    pendingResumeChannel = channel;
    notifyListeners();
  }

  Timer? _positionSaveTimer;

  List<Channel>? _upNextQueue;

  Future<Channel?> Function(Channel)? _upNextResolver;
  bool _resolvingQueued = false;

  ArchivePlaybackSources? hubSources;

  double get speed => PlaybackSpeed.instance.speedFor(currentChannel);

  Future<void> setSpeed(double speed) async {
    final c = controller;
    final channel = currentChannel;
    if (c == null || channel == null || !PlaybackSpeed.offeredFor(channel)) {
      return;
    }
    PlaybackSpeed.instance.pick(channel, speed);
    debugPrint('Speed: ${PlaybackSpeed.label(speed)} picked');
    notifyListeners();
    await c.setPlaybackSpeed(speed);
    if (controller == c) _watchSpeed(c);
  }

  Timer? _speedTimer;

  void _watchSpeed(VideoPlayerHdrController c) {
    _speedTimer?.cancel();
    if (speed == PlaybackSpeed.normal) return;
    num? dropped, rendered;
    var ticks = 0;
    _speedTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      final wanted = speed;
      if (controller != c || wanted == PlaybackSpeed.normal) {
        timer.cancel();
        return;
      }
      if (!c.value.isPlaying || c.value.isBuffering) return;
      final stats = await statsOf(c);
      if (controller != c || speed != wanted || stats == null) return;
      final actual = (stats['speed'] as num?)?.toDouble();
      if (actual != null && (actual - PlaybackSpeed.normal).abs() < 0.01) {
        debugPrint('Speed: ${PlaybackSpeed.label(wanted)} refused by the '
            'player (the sound can\'t change speed), back to 1x');
        timer.cancel();
        await setSpeed(PlaybackSpeed.normal);
        TopNotice.show(
            tr('Surround passthrough sends this sound to your receiver as it is, so the speed can\'t change. Turn it off in Settings > Playback to change speed.'),
            duration: const Duration(seconds: 10));
        return;
      }
      final d = stats['dropped'] as num?;
      final r = stats['rendered'] as num?;
      if (d == null || r == null) return;
      if (dropped == null) {
        dropped = d;
        rendered = r;
        return;
      }
      if (++ticks < 12) return;
      debugPrint('Speed: ${PlaybackSpeed.label(wanted)}, ${d - dropped!} '
          'frames dropped, ${r - rendered!} shown in the last minute');
      ticks = 0;
      dropped = d;
      rendered = r;
    });
  }

  Future<void> replaceStream(Channel replacement) async {
    final wasPlaying = controller?.value.isPlaying ?? true;
    await play(replacement);
    final player = controller;
    await initFuture;
    if (!wasPlaying && controller == player) await player?.pause();
  }

  Future<void> playLiveSource(Channel source) async {
    final playing = currentChannel;
    if (playing == null || source.url == playing.url) return;
    copyFallbackName = source.name;
    _copyFallbackFor = playing.id;
    debugPrint('PlaybackService: source picked -> ${source.name}');
    await play(
        playing.copyWith(url: source.url, httpHeaders: source.httpHeaders),
        recordHistory: false,
        switchSource: true);
  }

  Map<String, int>? _upNextSeasons;

  void setUpNextQueue(List<Channel>? queue,
      {Future<Channel?> Function(Channel)? resolve,
      Map<String, int>? seasons}) {
    _upNextQueue = queue;
    _upNextResolver = resolve;
    _upNextSeasons = seasons;
  }

  List<Channel>? get episodeList {
    final queue = _upNextQueue;
    final current = currentChannel;
    if (queue == null || queue.length < 2 || current == null) return null;
    return queue.any((c) => c.id == current.id) ? queue : null;
  }

  int? seasonOfEpisode(String episodeId) => _upNextSeasons?[episodeId];

  Channel? get _nextInQueue {
    final queue = _upNextQueue;
    final current = currentChannel;
    if (queue == null || current == null) return null;
    final index = queue.indexWhere((c) => c.id == current.id);
    if (index < 0 || index + 1 >= queue.length) return null;
    return queue[index + 1];
  }

  Channel? get nextUpChannel => _nextInQueue;

  Channel? get _previousInQueue {
    final queue = _upNextQueue;
    final current = currentChannel;
    if (queue == null || current == null) return null;
    final index = queue.indexWhere((c) => c.id == current.id);
    if (index <= 0) return null;
    return queue[index - 1];
  }

  Channel? get previousUpChannel => _previousInQueue;

  ({bool known, Channel? next}) episodeAfter(Channel episode) {
    final queue = _upNextQueue;
    final index = queue?.indexWhere((c) => c.id == episode.id) ?? -1;
    if (queue == null || index < 0) return (known: false, next: null);
    return (
      known: true,
      next: index + 1 < queue.length ? queue[index + 1] : null
    );
  }

  bool _autoAdvanceDismissed = false;

  void dismissAutoAdvance() {
    _autoAdvanceDismissed = true;
    notifyListeners();
  }

  List<Channel> _recentlyPlayed = [];

  List<Channel> get recentlyPlayed => _playlistManager.hasGroupsLockedNow
      ? [
          for (final c in _recentlyPlayed)
            if (!_playlistManager.isChannelLocked(c)) c
        ]
      : _recentlyPlayed;

  bool get isPlayingSomething => currentChannel != null;

  int historyLoads = 0;

  Future<void> init() async {
    await _readHistory();
    historyLoads++;
    notifyListeners();
  }

  Future<void> _readHistory() async {
    final raw = await _storage.readCacheFile(_recentlyPlayedCacheKeyForViewer);
    if (raw == null) {
      _recentlyPlayed = [];
      return;
    }
    try {

      final m3uIds = _playlistManager.profiles
          .where((p) => !p.isXtream)
          .map((p) => p.id)
          .toSet();
      _recentlyPlayed = (jsonDecode(raw) as List)
          .map((e) => Channel.fromJson(e as Map<String, dynamic>))
          .map((c) =>
              m3uIds.contains(c.playlistId) ? M3uParser.withCatalogType(c) : c)
          .toList();
    } catch (_) {
      _recentlyPlayed = [];
    }
  }

  Future<void> reloadForViewer() async {
    PlaybackSpeed.instance.reset();
    await init();
    for (final c in _recentlyPlayed) {
      c.isFavorite = _playlistManager.isChannelFavorited(c.id);
    }
    notifyListeners();
  }

  List<Channel> recentLiveChannels({int limit = 10}) {
    final seen = <String>{};
    final result = <Channel>[];
    for (final c in _recentlyPlayed) {
      if (!c.isLive || !seen.add(c.id)) continue;

      if (_playlistManager.isPlaylistOffForViewer(c.playlistId)) continue;

      if (_playlistManager.isChannelLocked(c)) continue;
      result.add(c);
      if (result.length >= limit) break;
    }
    return result;
  }

  Future<void> recordWatched(Channel channel) => _recordRecentlyPlayed(channel);

  Future<void> removeFromHistory(Channel channel) async {
    _recentlyPlayed.removeWhere((c) =>
        c.id == channel.id ||
        (channel.seriesId != null &&
            c.seriesId == channel.seriesId &&
            c.playlistId == channel.playlistId));
    await _storage.writeCacheFile(_recentlyPlayedCacheKeyForViewer,
        jsonEncode(_recentlyPlayed.map((c) => c.toJson()).toList()));
    if (!channel.isLive && channel.seriesId == null) {
      await TrackerSync.instance.hidePausedMovie(_storage, channel.id);
    }
    notifyListeners();
  }

  Future<void> clearRecentlyPlayed({required bool live}) async {
    _recentlyPlayed.removeWhere((c) => c.isLive == live);
    await _storage.writeCacheFile(
      _recentlyPlayedCacheKeyForViewer,
      jsonEncode(_recentlyPlayed.map((c) => c.toJson()).toList()),
    );
    if (!live) {
      await _storage.clearPlaybackPositions();
      await TrackerSync.instance.hideAllPausedMovies(_storage);
    }
    notifyListeners();
  }

  Future<void> _recordRecentlyPlayed(Channel channel) async {
    if (channel.transientPlayback) return;
    if (!channel.isLive) {
      unawaited(_storage.setPlayedAt(
          channel.id, DateTime.now().millisecondsSinceEpoch));
    }
    _recentlyPlayed.removeWhere((c) => c.id == channel.id);
    _recentlyPlayed.insert(0, channel);
    if (_recentlyPlayed.length > _maxRecentlyPlayed) {
      _recentlyPlayed = _recentlyPlayed.sublist(0, _maxRecentlyPlayed);
    }
    await _storage.writeCacheFile(
      _recentlyPlayedCacheKeyForViewer,
      jsonEncode(_recentlyPlayed.map((c) => c.toJson()).toList()),
    );
    notifyListeners();
  }

  static bool textureVideo = false;

  static VideoViewType get _viewType =>
      textureVideo ? VideoViewType.textureView : VideoViewType.platformView;

  static final _nativeSurfaceControllers = Expando<bool>();

  static VideoViewType _viewTypeFor(VideoPlayerHdrController c) {
    if (NativeVideoSurface.active && !textureVideo) {
      _nativeSurfaceControllers[c] = true;
    }
    return _viewType;
  }

  static bool drawsNativeSurface(VideoPlayerHdrController c) =>
      _nativeSurfaceControllers[c] ?? false;

  bool get usesNativeSurface {
    final current = controller;
    return current != null && drawsNativeSurface(current);
  }

  final _nativeSwitchReleases = <VoidCallback>{};

  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) {
    if (!switchSource && _playBusyId == channel.id && _playBusy != null) {
      return _playBusy!;
    }
    final run =
        _play(channel, recordHistory: recordHistory, switchSource: switchSource);
    _playBusy = run;
    _playBusyId = channel.id;
    return run.whenComplete(() {
      if (identical(_playBusy, run)) {
        _playBusy = null;
        _playBusyId = null;
      }
    });
  }

  Future<void> _play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {

    if (!kAppStoreBinary && MusicPlayer.supported) {
      unawaited(MusicPlayer.instance.pauseForVideo());
    }
    if (channel.url.isEmpty && resolveLive != null) {
      final resolved = await resolveLive!(channel);
      if (resolved == null || resolved.url.isEmpty) {
        debugPrint('HubLive: no playable stream');
        return;
      }
      channel = resolved;
    }
    if (!usesNativeSurface ||
        !NativeVideoSurface.active ||
        textureVideo ||
        currentChannel?.id == channel.id) {
      return _playChannel(channel, recordHistory, switchSource);
    }
    final release = NativeVideoSurface.retainForPlayerSwitch();
    _nativeSwitchReleases.add(release);
    void finish() {
      _nativeSwitchReleases.remove(release);
      release();
    }

    try {
      await _playChannel(channel, recordHistory, switchSource);
      final initializing = initFuture;
      if (initializing == null) {
        finish();
      } else {
        unawaited(initializing.then((_) => finish(),
            onError: (Object _, StackTrace __) => finish()));
      }
    } catch (_) {
      finish();
      rethrow;
    }
  }

  void _cancelNativeSwitchHolds() {
    for (final release in _nativeSwitchReleases) {
      release();
    }
    _nativeSwitchReleases.clear();
  }

  Future<void> _playChannel(Channel channel,
      [bool recordHistory = true, bool switchSource = false]) async {
    if (channel.id != _copyFallbackFor) copyFallbackName = null;
    _announce(tr('Playing {name}', {'name': channel.name}));

    if (channel.url.isEmpty) {
      final resolve = _upNextResolver;
      if (resolve == null || _resolvingQueued) return;
      _resolvingQueued = true;
      Channel? resolved;
      try {
        resolved = await resolve(channel);
      } catch (e) {
        debugPrint('PlaybackService: up-next lookup failed: $e');
      } finally {
        _resolvingQueued = false;
      }
      if (resolved == null || resolved.url.isEmpty) {
        error = tr('No playable stream for this title.');
        notifyListeners();
        return;
      }
      channel = resolved;
    }

    if (!Channel.isArchiveId(channel.rawId) &&
        !Channel.isHubLiveId(channel.rawId) &&
        !Channel.isRecordingId(channel.rawId) &&
        !_playlistManager.isPlaylistEnabled(channel.playlistId)) {
      error = _playlistManager.isPlaylistOffForViewer(channel.playlistId)
          ? tr(
              'This playlist is off for this profile — turn it on in Settings > Playlist Manager to watch.')
          : tr(
              'This playlist is disabled on this device — enable it in Settings > Playlist Manager to watch.');
      notifyListeners();
      return;
    }

    if (_playlistManager.isChannelLocked(channel)) {
      debugPrint('GroupLock: ${channel.name} is in a locked group '
          '(not played)');
      error = tr(
          'This channel is in a group locked with the PIN. Open the group with the PIN to watch it.');
      notifyListeners();
      return;
    }

    if (!_replaySame &&
        currentChannel?.id == channel.id &&
        controller != null &&
        currentChannel?.url == channel.url) {
      return;
    }
    if (!_replaySame &&
        currentChannel?.id == channel.id &&
        controller != null &&
        !switchSource &&
        !Channel.isArchiveId(channel.rawId)) {
      return;
    }

    final gen = ++_playGen;

    final confirm = confirmOpen;
    if (confirm != null && !await confirm(channel)) return;
    if (gen != _playGen) return;

    final picked = await ConnectionCheck.instance.pick(channel,
        replacingPlaylist:
            controller != null ? currentChannel?.playlistId : null);
    if (gen != _playGen) return;
    if (picked != null) channel = picked;

    final openUrl = await openUrlFor?.call(channel) ?? channel.url;
    if (gen != _playGen) return;
    if (channel.isLive) debugPrint(livePlayLogLine(channel, openUrl));

    final leaving = currentChannel;
    if (leaving != null && leaving.url != channel.url) {
      final release = Tuliprox.instance
          .release(leaving)
          .timeout(const Duration(milliseconds: 1500), onTimeout: () {});
      if (leaving.isLive && channel.isLive) {
        unawaited(release);
      } else {
        await release;
        if (gen != _playGen) return;
      }

      if (!kAppStoreBinary &&
          UsenetStreams.instance.isSessionUrl(leaving.url)) {
        final old = leaving.url;
        unawaited(Future.delayed(const Duration(seconds: 5),
            () => UsenetStreams.instance.leave(old)));
      }
    }

    if (await _reuseNativeLive(channel, openUrl, recordHistory)) return;
    if (gen != _playGen) return;

    switching = true;
    await _teardown();
    if (gen != _playGen) return;
    if (NativeVideoSurface.active && !textureVideo) {
      await NativeVideoSurface.prepareNewPlayer();
      if (gen != _playGen) return;
    }
    _livePausedAt = null;
    final pending = _pendingCatchup;
    _pendingCatchup = null;
    catchup =
        pending != null && pending.channel.id == channel.id ? pending : null;
    final session = catchup;
    _watchCatchupStart(session);
    currentChannel = channel;
    final speed = PlaybackSpeed.instance.playing(channel, queue: _upNextQueue);
    Tuliprox.instance.noteStarted(channel);
    _checkTuliproxSlate(channel);
    error = null;
    reconnectStatus = null;
    _autoAdvanceDismissed = false;

    pendingResumeChannel = null;
    notifyListeners();
    if (recordHistory) unawaited(_recordRecentlyPlayed(channel));

    final isLive = channel.isLive;
    final savedPositionMs = isLive || channel.transientPlayback
        ? 0
        : _storage.getLastPosition(channel.id);
    final newController = createController(
      openUrl,

      httpHeaders: PlaylistDns.instance.streamHeaders(channel),
      closedCaptionFile: channel.subtitleUrl != null
          ? _loadCaptions(channel.subtitleUrl!)
          : null,
    );
    controller = newController;
    _viewTypeFor(newController);
    _watchRestartLoop(newController, channel);
    switching = false;
    playingSince = DateTime.now();
    notifyListeners();
    if (isLive && session == null && savedPositionMs == 0) {
      unawaited(newController.play());
    }

    initFuture = newController
        .initialize()
        .then((_) async {
      PerfDiagnostics.mark('videoInit');
      if (controller != newController) return;
      if (session != null) _catchupStarted(session, newController);
      await VodBuffering.configure(newController, channel);
      if (controller != newController) return;
      if (session == null) unawaited(_startTimeshift(newController, channel));
      if (savedPositionMs > 0) {
        var seekMs = savedPositionMs;

        if (_storage.isResumeFraction(channel.id)) {
          seekMs = (savedPositionMs /
                  StorageService.resumeFractionScale *
                  newController.value.duration.inMilliseconds)
              .round();
          await _storage.clearResumeFraction(channel.id);
        }
        await newController.seekTo(Duration(milliseconds: seekMs));
      }

      if (controller == newController) {
        notifyListeners();
        await SchedulerBinding.instance.endOfFrame;

        if (!NativeVideoSurface.active || textureVideo) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }

      if (controller != newController) return;
      if (session != null) {
        await CatchupSession.markFinite(newController);
        if (controller != newController) return;

        _watchCatchupEnd(newController, session);
        if (session.startOffset > Duration.zero) {
          await _seekToCatchupStart(newController, session);
        }
        if (controller != newController) return;
      }

      if (speed != PlaybackSpeed.normal) {
        await newController.setPlaybackSpeed(speed);
      }
      await newController.play();
      _watchSpeed(newController);
      unawaited(AudioTrackPreferences.apply(_storage, channel, newController,
          isCurrent: () => controller == newController));

      unawaited(WakelockPlus.enable());

      if (!channel.transientPlayback) {
        unawaited(WatchTracker.instance.startedChannel(channel));
      } else {
        _watchOneOffQueueEnd(newController, channel);
      }

      SiloSessions.instance.playing(channel.url, () {
        final c = controller;
        if (c != newController || !c!.value.isInitialized) return null;
        return (position: c.value.position, paused: !c.value.isPlaying);
      });
      if (isLive) unawaited(_recordRealResolution(newController, channel));
      unawaited(DisplayMatch.start(
          _storage,
          newController,
          () =>
              controller == newController && currentChannel?.id == channel.id));

      await _storage.setLastChannelId(session?.live.id ?? channel.id);

      final duration = newController.value.duration;
      if (duration > Duration.zero) {
        await _storage.setLastDuration(channel.id, duration.inMilliseconds);
      }
      notifyListeners();
    }).catchError((e) async {
      if (session != null) {
        if (catchup == session) _onCatchupError(session, newController, e);
        return;
      }

      if ((await learnHlsHost(channel.url, e) ||
              unlearnHlsUrl(channel.url, e)) &&
          currentChannel?.id == channel.id) {
        currentChannel = null;
        unawaited(play(channel));
        return;
      }

      final sniff = await _sniffUnreadable(channel, e);
      if (currentChannel?.id != channel.id) return;

      if (sniff?.kind == 'link') {
        currentChannel = null;
        unawaited(play(channel.copyWith(url: sniff!.text)));
        return;
      }
      if (sniff?.kind == 'hls') {
        _hlsUrls.add(channel.url);
        currentChannel = null;
        unawaited(play(channel));
        return;
      }
      if (await _retryOnBackupServers(channel, e)) return;
      if (_retryOnCopy(channel)) return;
      error = sniff == null ? e.toString() : '$e\n${sniff.tag}';
      _noteTuliproxRefusal(channel, error!);
      notifyListeners();
    });

    _positionSaveTimer?.cancel();
    _positionSaveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _noteCatchupPlace();
      final c = controller;
      final ch = currentChannel;

      if (c != null &&
          ch != null &&
          !ch.transientPlayback &&
          c.value.isInitialized &&
          !ch.isLive &&

          !ArchiveReadyWatch.instance.isClip(ch.id, c.value.duration)) {
        _storage.setLastPosition(ch.id, c.value.position.inMilliseconds);
        final duration = c.value.duration;
        if (duration > Duration.zero) {
          _storage.setLastDuration(ch.id, duration.inMilliseconds);

          unawaited(Tuliprox.instance
              .noteVodProgress(ch, c.value.position, duration));

          final remaining = duration - c.value.position;
          final mode = _storage.getUpNextMode();
          final due = switch (mode) {
            'off' => false,
            'end' => c.value.isCompleted ||
                remaining <= const Duration(milliseconds: 500),
            _ => remaining <= const Duration(seconds: 30),
          };
          if (due && !_autoAdvanceDismissed) {
            final next = _nextInQueue;
            if (next != null) unawaited(play(next));
          }
        }
      }
    });

    notifyListeners();
  }

  Future<void> _recordRealResolution(
      VideoPlayerHdrController c, Channel channel) async {
    for (final wait in const [Duration(seconds: 4), Duration(seconds: 12)]) {
      await Future<void>.delayed(wait);
      if (controller != c ||
          currentChannel?.id != channel.id ||
          !c.value.isInitialized) {
        return;
      }
      final size = c.value.size;
      Real4kChannels.record(
          channel.id, size.width.round(), size.height.round());

      if (wait.inSeconds == 12 && size.height >= 240) {
        unawaited(_playlistManager.recordMeasured(
            channel,
            ProbeResult(
                ok: true,
                at: DateTime.now(),
                width: size.width.round(),
                height: size.height.round())));
      }
    }
  }

  Future<void> playCatchup(Channel live, DateTime at,
      {bool retry = false, bool toProgrammeEnd = true}) async {
    final gen = ++_catchupGen;
    final now = clock();
    if (!live.hasCatchup || now.difference(at) < CatchupSession.liveEdge) {
      return _playLive(live);
    }
    final oldest = CatchupSession.oldest(live, now);
    final from = at.isBefore(oldest) ? oldest : at;
    final start = CatchupSession.floorToMinute(from);
    final span = CatchupSession.spanFrom(start, now);
    final url = CatchupSession.linkFor(live, _profileFor(live.playlistId),
        start: start, span: span, now: now, ext: catchupFormat.extFor(live));
    if (url == null) {
      debugPrint('Catchup: no link for ${live.name} (${live.catchupKind})');
      error = tr('Catch-up is not available for this channel.');
      notifyListeners();
      return;
    }
    if (gen != _catchupGen) return;
    final ch = CatchupSession.channelFor(live, start, url);
    if (!retry) _catchupErrors.clear();
    final guide = catchupGuide;
    final until =
        toProgrammeEnd && guide != null && !_storage.getCatchupKeepPlaying()
            ? CatchupSession.programmeAt(guide(live), from)?.stop
            : null;
    _pendingCatchup = CatchupSession(
        live: live,
        requestStart: start,
        channel: ch,
        startOffset: from.difference(start),
        until: until);

    if (currentChannel?.id == ch.id) currentChannel = null;
    final profile = _profileFor(live.playlistId);
    debugPrint('Catchup: ${live.name} from ${start.toIso8601String()} '
        '+${from.difference(start).inSeconds}s, ${span.inMinutes} min · '
        '${live.catchupKind?.name} ${CatchupSession.linkShape(url)} · '
        'server offset ${profile?.serverTimeOffsetMinutes ?? '-'} min · '
        'archive ${live.catchupDays} d');

    unawaited(_recordRecentlyPlayed(live));
    _catchupAskedAt = now;
    await play(ch);
  }

  void _noteCatchupPlace({bool leaving = false}) {
    final s = catchup;
    final c = controller;
    final guide = catchupGuide;
    if (s == null ||
        c == null ||
        guide == null ||
        !c.value.isInitialized ||
        currentChannel?.id != s.channel.id ||

        c.value.position < s.startOffset) {
      return;
    }
    try {
      CatchupResume.noteSession(s, guide(s.live), s.playhead(c.value.position),
          leaving: leaving);
    } catch (e) {
      debugPrint('Catchup: place not noted ($e)');
    }
  }

  Future<void> backToLive() async {
    final s = catchup ?? _pendingCatchup;
    _catchupGen++;
    if (s == null) return;
    await _playLive(s.live);
  }

  Future<void> seekPlayer(VideoPlayerHdrController c, Duration target) async {
    final s = catchup;
    if (s == null ||
        c != controller ||
        currentChannel?.id != s.channel.id ||
        _catchupIsHls(s)) {
      return c.seekTo(target);
    }
    final position = c.value.position;
    final ahead = ((await statsOf(c))?['bufferedMs'] as num?)?.toInt();
    if (controller != c || catchup != s) return;
    if (CatchupFormat.seekInMemory(position, target, ahead)) {
      return c.seekTo(target);
    }
    final at = s.playhead(target);
    debugPrint('Catchup: skip ${_clockText(position)} -> '
        '${_clockText(target)} is outside what is loaded '
        '(${((ahead ?? 0) / 1000).toStringAsFixed(1)} s ahead): a new request '
        'from ${at.toUtc().toIso8601String()}');
    await playCatchup(s.live, at, toProgrammeEnd: s.until != null);
  }

  static const _catchupStartWait = Duration(seconds: 15);
  static const _catchupStartStall = Duration(seconds: 2);
  static const _catchupStartPoll = Duration(milliseconds: 200);

  Future<void> _seekToCatchupStart(
      VideoPlayerHdrController c, CatchupSession s) async {
    final target = s.startOffset;
    if (!_catchupIsHls(s)) {
      final watch = Stopwatch()..start();
      var waited = Duration.zero;
      var still = Duration.zero;
      int? last;
      while (true) {
        final ahead = ((await statsOf(c))?['bufferedMs'] as num?)?.toInt();
        if (controller != c || catchup != s) return;

        if (c.value.hasError) return;
        final position = c.value.position;
        if (CatchupFormat.seekInMemory(position, target, ahead)) {
          if (waited > Duration.zero) {
            debugPrint('Catchup: start point +${target.inSeconds}s downloaded '
                'after ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}'
                ' s, seeking in memory');
          }
          break;
        }
        final got = ahead ?? 0;
        still = last != null && got <= last
            ? still + _catchupStartPoll
            : Duration.zero;
        last = got;
        if (waited >= _catchupStartWait || still >= _catchupStartStall) {
          debugPrint('Catchup: start point +${target.inSeconds}s not '
              'downloaded after '
              '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s '
              '(${(got / 1000).toStringAsFixed(1)} s ahead), seeking in the '
              'file');
          break;
        }
        await Future<void>.delayed(_catchupStartPoll);
        waited += _catchupStartPoll;
      }
    }
    await c.seekTo(target);
  }

  static bool _catchupIsHls(CatchupSession s) {
    final url = s.channel.url;
    return CatchupFormat.isHls(s) ||
        url.toLowerCase().contains('m3u8') ||
        _streamUsesHls(url);
  }

  static String _clockText(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Future<void> _playLive(Channel live) async {
    _pendingCatchup = null;
    debugPrint('Catchup: back to live ${live.name}');
    final c = controller;

    if (currentChannel?.id == live.id && c != null) {
      _livePausedAt = null;
      await c.play();
      notifyListeners();
      return;
    }
    await play(live);
  }

  Future<void> reconnectAfterServerSwitch(Duration after, String name,
      [ServerHold? hold]) async {
    final gen = ++_serverSwitchGen;
    final c = controller;
    final ch = currentChannel;
    if (c == null ||
        ch == null ||
        !ch.isLive ||
        catchup != null ||
        !c.value.isPlaying) {
      return;
    }
    final start = clock();
    bool stillOn() =>
        gen == _serverSwitchGen &&
        controller == c &&
        currentChannel?.id == ch.id &&
        currentChannel?.url == ch.url &&
        catchup == null &&
        !(_viewerPausedAt != null && !_viewerPausedAt!.isBefore(start));
    debugPrint('SourceSwitch: Dispatcharr switched to $name, reconnecting in '
        '${after.inSeconds} s');
    await Future<void>.delayed(after);
    if (!stillOn()) {
      debugPrint('SourceSwitch: channel changed or paused, no reconnect');
      return;
    }

    final openUrl = await openUrlFor?.call(ch) ?? ch.url;
    if (openUrl != ch.url) {
      debugPrint('SourceSwitch: playing from a recording, no reconnect');
      return;
    }
    final release = hold == null ? null : await hold(ch);
    if (hold != null && release == null) {
      debugPrint('SourceSwitch: the channel could not be held, no reconnect');
      return;
    }
    try {
      if (!stillOn()) return;
      if (await _reuseNativeLive(ch, openUrl, false)) {
        debugPrint('SourceSwitch: reconnected (same player)');
        return;
      }
      if (!stillOn()) return;

      currentChannel = null;
      await play(ch, recordHistory: false);
      await initFuture?.timeout(const Duration(seconds: 20), onTimeout: () {});
      debugPrint('SourceSwitch: reconnected (new player)');
    } catch (e) {
      debugPrint('SourceSwitch: reconnect failed ($e)');
    } finally {
      await release?.call();
    }
  }

  int _serverSwitchGen = 0;

  int _switchWatchGen = 0;

  int _switchWatches = 0;

  DateTime? _viewerPausedAt;

  static const _statsChannel = MethodChannel('vespertv/stats');

  Future<bool> watchSourceSwitch({void Function()? onPicture}) async {
    _switchWatches++;
    try {
      return await _watchSourceSwitch(onPicture);
    } finally {
      _switchWatches--;
    }
  }

  Future<bool> _watchSourceSwitch(void Function()? onPicture) async {
    final c = controller;
    final ch = currentChannel;
    if (c == null ||
        ch == null ||
        kIsWeb ||
        !(Platform.isAndroid || debugSourceSwitchAnywhere)) {
      return false;
    }
    final gen = ++_switchWatchGen;
    final start = clock();
    final id = SubtitleTracks.playerIdOf(c);
    Future<Map<Object?, Object?>?> stats() async {
      try {
        return await _statsChannel
            .invokeMapMethod<Object?, Object?>('getStats', {'playerId': id});
      } catch (_) {
        return null;
      }
    }

    final first = await stats();
    final bufferedMs = (first?['bufferedMs'] as num?)?.toInt() ?? 0;
    var arrival = start.add(Duration(milliseconds: bufferedMs));
    debugPrint(
        'SourceSwitch: lands in ~${(bufferedMs / 1000).toStringAsFixed(1)} s');

    int? lastFrames;
    if (await _skipToNewSource(c, gen, start, bufferedMs)) {
      arrival = clock();
      lastFrames = ((await stats())?['rendered'] as num?)?.toInt();
    }
    var told = false;
    void tell() {
      if (told) return;
      told = true;
      onPicture?.call();
    }

    final deadline = arrival.add(const Duration(seconds: 25));
    var stuckPolls = 0;
    var movingPolls = 0;
    var nudges = 0;
    while (clock().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (gen != _switchWatchGen) return false;
      if (controller != c || currentChannel?.id != ch.id) return false;
      final now = clock();
      final m = await stats();
      final frames = (m?['rendered'] as num?)?.toInt();
      final known = frames != null && lastFrames != null;
      final moved = frames != null && lastFrames != null && frames > lastFrames;
      lastFrames = frames ?? lastFrames;
      final viewerPaused =
          _viewerPausedAt != null && _viewerPausedAt!.isAfter(start);
      if (viewerPaused) return false;

      final early = now.isBefore(arrival.subtract(const Duration(seconds: 1)));
      if (!c.value.isPlaying) {
        if (early) {
          stuckPolls = movingPolls = 0;
          continue;
        }
        if (nudges >= 3) return false;
        nudges++;
        debugPrint('SourceSwitch: paused on its own, Play');
        await c.play();
        stuckPolls = 0;
        continue;
      }
      if (moved) {
        stuckPolls = 0;
        if (!now.isBefore(arrival)) {
          if (!told) {
            debugPrint('SourceSwitch: new picture after '
                '${now.difference(start).inMilliseconds} ms');
          }
          tell();
        }

        if (++movingPolls >= 4 && now.isAfter(arrival)) {
          debugPrint('SourceSwitch: landed after '
              '${now.difference(start).inMilliseconds} ms, $nudges nudge(s)');
          tell();
          notifyListeners();
          return true;
        }
        continue;
      }
      movingPolls = 0;
      if (!known) continue;
      if (++stuckPolls >= 3 && nudges < 3) {
        nudges++;
        stuckPolls = 0;
        debugPrint('SourceSwitch: picture stuck'
            '${early ? ' (landed early)' : ''}, Pause/Play');
        await c.pause();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (controller != c) return false;
        await c.play();
      }
    }
    debugPrint(
        'SourceSwitch: no steady picture by the deadline, $nudges nudge(s)');
    return false;
  }

  @visibleForTesting
  static bool debugSourceSwitchAnywhere = false;

  static const _skipQueueMs = 4000;

  static const _skipUnreadMs = 6000;

  Future<bool> _skipToNewSource(VideoPlayerHdrController c, int gen,
      DateTime start, int bufferedMs) async {
    if (bufferedMs < _skipQueueMs) return false;
    if (_timeshiftPlayer != c || timeshift.value == null) {
      debugPrint('SourceSwitch: no Live pause & rewind copy, the old source '
          'plays out');
      return false;
    }

    final before = timeshift.value ?? await LiveTimeshift.state(c);
    if (before == null || !before.on) return false;
    final unreadMs = before.behind.inMilliseconds - bufferedMs;
    if (unreadMs > _skipUnreadMs) {
      debugPrint('SourceSwitch: ${before.behind.inSeconds} s behind live on '
          'purpose (paused or rewound), the old source plays out');
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (gen != _switchWatchGen || controller != c || _timeshiftPlayer != c) {
      return false;
    }
    if (_viewerPausedAt != null && _viewerPausedAt!.isAfter(start)) {
      return false;
    }
    final next = await LiveTimeshift.jump(c, const Duration(days: 1));
    if (gen != _switchWatchGen || controller != c) return false;
    if (next == null || !next.on) {
      debugPrint('SourceSwitch: the copy could not jump, the old source '
          'plays out');
      return false;
    }
    if (_timeshiftPlayer == c) {

      _timeshiftAtLive(next.behind);
      timeshift.value =
          next.tracked(_timeshiftOwnDelay, wentBack: _timeshiftAway);
    }
    if (!c.value.isPlaying) await c.play();
    debugPrint('SourceSwitch: skipped ~${(bufferedMs / 1000).round()} s of '
        'the old source in the copy, now ${next.behind.inSeconds} s behind '
        'live');
    return true;
  }

  Future<void> togglePlayPause() async {
    final c = controller;
    final ch = currentChannel;
    if (c == null) return;
    if (c.value.isPlaying) {
      _viewerPausedAt = clock();

      if (_timeshiftPlayer == c && !_timeshiftAway) {
        _timeshiftAway = true;
        _timeshiftAwayByPause = true;
      }
      if (ch != null && ch.hasCatchup) _livePausedAt = clock();
      await c.pause();
      notifyListeners();
      return;
    }
    final pausedAt = _livePausedAt;
    _livePausedAt = null;

    final ts = timeshift.value;
    final kept = ts != null &&
        pausedAt != null &&
        clock().difference(pausedAt) < ts.window - const Duration(seconds: 10);
    if (!kept &&
        ch != null &&
        ch.hasCatchup &&
        pausedAt != null &&
        clock().difference(pausedAt) > timeshiftAfter) {
      await playCatchup(ch, pausedAt, toProgrammeEnd: false);
      return;
    }
    await c.play();
    notifyListeners();
  }

  final timeshift = ValueNotifier<TimeshiftState?>(null);

  final timeshiftTarget = ValueNotifier<Duration?>(null);

  VideoPlayerHdrController? _timeshiftPlayer;
  Timer? _timeshiftPoll;
  Timer? _timeshiftCommit;
  Duration? _timeshiftFrom;
  Duration _timeshiftDelta = Duration.zero;
  String? _timeshiftNoteSaid;

  Duration _timeshiftOwnDelay = Duration.zero;
  final List<Duration> _timeshiftRecent = [];
  static const _ownDelayPolls = 30;

  bool _timeshiftAway = false;

  bool _timeshiftAwayByPause = false;

  static const ownDelayMax = Duration(seconds: 15);

  static const _ownDelayEdge = Duration(seconds: 3);
  bool _ownDelaySaid = false;

  void _timeshiftAtLive(Duration behind) {
    _timeshiftAway = false;
    _timeshiftAwayByPause = false;
    _timeshiftRecent
      ..clear()
      ..add(behind);
    _timeshiftOwnDelay = behind;
  }

  Future<void> _startTimeshift(
      VideoPlayerHdrController c, Channel channel) async {
    _stopTimeshift();
    if (!LiveTimeshift.supported ||
        !channel.isLive ||
        channel.transientPlayback ||
        catchup != null) {
      return;
    }
    if (LiveTimeshift.minutes <= 0) {
      debugPrint('Timeshift: off (setting)');
      return;
    }
    final why = await LiveTimeshift.arm(c);
    if (controller != c || currentChannel?.id != channel.id) return;
    if (why != null) {
      debugPrint('Timeshift: off ($why)');
      return;
    }
    debugPrint('Timeshift: on, ${LiveTimeshift.minutes} min kept');
    _timeshiftPlayer = c;
    _timeshiftNoteSaid = null;
    _timeshiftPoll = Timer.periodic(
        const Duration(seconds: 1), (_) => unawaited(_pollTimeshift()));
  }

  Future<void> _pollTimeshift() async {
    final c = _timeshiftPlayer;
    if (c == null || controller != c || catchup != null) {
      _stopTimeshift();
      return;
    }
    final s = await LiveTimeshift.state(c);
    if (_timeshiftPlayer != c) return;
    if (s == null || !s.on) {
      timeshift.value = null;
    } else {

      if (_timeshiftAway &&
          _timeshiftAwayByPause &&
          c.value.isPlaying &&
          s.behind <= _timeshiftOwnDelay + TimeshiftState.liveEdge) {
        _timeshiftAway = false;
        _timeshiftAwayByPause = false;
      }
      if (!_timeshiftAway) {
        _timeshiftRecent.add(s.behind);
        if (_timeshiftRecent.length > _ownDelayPolls) {
          _timeshiftRecent.removeAt(0);
        }
        _timeshiftOwnDelay = _timeshiftRecent.reduce((a, b) => a > b ? a : b);
        if (!_ownDelaySaid && _timeshiftRecent.length >= 10) {
          _ownDelaySaid = true;
          debugPrint('Timeshift: the channel plays '
              '${_timeshiftOwnDelay.inSeconds} s behind the newest part '
              'received (its own delay, shown as live)');
        }
      }
      timeshift.value = s.tracked(_timeshiftOwnDelay, wentBack: _timeshiftAway);
    }
    final note = s?.note;
    if (note != null && note != _timeshiftNoteSaid) {
      _timeshiftNoteSaid = note;
      debugPrint('Timeshift: $note');
    }
  }

  void _stopTimeshift() {
    _timeshiftPoll?.cancel();
    _timeshiftPoll = null;
    _timeshiftCommit?.cancel();
    _timeshiftCommit = null;
    _timeshiftPlayer = null;
    _timeshiftFrom = null;
    _timeshiftDelta = Duration.zero;
    _timeshiftAway = false;
    _timeshiftAwayByPause = false;
    _timeshiftRecent.clear();
    _timeshiftOwnDelay = Duration.zero;
    _ownDelaySaid = false;
    timeshiftTarget.value = null;
    timeshift.value = null;
  }

  void timeshiftNudge(Duration delta) {
    final s = timeshift.value;
    if (s == null || _timeshiftPlayer == null) return;
    final from = _timeshiftFrom ??= s.away;
    _timeshiftDelta += delta;
    final live = liveChannel;
    final most = live != null && live.hasCatchup && live.catchupDays > 0
        ? Duration(days: live.catchupDays)
        : s.reach;
    var target = from - _timeshiftDelta;
    if (target > most) target = most;
    if (target < Duration.zero) target = Duration.zero;
    _timeshiftDelta = from - target;
    timeshiftTarget.value = target;
    _timeshiftCommit?.cancel();
    _timeshiftCommit = Timer(
        const Duration(milliseconds: 700), () => unawaited(_commitTimeshift()));
  }

  Future<void> _commitTimeshift() async {
    _timeshiftCommit?.cancel();
    _timeshiftCommit = null;
    final target = timeshiftTarget.value;
    final delta = _timeshiftDelta;
    final c = _timeshiftPlayer;
    final s = timeshift.value;
    _timeshiftFrom = null;
    _timeshiftDelta = Duration.zero;
    if (target == null || c == null || controller != c || s == null) {
      timeshiftTarget.value = null;
      return;
    }
    await _timeshiftLand(c, s, target, delta);
  }

  Future<void> timeshiftGoTo(Duration behind) async {
    final c = _timeshiftPlayer;
    final s = timeshift.value;
    if (c == null || s == null || controller != c) return;
    _timeshiftCommit?.cancel();
    _timeshiftCommit = null;
    _timeshiftFrom = null;
    _timeshiftDelta = Duration.zero;
    await _timeshiftLand(c, s, behind, s.away - behind);
  }

  Future<void> _timeshiftLand(VideoPlayerHdrController c, TimeshiftState s,
      Duration target, Duration delta) async {
    final live = liveChannel;
    final back = target + s.ownDelay;
    if (back > s.available + const Duration(seconds: 5) &&
        live != null &&
        live.hasCatchup) {
      timeshiftTarget.value = null;
      debugPrint('Timeshift: ${back.inSeconds} s back is past the copy '
          '(${s.available.inSeconds} s), catch-up');
      await playCatchup(live, clock().subtract(back), toProgrammeEnd: false);
      return;
    }

    final toLive = target <= TimeshiftState.liveEdge && delta >= Duration.zero;
    final next = toLive
        ? await _jumpToOwnLive(c, s)
        : await LiveTimeshift.jump(c, delta);
    timeshiftTarget.value = null;
    debugPrint('Timeshift: jump ${delta.inSeconds} s -> '
        '${next?.behind.inSeconds ?? '?'} s behind the newest part'
        '${toLive ? ' (live)' : ''}');
    if (next != null && next.on && _timeshiftPlayer == c) {
      if (toLive) {
        _timeshiftAtLive(next.behind);
      } else {
        _timeshiftAway = true;
        _timeshiftAwayByPause = false;
      }
      timeshift.value =
          next.tracked(_timeshiftOwnDelay, wentBack: _timeshiftAway);
    }
  }

  Future<TimeshiftState?> _jumpToOwnLive(
      VideoPlayerHdrController c, TimeshiftState s) {
    final keep = s.ownDelay > ownDelayMax ? ownDelayMax : s.ownDelay;
    if (keep < _ownDelayEdge) {
      return LiveTimeshift.jump(c, const Duration(days: 1));
    }
    final ahead = s.behind - keep;
    if (ahead < const Duration(seconds: 1)) return Future.value(s);
    return LiveTimeshift.jump(c, ahead);
  }

  Future<void> timeshiftToLive() async {
    final c = _timeshiftPlayer;
    if (c == null) return;
    _timeshiftCommit?.cancel();
    _timeshiftCommit = null;
    _timeshiftFrom = null;
    _timeshiftDelta = Duration.zero;
    timeshiftTarget.value = null;
    final s = timeshift.value;
    final next = s == null
        ? await LiveTimeshift.jump(c, const Duration(days: 1))
        : await _jumpToOwnLive(c, s);
    debugPrint('Timeshift: back to live, '
        '${next?.behind.inSeconds ?? '?'} s behind the newest part (the '
        'channel\'s own delay)');
    if (next != null && next.on && _timeshiftPlayer == c) {
      _timeshiftAtLive(next.behind);
      timeshift.value =
          next.tracked(_timeshiftOwnDelay, wentBack: _timeshiftAway);
    }
    if (controller == c && !c.value.isPlaying) await c.play();
  }

  PlaylistProfile? _profileFor(String playlistId) {
    for (final p in _playlistManager.profiles) {
      if (p.id == playlistId) return p;
    }
    return null;
  }

  void _watchCatchupStart(CatchupSession? s) {
    _catchupSlowStart?.cancel();
    _catchupSlowStart = null;
    if (s == null || !CatchupFormat.isHls(s)) return;
    _catchupSlowStart = Timer(CatchupFormat.hlsPatience, () {
      final c = controller;
      if (catchup != s || c == null || c.value.isInitialized) return;
      catchupFormat.learnTs(s.live.playlistId,
          '.m3u8 gave no picture in ${CatchupFormat.hlsPatience.inSeconds} s');
      debugPrint('Catchup: .m3u8 still loading after '
          '${CatchupFormat.hlsPatience.inSeconds} s, asking again as .ts');
      unawaited(playCatchup(s.live, s.playhead(s.startOffset),
          retry: true, toProgrammeEnd: s.until != null));
    });
  }

  void _catchupStarted(CatchupSession s, VideoPlayerHdrController c) {
    _catchupSlowStart?.cancel();
    _catchupSlowStart = null;
    final asked = _catchupAskedAt;
    if (asked == null) return;
    final ms = clock().difference(asked).inMilliseconds;
    debugPrint('Catchup: ready after ${(ms / 1000).toStringAsFixed(1)} s '
        '(${CatchupFormat.extOf(s)})');

    unawaited(() async {
      final opens = (await DisplayMatch.statsOf(c))?['opens'];
      if (opens is String && opens.isNotEmpty) {
        debugPrint('Catchup: server requests $opens');
      }
    }());
  }

  void _watchOneOffQueueEnd(VideoPlayerHdrController c, Channel ch) {
    if (!(_upNextQueue?.any((q) => q.id == ch.id) ?? false)) return;
    late final VoidCallback listener;
    listener = () {
      if (controller != c || currentChannel?.id != ch.id) {
        c.removeListener(listener);
        return;
      }
      if (!c.value.isCompleted) return;
      c.removeListener(listener);
      final next = _nextInQueue;

      if (next == null ||
          _autoAdvanceDismissed ||
          _storage.getUpNextMode() == 'off') {
        return;
      }
      debugPrint('PlaybackService: one-off queue, next ${next.name}');
      unawaited(play(next, recordHistory: false));
    };
    c.addListener(listener);
  }

  void _watchCatchupEnd(VideoPlayerHdrController c, CatchupSession s) {
    late final VoidCallback listener;
    listener = () {
      if (controller != c || catchup != s) {
        c.removeListener(listener);
        return;
      }
      final v = c.value;
      if (v.hasError) {
        c.removeListener(listener);
        _onCatchupError(s, c, v.errorDescription ?? 'playback error');
      } else if (!s.endReached &&
          v.isPlaying &&
          s.pastEnd(s.playhead(v.position))) {

        s.endReached = true;
        debugPrint('Catchup: programme ended, paused');
        unawaited(c.pause());
        notifyListeners();
      } else if (v.isCompleted) {
        c.removeListener(listener);
        unawaited(_continueCatchup(s, v.position));
      }
    };
    c.addListener(listener);
  }

  Future<void> _continueCatchup(CatchupSession s, Duration position) async {
    final t = s.playhead(position);

    if (!s.endReached && s.pastEnd(t)) {
      s.endReached = true;
      notifyListeners();
      return;
    }

    if (position - s.startOffset < CatchupSession.minUsefulPlay ||
        clock().difference(t) < CatchupSession.liveEdge) {
      _catchupGen++;
      return _playLive(s.live);
    }
    await playCatchup(s.live, t,
        toProgrammeEnd: s.until != null && !s.endReached);
  }

  void _onCatchupError(CatchupSession s, VideoPlayerHdrController c, Object e) {
    final raw = e.toString();
    final status = httpStatusFromPlaybackError(raw);
    final position = c.value.isInitialized ? c.value.position : Duration.zero;
    debugPrint('Catchup: error at ${position.inSeconds}s '
        '(HTTP ${status ?? '-'}): ${raw.split('\n').first}');

    final notPlaylist = raw.contains('ERROR_CODE_PARSING_MANIFEST_MALFORMED');
    if (status == 400 || status == 404 || status == 410 || notPlaylist) {

      final live = s.live;
      if (CatchupFormat.isHls(s) && !catchupFormat.usesTs(live)) {
        _catchupSlowStart?.cancel();
        catchupFormat.learnTs(live.playlistId,
            notPlaylist ? '.m3u8 not a playlist' : '.m3u8 HTTP $status');
        debugPrint('Catchup: .m3u8 refused '
            '(${notPlaylist ? 'not a playlist' : 'HTTP $status'}), '
            'retrying as .ts');
        unawaited(playCatchup(live, s.playhead(s.startOffset),
            retry: true, toProgrammeEnd: s.until != null));
        return;
      }
      if (notPlaylist) {
        error = raw;
        notifyListeners();
        return;
      }
      error = tr('This programme is not available in catch-up.');
      notifyListeners();
      return;
    }
    final now = clock();
    _catchupErrors
        .removeWhere((t) => now.difference(t) > const Duration(seconds: 60));
    if (_catchupErrors.length >= 3) {
      error = raw;
      notifyListeners();
      return;
    }
    _catchupErrors.add(now);
    final at = s.playhead(position < s.startOffset ? s.startOffset : position);
    unawaited(playCatchup(s.live, at,
        retry: true, toProgrammeEnd: s.until != null && !s.endReached));
  }

  bool _reloadingCurrentChannel = false;

  bool _replaySame = false;

  static const _audioChannel = MethodChannel('vespertv/audio');
  static const _videoChannel = MethodChannel('vespertv/video');

  static Future<void> setVideoMediaOverlay(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _videoChannel
          .invokeMethod<void>('setMediaOverlay', {'enabled': enabled});
    } catch (e) {
      debugPrint('PlaybackService: video layering not set: $e');
    }
  }

  static Future<void> setAudioDelay(int ms) async {
    if (!Platform.isAndroid) return;
    try {
      await _audioChannel.invokeMethod<void>('setAudioDelay', {'ms': ms});
    } catch (e) {
      debugPrint('PlaybackService: audio delay not set: $e');
    }
  }

  static Future<void> setAudioPassthrough(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _audioChannel
          .invokeMethod<void>('setPassthrough', {'enabled': enabled});
    } catch (e) {
      debugPrint('PlaybackService: audio passthrough not set: $e');
    }
  }

  final Map<String, DateTime> _restartLoopReloads = {};
  final _restartLoopListeners = Expando<VoidCallback>();
  int _nativeZapGeneration = 0;

  Future<bool> _reuseNativeLive(Channel channel, String url,
      [bool recordHistory = true]) async {
    final c = controller;
    final previous = currentChannel;
    if (!NativeVideoSurface.active ||
        textureVideo ||
        !usesNativeSurface ||
        c == null ||
        !c.value.isInitialized ||
        c.value.hasError ||
        previous == null ||
        !previous.isLive ||
        !channel.isLive ||
        previous.subtitleUrl != null ||
        channel.subtitleUrl != null ||

        channel.httpHeaders.isNotEmpty) {
      return false;
    }
    final generation = ++_nativeZapGeneration;
    currentChannel = channel;
    Tuliprox.instance.noteStarted(channel);
    _checkTuliproxSlate(channel);
    error = null;
    reconnectStatus = null;
    notifyListeners();
    try {
      final liveUrl = LiveStreamFormat.urlFor(url);
      if (liveUrl != url) debugPrint('StreamFormat: HLS (playlist setting)');

      // ignore: invalid_use_of_visible_for_testing_member
      // ignore: invalid_use_of_visible_for_testing_member
      final textureId = c.playerId;

      final response = await NativeVideoSurface.replaceLive(textureId, liveUrl,
          hls: _streamUsesHls(liveUrl) || liveUrl != url,
          headers: PlaylistDns.instance.streamHeaders(channel));
      if (generation != _nativeZapGeneration ||
          controller != c ||
          currentChannel?.id != channel.id) {
        return true;
      }
      if (response?['accepted'] != true) {
        currentChannel = previous;
        return false;
      }
      final width = (response?['width'] as num?)?.toDouble() ?? 0;
      final height = (response?['height'] as num?)?.toDouble() ?? 0;
      c.value = c.value.copyWith(
          position: Duration.zero,
          duration: Duration.zero,
          buffered: [],
          size: width > 0 && height > 0 ? Size(width, height) : c.value.size,
          isCompleted: false,
          errorDescription: null);
      pendingResumeChannel = null;
      playingSince = DateTime.now();
      _autoAdvanceDismissed = false;
      _watchRestartLoop(c, channel);

      unawaited(_storage.setLastChannelId(channel.id));
      if (recordHistory) unawaited(_recordRecentlyPlayed(channel));
      unawaited(_recordRealResolution(c, channel));
      unawaited(DisplayMatch.start(_storage, c,
          () => controller == c && currentChannel?.id == channel.id));
      unawaited(_startTimeshift(c, channel));
      debugPrint('NativeSurface: reused live player for channel zap');
      unawaited(NativeVideoSurface.logDiagnostics());
      notifyListeners();
      return true;
    } catch (e) {
      if (generation != _nativeZapGeneration ||
          controller != c ||
          currentChannel?.id != channel.id) {
        return true;
      }

      debugPrint(
          'NativeSurface: live reuse failed; recreating player (${e.runtimeType})');
      currentChannel = previous;
      return false;
    }
  }

  void _watchRestartLoop(VideoPlayerHdrController c, Channel channel) {
    final previous = _restartLoopListeners[c];
    if (previous != null) c.removeListener(previous);
    late final VoidCallback listener;
    listener = () {
      final raw = c.value.errorDescription;
      if (raw == null || !raw.contains('[RESTART_LOOP')) return;
      c.removeListener(listener);
      if (controller != c || currentChannel?.id != channel.id) return;
      final live = channel.isLive;
      debugPrint('PlaybackService: ${live ? 'live' : 'vod'} $raw');
      final now = DateTime.now();
      final last = _restartLoopReloads[channel.id];
      if (!live ||
          (last != null && now.difference(last) < const Duration(minutes: 2))) {

        if (live && _retryOnCopy(channel)) return;
        error = raw;
        notifyListeners();
        return;
      }
      _restartLoopReloads[channel.id] = now;
      reconnectStatus = tr('Reconnecting...');
      notifyListeners();
      Future<void>.delayed(_backupServerDelay, () {
        if (controller == c && currentChannel?.id == channel.id) {
          unawaited(reloadCurrentChannel());
        }
      });
    };
    c.addListener(listener);
    _restartLoopListeners[c] = listener;
  }

  DateTime? _hiddenAt;
  String? _liveWhenHidden;

  void noteHidden() {
    if (_hiddenAt != null) return;
    _hiddenAt = clock();
    final c = controller;
    final ch = currentChannel;
    _liveWhenHidden = c != null &&
            ch != null &&
            ch.isLive &&
            catchup == null &&
            c.value.isInitialized &&
            c.value.isPlaying
        ? ch.id
        : null;
  }

  Future<void> comeBack() async {
    final at = _hiddenAt;
    final liveId = _liveWhenHidden;
    _hiddenAt = null;
    _liveWhenHidden = null;
    if (at == null || liveId == null) return;
    final away = clock().difference(at);
    final ch = currentChannel;
    final reload = LiveComeback.reloads(
        away: away,
        playedLive: true,
        sameChannel: ch != null && ch.id == liveId && catchup == null);
    final label = LiveComeback.awayLabel(away);
    if (!reload) {
      debugPrint('LiveComeback: away $label, carrying on');
      return;
    }
    debugPrint('LiveComeback: away $label, reloading ${ch!.name} at live');

    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (currentChannel?.id != liveId || catchup != null) return;
    await reloadCurrentChannel();
  }

  Future<void> reloadCurrentChannel() async {
    final channel = currentChannel;
    if (channel == null ||
        controller == null ||
        !channel.isLive ||
        _reloadingCurrentChannel) {
      return;
    }
    _reloadingCurrentChannel = true;
    reconnectStatus = tr('Reconnecting...');
    error = null;
    notifyListeners();

    final url = await openUrlFor?.call(channel) ?? channel.url;

    if (currentChannel?.id == channel.id &&
        await _reuseNativeLive(channel, url, false)) {
      debugPrint('Reload: same player, same decoder');
      _reloadingCurrentChannel = false;
      reconnectStatus = null;
      notifyListeners();
      return;
    }
    if (currentChannel?.id != channel.id) {
      _reloadingCurrentChannel = false;
      return;
    }

    final playing = controller?.value.size ?? Size.zero;
    if (math.max(playing.width, playing.height) >= 3000 ||
        Real4kChannels.contains(channel.id)) {
      debugPrint('Reload: 4K, the old player goes first (one 4K decoder)');
      _replaySame = true;
      try {
        await play(channel, recordHistory: false);
      } finally {
        _replaySame = false;
        _reloadingCurrentChannel = false;
      }
      return;
    }

    final newController = createController(url,
        httpHeaders: PlaylistDns.instance.streamHeaders(channel));
    try {
      _viewTypeFor(newController);
      final future = newController.initialize();
      initFuture = future;
      await future;
      if (currentChannel?.id != channel.id) {
        unawaited(newController.dispose());
        return;
      }

      final previous = controller;
      controller = newController;
      _watchRestartLoop(newController, channel);
      await newController.play();
      unawaited(AudioTrackPreferences.apply(_storage, channel, newController,
          isCurrent: () => controller == newController));
      unawaited(previous?.dispose());
      reconnectStatus = null;
      error = null;
      notifyListeners();
    } catch (e) {
      unawaited(newController.dispose());

      final sniff = await _sniffUnreadable(channel, e);
      if (currentChannel?.id != channel.id) return;
      reconnectStatus = null;
      error = sniff == null || sniff.kind == 'hls' || sniff.kind == 'link'
          ? e.toString()
          : '$e\n${sniff.tag}';
      _noteTuliproxRefusal(channel, error!);
      notifyListeners();
    } finally {
      _reloadingCurrentChannel = false;
    }
  }

  static void _announce(String message) {
    final features =
        SchedulerBinding.instance.platformDispatcher.accessibilityFeatures;
    if (!features.accessibleNavigation) return;
    // ignore: deprecated_member_use
    SemanticsService.announce(message, TextDirection.ltr);
  }

  final _copyFallback = ChannelCopyFallback();

  String? copyFallbackName;
  String? _copyFallbackFor;

  bool _retryOnCopy(Channel channel) {
    if (!_storage.getCopyFallback()) return false;
    final copy = _copyFallback.next(
        channel, _playlistManager.failoverCandidatesFor(channel));
    if (copy == null || currentChannel?.id != channel.id) return false;
    copyFallbackName = copy.name;
    _copyFallbackFor = channel.id;
    debugPrint('PlaybackService: copy fallback -> ${copy.name}');
    reconnectStatus = tr('Trying another copy: {name}', {'name': copy.name});
    error = null;
    notifyListeners();
    currentChannel = null;

    unawaited(play(channel.copyWith(
        url: copy.url,
        httpHeaders: PlaylistUserAgent.instance.channelHeaders(copy))));
    return true;
  }

  static const _backupServerDelay = Duration(seconds: 3);

  Future<bool> _retryOnBackupServers(Channel channel, Object failure) async {
    if (!channel.isLive) return false;
    if (isDecoderPlaybackError(failure.toString())) return false;

    PlaylistProfile? profile;
    for (final p in _playlistManager.profiles) {
      if (p.id == channel.playlistId) {
        profile = p;
        break;
      }
    }
    if (profile == null || !profile.isXtream) return false;

    final candidates = LiveBackupServers.candidatesFor(profile, channel.url);
    if (candidates.isEmpty) return false;

    for (var i = 0; i < candidates.length; i++) {

      if (currentChannel?.id != channel.id) return false;

      final server = candidates[i];
      reconnectStatus = tr(
          'Trying to reconnect on backup servers ({p}/{candidates})...',
          {'p': i + 1, 'candidates': candidates.length});
      error = null;
      notifyListeners();
      await Future<void>.delayed(_backupServerDelay);
      if (currentChannel?.id != channel.id) return false;

      final retryUrl = LiveBackupServers.swapOrigin(channel.url, server);
      final retryController = streamController(retryUrl,
          httpHeaders: PlaylistDns.instance.streamHeaders(channel));
      try {
        _viewTypeFor(retryController);
        final future = retryController.initialize();
        initFuture = future;
        await future;
        await VodBuffering.configure(retryController, channel);

        if (currentChannel?.id != channel.id) {
          unawaited(retryController.dispose());
          return false;
        }

        final previous = controller;
        controller = retryController;
        _watchRestartLoop(retryController, channel);
        await retryController.play();
        unawaited(AudioTrackPreferences.apply(
            _storage, channel, retryController,
            isCurrent: () => controller == retryController));
        unawaited(previous?.dispose());
        reconnectStatus = null;
        error = null;
        unawaited(_playlistManager.rememberWorkingServer(profile.id, server));
        notifyListeners();
        return true;
      } catch (_) {
        unawaited(retryController.dispose());
      }
    }

    reconnectStatus = null;
    notifyListeners();
    return false;
  }

  Future<void> handOverScheduledRecording(
      Channel channel, Future<void> Function() waitForRecorder,
      {required bool Function() canResume}) async {
    if (currentChannel?.id != channel.id ||
        !channel.isLive ||
        catchup != null) {
      return;
    }
    final generation = _playGen + 1;
    await stop();
    if (generation != _playGen) return;
    await waitForRecorder();
    if (generation != _playGen || currentChannel != null || !canResume()) {
      return;
    }
    await play(channel);
  }

  ({Channel channel, VideoPlayerHdrController controller})? releaseLive() {
    final c = liveHandover;
    final ch = currentChannel;
    if (c == null || ch == null) return null;
    _nativeZapGeneration++;
    _playGen++;
    _catchupGen++;
    _pendingCatchup = null;
    _cancelNativeSwitchHolds();
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
    controller = null;
    initFuture = null;
    playingSince = null;
    currentChannel = null;
    reconnectStatus = null;
    pendingResumeChannel = null;
    notifyListeners();
    return (channel: ch, controller: c);
  }

  static Future<bool> canHandOverToMultiview(VideoPlayerHdrController c) async {
    final platform = VideoPlayerPlatform.instance;
    if (platform is AndroidVideoPlayer) {
      try {
        return !await platform
            .isAudioPassthroughEnabled(SubtitleTracks.playerIdOf(c));
      } catch (e) {
        debugPrint('Multiview: passthrough check failed ($e), reopening');
        return false;
      }
    }
    return true;
  }

  VideoPlayerHdrController? get liveHandover {
    final c = controller;
    final ch = currentChannel;
    if (c == null ||
        ch == null ||
        !ch.isLive ||
        catchup != null ||
        error != null ||
        !c.value.isInitialized) {
      return null;
    }
    return c;
  }

  Future<void> adoptLive(Channel channel, VideoPlayerHdrController c) async {
    if (controller != null && controller != c) await stop();
    _playGen++;
    controller = c;
    currentChannel = channel;
    PlaybackSpeed.instance.playing(channel);
    initFuture = Future<void>.value();
    playingSince = DateTime.now();
    error = null;
    reconnectStatus = null;
    switching = false;
    _watchRestartLoop(c, channel);
    await c.setVolume(1.0);
    unawaited(WakelockPlus.enable());

    unawaited(DisplayMatch.start(_storage, c, () => controller == c));
    notifyListeners();
    await _storage.setLastChannelId(channel.id);
  }

  void _noteTuliproxRefusal(Channel channel, String raw) {
    final reason = tuliproxReasonOf(raw);
    if (reason == null) return;
    unawaited(Tuliprox.instance.noteFallback(channel, reason).then((fresh) {
      if (fresh && error != null && currentChannel?.url == channel.url) {
        notifyListeners();
      }
    }));
  }

  void _checkTuliproxSlate(Channel channel) {
    if (kIsWeb || !Platform.isAndroid) return;
    if (Tuliprox.instance.refOf(channel) == null) return;
    _readTuliproxHeaders(channel, const Duration(milliseconds: 1500));
    _readTuliproxHeaders(channel, const Duration(seconds: 4));
  }

  void _readTuliproxHeaders(Channel channel, Duration after) {
    Future<void>.delayed(after, () async {
      final c = controller;
      if (c == null ||
          currentChannel?.url != channel.url ||
          !c.value.isInitialized) {
        return;
      }
      try {
        final m = await _statsChannel.invokeMapMethod<Object?, Object?>(
            'getStats', {'playerId': SubtitleTracks.playerIdOf(c)});
        if (currentChannel?.url != channel.url) return;
        final uid = int.tryParse('${m?['streamUid'] ?? ''}');
        if (uid != null) Tuliprox.instance.noteOwnUid(channel, uid);
        final reason = m?['fallback'] as String?;
        if (reason == null || reason.isEmpty) return;
        await Tuliprox.instance.noteFallback(channel, reason);
      } catch (_) {

      }
    });
  }

  Future<void> stop() async {
    _noteCatchupPlace(leaving: true);
    _stopTimeshift();
    _nativeZapGeneration++;
    _playGen++;
    _catchupGen++;
    catchup = null;
    _pendingCatchup = null;
    _cancelNativeSwitchHolds();

    final leaving = currentChannel;
    if (leaving != null) unawaited(Tuliprox.instance.release(leaving));
    await _teardown();
    if (!kAppStoreBinary) UsenetStreams.instance.leave(leaving?.url);
    PlaybackSpeed.instance.closed();

    unawaited(DisplayMatch.reset());
    currentChannel = null;
    reconnectStatus = null;

    pendingResumeChannel = null;
    notifyListeners();
  }

  Future<StreamSniff?> _sniffUnreadable(Channel channel, Object error) async {
    final raw = error.toString();

    if (!(raw.contains('ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED') ||
            raw.contains('ERROR_CODE_PARSING_MANIFEST_MALFORMED')) ||
        channel.url.startsWith('/')) {
      return null;
    }
    final first = _sniffedUrls.add(channel.url);

    final sniff = await sniffStream(channel.url,
        headers: PlaylistUserAgent.withAgent(
            StreamDrm.withoutDrm(
                PlaylistUserAgent.instance.channelHeaders(channel)),
            PlayerUserAgent.value));
    final what = channel.isLive
        ? 'live'
        : channel.playlistId == ArchiveService.playlistId
            ? 'media hub'
            : 'vod';
    final path = Uri.tryParse(channel.url)?.path ?? '';
    final dot = path.lastIndexOf('.');
    final ext = dot > path.lastIndexOf('/') ? path.substring(dot) : 'none';
    debugPrint('PlaybackService: unreadable $what stream (extension $ext): '
        'served ${sniff?.tag ?? 'nothing (request failed)'}');
    if (!first && (sniff?.kind == 'hls' || sniff?.kind == 'link')) return null;
    return sniff;
  }

  Future<ClosedCaptionFile> _loadCaptions(String url) async {
    final response = await http.get(Uri.parse(url));
    final content = response.body;
    if (url.toLowerCase().endsWith('.vtt')) {
      return WebVTTCaptionFile(content);
    }
    return SubRipCaptionFile(content);
  }

  Future<void> _teardown() async {
    _noteCatchupPlace(leaving: true);
    _catchupSlowStart?.cancel();
    _speedTimer?.cancel();
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;

    final ch = currentChannel;
    final old = controller;
    if (ch != null &&
        !ch.transientPlayback &&
        old != null &&
        old.value.isInitialized &&
        !ch.isLive &&

        !ArchiveReadyWatch.instance.ended(ch.id, old.value.duration)) {
      await _storage.setLastPosition(ch.id, old.value.position.inMilliseconds);
      final duration = old.value.duration;
      if (duration > Duration.zero) {
        await _storage.setLastDuration(ch.id, duration.inMilliseconds);
        unawaited(Tuliprox.instance
            .noteVodProgress(ch, old.value.position, duration, done: true));

        unawaited(
            WatchTracker.instance.stopped(ch.id, old.value.position, duration));
      }
    }
    if (ch != null && old != null) {
      SiloSessions.instance.stopped(
          ch.url, old.value.isInitialized ? old.value.position : Duration.zero);
    }
    if (ch != null) _rememberNextEpisode(ch);
    controller = null;
    playingSince = null;
    initFuture = null;
    unawaited(WakelockPlus.disable());
    await old?.dispose();
  }

  void _rememberNextEpisode(Channel ch) {
    final queue = _upNextQueue;
    if (queue == null ||
        ch.isLive ||
        ch.seriesId == null ||
        ch.playlistId == ArchiveService.playlistId) {
      return;
    }
    final index = queue.indexWhere((c) => c.id == ch.id);
    if (index < 0 || index + 1 >= queue.length) return;
    final next = queue[index + 1]
      ..seriesId ??= ch.seriesId
      ..seriesName ??= ch.seriesName
      ..seriesCoverUrl ??= ch.seriesCoverUrl;
    final key = '${ch.playlistId}:${ch.seriesId}';
    final map = _storage.getNextEpisodes()..remove(key);
    map[key] = {'after': ch.id, 'next': next.toJson()};
    while (map.length > 30) {
      map.remove(map.keys.first);
    }
    unawaited(_storage.setNextEpisodes(map));
  }

  @override
  void dispose() {
    SubtitleDelay.instance.removeListener(_subtitleDelayChanged);
    _stopTimeshift();
    _reconnectLog.dispose();
    _vodStallLog.dispose();
    _freezeGuard.dispose();
    _nativeZapGeneration++;
    _cancelNativeSwitchHolds();
    _teardown();
    super.dispose();
  }
}

int? httpStatusFromPlaybackError(String raw) {
  final match = RegExp(r'\[HTTP (\d{3})').firstMatch(raw);
  return match == null ? null : int.parse(match.group(1)!);
}

bool isDecoderPlaybackError(String raw) {
  final lower = raw.toLowerCase();
  return lower.contains('mediacodecvideorenderer') ||
      lower.contains('[unsupported_video:') ||
      (lower.contains('hevc') && lower.contains('10bit'));
}

final Set<String> _hlsHosts = {};

final Set<String> _notHlsUrls = {};

final Set<String> _hlsUrls = {};

final Set<String> _sniffedUrls = {};

class StreamSniff {
  const StreamSniff(this.kind, {this.text, this.status});

  final String kind;

  final String? text;
  final int? status;

  String get tag =>
      '[SOURCE_REPLY:$kind${status == null ? '' : ' HTTP $status'}]'
      '${text == null || kind == 'link' ? '' : ' $text'}';
}

Future<StreamSniff?> sniffStream(String url,
    {http.Client? client, Map<String, String> headers = const {}}) async {
  final c = client ?? http.Client();
  try {
    final req = http.Request('GET', Uri.parse(url))
      ..headers.addAll(headers)
      ..headers['Range'] = 'bytes=0-1023';
    final r = await c.send(req).timeout(const Duration(seconds: 10));
    final bytes = <int>[];
    await for (final chunk in r.stream.timeout(const Duration(seconds: 10))) {
      bytes.addAll(chunk);
      if (bytes.length >= 1024) break;
    }

    if (bytes.isEmpty && r.statusCode < 400) {
      return StreamSniff('empty', status: r.statusCode);
    }
    final status = r.statusCode >= 400 ? r.statusCode : null;
    final type = (r.headers['content-type'] ?? '').toLowerCase();
    final body = utf8
        .decode(bytes.take(1024).toList(), allowMalformed: true)
        .replaceFirst('\uFEFF', '')
        .trimLeft();
    String oneLine(String s) {
      final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
      return t.length > 160 ? '${t.substring(0, 160)}…' : t;
    }

    if (body.startsWith('#EXTM3U')) return StreamSniff('hls', status: status);
    final link = RegExp(r'^https?://\S+$').firstMatch(body.trim())?.group(0);
    if (link != null && status == null) return StreamSniff('link', text: link);
    if (type.contains('json') || body.startsWith('{') || body.startsWith('[')) {
      final m = RegExp(
              r'"(?:error_message|error|message|detail|msg)"\s*:\s*"([^"]{1,300})"')
          .firstMatch(body);
      return StreamSniff('json',
          text: oneLine(m?.group(1) ?? body), status: status);
    }
    if (type.contains('html') || body.startsWith('<')) {
      final title = RegExp(r'<title[^>]*>([^<]{1,300})', caseSensitive: false)
          .firstMatch(body)
          ?.group(1);
      return StreamSniff('html',
          text: title == null ? null : oneLine(title), status: status);
    }
    final printable = body.runes
        .where((r) => r == 9 || r == 10 || r == 13 || (r >= 32 && r != 0xFFFD))
        .length;
    if (body.isNotEmpty && printable / body.runes.length > 0.95) {
      return StreamSniff('text', text: oneLine(body), status: status);
    }
    return StreamSniff('binary', status: status);
  } catch (e) {
    debugPrint('sniffStream failed: $e');
    return null;
  } finally {
    if (client == null) c.close();
  }
}

VideoPlayerHdrController streamController(
  String url, {
  Future<ClosedCaptionFile>? closedCaptionFile,
  VideoPlayerOptions? videoPlayerOptions,
  Map<String, String> httpHeaders = const {},
  bool allowEncodedAudio = true,
  VideoViewType? viewType,
}) {
  final shown = viewType ??
      (PlaybackService.textureVideo
          ? VideoViewType.textureView
          : VideoViewType.platformView);

  if (videoPlayerOptions == null && Platform.isAndroid) {
    videoPlayerOptions =
        VideoPlayerOptions(mixWithOthers: DeviceTypeService.television);
  }

  if (CatchupFormat.isArchiveLink(url)) {
    final o = videoPlayerOptions;
    videoPlayerOptions = VideoPlayerOptions(
      mixWithOthers: o?.mixWithOthers ?? false,
      allowBackgroundPlayback: o?.allowBackgroundPlayback ?? false,
      preventsDisplaySleepDuringVideoPlayback:
          o?.preventsDisplaySleepDuringVideoPlayback ?? true,
      webOptions: o?.webOptions,
      backBufferDurationMs: CatchupFormat.backBuffer.inMilliseconds,
    );
  }
  if (Platform.isAndroid) {
    videoPlayerOptions = AndroidVideoPlayerOptions(
      allowEncodedAudio: allowEncodedAudio,
      options: videoPlayerOptions,
    );
  }

  if (url.startsWith('/')) {
    return VideoPlayerHdrController.file(File(url),
        closedCaptionFile: closedCaptionFile,
        videoPlayerOptions: videoPlayerOptions,
        viewType: shown);
  }

  final link = LiveStreamFormat.urlFor(url);
  final uri = Uri.parse(link);
  if (uri.scheme == 'file') {
    return VideoPlayerHdrController.file(File.fromUri(uri),
        closedCaptionFile: closedCaptionFile,
        videoPlayerOptions: videoPlayerOptions,
        viewType: shown);
  }
  if (uri.scheme == 'content' && Platform.isAndroid) {
    return VideoPlayerHdrController.contentUri(uri,
        closedCaptionFile: closedCaptionFile,
        videoPlayerOptions: videoPlayerOptions,
        viewType: shown);
  }
  final hls = _streamUsesHls(link) || link != url;
  if (link != url) debugPrint('StreamFormat: HLS (playlist setting)');
  return VideoPlayerHdrController.networkUrl(
    uri,
    formatHint: hls ? VideoFormat.hls : null,
    httpHeaders: httpHeaders,
    closedCaptionFile: closedCaptionFile,
    videoPlayerOptions: videoPlayerOptions,
    viewType: shown,
  );
}

Future<bool> learnHlsHost(String url, Object error,
    {http.Client? client}) async {
  if (!error.toString().contains('ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED')) {
    return false;
  }
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !uri.path.toLowerCase().endsWith('.ts') ||
      _hlsHosts.contains(uri.host)) {
    return false;
  }
  final sniff = await sniffStream(url, client: client);
  if (sniff?.kind != 'hls') return false;
  return _hlsHosts.add(uri.host);
}

bool unlearnHlsUrl(String url, Object error) {
  if (!error.toString().contains('ERROR_CODE_PARSING_MANIFEST_MALFORMED')) {
    return false;
  }
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !uri.path.toLowerCase().endsWith('.ts') ||
      !_hlsHosts.contains(uri.host) ||
      _hlsUrls.contains(url)) {
    return false;
  }
  return _notHlsUrls.add(url);
}

bool _streamUsesHls(String url) {
  final uri = Uri.parse(url);

  final format = uri.queryParameters['output_format']?.toLowerCase();
  if (format == 'hls' || format == 'm3u8') return true;
  return _hlsUrls.contains(url) ||
      (_hlsHosts.contains(uri.host) &&
          uri.path.toLowerCase().endsWith('.ts') &&
          !_notHlsUrls.contains(url));
}

@visibleForTesting
String livePlayLogLine(Channel channel, String openUrl) {
  final path = Uri.tryParse(channel.url)?.path.toLowerCase() ?? '';
  final kind = path.endsWith('.m3u8')
      ? 'm3u8'
      : path.endsWith('.ts')
          ? 'ts'
          : 'other';
  final tag =
      sha256.convert(utf8.encode(channel.url)).toString().substring(0, 8);
  return 'LivePlay: ${channel.name} | group ${channel.group} | '
      'playlist ${channel.playlistId} | stream $tag $kind'
      '${openUrl != channel.url ? ' | tap' : ''}'
      '${channel.httpHeaders.isNotEmpty ? ' | headers' : ''}';
}
