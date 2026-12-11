import '../utils/refined_finish.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../models/channel.dart';
import '../services/archive_playback_sources.dart';
import '../services/live_sources.dart';
import '../widgets/live_buffer_picker.dart';
import '../widgets/live_source_drawer.dart';
import '../widgets/episode_drawer.dart';
import '../widgets/skip_step_picker.dart';
import '../widgets/sleep_timer_picker.dart';
import '../widgets/archive_source_drawer.dart';
import '../widgets/channel_schedule_panel.dart';
import '../utils/playback_modal_back_guard.dart';
import '../services/app_preferences.dart';
import '../services/desktop_mini_player.dart';
import '../services/desktop_vod_progress.dart';
import '../services/epg_service.dart';
import '../services/playback_service.dart';
import '../services/playing_game.dart';
import '../services/sports_channel_matcher.dart' show SportsChannelPicks;
import '../services/remote_buttons.dart';
import '../services/channel_numbers.dart';
import '../services/playlist_edits.dart' show ProbeResult;
import '../services/play_on_tv/play_on_tv.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playlist_manager.dart';
import '../widgets/play_on_tv_sheet.dart';
import '../services/real_4k_channels.dart';
import '../services/storage_service.dart';
import '../services/app_log.dart';
import '../services/apple_tv_comeback.dart';
import '../services/held_key_swallow.dart';
import '../services/apple_tv_display.dart';
import '../services/apple_tv_render_size.dart';
import '../widgets/plane_video.dart';
import '../services/archive_ready_watch.dart';
import '../services/watch_tracker.dart';
import '../l10n/l10n.dart';
import '../widgets/media_file_info_overlay.dart';
import '../widgets/player_clock_pill.dart';
import '../widgets/player_side_panel.dart';
import '../widgets/desktop_audio_button.dart';
import '../services/desktop_catchup.dart';
import '../services/aether/aether_player.dart';
import '../services/aether/player_engine.dart';
import '../services/desktop_timeshift.dart';
import '../services/live_timeshift.dart';
import '../widgets/desktop_live_timeline.dart';
import '../utils/time_format.dart';
import '../utils/data_overlay_options.dart';
import '../widgets/desktop_data_pool_card.dart';
import '../widgets/aether_video.dart';
import '../widgets/radio_screen.dart' show DesktopRadioLayer;
import '../widgets/desktop_quality_badges.dart';
import '../widgets/fitted_picture_box.dart';
import '../widgets/desktop_subtitles.dart';
import '../services/desktop_audio.dart';
import '../widgets/player_bar_title.dart';
import '../utils/channel_name_matching.dart';
import '../widgets/player_controls.dart';
import '../widgets/player_options_order.dart';
import '../widgets/player_pill.dart';
import '../widgets/player_overlays.dart';
import '../widgets/desktop_video_status.dart';
import '../utils/scrub_steps.dart';
import '../utils/skip_step.dart';
import '../utils/tv_player_arrows.dart';
import '../widgets/live_channel_info_card.dart';
import '../widgets/audio_delay_adjuster.dart';
import '../widgets/data_pool_card.dart';
import '../widgets/data_pool_overlay.dart';
import '../services/catchup_session.dart';
import '../services/catchup_resume.dart';
import '../services/subtitle_tracks.dart' show languageName;
import 'search_screen.dart';
import 'sports_live_list_screen.dart' show showFullScreenGameStats;
import '../widgets/gold_tag.dart';
import '../services/desktop_stream_setup.dart';
import '../services/desktop_live_recovery.dart';
import '../services/desktop_source_switch.dart';
import '../widgets/desktop_reconnecting_badge.dart';
import '../widgets/skip_segment_button.dart';
import '../widgets/watch_game_button.dart';
import '../services/watch_game_offer.dart';
import '../services/desktop_player_control.dart';
import '../services/skip_segments.dart';
import '../widgets/glass_menu.dart';
import '../services/ios_pip.dart';
import '../services/silo_api.dart';
import '../services/tuliprox.dart';
import '../widgets/top_notice_overlay.dart';
import '../utils/desktop_platform.dart';
import '../utils/video_fit.dart';
import 'desktop_multiview_screen.dart';
import '../services/ci_tour.dart';
import '../models/stream_drm.dart';
import '../services/playlist_user_agent.dart';
import '../services/playback_speed.dart';
import '../widgets/speed_picker.dart';

class DesktopPlayerScreen extends StatefulWidget {
  const DesktopPlayerScreen({
    super.key,
    required this.channel,
    this.queue,
    this.sources,
    this.resolveQueued,
    this.queueSeasons,
    this.existingPlayer,
    this.existingController,
    this.catchupAt,
    this.turnSideways = true,
  });

  final Channel channel;

  final ArchivePlaybackSources? sources;

  final List<Channel>? queue;

  final Future<Channel?> Function(Channel)? resolveQueued;

  final Map<String, int>? queueSeasons;

  final Player? existingPlayer;
  final VideoController? existingController;
  final DateTime? catchupAt;

  final bool turnSideways;

  @override
  State<DesktopPlayerScreen> createState() => _DesktopPlayerScreenState();
}

class _DesktopLiveHistory {
  static final List<Channel> _recent = [];

  static String? _viewer;

  static void _forViewer(String viewer) {
    if (_viewer == viewer) return;
    _viewer = viewer;
    _recent.clear();
  }

  static int get runCount => _recent.length;

  static void record(Channel channel, String viewer) {
    _forViewer(viewer);
    _recent.removeWhere((c) => c.id == channel.id);
    _recent.insert(0, channel);
    if (_recent.length > 6) _recent.removeRange(6, _recent.length);
  }

  static List<Channel> recentExcluding(String id, String viewer,
      [PlaybackService? saved]) {
    _forViewer(viewer);
    final seen = <String>{id};
    return [
      for (final c in [..._recent, ...?saved?.recentLiveChannels()])
        if (seen.add(c.id) &&
            !(desktopPlaylistOff?.call(c.playlistId) ?? false) &&
            !(desktopChannelLocked?.call(c) ?? false))
          c,
    ].take(4).toList();
  }
}

class _DesktopPlayerScreenState extends State<DesktopPlayerScreen>
    implements ChannelNumberTarget {

  late Player _player;
  late VideoController _videoController;

  StreamSubscription<AetherFailure>? _aetherFailures;

  VoidCallback? _aetherInfoOff;
  String? _aetherMeasured;
  bool _switchingEngine = false;
  late Channel _currentChannel;
  bool _controlsVisible = true;

  bool get _touch => isIosTarget;

  bool _inPip = false;
  bool _pipStarting = false;

  Duration _pipDuration = Duration.zero;
  Timer? _touchHide;

  bool _fitPillVisible = false;
  VideoFit _fitPill = VideoFit.fit;
  Timer? _fitPillTimer;

  double? _dragMs;
  final _fileInfoRequests = ValueNotifier<int>(0);

  bool _panelOpen = false;

  bool _panelFavourites = false;

  bool _dataPoolOpen = false;

  bool _tvOptions = false;
  bool _tvZapInfo = false;
  final FocusScopeNode _tvBarScope =
      FocusScopeNode(debugLabel: 'desktop-player-bar');
  final FocusScopeNode _tvOptionsScope =
      FocusScopeNode(debugLabel: 'desktop-player-options');

  FocusNode? _tvFocusBeforeOptions;

  final FocusNode _scheduleChipFocus =
      FocusNode(debugLabel: 'desktop-player-schedule-chip');

  Timer? _dataPoolTimer;

  Duration? _skipTarget;
  bool _skipLive = false;
  int _skipSteps = 0;
  final _scrubSteps = ScrubSteps();
  Timer? _skipCommit;

  Duration? _flashTarget;
  Duration _flashFrom = Duration.zero;
  Timer? _flashTimer;

  String? _tvError;
  StreamSubscription<String>? _errorSubscription;
  Timer? _errorCheck;

  String? _upNextDismissed;
  String? _upNextFrom;
  StreamSubscription<Duration>? _upNextSubscription;

  DateTime _openedAt = DateTime.now();

  DesktopCatchup? _catchupPlayer;

  DesktopCatchup get _catchupCtl =>
      _catchupPlayer ??= DesktopCatchup.forApp(_player,
          playlists: context.read<PlaylistManager>(),
          epg: context.read<EpgService>(),
          storage: context.read<StorageService>(),
          onLive: _playLiveAgain);

  bool get _inCatchup => _catchupPlayer?.active ?? false;

  void _followSpeed() => followPlaybackSpeed(_player, queue: () => _queue);

  Channel? get _speedChannel =>
      _inCatchup ? _catchupPlayer?.session?.channel : _currentChannel;

  bool get _speedOffered => PlaybackSpeed.offeredFor(_speedChannel);

  double get _speed => PlaybackSpeed.instance.speedFor(_speedChannel);

  Future<void> _pickSpeed() async {
    final channel = _speedChannel;
    if (channel == null || !PlaybackSpeed.offeredFor(channel)) return;
    final picked = await showSpeedPicker(context, _speed);
    if (picked == null || !mounted || _speedChannel?.id != channel.id) return;
    PlaybackSpeed.instance.pick(channel, picked);
    debugPrint('Speed: ${PlaybackSpeed.label(picked)} picked'
        '${isAetherPlayer(_player) ? ' (AetherEngine)' : ''}');
    await setDesktopPlaybackSpeed(_player, picked);
    if (mounted) setState(() {});
  }

  Widget _speedTag() => ListenableBuilder(
        listenable: PlaybackSpeed.instance,
        builder: (context, _) {
          final speed = _speed;
          if (speed == PlaybackSpeed.normal) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(left: 4),
            child: GoldTag(label: PlaybackSpeed.label(speed)),
          );
        },
      );

  DateTime? _livePausedAt;

  DesktopTimeshift get _timeshift => DesktopTimeshift.of(_player);

  int _switchWatchGen = 0;
  bool _timeshiftOn = false;

  final _liveScrub = LiveScrubController();
  final FocusNode _liveScrubFocus =
      FocusNode(debugLabel: 'desktop-live-timeline');

  final FocusNode _rootFocus =
      FocusNode(debugLabel: 'desktop-player-root', skipTraversal: true);

  final FocusNode _playPauseFocus =
      FocusNode(debugLabel: 'desktop-player-play-pause');

  static final Map<LogicalKeyboardKey, int> _zapKeys = {
    LogicalKeyboardKey.arrowUp: -1,
    LogicalKeyboardKey.pageUp: -1,
    LogicalKeyboardKey.channelUp: -1,
    LogicalKeyboardKey.arrowDown: 1,
    LogicalKeyboardKey.pageDown: 1,
    LogicalKeyboardKey.channelDown: 1,
  };

  void _zapChannel(int step) {
    final current = _currentChannel;
    if (!current.isLive) return;
    int indexIn(List<Channel> l) {
      final exact = l.indexWhere((c) => identical(c, current));
      return exact >= 0 ? exact : l.indexWhere((c) => c.id == current.id);
    }

    var list = context.read<PlaybackService>().zapList ?? const <Channel>[];
    var i = indexIn(list);
    if (i < 0) {
      list = context.read<PlaylistManager>().visibleChannels(
          playlistId: current.playlistId,
          groupTitle: current.group,
          category: 'tv');
      i = indexIn(list);
    }
    if (i < 0) return;
    for (var n = 1; n < list.length; n++) {
      final c = list[(i + step * n) % list.length];
      if (c.id == current.id) continue;
      _flashControls();
      unawaited(_switchTo(c));
      return;
    }
  }

  @override
  bool get takesNumbers =>
      mounted &&
      context.read<AppPreferences>().providerChannelNumbers &&
      ModalRoute.of(context)?.isCurrent == true &&
      _currentChannel.isLive &&
      !_panelOpen &&
      !_scheduleOpen &&
      !_inPip &&
      !_pipStarting;

  @override
  List<Channel> get numberedList {
    final current = _currentChannel;
    final list = context.read<PlaybackService>().zapList;
    if (list != null && list.any((c) => c.id == current.id)) return list;
    return context.read<PlaylistManager>().visibleChannels(
        playlistId: current.playlistId,
        groupTitle: current.group,
        category: 'tv');
  }

  @override
  List<Channel> allNumbered() =>
      context.read<PlaylistManager>().visibleChannels(category: 'tv');

  @override
  String? get numberPlaylistId => _currentChannel.playlistId;

  @override
  void playNumbered(Channel channel) {

    if (!_inCatchup && _currentChannel.id == channel.id) return;
    _flashControls();
    unawaited(_switchTo(channel));
  }

  Timer? _zapHud;
  void _flashControls() {
    if (_touch) return;

    if (_tvRemote && _isLive && !_inCatchup) {
      if (_controlsVisible || _tvOptions) return;
      _zapHud?.cancel();
      setState(() => _tvZapInfo = true);

      _zapHud = Timer(const Duration(seconds: CiTour.enabled ? 12 : 3), () {
        _zapHud = null;
        if (mounted) setState(() => _tvZapInfo = false);
      });
      return;
    }
    final flashing = _zapHud != null;
    if (_controlsVisible && !flashing) return;
    _zapHud?.cancel();
    setState(() => _controlsVisible = true);
    _zapHud = Timer(const Duration(seconds: 3), () {
      _zapHud = null;
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _stopZapHud() {
    _zapHud?.cancel();
    _zapHud = null;
    _tvZapInfo = false;
  }

  bool get _tv => context.read<AppPreferences>().isTelevision;

  bool get _tvRemote => _tv && !_touch;

  bool get _tvInfoBarShown =>
      _tvRemote && _isLive && !_inCatchup && (_controlsVisible || _tvZapInfo);

  bool get _tvChromeShown => _controlsVisible || _tvZapInfo || _tvOptions;

  void _showBarFocused() {
    _stopZapHud();
    setState(() {
      _controlsVisible = true;
      _tvOptions = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _playPauseFocus.context != null) {
        _playPauseFocus.requestFocus();
      }
    });
    _armTvBarIdle();

    _checkGame();
  }

  Timer? _tvBarIdle;
  void _armTvBarIdle() {
    if (!_tv) return;
    _tvBarIdle?.cancel();
    _tvBarIdle = Timer(const Duration(seconds: 6), () {
      _tvBarIdle = null;
      if (!mounted) return;
      if (ModalRoute.isCurrentOf(context) == false || !_player.state.playing) {
        _armTvBarIdle();
        return;
      }
      final inBar = _rootFocus.hasFocus && !_rootFocus.hasPrimaryFocus;
      if (!(_controlsVisible || _tvOptions) || !inBar) return;
      setState(() {
        _controlsVisible = false;
        _tvOptions = false;
      });
      _rootFocus.requestFocus();
    });
  }

  void _openPanel({bool favourites = false}) {
    if (!_isLive) return;
    _stopZapHud();
    setState(() {
      _panelOpen = true;
      _panelFavourites = favourites;
      _controlsVisible = false;
      _tvOptions = false;
    });
  }

  void _closePanel() {
    if (!_panelOpen) return;
    setState(() => _panelOpen = false);
    _rootFocus.requestFocus();
  }

  String? _gameChannelId;
  Timer? _gameLookup;

  void _onGameChannel() {
    final id = _isLive ? _currentChannel.id : null;
    if (id == _gameChannelId) return;
    _gameChannelId = id;
    _gameLookup?.cancel();
    if (id != null) _gameLookup = Timer(const Duration(seconds: 3), _checkGame);
  }

  void _onPlayingGameChanged() {
    if (mounted) setState(() {});
  }

  void _checkGame() {
    if (!mounted || !_isLive || _inCatchup) return;
    final storage = context.read<StorageService>();
    if (storage.getSportsOff()) return;
    unawaited(PlayingGame.check(_currentChannel,
        storage: storage,
        playlist: context.read<PlaylistManager>(),
        epg: context.read<EpgService>()));
  }

  PlayingGame? get _statsGame =>
      _isLive && !_inCatchup && !context.read<StorageService>().getSportsOff()
          ? PlayingGame.on(_currentChannel.id)
          : null;

  Future<void> _openGameStats() async {
    final found = _statsGame;
    if (found == null || _sourceDrawerOpen) return;
    final storage = context.read<StorageService>();
    final id = _currentChannel.id;
    _sourceBackGuard.opened();
    _stopZapHud();
    setState(() {
      _controlsVisible = false;
      _tvOptions = false;
    });
    try {
      final picked = await showFullScreenGameStats(context,
          game: found.game,
          sources: found.sources,
          hideScores: storage.getSportsHideScores());
      if (!mounted ||
          picked == null ||
          picked.id == id ||
          _currentChannel.id != id) {
        return;
      }
      if (picked.id != found.sources.first.channel.id) {
        unawaited(SportsChannelPicks.load(storage)
            .pickForGame(found.game, picked.id));
      }
      await _switchTo(picked);
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  void _openTvOptions() {
    _tvFocusBeforeOptions = FocusManager.instance.primaryFocus;
    _stopZapHud();
    _dataPoolTimer?.cancel();
    setState(() {
      _tvOptions = true;
      _controlsVisible = false;

      _dataPoolOpen = false;
    });
    _armTvBarIdle();
    _checkGame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tvOptions) return;
      _tvOptionsScope.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_tvOptions) return;
        if (FocusManager.instance.primaryFocus == _tvOptionsScope) {
          _tvOptionsScope.nextFocus();
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _focusTvOptions() {
    _armTvBarIdle();
    _tvOptionsScope.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tvOptions) return;
      if (FocusManager.instance.primaryFocus == _tvOptionsScope) {
        _tvOptionsScope.nextFocus();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _closeTvOptions() {
    if (!_tvOptions) return;
    setState(() {
      _tvOptions = false;
      _controlsVisible = true;
    });
    _armTvBarIdle();
    final previous = _tvFocusBeforeOptions;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (previous != null && previous.context != null) {
        previous.requestFocus();
      } else if (_playPauseFocus.context != null) {
        _playPauseFocus.requestFocus();
      }
    });
  }

  bool _tryTvBarMove(TraversalDirection direction) {
    final previous = FocusManager.instance.primaryFocus;
    final moved = previous?.focusInDirection(direction) ?? false;
    if (moved && _tvBarScope.hasFocus) return true;
    if (moved) previous?.requestFocus();
    return false;
  }

  void _recordLive(Channel channel) {
    _DesktopLiveHistory.record(
        channel, context.read<StorageService>().getActiveViewerId());
    if (!channel.transientPlayback) unawaited(_history.recordWatched(channel));
  }

  void _watchServerSwitch(String? name) {
    if (!_isLive || _inCatchup) return;
    final gen = ++_switchWatchGen;
    final channel = _currentChannel;
    bool current() =>
        mounted && gen == _switchWatchGen && _currentChannel.id == channel.id;
    final shift = _timeshift.state.value;

    final behind = !_player.state.playing || (shift != null && !shift.atLive);
    unawaited(DesktopSourceSwitch.watch(
      MpvSwitchPlayer(_player),
      current: current,
      behindOnPurpose: behind,
      reopen: () async {
        if (!current()) return;
        await openDesktopStream(_player, channel);
        if (current()) DesktopLiveRecovery.of(_player).watch(channel);
      },
      onPicture: name == null
          ? null
          : () {
              if (current()) {
                TopNotice.show(
                    tr('Source changed to {stream}.', {'stream': name}));
              }
            },
    ));
  }

  void _lastChannel() {
    final previous = _DesktopLiveHistory.recentExcluding(_currentChannel.id,
        context.read<StorageService>().getActiveViewerId(), _history);
    debugPrint('Recall: last channel: ${_DesktopLiveHistory.runCount} this '
        'run, ${previous.length} offered'
        '${previous.isEmpty ? '' : ' -> ${previous.first.name}'}');
    if (previous.isEmpty) return;
    _flashControls();
    unawaited(_switchTo(previous.first));
  }

  void _showTvDataPool() {
    _dataPoolTimer?.cancel();
    setState(() {
      _tvOptions = false;
      _controlsVisible = false;
      _dataPoolOpen = true;
    });
    _rootFocus.requestFocus();
    _dataPoolTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _dataPoolOpen = false);
    });
  }

  void _openTvSearch() {
    final navigator = Navigator.of(context);
    final id = _currentChannel.id;
    final scope = id.startsWith('xt_vod_')
        ? 'Movies'
        : id.startsWith('xt_ep_')
            ? 'TV Shows'
            : 'TV';
    _handleBack();
    unawaited(navigator.push(
        MaterialPageRoute(builder: (_) => SearchScreen(initialScope: scope))));
  }

  void _startOver() {
    final now =
        context.read<EpgService>().getCurrentProgram(_currentChannel.epgId);
    if (now != null) unawaited(_startCatchup(now.start));
  }

  void _catchupJump(int step) {
    _armTvBarIdle();
    final at = _catchupCtl.playhead;
    if (at == null) return;
    final list = context.read<EpgService>().getPrograms(_currentChannel.epgId);
    final target = step < 0
        ? CatchupSession.programmeBefore(list, at)
        : step == 0
            ? CatchupSession.programmeAt(list, at)
            : CatchupSession.programmeAfter(list, at);
    if (target == null) {
      if (step > 0) unawaited(_catchupCtl.backToLive());
      return;
    }
    unawaited(_startCatchup(target.start));
  }

  KeyEventResult _onScheduleChipKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _openSchedule();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (event is KeyDownEvent) _playPauseFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _scheduleOpen = false;

  void _openSchedule() {
    if (!_isLive) return;
    _stopZapHud();
    setState(() {
      _scheduleOpen = true;
      _panelOpen = false;
      _controlsVisible = false;
      _tvOptions = false;
    });
  }

  void _closeSchedule() {
    if (!_scheduleOpen) return;
    setState(() => _scheduleOpen = false);
    _rootFocus.requestFocus();
  }

  late final _sourceBackGuard = PlaybackModalBackGuard(onChanged: () {
    if (mounted) setState(() {});
  });
  bool get _sourceDrawerOpen => _sourceBackGuard.isOpen;

  Future<void> _openSources() async {
    final sources = widget.sources;
    if (sources == null || _sourceDrawerOpen) return;
    final channelId = _currentChannel.id;
    _sourceBackGuard.opened();
    setState(() {
      _controlsVisible = false;
      _tvOptions = false;
    });
    try {
      final selection = await showArchiveSourceDrawer(context,
          sources: sources, channelId: channelId);
      if (!mounted || selection == null || _currentChannel.id != channelId) {
        return;
      }
      final position = _player.state.position;
      final playing = _player.state.playing;
      await sources.remember(channelId, selection.option);
      if (!mounted || _currentChannel.id != channelId) return;
      await _switchTo(selection.channel, start: position, play: playing);
    } catch (_) {
      if (mounted) {
        TopNotice.show(tr('Could not switch stream. Try another source.'));
      }
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  bool get _hasEpisodeList =>
      !_isLive && _queue.length > 1 && _currentIndex >= 0;

  Future<void> _openEpisodes() async {
    if (!_hasEpisodeList || _sourceDrawerOpen) return;
    final storage = context.read<StorageService>();
    final queue = _queue;
    final channelId = _currentChannel.id;
    _sourceBackGuard.opened();
    setState(() {
      _controlsVisible = false;
      _tvOptions = false;
    });
    try {
      final picked = await showEpisodeDrawer(context, entries: [
        for (final e in queue)
          EpisodeEntry(
            channel: e,
            current: e.id == channelId,
            season: widget.queueSeasons?[e.id],
            progress: storage.getWatchedFraction(e.id),
            watched: storage.isFullyWatched(e.id),
          ),
      ]);
      if (!mounted || picked == null || _currentChannel.id != channelId) {
        return;
      }
      await _switchTo(queue[picked]);
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  Future<void> _openLiveSources() async {
    if (!_isLive || _inCatchup || _sourceDrawerOpen) return;
    final manager = context.read<PlaylistManager>();
    final id = _currentChannel.id;
    _sourceBackGuard.opened();
    setState(() {
      _controlsVisible = false;
      _tvOptions = false;
    });
    try {

      while (mounted && _currentChannel.id == id) {
        final playing = _currentChannel;
        final (:rows, :canAdd) = await liveSourceRows(manager, playing);
        if (!mounted || _currentChannel.id != id) return;
        final sources = [for (final r in rows) r.$1];
        final picked = await showLiveSourceDrawer(context,
            canAdd: canAdd, entries: [for (final r in rows) r.$2]);
        if (!mounted || picked == null || _currentChannel.id != id) return;
        if (picked != liveSourceAdd) {
          final note = await playPickedLiveSource(
              playing, sources[picked], _playLiveSource,
              playChannel: (c) => _switchTo(c),
              onServerSwitch: _watchServerSwitch,
              reconnect: _reconnectAfterServerSwitch);
          if (note != null && mounted) TopNotice.show(note);
          return;
        }
        await manager.ensureLiveChannelsLoaded();
        if (!mounted) return;
        final fallback = await showLiveSourceSearch(context,
            title: tr('Another source for {channel}',
                {'channel': sources.first.name}),
            channels: manager.visibleChannels(category: 'tv'),
            suggest: channelCopyProbe(channelCopyKey(sources.first.name)),
            skipUrls: {for (final s in sources) s.url},
            describe: (c) => [
                  manager.playlistNameFor(c.playlistId).trim(),
                  c.group,
                ].where((s) => s.isNotEmpty).join(' · '));
        if (!mounted || fallback == null) continue;
        final added = await manager.addLiveFallback(sources.first, fallback);
        if (!mounted) return;
        if (!added) TopNotice.show(tr('That source is already on the list.'));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('Could not switch stream. Try another source.'))));
      }
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  Future<void> _playLiveSource(Channel source) async {
    final channel = _currentChannel.copyWith(
        url: source.url, httpHeaders: source.httpHeaders);
    if (channel.url == _currentChannel.url) return;
    debugPrint('DesktopPlayer: source picked -> ${source.name}');
    setState(() => _currentChannel = channel);
    await _openMedia(channel);
  }

  bool _handedOffToMiniPlayer = false;

  StreamSubscription<bool>? _completedSubscription;

  StreamSubscription<int?>? _heightSubscription;

  late final DesktopVodProgress _progress;
  late final PlaybackService _history;
  Timer? _progressTimer;
  bool _progressReady = false;
  int _openGeneration = 0;

  Channel? _tuliproxOpened;

  bool get _isLive => _currentChannel.isLive;
  List<Channel> get _queue => widget.queue ?? const [];
  int get _currentIndex => _queue.indexWhere((c) => c.id == _currentChannel.id);
  Channel? get _previousEpisode =>
      !_isLive && _currentIndex > 0 ? _queue[_currentIndex - 1] : null;
  Channel? get _nextEpisode =>
      !_isLive && _currentIndex >= 0 && _currentIndex < _queue.length - 1
          ? _queue[_currentIndex + 1]
          : null;

  void _onTuliproxFallback() {
    final n = Tuliprox.instance.fallbackNotice.value;
    if (n == null ||
        !mounted ||
        !Tuliprox.sameStream(_currentChannel.url, n.url)) {
      return;
    }
    final text = tuliproxFallbackMessage(n.reason);
    if (text != null) {
      TopNotice.show(text, duration: const Duration(seconds: 8));
    }
  }

  void _onTuliproxEvent() {
    final n = Tuliprox.instance.eventNotice.value;
    if (n == null || !mounted) return;
    if (n.url.isNotEmpty && !Tuliprox.sameStream(_currentChannel.url, n.url)) {
      return;
    }
    TopNotice.show(n.text, duration: const Duration(seconds: 6));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    AppleTvRenderSize.markVideoRoute(ModalRoute.of(context));
  }

  @override
  void initState() {
    super.initState();

    if (isAppleTv) GlassBlur.videoScreenOpened();
    _currentChannel = widget.channel;

    ChannelNumberKeys.instance.register(this);
    if (_tv) {

      _controlsVisible = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _flashControls();
      });
    }
    DesktopPlayerControl.register(_control);
    WatchGameOffer.current.addListener(_onWatchOfferChanged);
    Tuliprox.instance.fallbackNotice.addListener(_onTuliproxFallback);
    Tuliprox.instance.eventNotice.addListener(_onTuliproxEvent);
    PlayingGame.changes.addListener(_onPlayingGameChanged);
    _onGameChannel();
    _comeback = AppleTvComeback.listen(_onBackOnScreen);
    _armWatchTimer();
    _progress = DesktopVodProgress(context.read<StorageService>());
    _segments.addListener(_onSegmentsChanged);
    _history = context.read<PlaybackService>();
    final taken =
        widget.existingPlayer != null && widget.existingController != null
            ? widget.existingPlayer!
            : null;

    final takenCatchup =
        taken == null ? null : DesktopMiniPlayer.instance.claimCatchup(taken);

    final aetherInstead = taken != null &&
        takenCatchup == null &&
        _currentChannel.isLive &&
        !_currentChannel.transientPlayback &&
        PlayerEngine.useAetherFor(_currentChannel);
    Future<void> previewLetGo = Future<void>.value();
    if (aetherInstead) {
      debugPrint('PlayerEngine: ${_currentChannel.name}: the preview (mpv) '
          'lets go, full screen opens it with AetherEngine');
      DesktopTimeshift.release(taken);
      previewLetGo = DesktopLiveRecovery.disposePlayerAndWait(taken)
          .timeout(const Duration(seconds: 3), onTimeout: () {})
          .catchError((Object _) {});
    }
    if (taken != null && !aetherInstead) {
      _player = taken;
      _followSpeed();
      _videoController = widget.existingController!;

      final catchup = takenCatchup;
      if (catchup != null) {
        catchup.onLive = _playLiveAgain;
        _catchupPlayer = catchup;
        DesktopLiveRecovery.of(_player).stop();
      } else {
        DesktopLiveRecovery.of(_player).watch(widget.channel);

        if (widget.channel.isLive) _tuliproxOpened = widget.channel;
      }
    } else {

      _player = newDesktopPlayer(bigCache: true, aetherFor: _currentChannel);
      _followSpeed();

      configureDesktopStreamPlayer(_player, 'player');
      _videoController = desktopVideoController(_player, tag: 'full screen');

      final storage = context.read<StorageService>();
      unawaited(_player.setVolume(
          storage.getDesktopMuted() ? 0 : storage.getDesktopVolume()));
      if (widget.catchupAt case final at? when _currentChannel.isLive) {
        unawaited(_startCatchup(at));
      } else {

        final channel = _currentChannel;
        unawaited(previewLetGo.then((_) {
          if (mounted && _currentChannel.id == channel.id) {
            return _openMedia(channel);
          }
        }));
      }
      _applySeriesSubtitles();
    }

    if ((widget.existingPlayer != null && !aetherInstead) ||
        widget.catchupAt != null) {
      _matchDisplay(_currentChannel);
    }
    _timeshift.state.addListener(_onTimeshiftChanged);

    if (taken != null && !aetherInstead && _isLive && !_inCatchup) {
      unawaited(_armTimeshift(_currentChannel, 'from the preview'));
    }
    if (_isLive && widget.catchupAt == null && !_inCatchup) {
      _recordLive(_currentChannel);
    }

    if (!_currentChannel.transientPlayback) {
      unawaited(WatchTracker.instance.startedChannel(_currentChannel));
    }
    _siloPlaying();

    if (_isLive) {
      context.read<StorageService>().setLastChannelId(_currentChannel.id);

      context.read<PlaybackService>().recordWatched(_currentChannel);
    }
    _progressTimer =
        Timer.periodic(const Duration(seconds: 5), (_) => _saveProgress());
    _listenToPlayer();
    if (_touch) {
      IosPip.onStopped = _onPipStopped;

      unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || MediaQuery.sizeOf(context).shortestSide >= 600) return;
        if (!widget.turnSideways) return;
        unawaited(SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight
        ]));
      });
      _armTouchHide();
    }
  }

  void _listenToPlayer() {
    _heightSubscription = _player.stream.height.listen((height) {

      if (height != null && _tvError != null && mounted) {
        setState(() => _tvError = null);
      }
      if (!_isLive || height == null) return;
      Real4kChannels.record(
          _currentChannel.id, _player.state.width ?? 0, height);
    });

    _completedSubscription = _player.stream.completed.listen((completed) {

      if (completed && mounted && !_isLive && !_inPip) _resumeAfterCut();
    });
    _errorSubscription = _player.stream.error.listen(_onPlayerError);
    _upNextSubscription = _player.stream.position.listen(_checkUpNext);

    final aether = aetherOf(_player);
    _aetherFailures = aether?.failures.listen((failure) {
      if (!mounted || aether.firstFrame.value) return;

      if (_inCatchup || !PlayerEngine.shouldFallBack(failure)) return;
      PlayerEngine.noteFailed(_currentChannel);
      unawaited(
          _useMpv('did not open with AetherEngine: ${failure.describe()}'));
    });
    if (aether != null) {
      void onInfo() => _noteAetherMeasure(aether);
      aether.info.addListener(onInfo);
      _aetherInfoOff = () => aether.info.removeListener(onInfo);
    }
  }

  void _noteAetherMeasure(AetherPlayer aether) {
    final v = aether.info.value;
    final h = v?.height;
    if (v == null || h == null || h < 240 || !mounted) return;
    if (!_isLive || _inCatchup) return;
    final channel = _currentChannel;
    final key = '${channel.id}|${v.width}x$h|${v.codec}|${v.fps?.round()}';
    if (key == _aetherMeasured) return;
    _aetherMeasured = key;
    unawaited(context.read<PlaylistManager>().recordMeasured(
        channel,
        ProbeResult(
            ok: true,
            at: DateTime.now(),
            width: v.width,
            height: h,
            fps: v.fps,
            codec: AetherVideoInfo.codecLabel(v.codec))));
  }

  Future<void> _stopListeningToPlayer() async {
    await _heightSubscription?.cancel();
    await _completedSubscription?.cancel();
    await _errorSubscription?.cancel();
    await _upNextSubscription?.cancel();
    await _aetherFailures?.cancel();
    _aetherInfoOff?.call();
    _aetherInfoOff = null;
    _heightSubscription = null;
    _completedSubscription = null;
    _errorSubscription = null;
    _upNextSubscription = null;
    _aetherFailures = null;
  }

  Future<void> _useMpv(String why, {Channel? open, Duration? start}) async {
    if (_switchingEngine || !mounted || !isAetherPlayer(_player)) return;
    _switchingEngine = true;
    final channel = open ?? _currentChannel;
    final old = _player;
    final at = start ??
        (!channel.isLive && old.state.position > Duration.zero
            ? old.state.position
            : null);
    debugPrint('PlayerEngine: ${channel.name} $why: mpv plays it');
    ++_openGeneration;
    _timeshift.state.removeListener(_onTimeshiftChanged);
    await _stopListeningToPlayer();
    DesktopTimeshift.release(old);
    DesktopLiveRecovery.of(old).stop();
    final closed = aetherOf(old)?.closed;
    DesktopLiveRecovery.disposePlayer(old);

    await closed?.timeout(const Duration(seconds: 2), onTimeout: () {});
    if (!mounted) {
      _switchingEngine = false;
      return;
    }
    final created = newDesktopPlayer(bigCache: true);
    configureDesktopStreamPlayer(created, 'player');
    final storage = context.read<StorageService>();
    setState(() {
      _player = created;
      _videoController = desktopVideoController(created, tag: 'full screen');
    });
    _followSpeed();
    unawaited(_player
        .setVolume(storage.getDesktopMuted() ? 0 : storage.getDesktopVolume()));
    _timeshift.state.addListener(_onTimeshiftChanged);
    _listenToPlayer();
    _switchingEngine = false;
    _catchupPlayer?.dispose();
    _catchupPlayer = null;
    await _openMedia(channel, start: at);
  }

  Future<void> _startPip() async {
    if (_inPip || _pipStarting) return;
    final channel = _currentChannel;
    final url = IosPip.urlFor(channel);
    if (url == null) {
      _pipMessage(tr(
          "Picture-in-picture isn't available for this stream. It works with live channels from Xtream playlists and MP4 files."));
      return;
    }
    final live = _isLive;
    final position = live ? Duration.zero : _player.state.position;
    _pipDuration = _player.state.duration;
    _saveProgress();
    setState(() {
      _pipStarting = true;
      _controlsVisible = false;
    });

    ++_openGeneration;
    _progressReady = false;
    DesktopLiveRecovery.of(_player).stop();
    await _player.stop();
    final error = await IosPip.start(
      url: url,
      live: live,
      position: position.inMilliseconds / 1000,

      headers: PlaylistUserAgent.withAgent(
          StreamDrm.withoutDrm(
              PlaylistUserAgent.instance.channelHeaders(channel)),
          kDesktopStreamUserAgent),
    );
    if (!mounted) return;
    if (error == null) {
      debugPrint('IosPip: started (${live ? 'live' : 'vod'})');
      setState(() {
        _pipStarting = false;
        _inPip = true;
      });
      return;
    }
    debugPrint('IosPip: start failed: $error');
    setState(() => _pipStarting = false);
    _pipMessage(tr("Picture-in-picture couldn't open this stream."));
    unawaited(_openMedia(channel, start: live ? null : position));
  }

  void _onPipStopped(bool restore, double seconds) {
    if (!mounted || !_inPip) return;
    setState(() => _inPip = false);
    final at =
        _isLive ? null : Duration(milliseconds: (seconds * 1000).round());
    debugPrint('IosPip: stopped (${restore ? 'restore' : 'closed'})');
    if (restore) {
      unawaited(_openMedia(_currentChannel, start: at));
      _armTouchHide();
      return;
    }
    if (at != null && _pipDuration > Duration.zero) {
      unawaited(_progress.save(_currentChannel, at, _pipDuration));
    }
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _endPip() async {
    if (!_inPip) return;
    final seconds = await IosPip.stop();
    if (!mounted || !_inPip) return;
    _onPipStopped(true, seconds);
  }

  void _pipMessage(String text) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _pipNotice() {
    return Stack(children: [
      Positioned(
        top: 0,
        left: 0,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: IconButton(
              tooltip: tr('Back'),
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: _handleBack,
            ),
          ),
        ),
      ),
      Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.picture_in_picture_alt,
                color: Colors.white70, size: 48),
            const SizedBox(height: 12),
            Text(
              _pipStarting
                  ? tr('Opening picture-in-picture…')
                  : tr('Playing in picture-in-picture'),
              style: const TextStyle(color: Colors.white70, fontSize: 16),
            ),
            if (_inPip) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _endPip,
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                child: Text(tr('Watch here')),
              ),
            ],
          ],
        ),
      ),
    ]);
  }

  void _armTouchHide() {
    _touchHide?.cancel();
    if (!_touch || !_controlsVisible) return;
    _touchHide = Timer(const Duration(seconds: 4), () {
      if (!mounted || !_player.state.playing || _sourceDrawerOpen) return;
      if (_dragMs != null) return;
      setState(() => _controlsVisible = false);
    });
  }

  void _cycleFit() {
    final prefs = context.read<AppPreferences>();
    final fit = prefs.videoFit.next;
    prefs.setVideoFit(fit);
    _armTouchHide();
    _fitPillTimer?.cancel();
    setState(() {
      _fitPill = fit;
      _fitPillVisible = true;
    });
    _fitPillTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _fitPillVisible = false);
    });
  }

  Widget _video(AppPreferences prefs) {
    final fit = prefs.videoFit;

    if (aetherOf(_player) case final aether?) {
      return Stack(
        fit: StackFit.expand,
        children: [
          AetherVideo(
              player: aether,
              fit: fit,
              why: _isLive ? 'full screen, live' : 'full screen'),

          Positioned.fill(
              child: DesktopRadioLayer(player: _player, full: true)),
          SubtitleView(
              controller: _videoController,
              configuration: SubtitleViewConfiguration(
                  style: prefs.subtitleStyle.mediaKit(),
                  textScaler: TextScaler.linear(prefs.subtitleScale))),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [

        PlaneVideo(
          player: _player,
          fit: fit,
          why: _isLive ? 'full screen, live' : 'full screen',
          ratio: () {
            final r = _videoController.rect.value;
            return r != null && r.width > 1 && r.height > 1
                ? r.width / r.height
                : null;
          },
          child: ClipRect(
            child: LayoutBuilder(
              builder: (context, c) => ValueListenableBuilder<Rect?>(
                valueListenable: _videoController.rect,
                builder: (context, rect, _) {
                  final pane = c.biggest;

                  final known = rect != null &&
                      rect.width > 1 &&
                      rect.height > 1 &&
                      pane.width.isFinite &&
                      pane.height.isFinite &&
                      pane.height > 0;
                  final box =
                      known ? fit.sizeIn(pane, rect.width / rect.height) : pane;
                  _logPictureFit(fit, rect, pane, box);

                  return FittedPictureBox(
                    size: box,
                    child: Video(
                        controller: _videoController,
                        controls: NoVideoControls,
                        fit: known ? BoxFit.fill : BoxFit.contain,
                        pauseUponEnteringBackgroundMode:
                            mediaKitPausesInBackground,
                        subtitleViewConfiguration:
                            const SubtitleViewConfiguration(visible: false)),
                  );
                },
              ),
            ),
          ),
        ),

        SubtitleView(
            controller: _videoController,
            configuration: SubtitleViewConfiguration(
                style: prefs.subtitleStyle.mediaKit(),
                textScaler: TextScaler.linear(prefs.subtitleScale))),
      ],
    );
  }

  String? _pictureFitLogged;

  void _logPictureFit(VideoFit fit, Rect? rect, Size pane, Size box) {
    if (!pane.isFinite || !box.isFinite) return;
    String s(double w, double h) => '${w.round()}x${h.round()}';
    final state = _player.state;
    final line = 'PictureFit: ${fit.name} video '
        '${rect == null ? 'none' : s(rect.width, rect.height)} decoded '
        '${state.width ?? 0}x${state.height ?? 0} pane '
        '${s(pane.width, pane.height)} box ${s(box.width, box.height)}';
    if (line == _pictureFitLogged) return;
    _pictureFitLogged = line;
    debugPrint(line);
  }

  Future<void> _toggleRotation() async {
    final toLandscape =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    await SystemChrome.setPreferredOrientations(toLandscape
        ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
        : [DeviceOrientation.portraitUp]);
  }

  int _cutRetries = 0;

  final _segments = SkipSegmentWatcher();

  final _watchFocus = FocusNode(debugLabel: 'desktop-watch-game');

  final _skipFocus = FocusNode(debugLabel: 'desktop-skip');

  bool get _skipShowing => _segments.visibleWith(_controlsVisible) != null;

  void _onSegmentsChanged() {
    if (_skipFocus.hasFocus && !_skipShowing) _rootFocus.requestFocus();
  }

  DateTime? _watchShownUntil;
  Timer? _watchTimer;

  WatchGameOffer? get _watchOffer {
    final offer = WatchGameOffer.current.value;
    if (offer == null || offer.expired) return null;
    if (offer.channel.id == _currentChannel.id) return null;
    final fresh =
        _watchShownUntil != null && DateTime.now().isBefore(_watchShownUntil!);
    return fresh || _controlsVisible ? offer : null;
  }

  void _onWatchOfferChanged() {
    if (!mounted) return;
    _armWatchTimer();
    setState(() {});
  }

  void _armWatchTimer() {
    _watchTimer?.cancel();
    final offer = WatchGameOffer.current.value;
    if (offer != null && !offer.announced) {
      offer.announced = true;
      const shown = Duration(seconds: 10);
      _watchShownUntil = DateTime.now().add(shown);
      _watchTimer = Timer(shown, () {
        if (mounted) setState(() {});
      });
    }
  }

  late final _control = _ScreenControl(this);

  void _stopAndClose() {
    if (!mounted) return;
    _catchupPlayer?.dispose();
    Navigator.of(context).pop();
  }

  void _watchGame(WatchGameOffer offer) {
    WatchGameOffer.current.value = null;
    debugPrint('DesktopPlayer: Watch game -> ${offer.channel.name}');
    unawaited(_switchTo(offer.channel));
  }

  void _skipSegment(SkipSegment segment) {
    final next = _nextEpisode;
    _segments.skip(segment,
        playNext: next == null ? null : () => _switchTo(next));
  }

  void _onEpisodeEnded() {
    final next = _nextEpisode;
    if (next == null) return;
    if (context.read<StorageService>().getUpNextMode() == 'off') return;

    if (_tvRemote && _upNextDismissed == _currentChannel.id) return;
    if (_upNextFrom == _currentChannel.id) return;
    debugPrint('DesktopPlayer: episode ended, Up next');
    unawaited(_switchTo(next));
  }

  void _resumeAfterCut() {
    final position = _player.state.position;
    final duration = _player.state.duration;
    if (duration <= Duration.zero ||
        duration - position < const Duration(seconds: 60) ||
        _cutRetries >= 3) {
      _onEpisodeEnded();
      return;
    }
    _cutRetries++;
    debugPrint('DesktopPlayer: stream cut at ${position.inSeconds} s of '
        '${duration.inSeconds} s, resuming (try $_cutRetries)');
    final channel = _currentChannel;
    unawaited(Future<void>.delayed(const Duration(seconds: 2), () {
      if (!mounted || _currentChannel.id != channel.id) return;
      unawaited(_openMedia(channel, start: position));
    }));
  }

  void _matchDisplay(Channel channel) {
    if (!isAppleTv) return;

    final opening = AppLog.step('Player: opening '
        '${channel.isLive ? 'a live channel' : 'a movie / episode'} on Apple TV');
    Timer(const Duration(seconds: 10), () => AppLog.stepDone(opening));
    final generation = _openGeneration;
    bool current() =>
        mounted &&
        generation == _openGeneration &&
        _currentChannel.id == channel.id;
    unawaited(AppleTvDisplayMatch.start(
        context.read<StorageService>(), _player, current));
    unawaited(AppleTvDisplayMatch.logAudio(_player, current));
  }

  Future<void> _openMedia(Channel channel,
      {Duration? start, bool play = true}) async {

    if (isAetherPlayer(_player) &&
        !_switchingEngine &&
        !PlayerEngine.useAetherFor(channel)) {
      return _useMpv('is not for AetherEngine', open: channel, start: start);
    }
    final generation = ++_openGeneration;
    _progressReady = false;
    bool current() =>
        mounted &&
        generation == _openGeneration &&
        _currentChannel.id == channel.id;
    _openedAt = DateTime.now();
    _errorCheck?.cancel();
    if (_tvError != null) setState(() => _tvError = null);

    if (desktopChannelLocked?.call(channel) ?? false) {
      final why = tr(
          'This channel is in a group locked with the PIN. Open the group with the PIN to watch it.');
      DesktopLiveRecovery.of(_player).stop();
      unawaited(_player.stop());
      TopNotice.show(why);
      if (_tvRemote) setState(() => _tvError = why);
      return;
    }
    _matchDisplay(channel);
    try {
      final leaving = _tuliproxOpened;
      if (leaving != null && leaving.url != channel.url) {
        await Tuliprox.instance
            .release(leaving)
            .timeout(const Duration(milliseconds: 1500), onTimeout: () {});
        if (!current()) return;
      }
      _tuliproxOpened = channel;
      final resume = start ?? _progress.resumePosition(channel);
      if (start == null) _cutRetries = 0;

      if (channel.isLive) {
        await _armTimeshift(channel, 'open');
        if (!current()) return;
      } else if (_timeshift.armed) {
        await _timeshift.disarm('not live');
      }
      await openDesktopStream(_player, channel, start: resume, play: play);
      if (!current()) return;
      if (channel.isLive) Tuliprox.instance.noteStarted(channel);
      DesktopLiveRecovery.of(_player).watch(channel);
      if (resume == null) {

        final duration = _player.state.duration > Duration.zero
            ? _player.state.duration
            : await _player.stream.duration
                .firstWhere((d) => d > Duration.zero)
                .timeout(const Duration(seconds: 30));
        if (!current() || !_progress.accepts(channel)) return;
        final target = _progress.resumePosition(channel, duration: duration);
        if (target != null) await _player.seek(target);
        if (!current() || !_progress.accepts(channel)) return;
        await _progress.storage.clearResumeFraction(channel.id);
      }
      if (!current() || (!channel.isLive && !_progress.accepts(channel))) {
        return;
      }

      if (_progress.isFraction(channel)) {
        await _progress.storage.clearResumeFraction(channel.id);
      }
      if (!current()) return;
      _progressReady = true;
      if (_progress.accepts(channel)) {
        unawaited(_history.recordWatched(channel));
      }
    } catch (e) {

      debugPrint('Desktop playback open failed: ${e.runtimeType}');
    }
  }

  void _saveProgress() {
    if (!_progressReady) return;
    unawaited(_progress.save(
        _currentChannel, _player.state.position, _player.state.duration));
  }

  void _siloPlaying() {
    final url = _currentChannel.url;
    SiloSessions.instance.playing(url, () {
      if (!mounted || _currentChannel.url != url) return null;
      final state = _player.state;
      return (position: state.position, paused: !state.playing);
    });
  }

  void _reportStopped() {

    SiloSessions.instance.stopped(_currentChannel.url, _player.state.position);
    if (_currentChannel.transientPlayback) return;
    final state = _player.state;

    if (ArchiveReadyWatch.instance.ended(_currentChannel.id, state.duration)) {
      return;
    }
    unawaited(WatchTracker.instance
        .stopped(_currentChannel.id, state.position, state.duration));
  }

  @override
  void dispose() {
    ChannelNumberKeys.instance.unregister(this);
    if (isAppleTv) GlassBlur.videoScreenClosed();
    _comeback?.dispose();
    _endArrowHold();
    Tuliprox.instance.fallbackNotice.removeListener(_onTuliproxFallback);
    Tuliprox.instance.eventNotice.removeListener(_onTuliproxEvent);
    _touchHide?.cancel();
    _fitPillTimer?.cancel();
    if (_touch) {
      if (_inPip || _pipStarting) unawaited(IosPip.stop());
      if (IosPip.onStopped == _onPipStopped) IosPip.onStopped = null;

      unawaited(SystemChrome.setPreferredOrientations([]));
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _sourceBackGuard.dispose();
    _fileInfoRequests.dispose();
    _progressTimer?.cancel();
    _timeshift.state.removeListener(_onTimeshiftChanged);

    if (!_handedOffToMiniPlayer) DesktopTimeshift.release(_player);
    _liveScrub.dispose();
    _liveScrubFocus.dispose();
    ++_openGeneration;
    if (!_handedOffToMiniPlayer) {
      _saveProgress();
      _reportStopped();
    }
    _completedSubscription?.cancel();
    _heightSubscription?.cancel();
    _aetherFailures?.cancel();
    _aetherInfoOff?.call();
    _catchupPlayer?.dispose();

    if (_handedOffToMiniPlayer) stopFollowingPlaybackSpeed(_player);
    PlaybackSpeed.instance.closed();
    _segments.dispose();
    DesktopPlayerControl.unregister(_control);
    WatchGameOffer.current.removeListener(_onWatchOfferChanged);
    PlayingGame.changes.removeListener(_onPlayingGameChanged);
    _gameLookup?.cancel();
    _watchTimer?.cancel();
    _watchFocus.dispose();
    _segments.removeListener(_onSegmentsChanged);
    _skipFocus.dispose();
    _zapHud?.cancel();
    _tvBarIdle?.cancel();
    _playPauseFocus.dispose();
    _skipCommit?.cancel();
    _flashTimer?.cancel();
    _errorCheck?.cancel();
    unawaited(_errorSubscription?.cancel());
    unawaited(_upNextSubscription?.cancel());
    _tvBarScope.dispose();
    _tvOptionsScope.dispose();
    _scheduleChipFocus.dispose();
    _dataPoolTimer?.cancel();
    _rootFocus.dispose();
    if (!_handedOffToMiniPlayer) DesktopLiveRecovery.of(_player).stop();
    if (!_handedOffToMiniPlayer) DesktopLiveRecovery.disposePlayer(_player);

    final opened = _tuliproxOpened;
    if (!_handedOffToMiniPlayer && opened != null) {
      unawaited(Tuliprox.instance.release(opened));
    }

    if (!_handedOffToMiniPlayer) AppleTvDisplayMatch.reset();
    super.dispose();
  }

  void _handleBack() {
    if (_sourceBackGuard.blocksBack) return;

    if (_inPip || _pipStarting) {
      Navigator.of(context).pop();
      return;
    }

    if (aetherOf(_player) case final aether?) {
      if (_isLive && !_inCatchup) {
        final channel = _currentChannel;
        _liveScrub.cancel('leaving full screen');
        unawaited(aether.closed
            .timeout(const Duration(seconds: 2), onTimeout: () {})
            .then((_) => DesktopMiniPlayer.instance.play(channel)));
      }
      Navigator.of(context).pop();
      return;
    }

    if (_inCatchup) {
      DesktopMiniPlayer.instance.minimize(
          _currentChannel, _player, _videoController,
          catchup: _catchupPlayer);
      _catchupPlayer = null;
      _handedOffToMiniPlayer = true;
      Navigator.of(context).pop();
      return;
    }
    if (_isLive) {

      final player = _player, channel = _currentChannel;
      _liveScrub.cancel('leaving full screen');
      unawaited(_timeshift.leave(reopen: () async {
        await openDesktopStream(player, channel);
        DesktopLiveRecovery.of(player).watch(channel);
      }));
      DesktopMiniPlayer.instance
          .minimize(_currentChannel, _player, _videoController);
      _handedOffToMiniPlayer = true;
    }
    Navigator.of(context).pop();
  }

  Future<void> _switchTo(Channel channel,
      {Duration? start, bool play = true}) async {
    if (channel.url.isEmpty) {
      final resolve = widget.resolveQueued;
      Channel? resolved;
      try {
        resolved = resolve == null ? null : await resolve(channel);
      } catch (_) {
        resolved = null;
      }
      if (!mounted) return;
      if (resolved == null || resolved.url.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('No playable stream for this title.')),
          backgroundColor: Colors.red.shade900,
        ));
        return;
      }
      channel = resolved;
    }
    _saveProgress();
    _progressReady = false;
    _reportStopped();
    _catchupPlayer?.dispose();
    _livePausedAt = null;
    setState(() => _currentChannel = channel);
    _onGameChannel();
    await _openMedia(channel, start: start, play: play);
    if (!mounted) return;
    unawaited(WatchTracker.instance.startedChannel(channel));
    _siloPlaying();
    _applySeriesSubtitles();
    if (_isLive && !_inCatchup) _recordLive(channel);

    if (_isLive) {
      context.read<StorageService>().setLastChannelId(channel.id);
      context.read<PlaybackService>().recordWatched(channel);
    }
  }

  void _applySeriesSubtitles() {
    final playing = _currentChannel;

    if (_isLive) return;
    unawaited(DesktopAudio.applyRemembered(
            context.read<StorageService>(), playing, _player,
            isCurrent: () => mounted && _currentChannel == playing)
        .catchError((Object _) {}));
    final channel = _currentChannel;
    unawaited(DesktopSubtitles.applyForSeries(
            context.read<StorageService>(), channel, _player,
            isCurrent: () => mounted && _currentChannel == channel)
        .catchError((Object _) => false));
  }

  AppLifecycleListener? _comeback;

  void _onBackOnScreen(Duration away) {
    if (!mounted) return;
    final why = !_isLive
        ? 'a movie / episode: stays paused'
        : _inCatchup
            ? 'catch-up'
            : (_inPip || _pipStarting)
                ? 'picture in picture'
                : _livePausedAt != null
                    ? 'paused by the viewer'
                    : null;
    if (why != null) {
      debugPrint('AppleTvComeback: back after ${away.inSeconds} s away, '
          'not reopened ($why)');
      return;
    }
    debugPrint('AppleTvComeback: ${_currentChannel.name} opened again after '
        '${away.inSeconds} s away');
    _reload();
  }

  static PlayerArrow? _arrowOf(LogicalKeyboardKey key) => switch (key) {
        LogicalKeyboardKey.arrowLeft => PlayerArrow.left,
        LogicalKeyboardKey.arrowRight => PlayerArrow.right,
        LogicalKeyboardKey.arrowUp => PlayerArrow.up,
        LogicalKeyboardKey.arrowDown => PlayerArrow.down,
        _ => null,
      };

  static LogicalKeyboardKey _arrowKey(PlayerArrow arrow) => switch (arrow) {
        PlayerArrow.left => LogicalKeyboardKey.arrowLeft,
        PlayerArrow.right => LogicalKeyboardKey.arrowRight,
        PlayerArrow.up => LogicalKeyboardKey.arrowUp,
        PlayerArrow.down => LogicalKeyboardKey.arrowDown,
      };

  static const _arrowHoldTime = Duration(milliseconds: 550);
  PlayerArrow? _heldArrow;
  Timer? _arrowHoldTimer;
  bool _arrowHoldRan = false;
  DateTime? _arrowAt;

  void _runArrow(PlayerArrow arrow) {
    final buttons = RemoteButtons.instance;
    if (buttons.arrowHold(arrow) != PlayerArrow.defaultHold) {

      if (_heldArrow != arrow) _startArrowHold(arrow);
      return;
    }
    final action = buttons.arrowAction(arrow);
    debugPrint('RemoteArrow: ${arrow.name} press -> $action');

    if (action != 'channel_up' && action != 'channel_down') {
      HeldKeySwallow.restOfPress(_arrowKey(arrow));
    }
    _runArrowAction(action);
  }

  void _startArrowHold(PlayerArrow arrow) {
    _endArrowHold();
    _heldArrow = arrow;
    _arrowHoldRan = false;

    HardwareKeyboard.instance.addHandler(_onArrowHoldKey);
    _arrowHoldTimer = Timer(_arrowHoldTime, () {
      if (!mounted || _heldArrow != arrow) return;
      _arrowHoldRan = true;
      HeldKeySwallow.restOfPress(_arrowKey(arrow));
      final hold = RemoteButtons.instance.arrowHold(arrow);
      debugPrint('RemoteArrow: ${arrow.name} held -> $hold');
      _runArrowAction(hold);
    });
  }

  bool _onArrowHoldKey(KeyEvent event) {
    final arrow = _heldArrow;
    if (arrow == null || event is! KeyUpEvent) return false;
    if (event.logicalKey != _arrowKey(arrow)) return false;
    final held = _arrowHoldRan;
    _endArrowHold();
    if (!held && mounted) {
      final action = RemoteButtons.instance.arrowAction(arrow);
      debugPrint('RemoteArrow: ${arrow.name} press (hold set) -> $action');
      _runArrowAction(action);
    }
    return false;
  }

  void _endArrowHold() {
    _arrowHoldTimer?.cancel();
    _arrowHoldTimer = null;
    if (_heldArrow != null) {
      HardwareKeyboard.instance.removeHandler(_onArrowHoldKey);
    }
    _heldArrow = null;
  }

  void _runArrowAction(String action) {
    if (!mounted) return;
    if (action == 'channel_up') {
      _zapChannel(-1);
      return;
    }
    if (action == 'channel_down') {
      _zapChannel(1);
      return;
    }
    final now = DateTime.now();
    final last = _arrowAt;
    _arrowAt = now;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 400)) {
      debugPrint('RemoteArrow: $action skipped (within 400 ms of the last)');
      return;
    }
    if (PlayerArrow.optionTileOf(action) case final tile?) {
      _pressOptionTile(tile);
      return;
    }
    switch (action) {
      case 'panel':
        _openPanel();
      case 'favourites':

        _openPanel(favourites: true);
      case 'last':
        _lastChannel();
      case 'bar':
        _showBarFocused();
      case 'back':

        unawaited(Navigator.of(context).maybePop());
    }
  }

  void _pressOptionTile(String id) {
    final live = _isLive && !_inCatchup;
    debugPrint('RemoteArrow: tile $id (live $live, catch-up $_inCatchup)');
    switch (id) {
      case 'live_sources' when live:
        unawaited(_openLiveSources());
        return;
      case 'game_stats' when _statsGame != null:
        unawaited(_openGameStats());
        return;
      case 'episodes' when _hasEpisodeList:
        unawaited(_openEpisodes());
        return;
      case 'recall' when live:
        unawaited(_openRecallPicker());
        return;
      case 'start_over' when live && _currentChannel.hasCatchup:
        _startOver();
        return;
      case 'reload' when live:
        _reload();
        return;
      case 'buffer' when live:
        unawaited(_pickLiveBuffer());
        return;
      case 'stream_info' when context.read<AppPreferences>().dataPool:
        _showTvDataPool();
        return;

      case 'data_overlay' when context.read<AppPreferences>().dataOverlay:
        context.read<AppPreferences>().toggleDataOverlayShown();
        return;
      case 'multiview' when live:
        unawaited(_openMultiview());
        return;
      case 'picture':
        _cycleFit();
        return;
      case 'search':
        _openTvSearch();
        return;
      case 'speed' when _speedOffered:
        unawaited(_pickSpeed());
        return;
    }
    _openTvOptions();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tvOptions) {
        debugPrint('RemoteArrow: tile $id: the options row closed first');
        return;
      }
      final pressed = PlayerOptionsOrder.activate(id);
      debugPrint('RemoteArrow: tile $id through the options row: '
          '${pressed ? 'pressed' : 'not on this channel'}');
    });
  }

  Future<void> _pickLiveBuffer() async {
    final channel = _currentChannel;
    final picked = await pickLiveBuffer(context);
    if (picked == null || !mounted || _currentChannel.id != channel.id) return;
    debugPrint('LiveBuffer: $picked ms picked in the player, '
        '${_isLive && !_inCatchup ? 'reopening the channel' : 'next live open'}');
    setState(() {});
    if (_isLive && !_inCatchup) _reload();
  }

  int _serverSwitchGen = 0;

  Future<void> _reconnectAfterServerSwitch(
      Duration after, String name, ServerHold hold) async {
    final gen = ++_serverSwitchGen;
    final ch = _currentChannel;
    if (!ch.isLive || _inCatchup) return;
    final opened = _openGeneration;
    bool stillOn() =>
        mounted &&
        gen == _serverSwitchGen &&
        opened == _openGeneration &&
        _currentChannel.id == ch.id &&
        _currentChannel.url == ch.url &&
        !_inCatchup &&
        _livePausedAt == null;
    debugPrint('SourceSwitch: Dispatcharr switched to $name, reconnecting in '
        '${after.inSeconds} s');
    await Future<void>.delayed(after);
    if (!stillOn()) {
      debugPrint('SourceSwitch: channel changed or paused, no reconnect');
      return;
    }
    final release = await hold(ch);
    if (release == null) {
      debugPrint('SourceSwitch: the channel could not be held, no reconnect');
      return;
    }
    try {
      if (!stillOn()) return;
      await openDesktopStream(_player, ch);
      if (stillOn()) DesktopLiveRecovery.of(_player).watch(ch);
      debugPrint('SourceSwitch: reconnected (same player)');
    } catch (e) {
      debugPrint('SourceSwitch: reconnect failed ($e)');
    } finally {
      await release();
    }
  }

  void _reload() {
    final channel = _currentChannel;
    unawaited(openDesktopStream(_player, channel).then((_) {
      if (mounted && _currentChannel.id == channel.id) {
        DesktopLiveRecovery.of(_player).watch(channel);
      }
    }));
  }

  Future<void> _playOnTv(PlayOnTvItem item) async {
    final at = _isLive ? null : _player.state.position.inMilliseconds;
    final answer = await showPlayOnTvSheet(context, item, positionMs: at);
    if (!mounted || answer?.result != PlayOnTvResult.playing) return;
    if (_player.state.playing) await _player.pause();
  }

  Future<void> _openMultiview() async {
    if (!_isLive || _inCatchup) return;
    final channel = _currentChannel;
    _stopZapHud();
    _tvBarIdle?.cancel();
    setState(() {
      _controlsVisible = false;
      _tvOptions = false;
    });
    ++_openGeneration;
    DesktopLiveRecovery.of(_player).stop();
    await _timeshift.disarm('Multiview');
    await _player.stop();

    forgetDesktopStream(_player);

    final opened = _tuliproxOpened;
    _tuliproxOpened = null;
    if (opened != null) {
      await Tuliprox.instance
          .release(opened)
          .timeout(const Duration(milliseconds: 1500), onTimeout: () {});
    }
    if (!mounted) return;
    final back = await Navigator.of(context).push<Channel>(MaterialPageRoute(
        builder: (_) => DesktopMultiviewScreen(initialChannel: channel)));
    if (!mounted) return;
    _rootFocus.requestFocus();
    await _switchTo(back ?? channel);
    if (mounted) _flashControls();
  }

  Future<void> _startCatchup(DateTime at, {bool toProgrammeEnd = true}) async {
    DesktopLiveRecovery.of(_player).stop();
    _livePausedAt = null;
    _liveScrub.cancel('catch-up');

    if (_timeshift.armed) {
      await _timeshift.disarm('catch-up');
      if (!mounted) return;
    }
    final started = await _catchupCtl.play(_currentChannel, at,
        toProgrammeEnd: toProgrammeEnd);
    if (mounted) setState(() {});
    if (started) {
      debugPrint('DesktopPlayer: catch-up of ${_currentChannel.name}');
    }
  }

  Future<void> _playLiveAgain(Channel live) async {
    if (!mounted) return;
    setState(() {});
    await _openMedia(live);
  }

  static final _mediaKeys = {
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
  };

  Future<bool> _armTimeshift(Channel channel, String why) =>
      _timeshift.arm(channel,
          why: why,
          catchup: (at) => _startCatchup(at, toProgrammeEnd: false),
          restart: (reason) {
            if (!mounted || _currentChannel.id != channel.id) return;
            debugPrint('Timeshift: ${channel.name} opens again at live '
                '($reason)');
            _reload();
          });

  void _onTimeshiftChanged() {
    final on = _timeshift.state.value != null;
    if (on != _timeshiftOn && mounted) setState(() => _timeshiftOn = on);
  }

  bool get _liveShift => _timeshiftOn && _isLive && !_inCatchup;

  Widget _timeshiftTag({double? fontSize}) => DesktopTimeshiftTag(
      state: _timeshift.state,
      target: _timeshift.target,
      fontSize: fontSize,
      margin: EdgeInsets.zero);

  Widget _liveTimeLeft() {
    final left = _LiveRemainingLabel(channelId: _currentChannel.epgId);
    if (!_liveShift) return left;
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      _timeshiftTag(),
      const SizedBox(width: 8),
      Flexible(child: left),
    ]);
  }

  Widget _timeshiftLiveButton() => ValueListenableBuilder<TimeshiftState?>(
        valueListenable: _timeshift.state,
        builder: (context, ts, _) => ts == null || ts.atLive
            ? const SizedBox.shrink()
            : TextButton.icon(
                icon: const Icon(Icons.fiber_manual_record,
                    color: Colors.redAccent, size: 14),
                label: Text(tr('LIVE'),
                    style: const TextStyle(color: Colors.white)),
                onPressed: () =>
                    unawaited(_timeshift.toLive(why: 'LIVE button')),
              ),
      );

  Widget _tvTimeshiftButtons(Widget playPause) =>
      ValueListenableBuilder<TimeshiftState?>(
        valueListenable: _timeshift.state,
        builder: (context, ts, _) {
          final on = ts != null && _liveShift;
          void nudge(int sign) {
            _armTvBarIdle();
            _skip(SkipStep.tap * sign);
          }

          const none = SizedBox.shrink();

          return Row(mainAxisSize: MainAxisSize.min, children: [
            on
                ? LiveInfoBar.roundButton(
                    label: tr(
                        'Back {seconds} s', {'seconds': '${SkipStep.seconds}'}),
                    onPressed: () => nudge(-1),
                    child: const SkipIcon(
                        forward: false, size: 24, color: Colors.white),
                  )
                : none,
            SizedBox(width: on ? 8 : 0),
            playPause,
            SizedBox(width: on ? 8 : 0),
            on
                ? LiveInfoBar.roundButton(
                    label: tr('Ahead {seconds} s',
                        {'seconds': '${SkipStep.seconds}'}),
                    onPressed: () => nudge(1),
                    child: const SkipIcon(
                        forward: true, size: 24, color: Colors.white),
                  )
                : none,
            SizedBox(width: on && !ts.atLive ? 8 : 0),
            on && !ts.atLive
                ? LiveInfoBar.textButton(
                    label: tr('LIVE'),
                    icon: Icons.fast_forward,
                    onPressed: () {
                      _armTvBarIdle();

                      _playPauseFocus.requestFocus();
                      unawaited(_timeshift.toLive(why: 'LIVE button'));
                    },
                  )
                : none,
          ]);
        },
      );

  void _liveScrubGo(DateTime target) {
    _armTvBarIdle();
    final behind = DateTime.now().difference(target);
    if (_liveShift && _timeshift.range != null) {
      debugPrint('LiveScrub: -> what is kept (${behind.inSeconds} s back)');
      unawaited(_timeshift.goTo(behind, live: _currentChannel, why: 'scrub'));
      return;
    }
    if (!_currentChannel.hasCatchup || behind < CatchupSession.liveEdge) {
      debugPrint('LiveScrub: -> stays live (${behind.inSeconds} s back, '
          '${_currentChannel.hasCatchup ? 'under catch-up\'s ${CatchupSession.liveEdge.inSeconds} s' : 'no catch-up'})');
      return;
    }
    debugPrint('LiveScrub: -> catch-up from ${liveScrubClock(target)}');
    unawaited(_startCatchup(target));
  }

  void _togglePlay(bool playing) {
    if (playing) {
      if (_isLive && !_inCatchup) {
        _livePausedAt = DateTime.now();
        _timeshift.notePause();
      }
      _player.pause();
      return;
    }
    final pausedAt = _livePausedAt;
    _livePausedAt = null;
    if (_inCatchup) {
      _catchupCtl.resume();
      return;
    }

    if (_liveShift &&
        _timeshift.resume(live: _currentChannel, pausedAt: pausedAt)) {
      return;
    }
    if (pausedAt != null &&
        _currentChannel.hasCatchup &&
        DateTime.now().difference(pausedAt) > const Duration(seconds: 90)) {
      unawaited(_startCatchup(pausedAt));
      return;
    }
    _player.play();
  }

  void _toggleDataPool() {
    setState(() => _dataPoolOpen = !_dataPoolOpen);
    if (_dataPoolOpen) {
      debugPrint('DesktopDataPool: opened on ${_currentChannel.name}');
    }
  }

  void _skip(Duration amount) {
    if (_inCatchup) {
      unawaited(_catchupCtl.seekBy(amount));
      return;
    }

    if (_liveShift) {
      _timeshift.nudge(amount, live: _currentChannel);
      return;
    }
    final current = _player.state.position;

    final base = _flashTarget ?? current;
    var target = base + amount;
    if (target < Duration.zero) target = Duration.zero;
    final duration = _player.state.duration;
    if (duration > Duration.zero && target > duration) target = duration;
    _player.seek(target);
    if (!_touch) {
      setState(() {
        if (_flashTarget == null) _flashFrom = current;
        _flashTarget = target;
      });
      _flashTimer?.cancel();
      _flashTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) setState(() => _flashTarget = null);
      });
    }
  }

  Future<void> _openRecallPicker() async {
    final history = _DesktopLiveHistory.recentExcluding(_currentChannel.id,
        context.read<StorageService>().getActiveViewerId(), _history);
    final chosen = await showModalBottomSheet<Channel>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black38,
      builder: (sheetContext) => SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          decoration: RefinedFinish.decorate(
              context,
              BoxDecoration(
                color: Colors.black.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(12),
              )),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  tr('Recall — recently watched'),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold),
                ),
              ),
              if (history.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    tr('No other live channels watched yet this session.'),
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                )
              else
                ...history.map((c) => GlassFocusFrame(
                        child: ListTile(
                      dense: true,
                      leading:
                          const Icon(Icons.tv, color: Colors.white54, size: 20),
                      title: Text(c.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 14)),
                      onTap: () => Navigator.of(sheetContext).pop(c),
                    ))),
            ],
          ),
        ),
      ),
    );
    if (chosen != null) _switchTo(chosen);
  }

  String _formatDuration(Duration d) {
    if (d.isNegative || d == Duration.zero) return '--:--';
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Widget _catchupBar() {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      builder: (context, _) {
        final ctl = _catchupCtl;
        final s = ctl.session, at = ctl.playhead;
        if (s == null || at == null) return const SizedBox(height: 24);
        final programme = ctl.programme;
        final start = programme?.start ?? s.requestStart;
        final end = programme?.stop ??
            s.requestStart.add(_player.state.duration > Duration.zero
                ? _player.state.duration
                : const Duration(hours: 1));
        final total = end.difference(start).inSeconds.clamp(1, 1 << 30);
        final value = at.difference(start).inSeconds.clamp(0, total);
        final clock = TimeFormat.hm;
        return Row(
          children: [
            Text(clock.format(start.toLocal()),
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Expanded(
              child: SizedBox(
                height: 24,
                child: Slider(
                  value: value.toDouble(),
                  max: total.toDouble(),
                  onChanged: (v) => unawaited(
                      ctl.seekTo(start.add(Duration(seconds: v.round())))),
                ),
              ),
            ),
            Text(clock.format(end.toLocal()),
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        );
      },
    );
  }

  Widget _buildBar(PlaylistManager playlist) {
    return StreamBuilder<bool>(
      stream: _player.stream.playing,
      initialData: _player.state.playing,
      builder: (context, playingSnapshot) {
        final playing = playingSnapshot.data ?? false;
        final width = MediaQuery.sizeOf(context).width;
        final buttons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [

            if (_isLive && !_inCatchup)
              IconButton(
                icon: const Icon(Icons.history, color: Colors.white),
                tooltip: tr('Recall — go back to a recent channel'),
                onPressed: _openRecallPicker,
              ),
            IconButton(
              icon: Icon(
                _currentChannel.isFavorite ? Icons.star : Icons.star_border,
                color: _currentChannel.isFavorite ? Colors.amber : Colors.white,
              ),
              tooltip: _currentChannel.isFavorite
                  ? tr('Remove from favorites')
                  : tr('Add to favorites'),
              onPressed: () {
                playlist.toggleFavorite(_currentChannel);
                setState(() {});
              },
            ),
            if (_inCatchup)
              TextButton.icon(
                icon: const Icon(Icons.fiber_manual_record,
                    color: Colors.redAccent, size: 14),
                label: Text(tr('LIVE'),
                    style: const TextStyle(color: Colors.white)),
                onPressed: () => unawaited(_catchupCtl.backToLive()),
              ),
            if (_isLive && !_inCatchup)
              IconButton(
                icon: const Icon(Icons.refresh, color: Colors.white),
                tooltip: tr('Reload channel'),
                onPressed: _reload,
              ),
            if (_isLive && !_inCatchup)
              IconButton(
                icon: const Icon(Icons.swap_horiz, color: Colors.white),
                tooltip: tr('Sources'),
                onPressed: _openLiveSources,
              ),

            if (_statsGame != null)
              IconButton(
                icon:
                    const Icon(Icons.scoreboard_outlined, color: Colors.white),
                tooltip: tr('Game stats'),
                onPressed: () => unawaited(_openGameStats()),
              ),
            if (_isLive && !_inCatchup)
              IconButton(
                icon: const Icon(Icons.grid_view, color: Colors.white),
                tooltip: tr('Multiview'),
                onPressed: _openMultiview,
              ),

            if (_isLive)
              IconButton(
                icon: const Icon(Icons.stop, color: Colors.white),
                tooltip: tr('Stop playback'),
                onPressed: _stopAndClose,
              ),
            if (_previousEpisode != null)
              IconButton(
                icon: const Icon(Icons.skip_previous, color: Colors.white),
                tooltip: tr('Previous episode'),
                onPressed: () => _switchTo(_previousEpisode!),
              ),
            if (!_isLive || _inCatchup || _liveShift)
              IconButton(
                tooltip:
                    tr('Back {seconds} s', {'seconds': '${SkipStep.seconds}'}),
                icon: const SkipIcon(forward: false, color: Colors.white),
                onPressed: () => _skip(-SkipStep.tap),
              ),
            IconButton(
              focusNode: _playPauseFocus,
              tooltip: playing ? tr('Pause') : tr('Play'),
              iconSize: 40,
              color: Colors.white,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              onPressed: () => _togglePlay(playing),
            ),
            if (!_isLive || _inCatchup || _liveShift)
              IconButton(
                tooltip:
                    tr('Ahead {seconds} s', {'seconds': '${SkipStep.seconds}'}),
                icon: const SkipIcon(forward: true, color: Colors.white),
                onPressed: () => _skip(SkipStep.tap),
              ),

            if (_liveShift) _timeshiftLiveButton(),
            if (_nextEpisode != null)
              IconButton(
                icon: const Icon(Icons.skip_next, color: Colors.white),
                tooltip: tr('Next episode'),
                onPressed: () => _switchTo(_nextEpisode!),
              ),
            if (context.watch<AppPreferences>().dataPool)
              IconButton(
                icon: Icon(Icons.analytics_outlined,
                    color: _dataPoolOpen ? Colors.amber : Colors.white),
                tooltip: tr('Data pool'),
                onPressed: _toggleDataPool,
              ),

            if (context.watch<AppPreferences>().dataOverlay)
              IconButton(
                icon: Icon(Icons.speed,
                    color: context.watch<AppPreferences>().dataOverlayShown
                        ? Colors.amber
                        : Colors.white),
                tooltip: context.watch<AppPreferences>().dataOverlayShown
                    ? tr('Hide overlay')
                    : tr('Show overlay'),
                onPressed:
                    context.read<AppPreferences>().toggleDataOverlayShown,
              ),

            SleepTimerLabel(
                builder: (context, left) => IconButton(
                      icon: Icon(
                          left == null ? Icons.bedtime_outlined : Icons.bedtime,
                          color: left == null ? Colors.white : Colors.amber),
                      tooltip: left == null
                          ? tr('Sleep timer')
                          : sleepTimerTileLabel(left),
                      onPressed: _pickSleepTimer,
                    )),

            if (_speedOffered)
              IconButton(
                icon: Icon(Icons.slow_motion_video,
                    color: _speed == PlaybackSpeed.normal
                        ? Colors.white
                        : Colors.amber),
                tooltip: '${tr('Speed')} · ${PlaybackSpeed.label(_speed)}',
                onPressed: _pickSpeed,
              ),
            DesktopAudioButton(

                key: ValueKey('audio-${_currentChannel.id}'),
                player: _player,
                channel: _currentChannel),

            DesktopSubtitleButton(

                key: ValueKey(_currentChannel.id),
                player: _player,
                channel: _currentChannel),

            if (!_tv) _DesktopVolume(player: _player),
          ],
        );
        final ring = Theme.of(context).colorScheme.primary;

        ButtonStyle focusRing(ButtonStyle? base) =>
            (base ?? const ButtonStyle()).copyWith(
              side: WidgetStateProperty.resolveWith((s) =>
                  s.contains(WidgetState.focused)
                      ? BorderSide(color: ring, width: 2)
                      : null),
              backgroundColor: WidgetStateProperty.resolveWith((s) =>
                  s.contains(WidgetState.focused) ? Colors.black54 : null),
            );
        final ringed = IconButtonTheme(
          data: IconButtonThemeData(
              style: focusRing(IconButtonTheme.of(context).style)),
          child: TextButtonTheme(
            data: TextButtonThemeData(
                style: focusRing(TextButtonTheme.of(context).style)),
            child: buttons,
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_inCatchup) _catchupBar(),
            if (!_isLive)
              StreamBuilder<Duration>(
                stream: _player.stream.position,
                initialData: _player.state.position,
                builder: (context, posSnapshot) {
                  final position = posSnapshot.data ?? Duration.zero;
                  final duration = _player.state.duration;
                  final sliderMax = duration.inMilliseconds > 0
                      ? duration.inMilliseconds.toDouble()
                      : 1.0;
                  return SizedBox(
                    height: 24,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape:
                            const RoundSliderThumbShape(enabledThumbRadius: 6),
                        overlayShape:
                            const RoundSliderOverlayShape(overlayRadius: 12),
                      ),
                      child: Slider(
                        value: position.inMilliseconds
                            .clamp(0, sliderMax.toInt())
                            .toDouble(),
                        max: sliderMax,
                        onChanged: duration.inMilliseconds > 0
                            ? (v) =>
                                _player.seek(Duration(milliseconds: v.round()))
                            : null,
                      ),
                    ),
                  );
                },
              ),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlayerBarTitle(
                        title: _currentChannel.name,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          DesktopQualityBadges(
                              key: ValueKey('badges-${_currentChannel.id}'),
                              player: _player),
                          _speedTag(),
                        ]),
                      ),
                      if (_isLive &&
                          playlist
                              .playlistNameFor(_currentChannel.playlistId)
                              .trim()
                              .isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: GoldTag(
                              label: playlist
                                  .playlistNameFor(_currentChannel.playlistId)
                                  .trim()),
                        ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * 0.6),
                  child: FittedBox(fit: BoxFit.scaleDown, child: ringed),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _inCatchup
                        ? StreamBuilder<Duration>(
                            stream: _player.stream.position,
                            builder: (context, _) => Text(
                              _catchupCtl.playhead == null
                                  ? ''
                                  : TimeFormat.hm
                                      .format(_catchupCtl.playhead!.toLocal()),
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 13),
                            ),
                          )
                        : _isLive
                            ? _liveTimeLeft()
                            : StreamBuilder<Duration>(
                                stream: _player.stream.position,
                                initialData: _player.state.position,
                                builder: (context, posSnapshot) => Text(
                                  '${_formatDuration(posSnapshot.data ?? Duration.zero)}'
                                  ' / ${_formatDuration(_player.state.duration)}',
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 13),
                                ),
                              ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  List<Widget> _tvChrome(PlaylistManager playlist) {
    final liveBar = _isLive && !_inCatchup;
    final barShown = _controlsVisible || (liveBar && _tvZapInfo);
    return [

      if (_inCatchup && _controlsVisible)
        Positioned(
          top: MediaQuery.paddingOf(context).top + 48,
          left: 0,
          right: 0,
          child: Center(
            child: LiveChannelInfoCard(
              channel: _currentChannel,
              at: _catchupCtl.playhead,
              scheduleFocus: _scheduleChipFocus,
              onScheduleKey: _onScheduleChipKey,
              onSchedule: _openSchedule,
            ),
          ),
        ),
      if (barShown && !_tvOptions)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,

          child: ExcludeFocus(
            excluding: !_controlsVisible,
            child: FocusTraversalGroup(
              child: FocusScope(
                node: _tvBarScope,
                child:
                    liveBar ? _tvInfoBar(playlist) : _tvTransportBar(playlist),
              ),
            ),
          ),
        ),
      if (_tvOptions)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: FocusTraversalGroup(
            child: FocusScope(
              node: _tvOptionsScope,
              child: _tvOptionsRow(playlist),
            ),
          ),
        ),
    ];
  }

  Widget _tvInfoBar(PlaylistManager playlist) => LiveInfoBar(
        title: _currentChannel.name,
        epgId: _currentChannel.epgId,
        channel: _currentChannel,
        buttons: _controlsVisible,
        isFavorite: _currentChannel.isFavorite,
        onToggleFavorite: () {
          playlist.toggleFavorite(_currentChannel);
          setState(() {});
        },
        onSchedule: _openSchedule,
        onActivity: _armTvBarIdle,
        badges: [
          if (_liveShift) _timeshiftTag(fontSize: 12),
          if (_liveShift) const SizedBox(width: 8),
          DesktopQualityBadges(
              key: ValueKey('tv-badges-${_currentChannel.id}'),
              player: _player,
              gold: true),
          _speedTag(),
        ],

        timeline: DesktopLiveTimeline(
          key: ValueKey('tv-timeline-${_currentChannel.id}'),
          channel: _currentChannel,
          epgId: _currentChannel.epgId,
          timeshift: _timeshift.state,
          scrub: _liveScrub,
          focusNode: _liveScrubFocus,
          onGo: _liveScrubGo,
          onDown: () {
            if (_playPauseFocus.context != null) {
              _playPauseFocus.requestFocus();
            }
          },
          onActivity: _armTvBarIdle,
        ),
        playPause: _tvTimeshiftButtons(StreamBuilder<bool>(
          stream: _player.stream.playing,
          initialData: _player.state.playing,
          builder: (context, snapshot) {
            final playing = snapshot.data ?? false;
            return LiveInfoBar.playPauseButton(
              playing: playing,
              focusNode: _playPauseFocus,
              onPressed: () {
                _armTvBarIdle();
                _togglePlay(playing);
              },
            );
          },
        )),
      );

  Widget _tvTransportBar(PlaylistManager playlist) {
    return StreamBuilder<bool>(
      stream: _player.stream.playing,
      initialData: _player.state.playing,
      builder: (context, playingSnapshot) {
        final playing = playingSnapshot.data ?? false;
        final width = MediaQuery.sizeOf(context).width;
        final seekable = !_isLive || _inCatchup;
        var title = _currentChannel.name;
        if (_inCatchup) {
          final at = _catchupCtl.playhead;
          final on = at == null
              ? null
              : CatchupSession.programmeAt(
                  context.read<EpgService>().getPrograms(_currentChannel.epgId),
                  at);
          if (on != null) title = '${on.title} · $title';
        }
        final favourite = _currentChannel.isFavorite;
        final buttons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RingIconButton(
              icon: favourite ? Icons.star : Icons.star_border,
              color: favourite ? Colors.amber : Colors.white,
              tooltip: favourite
                  ? tr('Remove from favorites')
                  : tr('Add to favorites'),
              onPressed: () {
                playlist.toggleFavorite(_currentChannel);
                setState(() {});
              },
            ),
            if (_previousEpisode != null)
              RingIconButton(
                icon: Icons.skip_previous,
                tooltip: tr('Previous episode'),
                onPressed: () => _switchTo(_previousEpisode!),
              ),
            if (_inCatchup) ...[
              RingIconButton(
                icon: Icons.skip_previous,
                tooltip: tr('Previous programme'),
                onPressed: () => _catchupJump(-1),
              ),
              RingIconButton(
                icon: Icons.restart_alt,
                tooltip: tr('Watch from the start'),
                onPressed: () => _catchupJump(0),
              ),
            ],
            if (seekable)
              SkipHoldButton(
                forward: false,
                onSeek: (amount) {
                  _armTvBarIdle();
                  _skip(-amount);
                },
              ),
            RingIconButton(
              focusNode: _playPauseFocus,
              icon: playing ? Icons.pause : Icons.play_arrow,
              tooltip: playing ? tr('Pause') : tr('Play'),
              onPressed: () => _togglePlay(playing),
            ),
            if (seekable)
              SkipHoldButton(
                forward: true,
                onSeek: (amount) {
                  _armTvBarIdle();
                  _skip(amount);
                },
              ),
            if (_nextEpisode != null)
              RingIconButton(
                icon: Icons.skip_next,
                tooltip: tr('Next episode'),
                onPressed: () => _switchTo(_nextEpisode!),
              ),
            if (_inCatchup) ...[
              RingIconButton(
                icon: Icons.skip_next,
                tooltip: tr('Next programme'),
                onPressed: () => _catchupJump(1),
              ),
              BackToLiveButton(
                  onPressed: () => unawaited(_catchupCtl.backToLive())),
            ],
          ],
        );
        final titleCell = Expanded(
          child: _inCatchup
              ? Row(children: [
                  GoldTag(
                      label: tr('Catch-up').toUpperCase(),
                      margin: const EdgeInsets.only(right: 6)),
                  Expanded(child: PlayerBarTitle(title: title)),
                ])
              : PlayerBarTitle(title: title),
        );
        const timeStyle = TextStyle(color: Colors.white70, fontSize: 12);
        final side = Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DesktopQualityBadges(
                  key: ValueKey('tv-badges-${_currentChannel.id}'),
                  player: _player),
              _speedTag(),
              const SizedBox(width: 8),
              Flexible(
                child: StreamBuilder<Duration>(
                  stream: _player.stream.position,
                  initialData: _player.state.position,
                  builder: (context, snapshot) {
                    final String text;
                    if (_inCatchup) {
                      final at = _catchupCtl.playhead;
                      if (at == null) return const SizedBox.shrink();
                      final behind = DateTime.now().difference(at);
                      final h = behind.inHours;
                      final m = behind.inMinutes % 60;
                      final lag = h > 0
                          ? '$h:${m.toString().padLeft(2, '0')}'
                          : '$m min';
                      text = '${TimeFormat.hm.format(at.toLocal())} · '
                          '${tr('{time} behind live', {'time': lag})}';
                    } else {
                      text =
                          '${_formatDuration(snapshot.data ?? Duration.zero)}'
                          ' / ${_formatDuration(_player.state.duration)}';
                    }
                    return Text(text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: timeStyle);
                  },
                ),
              ),
            ],
          ),
        );
        return Container(
          color: RefinedFinish.surface(context, Colors.black54),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [

              if (!_isLive || _inCatchup) _tvScrubBar(),
              Row(children: [
                titleCell,
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * 0.6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Theme(
                      data: Theme.of(context)
                          .copyWith(visualDensity: VisualDensity.compact),
                      child: buttons,
                    ),
                  ),
                ),
                side,
              ]),
            ],
          ),
        );
      },
    );
  }

  ({Duration position, Duration duration, DateTime? start})? get _seekRange {
    if (_inCatchup) {
      final ctl = _catchupCtl;
      final s = ctl.session, at = ctl.playhead;
      if (s == null || at == null) return null;
      final programme = ctl.programme;
      final start = programme?.start ?? s.requestStart;
      final end = programme?.stop ??
          s.requestStart.add(_player.state.duration > Duration.zero
              ? _player.state.duration
              : const Duration(hours: 1));
      return (
        position: at.difference(start),
        duration: end.difference(start),
        start: start
      );
    }
    if (_isLive) return null;
    final duration = _player.state.duration;
    if (duration <= Duration.zero) return null;
    return (position: _player.state.position, duration: duration, start: null);
  }

  void _seekTo(Duration to) {
    final range = _seekRange;
    if (range == null) return;
    if (range.start case final start?) {
      unawaited(_catchupCtl.seekTo(start.add(to)));
    } else {
      unawaited(_player.seek(to));
    }
  }

  Widget _tvScrubBar() => StreamBuilder<Duration>(
        stream: _player.stream.position,
        initialData: _player.state.position,
        builder: (context, _) {
          final range = _seekRange;
          if (range == null) return const SizedBox(height: 24);
          return ScrubBar(
            onSeek: _seekTo,
            position: range.position,
            duration: range.duration,
            onActivity: _armTvBarIdle,
          );
        },
      );

  static int _liveStepMinutes(int steps) => steps == 0
      ? 2
      : steps < 4
          ? 1
          : steps < 8
              ? 5
              : 15;

  void _tvSkipKey(int sign, {bool repeat = false}) {
    if (_panelOpen || _scheduleOpen) return;
    final range = _seekRange;
    if (range != null) {
      if (_skipLive) _skipTarget = null;
      _skipLive = false;
      final step = _scrubSteps.next(repeat: repeat);
      if (step == null) return;
      final next = (_skipTarget ?? range.position) + step * sign;
      _skipTarget = next < Duration.zero
          ? Duration.zero
          : next > range.duration
              ? range.duration
              : next;
    } else if (_liveShift) {

      final step = _scrubSteps.next(repeat: repeat);
      if (step != null) _timeshift.nudge(step * sign, live: _currentChannel);
      _skipCommit?.cancel();
      _skipCommit = Timer(const Duration(milliseconds: 700), _scrubSteps.reset);
      return;
    } else {
      final live = _currentChannel;
      if (sign > 0 || !live.isLive || !live.hasCatchup) return;
      if (!_skipLive) _skipTarget = null;
      _skipLive = true;
      final back = (_skipTarget ?? Duration.zero) +
          Duration(minutes: _liveStepMinutes(_skipSteps++));
      final most = Duration(days: live.catchupDays);
      _skipTarget = back > most ? most : back;
    }
    setState(() {});
    _skipCommit?.cancel();
    _skipCommit = Timer(const Duration(milliseconds: 700), _commitTvSkip);
  }

  void _commitTvSkip() {
    _skipCommit?.cancel();
    final target = _skipTarget;
    final live = _skipLive;
    _skipTarget = null;
    _skipSteps = 0;
    _scrubSteps.reset();
    if (mounted) setState(() {});
    if (target == null || !mounted) return;
    if (live) {
      unawaited(_startCatchup(DateTime.now().subtract(target),
          toProgrammeEnd: false));
      return;
    }
    _seekTo(target);
  }

  void _onPlayerError(String message) {
    if (!_tvRemote || _isLive || !mounted) return;
    final at = _player.state.position;
    _errorCheck?.cancel();
    _errorCheck = Timer(const Duration(seconds: 4), () {
      if (!mounted || _isLive) return;
      final state = _player.state;
      if (state.width != null || state.position > at) return;
      setState(() => _tvError = _withoutLinks(message));
    });
  }

  static String _withoutLinks(String raw) => raw.replaceAllMapped(
          RegExp(r'[a-z][a-z0-9+.-]*://\S+', caseSensitive: false), (m) {
        final host = Uri.tryParse(m[0]!)?.host ?? '';
        return host.isEmpty ? '<link>' : '<$host>';
      });

  Widget _dataOverlay(bool playerClock) {
    final prefs = context.watch<AppPreferences>();
    if (!prefs.dataOverlayVisible) {
      return const Positioned(left: 0, top: 0, child: SizedBox.shrink());
    }
    final corner = prefs.dataOverlayCorner;
    final pad = MediaQuery.paddingOf(context);
    final clockShown =
        playerClock && !(_touch && _controlsVisible) && !_tvInfoBarShown;
    final top = _touch && _controlsVisible
        ? pad.top + 72
        : clockShown && !DataOverlayOptions.isLeft(corner)
            ? pad.top + 6 + PlayerClockPill.height + 6
            : pad.top + 12;
    final bottom = _tvRemote
        ? (_tvChromeShown ? PlayerControls.liveInfoBarHeight + 8 : 16)
        : _controlsVisible
            ? (_touch ? 170.0 : 120.0)
            : pad.bottom + 16;
    return DataPoolOverlay.positioned(
      corner: corner,
      top: top,
      bottom: bottom + 0.0,
      child: DesktopDataPoolOverlay(
        key: ValueKey('data-overlay-${_currentChannel.id}'),
        player: _player,
        items: prefs.dataOverlayItems,
        transparency: prefs.dataOverlayTransparency,
        size: prefs.dataOverlaySize,
        onDemand: !_currentChannel.isLive,
      ),
    );
  }

  Widget _tvErrorView(String error) => Positioned.fill(
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 1000),
            padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(friendlyPlaybackError(error),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white)),
                const SizedBox(height: 12),
                Text(tr('Technical details'),
                    style:
                        const TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 4),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ],
            ),
          ),
        ),
      );

  void _checkUpNext(Duration position) {

    if (!mounted || !_tvRemote || _isLive) return;
    if (_currentChannel.transientPlayback) return;
    final next = _nextEpisode;
    final id = _currentChannel.id;
    if (next == null || _upNextDismissed == id || _upNextFrom == id) return;
    if (context.read<StorageService>().getUpNextMode() != 'early') return;
    final duration = _player.state.duration;
    if (duration <= Duration.zero) return;
    final remaining = duration - position;
    if (remaining > const Duration(seconds: 30) || remaining.isNegative) {
      return;
    }
    _upNextFrom = id;
    debugPrint('DesktopPlayer: Up next, 30 s before the end');
    unawaited(_switchTo(next));
  }

  Widget _tvOptionsRow(PlaylistManager playlist) {
    final prefs = context.watch<AppPreferences>();
    final epg = context.watch<EpgService>();
    final live = _isLive && !_inCatchup;
    String? programme;
    if (_inCatchup) {
      final at = _catchupCtl.playhead;
      programme = at == null
          ? null
          : CatchupSession.programmeAt(
                  epg.getPrograms(_currentChannel.epgId), at)
              ?.title;
    } else if (_isLive) {
      programme = epg.getCurrentProgram(_currentChannel.epgId)?.title;
    }
    Widget tile(IconData icon, String label, VoidCallback onPressed,
            {String? shortLabel, String? detail}) =>
        LabeledIconButton(
          icon: icon,
          label: label,
          shortLabel: shortLabel,
          detail: detail,
          onPressed: () {
            _armTvBarIdle();
            onPressed();
          },
        );
    final delay = prefs.audioDelayMs;
    final link = playlist.channelLinkFor(_currentChannel);
    final linked = link == null ? null : playlist.resolveChannelLink(link);
    final stats = _statsGame;
    return PlayerOptionsPill(
      live: live,
      catchup: _inCatchup,
      title: OptionsTitleText(name: _currentChannel.name, programme: programme),
      sound: _TvSoundSummary(
          key: ValueKey('tv-sound-${_currentChannel.id}'), player: _player),

      tiles: [
        ReorderableOptionTiles(
          active: _tvOptions,
          onActivity: _armTvBarIdle,
          tiles: [
            if (_hasEpisodeList)
              (
                'episodes',
                tile(
                    Icons.video_library_outlined, tr('Episodes'), _openEpisodes)
              ),
            if (_isLive)
              ('channels', tile(Icons.list, tr('Channels'), _openPanel)),
            if (live)
              (
                'live_sources',
                tile(Icons.swap_horiz, tr('Sources'), _openLiveSources)
              ),

            if (stats != null)
              (
                'game_stats',
                tile(Icons.scoreboard_outlined, tr('Game stats'),
                    () => unawaited(_openGameStats()))
              ),
            if (prefs.dataPool)
              (
                'stream_info',
                tile(Icons.analytics_outlined, tr('Stream info'),
                    _showTvDataPool)
              ),
            if (prefs.dataOverlay)
              (
                'data_overlay',
                tile(
                    Icons.speed,
                    prefs.dataOverlayShown
                        ? tr('Hide overlay')
                        : tr('Show overlay'),
                    prefs.toggleDataOverlayShown)
              ),
            if (live)
              (
                'recall',
                tile(Icons.history, tr('Recall — go back to a recent channel'),
                    _openRecallPicker,
                    shortLabel: tr('Recent'))
              ),
            if (live && _currentChannel.hasCatchup)
              (
                'start_over',
                tile(Icons.restart_alt, tr('Watch from the start'), _startOver,
                    shortLabel: tr('Start over'))
              ),
            if (live)
              (
                'reload',
                tile(Icons.refresh, tr('Reload channel'), _reload,
                    shortLabel: tr('Reload'))
              ),

            (
              'sleep',
              SleepTimerLabel(
                  builder: (context, left) => tile(
                      left == null ? Icons.bedtime_outlined : Icons.bedtime,
                      tr('Sleep timer'),
                      _pickSleepTimer,
                      shortLabel: sleepTimerTileLabel(left)))
            ),

            if (live)
              (
                'buffer',
                tile(Icons.hourglass_bottom, tr('Buffer'), _pickLiveBuffer,
                    detail: liveBufferShortName(
                        context.read<StorageService>().getLiveBufferMs()))
              ),
            (
              'audio',
              DesktopAudioButton(
                  key: ValueKey('tv-audio-${_currentChannel.id}'),
                  player: _player,
                  channel: _currentChannel,
                  tile: (open) => tile(
                      Icons.multitrack_audio, tr('Audio track'), open,
                      shortLabel: tr('Audio')))
            ),
            (
              'subtitles',
              DesktopSubtitleButton(
                  key: ValueKey('tv-subs-${_currentChannel.id}'),
                  player: _player,
                  channel: _currentChannel,
                  tile: (open) => tile(Icons.subtitles, tr('Subtitles'), open))
            ),
            (
              'audio_sync',
              tile(Icons.av_timer, tr('Audio sync'),
                  () => showAudioDelayAdjuster(context),
                  detail: delay == 0
                      ? null
                      : '${delay > 0 ? '+' : '-'}${delay.abs()} ms')
            ),

            (
              'subtitle_sync',
              DesktopSubtitleSyncButton(
                  key: ValueKey('tv-subsync-${_currentChannel.id}'),
                  player: _player,
                  channel: _currentChannel,
                  tile: (open, detail) => tile(
                      Icons.subtitles_outlined, tr('Subtitle sync'), open,
                      detail: detail))
            ),

            if (!live || LiveTimeshift.minutes > 0)
              (
                'skip_step',
                tile(Icons.fast_forward_outlined, tr('Skip buttons'), () async {
                  await showSkipStepPicker(context);
                  if (mounted) setState(() {});
                }, shortLabel: tr('Skip'))
              ),

            if (_speedOffered)
              (
                'speed',
                tile(Icons.slow_motion_video, tr('Speed'), _pickSpeed,
                    detail: PlaybackSpeed.label(_speed))
              ),
            if (linked != null)
              (
                'linked',
                tile(
                    Icons.swap_horiz,
                    tr('Switch to {playlistName}: {name}', {
                      'playlistName':
                          playlist.playlistNameFor(linked.playlistId),
                      'name': linked.name
                    }),
                    () => _switchTo(linked),
                    shortLabel: playlist.playlistNameFor(linked.playlistId))
              ),
            if (live && !prefs.hideMultiview)
              (
                'multiview',
                tile(Icons.grid_view, tr('Open in Multiview'), _openMultiview,
                    shortLabel: tr('Multiview'))
              ),
            if (widget.sources != null)
              ('sources', tile(Icons.swap_horiz, tr('Sources'), _openSources)),
            (
              'picture',
              tile(prefs.videoFit.icon, tr(prefs.videoFit.label), _cycleFit)
            ),
            ('search', tile(Icons.search, tr('Search'), _openTvSearch)),
          ],
        ),
      ],
    );
  }

  List<Widget> _touchControls(PlaylistManager playlist) {
    final seekable = !_isLive || _inCatchup || _liveShift;
    final prefs = context.watch<AppPreferences>();
    final playlistName = _isLive
        ? playlist.playlistNameFor(_currentChannel.playlistId).trim()
        : '';

    Widget keepUp(Widget child) =>
        Listener(onPointerDown: (_) => _armTouchHide(), child: child);
    final info = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DesktopQualityBadges(
            key: ValueKey('badges-${_currentChannel.id}'), player: _player),
        _speedTag(),
        if (playlistName.isNotEmpty) GoldTag(label: playlistName),
        if (_liveShift) _timeshiftTag(),

        if (_isLive && !_inCatchup)
          IntrinsicWidth(
              child: _LiveRemainingLabel(channelId: _currentChannel.epgId)),
        if (_liveShift) _timeshiftLiveButton(),
      ],
    );
    final buttons =
        PlayerPill(visible: _controlsVisible, slots: _touchPillSlots(playlist));
    return [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: keepUp(Container(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 24),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black.withValues(alpha: 0.7), Colors.transparent],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Row(
              children: [
                IconButton(
                  tooltip: tr('Back'),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: _handleBack,
                ),
                Expanded(
                  child: PlayerBarTitle(
                    title: _currentChannel.name,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600),
                  ),
                ),
                if (_hasEpisodeList)
                  IconButton(
                    tooltip: tr('Episodes'),
                    icon: const Icon(Icons.video_library_outlined,
                        color: Colors.white),
                    onPressed: _openEpisodes,
                  ),
                if (widget.sources != null)
                  IconButton(
                    tooltip: tr('Sources'),
                    icon: const Icon(Icons.swap_horiz, color: Colors.white),
                    onPressed: _openSources,
                  )
                else if (_isLive && !_inCatchup)
                  IconButton(
                    tooltip: tr('Sources'),
                    icon: const Icon(Icons.swap_horiz, color: Colors.white),
                    onPressed: _openLiveSources,
                  ),
                if (IosPip.available && !_inCatchup)
                  IconButton(
                    tooltip: tr('Picture-in-picture'),
                    icon: const Icon(Icons.picture_in_picture_alt,
                        color: Colors.white),
                    onPressed: _startPip,
                  ),
                IconButton(
                  tooltip: tr(prefs.videoFit.label),
                  icon: Icon(prefs.videoFit.icon, color: Colors.white),
                  onPressed: _cycleFit,
                ),
                IconButton(
                  tooltip: tr('Rotate'),
                  icon: const Icon(Icons.screen_rotation, color: Colors.white),
                  onPressed: _toggleRotation,
                ),
              ],
            ),
          ),
        )),
      ),
      Center(
        child: keepUp(StreamBuilder<bool>(
          stream: _player.stream.playing,
          initialData: _player.state.playing,
          builder: (context, snapshot) {
            final playing = snapshot.data ?? false;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (seekable) ...[
                  _TouchRoundButton(
                    glyph: const SkipIcon(forward: false),
                    size: 32,
                    tooltip: tr(
                        'Back {seconds} s', {'seconds': '${SkipStep.seconds}'}),
                    onPressed: () => _skip(-SkipStep.tap),
                  ),
                  const SizedBox(width: 40),
                ],
                _TouchRoundButton(
                  icon: playing ? Icons.pause : Icons.play_arrow,
                  size: 48,
                  tooltip: playing ? tr('Pause') : tr('Play'),
                  onPressed: () => _togglePlay(playing),
                ),
                if (seekable) ...[
                  const SizedBox(width: 40),
                  _TouchRoundButton(
                    glyph: const SkipIcon(forward: true),
                    size: 32,
                    tooltip: tr('Ahead {seconds} s',
                        {'seconds': '${SkipStep.seconds}'}),
                    onPressed: () => _skip(SkipStep.tap),
                  ),
                ],
              ],
            );
          },
        )),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: keepUp(Container(
          padding: const EdgeInsets.fromLTRB(12, 32, 8, 4),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black.withValues(alpha: 0.8), Colors.transparent],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_inCatchup) _catchupBar(),
                if (!_isLive) _touchSeekBar(),

                PlayerPillRow(info: info, pill: buttons, wideFrom: 560),
              ],
            ),
          ),
        )),
      ),
      if (_isLive && !_inCatchup && !_panelOpen)
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          child: Center(child: PlayerSidePanelTab(onTap: _openPanel)),
        ),
    ];
  }

  List<Widget> _touchPillSlots(PlaylistManager playlist) {
    final prefs = context.watch<AppPreferences>();
    final live = _isLive && !_inCatchup;
    final isFavourite = _currentChannel.isFavorite;
    final favourite = PlayerPill.slot(
        icon: isFavourite ? Icons.star : Icons.star_border,
        iconColor: isFavourite ? Colors.amber : null,
        label: tr('Favourite'),
        semanticLabel:
            isFavourite ? tr('Remove from favorites') : tr('Add to favorites'),
        onTap: () {
          playlist.toggleFavorite(_currentChannel);
          setState(() {});
        });
    final delay = prefs.audioDelayMs;
    final audio = <Widget>[
      DesktopAudioButton(
          key: ValueKey('pill-audio-${_currentChannel.id}'),
          player: _player,
          channel: _currentChannel,
          tile: (open) => PlayerPill.slot(
              icon: Icons.multitrack_audio,
              label: tr('Audio'),
              semanticLabel: tr('Audio track'),
              onTap: open)),

      DesktopSubtitleButton(
          key: ValueKey('pill-subs-${_currentChannel.id}'),
          player: _player,
          channel: _currentChannel,
          tile: (open) => PlayerPill.slot(
              icon: Icons.subtitles, label: tr('Subtitles'), onTap: open)),
      PlayerPill.slot(
          icon: Icons.av_timer,
          label: tr('Audio sync'),
          detail:
              delay == 0 ? null : '${delay > 0 ? '+' : '-'}${delay.abs()} ms',
          onTap: () => showAudioDelayAdjuster(context)),
      DesktopSubtitleSyncButton(
          key: ValueKey('pill-subsync-${_currentChannel.id}'),
          player: _player,
          channel: _currentChannel,
          tile: (open, detail) => PlayerPill.slot(
              icon: Icons.subtitles_outlined,
              label: tr('Subtitle sync'),
              detail: detail,
              onTap: open)),
    ];
    final link = playlist.channelLinkFor(_currentChannel);
    final linked = link == null ? null : playlist.resolveChannelLink(link);
    final first = <Widget>[
      if (_inCatchup)
        PlayerPill.slot(
            icon: Icons.fiber_manual_record,
            iconColor: Colors.redAccent,
            label: tr('LIVE'),
            onTap: () => unawaited(_catchupCtl.backToLive())),
      favourite,
      if (live)
        PlayerPill.slot(
            icon: Icons.history,
            label: tr('Recent'),
            semanticLabel: tr('Recall — go back to a recent channel'),
            onTap: _openRecallPicker)
      else if (!_isLive && _nextEpisode != null)
        PlayerPill.slot(
            icon: Icons.skip_next,
            label: tr('Next episode'),
            onTap: () => _switchTo(_nextEpisode!)),
      PlayerPillPage(
          id: 'audio',
          icon: Icons.multitrack_audio,
          label: tr('Audio & subtitles'),
          slots: audio),
      if (prefs.dataPool)
        PlayerPill.slot(
            icon: Icons.analytics_outlined,
            label: tr('Info'),
            semanticLabel: tr('Data pool'),
            selected: _dataPoolOpen,
            onTap: _toggleDataPool),
    ];
    final tvItem = PlayOnTv.canSend && !_inCatchup
        ? PlayOnTvItems.channel(playlist, _currentChannel)
        : null;
    final more = <Widget>[

      if (_statsGame != null)
        PlayerPill.slot(
            icon: Icons.scoreboard_outlined,
            label: tr('Game stats'),
            onTap: () => unawaited(_openGameStats())),

      if (tvItem != null)
        PlayerPill.slot(
            icon: Icons.cast,
            label: tr('Play on TV'),
            onTap: () => unawaited(_playOnTv(tvItem))),
      if (prefs.dataOverlay)
        PlayerPill.slot(
            icon: Icons.speed,
            label: prefs.dataOverlayShown
                ? tr('Hide overlay')
                : tr('Show overlay'),
            selected: prefs.dataOverlayShown,
            onTap: prefs.toggleDataOverlayShown),
      if (_previousEpisode != null)
        PlayerPill.slot(
            icon: Icons.skip_previous,
            label: tr('Previous episode'),
            onTap: () => _switchTo(_previousEpisode!)),
      if (_isLive)
        PlayerPill.slot(
            icon: Icons.event_note,
            label: tr('Schedule'),
            semanticLabel: tr('Channel schedule'),
            onTap: _openSchedule),
      if (live && _currentChannel.hasCatchup)
        PlayerPill.slot(
            icon: Icons.restart_alt,
            label: tr('Start over'),
            semanticLabel: tr('Watch from the start'),
            onTap: _startOver),
      if (live)
        PlayerPill.slot(
            icon: Icons.refresh,
            label: tr('Reload'),
            semanticLabel: tr('Reload channel'),
            onTap: _reload),

      SleepTimerLabel(
          builder: (context, left) => PlayerPill.slot(
              icon: left == null ? Icons.bedtime_outlined : Icons.bedtime,
              label: sleepTimerTileLabel(left),
              semanticLabel: tr('Sleep timer'),
              onTap: _pickSleepTimer)),
      if (!live)
        PlayerPill.slot(
            icon: Icons.fast_forward_outlined,
            label: tr('Skip'),
            semanticLabel: tr('Skip buttons'),
            onTap: () async {
              await showSkipStepPicker(context);
              if (mounted) setState(() {});
            }),
      if (_speedOffered)
        PlayerPill.slot(
            icon: Icons.slow_motion_video,
            label: tr('Speed'),
            detail: PlaybackSpeed.label(_speed),
            onTap: _pickSpeed),
      if (linked != null)
        PlayerPill.slot(
            icon: Icons.swap_horiz,
            label: playlist.playlistNameFor(linked.playlistId),
            semanticLabel: tr('Switch to {playlistName}: {name}', {
              'playlistName': playlist.playlistNameFor(linked.playlistId),
              'name': linked.name
            }),
            onTap: () => _switchTo(linked)),
      if (live && !prefs.hideMultiview)
        PlayerPill.slot(
            icon: Icons.grid_view,
            label: tr('Multiview'),
            semanticLabel: tr('Open in Multiview'),
            onTap: _openMultiview),
    ];
    return [
      ...first,
      PlayerPillPage(
          id: 'more', icon: Icons.more_horiz, label: tr('More'), slots: more),
    ];
  }

  Future<void> _pickSleepTimer() => showSleepTimerPicker(context,
      programmeEnd: _isLive && !_inCatchup
          ? context
              .read<EpgService>()
              .getCurrentProgram(_currentChannel.epgId)
              ?.stop
          : null);

  Widget _touchSeekBar() {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      initialData: _player.state.position,
      builder: (context, snapshot) {
        final position = snapshot.data ?? Duration.zero;
        final duration = _player.state.duration;
        final known = duration.inMilliseconds > 0;
        final max = known ? duration.inMilliseconds.toDouble() : 1.0;
        final value = (_dragMs ?? position.inMilliseconds.toDouble())
            .clamp(0.0, max)
            .toDouble();
        const time = TextStyle(color: Colors.white70, fontSize: 13);
        return Row(
          children: [
            Text(_formatDuration(Duration(milliseconds: value.round())),
                style: time),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 8),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 18),
                ),
                child: Slider(
                  value: value,
                  max: max,
                  onChanged: known ? (v) => setState(() => _dragMs = v) : null,
                  onChangeEnd: known
                      ? (v) {
                          setState(() => _dragMs = null);
                          unawaited(
                              _player.seek(Duration(milliseconds: v.round())));
                          _armTouchHide();
                        }
                      : null,
                ),
              ),
            ),
            Text(_formatDuration(duration), style: time),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlist = context.watch<PlaylistManager>();
    final playerClock =
        context.select<AppPreferences, bool>((p) => p.playerClock);
    final size = MediaQuery.sizeOf(context);
    return PopScope(

      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _sourceBackGuard.blocksBack) return;

        if (_liveScrub.cancel('Back')) return;
        if (_scheduleOpen) {
          _closeSchedule();
        } else if (_panelOpen) {
          _closePanel();
        } else if (_tvRemote && _tvOptions && PlayerOptionsOrder.isMoving) {

          PlayerOptionsOrder.endMove();
        } else if (_tvRemote && _tvOptions) {
          _closeTvOptions();
        } else if (_tvRemote && _scheduleChipFocus.hasFocus) {
          _playPauseFocus.requestFocus();
        } else if (!_touch &&
            _rootFocus.hasFocus &&
            !_rootFocus.hasPrimaryFocus) {

          _stopZapHud();
          setState(() => _controlsVisible = false);
          _rootFocus.requestFocus();
        } else {
          _handleBack();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _rootFocus,
          autofocus: true,
          onKeyEvent: (_, event) {

            if (_tv && event is KeyDownEvent && !_rootFocus.hasPrimaryFocus) {
              _armTvBarIdle();
            }

            if (_tvRemote &&
                event is! KeyUpEvent &&
                !_rootFocus.hasPrimaryFocus &&
                (event.logicalKey == LogicalKeyboardKey.arrowUp ||
                    event.logicalKey == LogicalKeyboardKey.arrowDown)) {
              final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
              final press = event is KeyDownEvent;
              if (_tvOptionsScope.hasFocus) {
                if (press && up) _closeTvOptions();
                return KeyEventResult.handled;
              }
              if (_tvBarScope.hasFocus) {

                if (press &&
                    up &&
                    _isLive &&
                    !_inCatchup &&
                    _liveScrubFocus.context != null &&
                    _liveScrubFocus.canRequestFocus &&
                    !_liveScrubFocus.hasFocus) {
                  _liveScrubFocus.requestFocus();
                  return KeyEventResult.handled;
                }
                if (press &&
                    !_tryTvBarMove(
                        up ? TraversalDirection.up : TraversalDirection.down)) {
                  if (!up) {
                    _openTvOptions();
                  } else if (_skipShowing && _skipFocus.context != null) {

                    _skipFocus.requestFocus();
                  } else if (_watchOffer != null &&
                      _watchFocus.context != null) {
                    _watchFocus.requestFocus();
                  } else if (_inCatchup && _scheduleChipFocus.context != null) {
                    _scheduleChipFocus.requestFocus();
                  }
                }
                return KeyEventResult.handled;
              }
            }

            if (_tvRemote &&
                event is! KeyUpEvent &&
                _rootFocus.hasPrimaryFocus &&
                !_panelOpen &&
                !_scheduleOpen &&
                !_inPip &&
                !_pipStarting) {
              final target = tvPictureArrow(
                key: event.logicalKey,
                barShown: _controlsVisible,
                optionsShown: _tvOptions,
                live: _isLive,
                catchup: _inCatchup,
              );
              if (target != TvPictureArrow.normal) {
                if (event is KeyDownEvent) {
                  if (target == TvPictureArrow.focusOptions) {
                    _focusTvOptions();
                  } else {
                    _showBarFocused();
                  }
                }
                return KeyEventResult.handled;
              }
            }

            if (event is KeyDownEvent &&
                !_touch &&
                _rootFocus.hasPrimaryFocus &&
                !_panelOpen &&
                !_scheduleOpen &&
                [
                  LogicalKeyboardKey.select,
                  LogicalKeyboardKey.enter,
                  LogicalKeyboardKey.numpadEnter
                ].contains(event.logicalKey)) {
              final segment = _segments.visibleWith(_controlsVisible);
              if (segment != null) {
                _skipSegment(segment);
                return KeyEventResult.handled;
              }
            }
            if (event is KeyDownEvent &&
                _rootFocus.hasPrimaryFocus &&
                _currentChannel.mediaFileInfo != null &&
                [
                  LogicalKeyboardKey.select,
                  LogicalKeyboardKey.enter,
                  LogicalKeyboardKey.numpadEnter
                ].contains(event.logicalKey)) {
              _fileInfoRequests.value++;

              if (!_tv) return KeyEventResult.handled;
            }
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.arrowRight &&
                _rootFocus.hasPrimaryFocus &&
                widget.sources != null) {
              _openSources();
              return KeyEventResult.handled;
            }

            if (_tvRemote &&
                event is! KeyUpEvent &&
                _rootFocus.hasPrimaryFocus &&
                _isLive &&
                !_inCatchup &&
                !_panelOpen &&
                !_scheduleOpen &&
                !_inPip &&
                !_pipStarting) {
              final arrow = _arrowOf(event.logicalKey);
              if (arrow != null) {
                if (event is KeyDownEvent) _runArrow(arrow);
                return KeyEventResult.handled;
              }
            }

            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.keyI &&
                context.read<AppPreferences>().dataPool) {
              _toggleDataPool();
              return KeyEventResult.handled;
            }

            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.keyO &&
                context.read<AppPreferences>().dataOverlay) {
              context.read<AppPreferences>().toggleDataOverlayShown();
              return KeyEventResult.handled;
            }

            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.keyM) {
              _DesktopVolume.toggleMute(context, _player);
              return KeyEventResult.handled;
            }

            if (event is KeyDownEvent &&
                (_mediaKeys.contains(event.logicalKey) ||
                    (event.logicalKey == LogicalKeyboardKey.space &&
                        _rootFocus.hasPrimaryFocus))) {
              final playing = _player.state.playing;
              final key = event.logicalKey;
              if (!(key == LogicalKeyboardKey.mediaPlay && playing) &&
                  !(key == LogicalKeyboardKey.mediaPause && !playing)) {
                _togglePlay(playing);
                _flashControls();
              }
              return KeyEventResult.handled;
            }

            if (event is! KeyUpEvent &&
                (event.logicalKey == LogicalKeyboardKey.mediaFastForward ||
                    event.logicalKey == LogicalKeyboardKey.mediaRewind)) {
              final sign =
                  event.logicalKey == LogicalKeyboardKey.mediaFastForward
                      ? 1
                      : -1;
              if (_tvRemote) {
                _tvSkipKey(sign, repeat: event is KeyRepeatEvent);
              } else if (!_isLive || _inCatchup || _liveShift) {
                _skip(SkipStep.tap * sign);
                _flashControls();
              }
              return KeyEventResult.handled;
            }

            if (_tv &&
                event is! KeyUpEvent &&
                _rootFocus.hasPrimaryFocus &&
                !_panelOpen &&
                !_scheduleOpen) {
              final key = event.logicalKey;
              final press = event is KeyDownEvent;
              if (!_isLive && key == LogicalKeyboardKey.arrowLeft) {
                _tvSkipKey(-1, repeat: event is KeyRepeatEvent);
                return KeyEventResult.handled;
              }
              if (!_isLive && key == LogicalKeyboardKey.arrowRight) {
                return KeyEventResult.handled;
              }
              if (_inCatchup && key == LogicalKeyboardKey.arrowLeft) {
                if (press) _openPanel();
                return KeyEventResult.handled;
              }
              if (_inCatchup && key == LogicalKeyboardKey.arrowRight) {
                if (press) _lastChannel();
                return KeyEventResult.handled;
              }
              if (!_isLive &&
                  (key == LogicalKeyboardKey.arrowUp ||
                      key == LogicalKeyboardKey.arrowDown)) {
                if (event is KeyDownEvent) _showBarFocused();
                return KeyEventResult.handled;
              }
            }
            final zap = _zapKeys[event.logicalKey];
            if (zap != null &&
                event is! KeyUpEvent &&

                _rootFocus.hasPrimaryFocus &&
                _isLive &&
                !_panelOpen &&
                !_scheduleOpen &&
                !_inPip &&
                !_pipStarting) {

              if (event is KeyDownEvent) _zapChannel(zap);
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent &&
                !_touch &&
                (_isLive || _tv) &&
                _rootFocus.hasPrimaryFocus &&
                !_panelOpen &&
                !_scheduleOpen &&
                [
                  LogicalKeyboardKey.select,
                  LogicalKeyboardKey.enter,
                  LogicalKeyboardKey.numpadEnter
                ].contains(event.logicalKey)) {
              _showBarFocused();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.arrowLeft &&

                _rootFocus.hasPrimaryFocus &&
                _isLive &&
                !_inCatchup &&
                !_panelOpen) {
              _openPanel();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            onTap: () {
              if (_panelOpen) {
                _closePanel();
                return;
              }
              if (_currentChannel.mediaFileInfo != null) {
                _fileInfoRequests.value++;
              }
              _stopZapHud();
              setState(() => _controlsVisible = !_controlsVisible);
              _armTouchHide();

              if (_controlsVisible) _checkGame();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [

                _video(context.watch<AppPreferences>()),
                if (!_inPip && !_pipStarting)
                  Positioned(
                    top: 64,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _fitPillVisible ? 1 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: Center(child: _FitPill(fit: _fitPill)),
                      ),
                    ),
                  ),

                if (!_inPip && !_pipStarting) _dataOverlay(playerClock),
                DesktopReconnectingBadge(
                    recovery: DesktopLiveRecovery.of(_player)),
                if (_inPip || _pipStarting) _pipNotice(),
                Builder(builder: (context) {
                  final storage = context.read<StorageService>();
                  _segments.attachDesktop(_player, _currentChannel.id,
                      enabled: storage.getSkipSegments(),
                      episodeCandidate:
                          !_isLive && !_currentChannel.transientPlayback,
                      tmdbKey: storage.getTmdbApiKey());
                  return SkipSegmentButton(
                    watcher: _segments,
                    controlsVisible: _controlsVisible,
                    hasNext: _nextEpisode != null,
                    hint: !_tvRemote
                        ? SkipHint.none
                        : _tvBarScope.hasFocus
                            ? SkipHint.up
                            : SkipHint.ok,
                    onSkip: _skipSegment,
                    focusNode: _tvRemote ? _skipFocus : null,
                    onDown: _showBarFocused,
                    onUp: _watchOffer == null ? null : _watchFocus.requestFocus,
                  );
                }),
                if (!_inPip && !_pipStarting)
                  WatchGameButton(
                    offer: _watchOffer,

                    bottom: _tvRemote
                        ? (_tvChromeShown
                            ? PlayerControls.liveInfoBarHeight + 8
                            : 28)
                        : _controlsVisible
                            ? (_touch ? 150 : 120)
                            : 28,
                    showUpHint: false,
                    onWatch: _watchGame,
                    focusNode: _watchFocus,

                    onDown: _tvRemote ? _showBarFocused : null,
                  ),

                if (_controlsVisible && _touch && !_inPip && !_pipStarting)
                  ..._touchControls(playlist),
                if (_controlsVisible && !_touch && !_tvRemote) ...[

                  if (!_tv)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(8, 8, 16, 24),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.6),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: IconButton(
                            tooltip: tr('Back'),
                            icon: const Icon(Icons.arrow_back,
                                color: Colors.white),
                            onPressed: _handleBack,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.8),
                            Colors.transparent,
                          ],
                        ),
                      ),
                      child: _buildBar(playlist),
                    ),
                  ),
                  if (_isLive && !_inCatchup && !_panelOpen)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,

                      child: Center(
                        child: ExcludeFocus(
                            excluding: _tv,
                            child: PlayerSidePanelTab(onTap: _openPanel)),
                      ),
                    ),
                ],
                if (_tvRemote && !_inPip) ...[
                  if (_tvError case final error?)
                    _tvErrorView(error)
                  else
                    DesktopBufferingSpinner(player: _player),
                  if (!_isLive)
                    UpNextBubble(
                      mode: context.read<StorageService>().getUpNextMode(),
                      progress: () => (
                        position: _player.state.position,
                        duration: _player.state.duration
                      ),
                      nextChannel: _upNextDismissed == _currentChannel.id
                          ? null
                          : _nextEpisode,
                      onPlayNow: () {
                        final next = _nextEpisode;
                        if (next == null) return;
                        _upNextFrom = _currentChannel.id;
                        unawaited(_switchTo(next));
                      },
                      onDismiss: () =>
                          setState(() => _upNextDismissed = _currentChannel.id),
                    ),
                ],
                if (_tvRemote) ..._tvChrome(playlist),
                if (_tvRemote && _skipTarget != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: SkipCue(
                          target: _skipTarget!,
                          live: _skipLive,
                          position: _seekRange?.position ?? Duration.zero,
                          duration: _seekRange?.duration ?? Duration.zero,
                        ),
                      ),
                    ),
                  )
                else if (!_touch && _flashTarget != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: SkipCue(
                          target: _flashTarget!,
                          live: false,
                          position: _flashFrom,
                          duration: _player.state.duration,
                        ),
                      ),
                    ),
                  ),

                if (_tvRemote && _liveShift)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: ValueListenableBuilder<Duration?>(
                          valueListenable: _timeshift.target,
                          builder: (context, t, _) => t == null
                              ? const SizedBox.shrink()
                              : TimeshiftCue(
                                  target: t,
                                  from: _timeshift.state.value?.behind ??
                                      Duration.zero),
                        ),
                      ),
                    ),
                  ),
                if (_dataPoolOpen && context.watch<AppPreferences>().dataPool)
                  Positioned(
                    left: 16,
                    right: 16,

                    bottom: _tvRemote
                        ? (_tvChromeShown
                            ? PlayerControls.liveInfoBarHeight + 8
                            : 16)
                        : _controlsVisible
                            ? (_touch ? 170 : 120)
                            : 16,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 980),
                        child: GestureDetector(

                          onTap: () {},
                          child: DesktopDataPoolCard(
                              key: ValueKey('pool-${_currentChannel.id}'),
                              player: _player,
                              channel: _currentChannel,
                              since: _openedAt),
                        ),
                      ),
                    ),
                  ),

                if (playerClock && !_inPip && !_pipStarting)
                  PlayerClockPill(
                      top: 6,

                      visible:
                          !(_touch && _controlsVisible) && !_tvInfoBarShown),
                if (_currentChannel.mediaFileInfo case final info?)
                  MediaFileInfoOverlay(
                      key: ValueKey('file-info-${_currentChannel.id}'),
                      info: info,
                      requests: _fileInfoRequests,

                      top: (_touch ? 64 : 16) +
                          (playerClock && !_touch
                              ? PlayerClockPill.height
                              : 0)),

                if (_currentChannel.mediaFileInfo != null && !_touch)
                  MediaTitleCue.forChannel(
                      key: ValueKey('title-cue-${_currentChannel.id}'),
                      seriesName: _currentChannel.seriesName,
                      name: _currentChannel.name,
                      requests: _fileInfoRequests),
                if (_panelOpen)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: math.min(PlayerSidePanel.width, size.width * 0.88),
                    child: GestureDetector(

                      onTap: () {},
                      child: PlayerSidePanel(
                        current: _currentChannel,
                        onClose: _closePanel,
                        onPlay: _switchTo,
                        startOnFavourites: _panelFavourites,
                      ),
                    ),
                  ),
                if (_scheduleOpen)
                  Positioned.fill(
                    child: ChannelSchedulePanel(
                      channel: _currentChannel,
                      at: _inCatchup ? _catchupCtl.playhead : null,
                      onClose: _closeSchedule,

                      onCatchup: (start) {
                        final reopened =
                            CatchupResume.reopen(_currentChannel, start);
                        if (reopened.notice case final notice?) {
                          TopNotice.show(notice);
                        }
                        unawaited(_startCatchup(reopened.at));
                      },
                      onLive: () {
                        if (_inCatchup) unawaited(_catchupCtl.backToLive());
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveRemainingLabel extends StatelessWidget {
  const _LiveRemainingLabel({required this.channelId});

  final String channelId;

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final programme = epg.getCurrentProgram(channelId);
    if (programme == null) return const SizedBox.shrink();
    final remaining = programme.stop.difference(DateTime.now());
    if (remaining.isNegative) return const SizedBox.shrink();
    final minutes = remaining.inMinutes;
    return Align(
      alignment: Alignment.centerRight,
      child: Text(
        minutes < 1
            ? tr('Ending now')
            : tr('{minutes} min left', {'minutes': minutes}),
        style: const TextStyle(color: Colors.white70, fontSize: 12),
      ),
    );
  }
}

class _DesktopVolume extends StatelessWidget {
  const _DesktopVolume({required this.player});

  final Player player;

  static void toggleMute(BuildContext context, Player player) {
    final storage = context.read<StorageService>();
    final muted = !storage.getDesktopMuted();
    storage.setDesktopMuted(muted);
    player.setVolume(muted ? 0 : storage.getDesktopVolume());
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: player.stream.volume,
      initialData: player.state.volume,
      builder: (context, snapshot) {
        final volume = (snapshot.data ?? 100).clamp(0.0, 100.0);
        final storage = context.read<StorageService>();
        final muted = storage.getDesktopMuted() || volume == 0;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                  muted
                      ? Icons.volume_off
                      : volume < 50
                          ? Icons.volume_down
                          : Icons.volume_up,
                  color: Colors.white),
              tooltip: muted ? tr('Unmute') : tr('Mute'),
              onPressed: () {
                if (!storage.getDesktopMuted() && volume == 0) {

                  storage.setDesktopVolume(50);
                  player.setVolume(50);
                  return;
                }
                toggleMute(context, player);
              },
            ),
            SizedBox(
              width: 110,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  value: muted ? 0 : volume,
                  max: 100,
                  onChanged: (v) {
                    storage.setDesktopMuted(false);
                    storage.setDesktopVolume(v);
                    player.setVolume(v);
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FitPill extends StatelessWidget {
  const _FitPill({required this.fit});

  final VideoFit fit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(40),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
                color: Colors.white24, shape: BoxShape.circle),
            child: Icon(fit.icon, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          Text(
            tr(fit.label),
            style: const TextStyle(
                color: Colors.white, fontSize: 20, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _TouchRoundButton extends StatelessWidget {
  const _TouchRoundButton({
    this.icon,
    this.glyph,
    required this.size,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData? icon;

  final Widget? glyph;
  final double size;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.35),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        iconSize: size,
        padding: EdgeInsets.all(size * 0.3),
        color: Colors.white,
        icon: glyph ?? Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

class _ScreenControl extends DesktopPlayerControl {
  _ScreenControl(this.s);
  final _DesktopPlayerScreenState s;

  @override
  Channel get channel => s._currentChannel;
  @override
  Player get player => s._player;
  @override
  bool get fullScreen => true;
  @override
  bool get inCatchup => s._inCatchup;
  @override
  Channel? get nextEpisode => s._nextEpisode;
  @override
  Channel? get previousEpisode => s._previousEpisode;
  @override
  ArchivePlaybackSources? get sources => s.widget.sources;

  @override
  Future<void> pause() async {
    if (s._player.state.playing) s._togglePlay(true);
  }

  @override
  Future<void> resume() async {
    if (!s._player.state.playing) s._togglePlay(false);
  }

  @override
  Future<void> stop() async => s._stopAndClose();

  @override
  Future<void> seekBy(Duration amount) async => s._skip(amount);

  @override
  Future<bool> catchupFrom(DateTime at) async {
    if (!s.mounted || !s._currentChannel.hasCatchup) return false;
    await s._startCatchup(at);
    return s._inCatchup;
  }

  @override
  Future<void> backToLive() async {
    if (s._inCatchup) {
      await s._catchupCtl.backToLive();
    } else if (s._liveShift) {
      await s._timeshift.toLive(why: 'Vesper back to live');
    }
  }

  @override
  Future<void> playOther(Channel channel) => s._switchTo(channel);

  @override
  Future<void> replaceStream(Channel replacement) {
    final state = s._player.state;
    return s._switchTo(replacement, start: state.position, play: state.playing);
  }
}

class _TvSoundSummary extends StatefulWidget {
  const _TvSoundSummary({super.key, required this.player});

  final Player player;

  @override
  State<_TvSoundSummary> createState() => _TvSoundSummaryState();
}

class _TvSoundSummaryState extends State<_TvSoundSummary> {
  static const _noLanguage = {'mis', 'mul', 'und', 'zxx', 'qaa'};
  StreamSubscription<AudioParams>? _params;
  StreamSubscription<Track>? _track;

  @override
  void initState() {
    super.initState();
    _params = widget.player.stream.audioParams.listen((_) => _changed());
    _track = widget.player.stream.track.listen((_) => _changed());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _params?.cancel();
    _track?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracks = DesktopAudio.tracksOf(widget.player);
    final selected = widget.player.state.track.audio;
    final track = tracks.where((t) => t.id == selected.id).firstOrNull ??
        (tracks.length == 1 ? tracks.first : null);
    final language = (track?.language ?? '').toLowerCase();
    final text = [
      if (language.isNotEmpty && !_noLanguage.contains(language))
        languageName(language),
      DataPoolCard.channelsName(widget.player.state.audioParams.channelCount),
    ].whereType<String>().where((s) => s.isNotEmpty).join(' • ');
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(text,
        style: const TextStyle(color: Colors.white, fontSize: 12));
  }
}
