import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/channel.dart';
import '../services/archive_playback_sources.dart';
import '../widgets/archive_source_drawer.dart';
import '../widgets/live_source_drawer.dart';
import '../widgets/episode_drawer.dart';
import '../utils/playback_modal_back_guard.dart';
import '../services/app_preferences.dart';
import '../services/epg_service.dart';
import '../services/external_player.dart';
import '../services/playback_service.dart';
import '../services/playing_game.dart';
import '../services/sports_channel_matcher.dart' show SportsChannelPicks;
import '../services/held_key_swallow.dart';
import '../services/remote_buttons.dart';
import '../services/channel_numbers.dart';
import '../services/subtitle_tracks.dart';
import '../services/watch_game_offer.dart';
import '../services/live_sources.dart';
import '../services/play_on_tv/play_on_tv.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playlist_manager.dart';
import '../widgets/play_on_tv_sheet.dart';
import '../services/skip_segments.dart';
import '../services/storage_service.dart';
import '../services/tuliprox.dart';
import '../widgets/top_notice_overlay.dart';
import '../services/catchup_resume.dart';
import '../utils/channel_name_matching.dart';
import '../utils/constants.dart';
import '../utils/data_overlay_options.dart';
import '../utils/scrub_steps.dart';
import '../utils/tv_theme.dart';
import '../utils/video_fit.dart';
import '../widgets/channel_schedule_panel.dart';
import '../widgets/live_channel_info_card.dart';
import '../widgets/native_video_hole.dart';
import '../widgets/data_pool_card.dart';
import '../widgets/data_pool_overlay.dart';
import '../widgets/epg_guide.dart';
import '../widgets/player_bar_title.dart';
import '../widgets/player_controls.dart';
import '../widgets/player_options_order.dart';
import '../widgets/player_overlays.dart';
import '../widgets/skip_segment_button.dart';
import '../widgets/watch_game_button.dart';
import '../widgets/subtitle_overlay.dart';
import '../widgets/player_side_panel.dart';
import 'multiview_screen.dart';
import 'search_screen.dart';
import 'sports_live_list_screen.dart' show showFullScreenGameStats;
import '../l10n/l10n.dart';
import '../widgets/media_file_info_overlay.dart';
import '../widgets/player_clock_pill.dart';
import '../widgets/phone_picture_in_picture.dart';
import '../widgets/player_touch_lock.dart';
import '../utils/refined_finish.dart';

class PlayerPageRoute<T> extends MaterialPageRoute<T> {
  PlayerPageRoute(
      {required super.builder, super.settings, this.instant = false});

  final bool instant;

  @override
  Duration get transitionDuration =>
      instant ? Duration.zero : super.transitionDuration;
}

class PlayerGlideRoute<T> extends PageRoute<T> {
  PlayerGlideRoute(
      {required this.builder, required this.from, this.instant = false});

  final bool instant;

  final WidgetBuilder builder;

  final Rect from;

  final glided = Completer<void>();

  static const glide = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;

  static const backGlide = Duration(milliseconds: 220);
  static const backCurve = Curves.easeOutCubic;

  final heldFrames = <int>[];

  static PageRoute<void> open(PlaybackService playback, WidgetBuilder builder) {
    final c = playback.controller;
    final from = c != null && PlaybackService.drawsNativeSurface(c)
        ? NativeVideoSurface.holeRect(playerId: SubtitleTracks.playerIdOf(c))
        : null;
    if (from == null || from.width < 16 || from.height < 16) {
      return PlayerPageRoute(builder: builder, instant: true);
    }
    return PlayerGlideRoute(builder: builder, from: from, instant: true);
  }

  @override
  bool get opaque => true;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => instant ? Duration.zero : glide;

  @override
  Duration get reverseTransitionDuration => glide;

  VoidCallback? _onBack;
  bool _gone = false;

  int heldMs = 0;

  @override
  bool didPop(T? result) {
    final popped = super.didPop(result);
    final c = controller;
    if (c == null || !c.isAnimating) return popped;
    c.stop();
    final held = Stopwatch()..start();
    _watchFrames();
    Future<void> frame() async {
      final f = Stopwatch()..start();
      await WidgetsBinding.instance.endOfFrame;
      heldFrames.add(f.elapsedMilliseconds);
    }

    unawaited(() async {
      await Future.any([
        () async {
          await frame();
          await frame();
          while (held.elapsedMilliseconds < 600) {
            await frame();
            if (heldFrames.last < 30) break;
          }
        }(),
        Future<void>.delayed(const Duration(milliseconds: 600)),
      ]);
      if (_gone) return;
      heldMs = held.elapsedMilliseconds;
      final back = _onBack;
      if (back != null) {
        back();
      } else {
        unawaited(controller?.reverse());
      }
    }());
    return popped;
  }

  void _watchFrames() {
    var build = 0, raster = 0, slow = <String>[];
    void onTimings(List<FrameTiming> timings) {
      for (final t in timings) {
        final b = t.buildDuration.inMilliseconds;
        final r = t.rasterDuration.inMilliseconds;
        build = math.max(build, b);
        raster = math.max(raster, r);
        if ((b >= 30 || r >= 30) && slow.length < 6) slow.add('$b/$r');
      }
    }

    SchedulerBinding.instance.addTimingsCallback(onTimings);
    Timer(const Duration(milliseconds: 1500), () {
      SchedulerBinding.instance.removeTimingsCallback(onTimings);
      debugPrint('PlayerGlide: back frames build max ${build}ms raster max '
          '${raster}ms, slow (build/raster ms) [${slow.join(' ')}],'
          ' held frames $heldFrames');
    });
  }

  void _finishBack() {
    if (!_gone) controller?.value = 0;
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      builder(context);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      _PlayerGlide(route: this, child: child);
}

class _PlayerGlide extends StatefulWidget {
  const _PlayerGlide({required this.route, required this.child});

  final PlayerGlideRoute<dynamic> route;
  final Widget child;

  @override
  State<_PlayerGlide> createState() => _PlayerGlideState();
}

class _PlayerGlideState extends State<_PlayerGlide>
    with SingleTickerProviderStateMixin {

  final _t = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker(_tick);
  late final Animation<double> _page = widget.route.animation!;

  static const _maxStepMs = 33;

  double _target = 1;
  Completer<void>? _run;
  Duration _lastTick = Duration.zero;

  bool _back = false;
  Rect? _backTo;

  final _clock = Stopwatch();
  int _frames = 0;
  int _worstMs = 0;

  @override
  void initState() {
    super.initState();
    _page.addStatusListener(_onPageStatus);
    if (widget.route.instant) {
      _t.value = 1;
      widget.route.glided.complete();
      return;
    }
    NativeVideoSurface.gliding = widget.route;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _back) return;
      await _glideTo(1);
      if (!mounted || _back) return;
      _log('in');
      if (NativeVideoSurface.gliding == widget.route) {
        NativeVideoSurface.gliding = null;
      }
      if (!widget.route.glided.isCompleted) widget.route.glided.complete();
    });
  }

  Future<void> _glideTo(double target) {
    _ticker.stop();
    _run?.complete();
    final run = _run = Completer<void>();
    _target = target;
    _lastTick = Duration.zero;
    _frames = 0;
    _worstMs = 0;
    _clock
      ..reset()
      ..start();
    _ticker.start();
    return run.future;
  }

  void _tick(Duration elapsed) {
    final stepMs = (elapsed - _lastTick).inMilliseconds;
    _lastTick = elapsed;
    _frames++;
    _worstMs = math.max(_worstMs, stepMs);
    final length = _back ? PlayerGlideRoute.backGlide : PlayerGlideRoute.glide;
    final step = math.min(stepMs, _maxStepMs) / length.inMilliseconds;
    final t = _t.value;
    final next =
        _target > t ? math.min(_target, t + step) : math.max(_target, t - step);
    _t.value = next;
    if (next == _target) {
      _ticker.stop();
      final run = _run;
      _run = null;
      run?.complete();
    }
  }

  void _onPageStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse || _back) return;
    _back = true;
    _ticker.stop();
    NativeVideoSurface.gliding = widget.route;
    widget.route._onBack = _glideBack;
  }

  Future<void> _glideBack() async {
    if (!mounted) return;
    _backTo = NativeVideoSurface.holeRect(skip: widget.route);
    await _glideTo(0);
    if (!mounted) return;
    _log('out');
    widget.route._finishBack();
  }

  void _log(String way) =>
      debugPrint('PlayerGlide: $way ${_clock.elapsedMilliseconds} ms,'
          ' $_frames frames, worst $_worstMs ms'
          '${way == 'out' ? ', held ${widget.route.heldMs} ms' : ''}');

  @override
  void dispose() {
    widget.route._onBack = null;
    if (NativeVideoSurface.gliding == widget.route) {
      NativeVideoSurface.gliding = null;
    }
    if (!widget.route.glided.isCompleted) widget.route.glided.complete();
    _run?.complete();
    _page.removeStatusListener(_onPageStatus);
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return ValueListenableBuilder<double>(
      valueListenable: _t,

      child: widget.child,
      builder: (context, t, child) {
        final from = _back ? _backTo ?? widget.route.from : widget.route.from;

        final k = _back
            ? 1 - PlayerGlideRoute.backCurve.transform(1 - t)
            : PlayerGlideRoute.curve.transform(t);
        final r = Rect.lerp(from, Offset.zero & size, k)!;
        return Transform(
          transform: Matrix4.translationValues(r.left, r.top, 0)
            ..scaleByDouble(r.width / size.width, r.height / size.height, 1, 1),
          child: child,
        );
      },
    );
  }
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.channel, this.sources});

  final Channel channel;
  final ArchivePlaybackSources? sources;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    implements RemotePlayerTarget, ChannelNumberTarget {
  bool _immersive = false;
  bool _topVisible = false;
  bool _bottomVisible = false;
  bool _touchLocked = false;

  void _setTouchLocked(bool locked) {
    _hideTimer?.cancel();
    _zapInfoTimer?.cancel();
    _dataPoolTimer?.cancel();
    _skipCommit?.cancel();
    setState(() {
      _touchLocked = locked;
      _topVisible = !locked;
      _bottomVisible = !locked;
      _moreVisible = false;
      _optionsVisible = false;
      _panelOpen = false;
      _scheduleOpen = false;
      _zapInfoVisible = false;
      _dataPoolVisible = false;
      _skipTarget = null;
      _skipSteps = 0;
      _scrubSteps.reset();
    });
    if (!locked) {
      _resetHideTimer();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_touchLocked) _rootFocus.requestFocus();
      });
    }
  }

  bool _moreVisible = false;
  Timer? _hideTimer;

  bool _optionsVisible = false;
  final FocusScopeNode _optionsScope =
      FocusScopeNode(debugLabel: 'player-options');

  FocusNode? _barFocusBeforeOptions;

  final _fileInfoRequests = ValueNotifier<int>(0);

  bool _zapInfoVisible = false;
  Timer? _zapInfoTimer;

  bool _dataPoolVisible = false;
  Timer? _dataPoolTimer;

  bool _fitPillVisible = false;
  VideoFit _fitPill = VideoFit.fit;
  Timer? _fitPillTimer;

  final _skip = SkipSegmentWatcher();

  final FocusNode _skipFocus = FocusNode(debugLabel: 'player-skip');

  bool get _skipShowing => _skip.visibleWith(_bottomVisible) != null;

  void _onSkipChanged() {
    if (_skipFocus.hasFocus && !_skipShowing) _rootFocus.requestFocus();
  }

  final FocusNode _watchFocus = FocusNode(debugLabel: 'player-watch-game');

  WatchGameOffer? get _watchOffer {
    final offer = WatchGameOffer.current.value;
    if (offer == null || offer.expired) return null;
    final playing = _playback.currentChannel ?? widget.channel;
    if (offer.channel.id == playing.id) return null;
    final fresh =
        _watchShownUntil != null && DateTime.now().isBefore(_watchShownUntil!);
    return fresh || _bottomVisible || _watchFocus.hasFocus ? offer : null;
  }

  DateTime? _watchShownUntil;
  Timer? _watchTimer;

  final _bottomBarKey = GlobalKey();
  double _bottomBarHeight = 96;

  void _measureBottomBar() {
    final box = _bottomBarKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final h = box.size.height;
      if ((h - _bottomBarHeight).abs() > 1 && mounted) {
        setState(() => _bottomBarHeight = h);
      }
    }
    final row = _optionsRowKey.currentContext?.findRenderObject();
    if (row is RenderBox && row.hasSize) {
      final h = row.size.height;
      if ((h - _optionsRowHeight).abs() > 1 && mounted) {
        setState(() => _optionsRowHeight = h);
      }
    }
  }

  final _optionsRowKey = GlobalKey();
  double _optionsRowHeight = 120;

  double _dataOverlayTop(AppPreferences prefs, bool infoBarShown) {
    final pad = MediaQuery.paddingOf(context).top;
    if (_touch && _topVisible) return pad + 72;
    final clockShown = prefs.playerClock && !infoBarShown;
    if (clockShown && !DataOverlayOptions.isLeft(prefs.dataOverlayCorner)) {
      return pad + 6 + PlayerClockPill.height + 6;
    }
    return pad + 12;
  }

  double _dataOverlayBottom(bool infoBarShown) {
    if (_bottomVisible || infoBarShown) return _bottomBarHeight + 8;
    if (_optionsVisible) return _optionsRowHeight + 8;
    return MediaQuery.paddingOf(context).bottom + 16;
  }

  void _armWatchTimer() {
    _watchTimer?.cancel();
    final offer = WatchGameOffer.current.value;
    if (offer == null || offer.announced) return;
    offer.announced = true;
    const shown = Duration(seconds: 10);
    _watchShownUntil = DateTime.now().add(shown);
    _watchTimer = Timer(shown, () {
      if (mounted) setState(() {});
    });
  }

  void _onTuliproxFallback() {
    final n = Tuliprox.instance.fallbackNotice.value;
    if (n == null ||
        !mounted ||
        _playback.error != null ||
        _playback.currentChannel?.url != n.url) {
      return;
    }
    final text = tuliproxFallbackMessage(n.reason);
    if (text == null) return;
    TopNotice.show(text, duration: const Duration(seconds: 8));
  }

  void _onTuliproxEvent() {
    final n = Tuliprox.instance.eventNotice.value;
    final playing = _playback.currentChannel?.url;
    if (n == null || !mounted) return;
    if (n.url.isNotEmpty &&
        (playing == null || !Tuliprox.sameStream(playing, n.url))) {
      return;
    }
    TopNotice.show(n.text, duration: const Duration(seconds: 6));
  }

  void _onWatchOfferChanged() {
    if (!mounted) return;
    _armWatchTimer();
    if (_watchFocus.hasFocus && _watchOffer == null) _rootFocus.requestFocus();
    setState(() {});
  }

  void _watchGame(WatchGameOffer offer) {
    if (_watchFocus.hasFocus) _rootFocus.requestFocus();
    WatchGameOffer.current.value = null;
    _zapTo(offer.channel);
  }

  String? _gameChannelId;
  Timer? _gameLookup;

  void _onGameChannel() {
    final channel = _playback.currentChannel;
    final id = channel != null && channel.isLive ? channel.id : null;
    if (id == _gameChannelId) return;
    _gameChannelId = id;
    _gameLookup?.cancel();
    if (id != null) _gameLookup = Timer(const Duration(seconds: 3), _checkGame);
  }

  void _onPlayingGameChanged() {
    if (mounted) setState(() {});
  }

  void _checkGame() {
    if (!mounted) return;
    final channel = _playback.currentChannel;
    final storage = context.read<StorageService>();
    if (channel == null ||
        !channel.isLive ||
        _playback.catchup != null ||
        storage.getSportsOff()) {
      return;
    }
    unawaited(PlayingGame.check(channel,
        storage: storage,
        playlist: context.read<PlaylistManager>(),
        epg: context.read<EpgService>()));
  }

  PlayingGame? _statsGame(Channel channel) => channel.isLive &&
          _playback.catchup == null &&
          !context.read<StorageService>().getSportsOff()
      ? PlayingGame.on(channel.id)
      : null;

  Future<void> _playOnTv(Channel channel) async {
    final item =
        PlayOnTvItems.channel(context.read<PlaylistManager>(), channel);
    if (item == null) return;
    final controller = _playback.controller;
    final at = channel.isLive || controller == null
        ? null
        : controller.value.position.inMilliseconds;
    final answer = await showPlayOnTvSheet(context, item, positionMs: at);
    if (!mounted || answer?.result != PlayOnTvResult.playing) return;
    if (_playback.controller?.value.isPlaying ?? false) {
      await _playback.togglePlayPause();
    }
  }

  Future<void> _openGameStats() async {
    final channel = _playback.currentChannel;
    if (channel == null || _sourceDrawerOpen) return;
    final found = _statsGame(channel);
    if (found == null) return;
    final storage = context.read<StorageService>();
    _sourceBackGuard.opened();
    _hideTimer?.cancel();
    setState(() {
      _topVisible = false;
      _bottomVisible = false;
      _optionsVisible = false;
      _moreVisible = false;
    });
    try {
      final picked = await showFullScreenGameStats(context,
          game: found.game,
          sources: found.sources,
          hideScores: storage.getSportsHideScores());
      if (!mounted ||
          picked == null ||
          picked.id == channel.id ||
          _playback.currentChannel?.id != channel.id) {
        return;
      }
      if (picked.id != found.sources.first.channel.id) {
        unawaited(SportsChannelPicks.load(storage)
            .pickForGame(found.game, picked.id));
      }
      _zapTo(picked);
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  void _onOk() {
    if (_sourceDrawerOpen) return;
    final segment = _skip.visibleWith(_bottomVisible);
    if (segment != null && !_panelOpen && !_scheduleOpen) {
      _skipSegment(segment);
      return;
    }
    if (!_touch) {
      _openBar();
      return;
    }
    _toggleInfoCard();
  }

  void _openBar() {
    if (_panelOpen || _scheduleOpen) return;
    final current = _playback.currentChannel ?? widget.channel;
    if (current.mediaFileInfo != null) _fileInfoRequests.value++;
    final live = current.isLive || _playback.catchup != null;
    _zapInfoTimer?.cancel();

    setState(() {
      _zapInfoVisible = live;
      _optionsVisible = false;
    });
    _resetHideTimer();
    _focusBottomBar();

    _checkGame();
  }

  void _openOptions() {
    _barFocusBeforeOptions = FocusManager.instance.primaryFocus;
    _dataPoolTimer?.cancel();
    setState(() {
      _optionsVisible = true;
      _bottomVisible = false;
      _zapInfoVisible = false;

      _dataPoolVisible = false;
    });
    _resetHideTimer();
    _checkGame();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_optionsVisible) return;
      _optionsScope.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_optionsVisible) return;
        if (FocusManager.instance.primaryFocus == _optionsScope) {
          _optionsScope.nextFocus();
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _closeOptions() {
    if (!_optionsVisible) return;
    final current = _playback.currentChannel ?? widget.channel;
    setState(() {
      _optionsVisible = false;
      _bottomVisible = true;
      _zapInfoVisible = current.isLive || _playback.catchup != null;
    });
    _resetHideTimer();
    final previous = _barFocusBeforeOptions;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (previous != null && previous.context != null) {
        previous.requestFocus();
      } else {
        _focusBottomBar();
      }
    });
  }

  void _hideAll() {
    _hideTimer?.cancel();
    setState(() {
      _bottomVisible = false;
      _optionsVisible = false;
      _zapInfoVisible = false;
    });
    _rootFocus.requestFocus();
  }

  bool get _zappable => (_playback.liveChannel ?? widget.channel).isLive;

  void _skipSegment(SkipSegment segment) {
    if (_skipFocus.hasFocus) _rootFocus.requestFocus();
    final next = _playback.nextUpChannel;
    _skip.skip(segment,
        playNext: next == null ? null : () => _playback.play(next));
  }

  bool _panelOpen = false;

  bool _panelFavourites = false;

  final FocusNode _rootFocus = FocusNode(debugLabel: 'player-root');

  void _openPanel({bool favourites = false}) {
    _hideTimer?.cancel();
    setState(() {
      _panelOpen = true;
      _panelFavourites = favourites;
      _topVisible = false;
      _bottomVisible = false;
      _optionsVisible = false;
      _moreVisible = false;
    });
  }

  void _closePanel() {
    if (!_panelOpen) return;
    setState(() => _panelOpen = false);
    _rootFocus.requestFocus();
  }

  final FocusNode _scheduleChipFocus =
      FocusNode(debugLabel: 'player-schedule-chip');

  bool _scheduleOpen = false;

  void _focusScheduleChip() {
    _zapInfoTimer?.cancel();
    _scheduleChipFocus.requestFocus();
  }

  void _leaveScheduleChip() {
    if (!_touch) {
      _focusBottomBar();
      return;
    }
    _rootFocus.requestFocus();
    _zapInfoTimer?.cancel();
    _zapInfoTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _zapInfoVisible = false);
    });
  }

  void _openSchedule() {
    _hideTimer?.cancel();
    _zapInfoTimer?.cancel();
    _dataPoolTimer?.cancel();
    setState(() {
      _scheduleOpen = true;
      _zapInfoVisible = false;
      _dataPoolVisible = false;
      _topVisible = false;
      _bottomVisible = false;
      _optionsVisible = false;
      _moreVisible = false;
    });
  }

  void _closeSchedule() {
    if (!_scheduleOpen) return;
    setState(() => _scheduleOpen = false);
    _rootFocus.requestFocus();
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
      if (event is KeyDownEvent) _leaveScheduleChip();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  late final _sourceBackGuard = PlaybackModalBackGuard(onChanged: () {
    if (mounted) setState(() {});
  });
  bool get _sourceDrawerOpen => _sourceBackGuard.isOpen;

  Future<void> _openSources() async {
    final sources = widget.sources;
    final channel = _playback.currentChannel;
    if (sources == null || channel == null || _sourceDrawerOpen) return;
    _sourceBackGuard.opened();
    _hideTimer?.cancel();
    setState(() {
      _topVisible = false;
      _bottomVisible = false;
      _optionsVisible = false;
      _moreVisible = false;
    });
    try {
      final selection = await showArchiveSourceDrawer(context,
          sources: sources, channelId: channel.id);
      if (!mounted ||
          selection == null ||
          _playback.currentChannel?.id != channel.id) {
        return;
      }
      await sources.remember(channel.id, selection.option);
      if (!mounted || _playback.currentChannel?.id != channel.id) return;

      await _playback.replaceStream(selection.channel);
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

  Future<void> _openEpisodes() async {
    final episodes = _playback.episodeList;
    final channel = _playback.currentChannel;
    if (episodes == null || channel == null || _sourceDrawerOpen) return;
    final storage = context.read<StorageService>();
    _sourceBackGuard.opened();
    _hideTimer?.cancel();
    setState(() {
      _topVisible = false;
      _bottomVisible = false;
      _optionsVisible = false;
      _moreVisible = false;
    });
    try {
      final picked = await showEpisodeDrawer(context, entries: [
        for (final e in episodes)
          EpisodeEntry(
            channel: e,
            current: e.id == channel.id,
            season: _playback.seasonOfEpisode(e.id),
            progress: storage.getWatchedFraction(e.id),
            watched: storage.isFullyWatched(e.id),
          ),
      ]);
      if (!mounted ||
          picked == null ||
          _playback.currentChannel?.id != channel.id) {
        return;
      }
      await _playback.play(episodes[picked]);
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  void _watchServerSwitch(String? name) {

    final ch = _playback.currentChannel?.id;
    unawaited(_playback.watchSourceSwitch(onPicture: () {
      if (!mounted || name == null || _playback.currentChannel?.id != ch) {
        return;
      }
      TopNotice.show(tr('Source changed to {stream}.', {'stream': name}));
    }));
  }

  Future<void> _openLiveSources() async {
    final channel = _playback.currentChannel;
    if (channel == null || !channel.isLive || _sourceDrawerOpen) return;
    final manager = context.read<PlaylistManager>();
    _sourceBackGuard.opened();
    _hideTimer?.cancel();
    setState(() {
      _topVisible = false;
      _bottomVisible = false;
      _optionsVisible = false;
      _moreVisible = false;
    });
    try {
      while (mounted && _playback.currentChannel?.id == channel.id) {
        final playing = _playback.currentChannel!;
        final (:rows, :canAdd) = await liveSourceRows(manager, playing);
        if (!mounted || _playback.currentChannel?.id != channel.id) return;
        final sources = [for (final r in rows) r.$1];
        final entries = [for (final r in rows) r.$2];
        final picked = await showLiveSourceDrawer(context,
            canAdd: canAdd, entries: entries);
        if (!mounted ||
            picked == null ||
            _playback.currentChannel?.id != channel.id) {
          return;
        }
        if (picked != liveSourceAdd) {
          final note = await playPickedLiveSource(
              playing, sources[picked], _playback.playLiveSource,
              playChannel: (c) => _playback.play(c),
              onServerSwitch: _watchServerSwitch,
              reconnect: _playback.reconnectAfterServerSwitch);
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
    } finally {
      if (mounted) {
        _sourceBackGuard.closed();
        _rootFocus.requestFocus();
      }
    }
  }

  bool _isTvLayout = false;

  bool _touch = false;

  bool _infoBar = false;

  bool _rotated = false;

  Orientation? _barsFor;
  bool _barsHidden = false;

  void _syncSystemBars(Orientation orientation) {
    if (_barsFor == orientation) return;
    _barsFor = orientation;
    final hide = _immersive || orientation == Orientation.landscape;
    if (hide == _barsHidden) return;
    _barsHidden = hide;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SystemChrome.setEnabledSystemUIMode(
          hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    });
  }

  final FocusScopeNode _topScope = FocusScopeNode(debugLabel: 'player-top');
  final FocusNode _playFocus = FocusNode(debugLabel: 'player-play');
  final FocusScopeNode _bottomScope =
      FocusScopeNode(debugLabel: 'player-bottom');

  final FocusNode _switchButtonFocus =
      FocusNode(debugLabel: 'player-switch-button');

  bool _hasSwitchButton = false;

  bool get _focusInBar =>
      _topScope.hasFocus || _bottomScope.hasFocus || _optionsScope.hasFocus;

  String get _searchScope {
    final id = widget.channel.id;
    if (id.startsWith('xt_vod_')) return 'Movies';
    if (id.startsWith('xt_ep_')) return 'TV Shows';
    return 'TV';
  }

  late final PlaybackService _playback;

  @override
  void initState() {
    super.initState();
    _playback = context.read<PlaybackService>();

    RemoteButtons.instance.registerPlayer(this);

    ChannelNumberKeys.instance.register(this);

    _playback.hubSources = widget.sources;
    _playback.play(widget.channel);

    WidgetsBinding.instance.addPostFrameCallback((_) async {

      final route = mounted ? ModalRoute.of(context) : null;
      if (route is PlayerGlideRoute) await route.glided.future;
      if (mounted) _playback.setFullscreenActive(true);
    });
    _topScope.addListener(_onBarFocusChange);
    _bottomScope.addListener(_onBarFocusChange);
    _skip.addListener(_onSkipChanged);
    WatchGameOffer.current.addListener(_onWatchOfferChanged);
    Tuliprox.instance.fallbackNotice.addListener(_onTuliproxFallback);
    Tuliprox.instance.eventNotice.addListener(_onTuliproxEvent);
    PlayingGame.changes.addListener(_onPlayingGameChanged);
    _playback.addListener(_onGameChannel);
    _onGameChannel();
    _armWatchTimer();
    _switchButtonFocus.addListener(_onBarFocusChange);
    _scheduleChipFocus.addListener(_onBarFocusChange);
    _resetHideTimer();

    if (context.read<AppPreferences>().videoFill &&
        !context.read<AppPreferences>().isTelevision) {
      _immersive = true;
      _barsHidden = true;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _onBarFocusChange() {
    if (mounted) setState(() {});
  }

  void _resetHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) {
        final remoteUi = !_touch && (_bottomVisible || _optionsVisible);
        final hadFocus = _bottomScope.hasFocus ||
            _optionsScope.hasFocus ||
            _scheduleChipFocus.hasFocus;
        setState(() {
          _topVisible = false;
          _bottomVisible = false;
          _optionsVisible = false;
          _moreVisible = false;
          if (remoteUi) _zapInfoVisible = false;
        });
        if (hadFocus) _rootFocus.requestFocus();

        _onSkipChanged();
      }
    });
  }

  bool _tryIntraBarMove(FocusScopeNode scope, TraversalDirection direction) {
    final previous = FocusManager.instance.primaryFocus;
    final moved = previous?.focusInDirection(direction) ?? false;
    if (moved && scope.hasFocus) return true;
    if (moved) previous?.requestFocus();
    return false;
  }

  void _remoteUp() {
    if (_sourceDrawerOpen) return;
    _resetHideTimer();
    if (_optionsScope.hasFocus) {
      _closeOptions();
      return;
    }
    if (_scheduleChipFocus.hasFocus ||
        _skipFocus.hasFocus ||
        _watchFocus.hasFocus ||
        _switchButtonFocus.hasFocus) {
      return;
    }
    if (_bottomScope.hasFocus) {
      if (_tryIntraBarMove(_bottomScope, TraversalDirection.up)) return;
      if (_skipShowing) {
        _skipFocus.requestFocus();
      } else if (_watchOffer != null) {
        _watchFocus.requestFocus();
      } else if (_hasSwitchButton) {
        _switchButtonFocus.requestFocus();
      } else if (_zapInfoVisible && !_infoBar) {
        _focusScheduleChip();
      }
      return;
    }
    if (_bottomVisible || _optionsVisible) {
      _focusBottomBar();
    } else if (_zappable) {
      _runArrow(PlayerArrow.up);
    } else {
      _openBar();
    }
  }

  void _remoteDown() {
    if (_sourceDrawerOpen) return;
    _resetHideTimer();
    if (_optionsScope.hasFocus || _skipFocus.hasFocus || _watchFocus.hasFocus) {
      return;
    }
    if (_switchButtonFocus.hasFocus) {
      _focusBottomBar();
      return;
    }
    if (_bottomScope.hasFocus) {
      if (!_tryIntraBarMove(_bottomScope, TraversalDirection.down)) {
        _openOptions();
      }
      return;
    }
    if (_bottomVisible || _optionsVisible) {
      _focusBottomBar();
    } else if (_zappable) {
      _runArrow(PlayerArrow.down);
    } else {
      _openBar();
    }
  }

  void _handleUp() {
    if (!_touch) {
      _remoteUp();
      return;
    }

    if (_zapInfoVisible &&
        !_focusInBar &&
        !_switchButtonFocus.hasFocus &&
        !_scheduleOpen) {
      _focusScheduleChip();
      return;
    }
    _resetHideTimer();
    if (_switchButtonFocus.hasFocus) {
      if (!_topVisible) {
        setState(() => _topVisible = true);
        return;
      }
      _topScope.requestFocus();
      return;
    }
    if (_bottomScope.hasFocus) {
      if (_tryIntraBarMove(_bottomScope, TraversalDirection.up)) return;
      if (_skipShowing) {
        _skipFocus.requestFocus();
        return;
      }
      if (_watchOffer != null) {
        _watchFocus.requestFocus();
        return;
      }
      if (_hasSwitchButton) {
        _switchButtonFocus.requestFocus();
        return;
      }
      if (!_topVisible) {
        setState(() => _topVisible = true);
        return;
      }
      _topScope.requestFocus();
      return;
    }
    if (_topScope.hasFocus) {
      _tryIntraBarMove(_topScope, TraversalDirection.up);
      return;
    }
    if (!_topVisible) {
      setState(() => _topVisible = true);
      return;
    }
    _topScope.requestFocus();
  }

  void _focusBottomBar() {
    if (_bottomVisible && _playFocus.context != null) {
      _playFocus.requestFocus();
      return;
    }
    if (!_bottomVisible) setState(() => _bottomVisible = true);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_playFocus.context != null) {
        _playFocus.requestFocus();
      } else {
        _bottomScope.requestFocus();
      }
    });
  }

  void _handleDown() {
    if (!_touch) {
      _remoteDown();
      return;
    }
    _resetHideTimer();
    if (_switchButtonFocus.hasFocus) {
      _focusBottomBar();
      return;
    }
    if (_topScope.hasFocus) {
      if (_tryIntraBarMove(_topScope, TraversalDirection.down)) return;
      if (_hasSwitchButton) {
        _switchButtonFocus.requestFocus();
        return;
      }
      _focusBottomBar();
      return;
    }
    if (_bottomScope.hasFocus) {

      _tryIntraBarMove(_bottomScope, TraversalDirection.down);
      return;
    }
    _focusBottomBar();
  }

  static bool _multiviewable(Channel c) =>
      c.isLive || Channel.isRecordingId(c.rawId);

  Future<void> _openMultiview(Channel channel) async {
    final c = _playback.controller;
    final resumeAt = !channel.isLive && c != null && c.value.isInitialized
        ? c.value.position
        : null;

    final candidate =
        _playback.usesNativeSurface || PlaybackService.textureVideo
            ? _playback.liveHandover
            : null;
    final movable = candidate != null &&
        await PlaybackService.canHandOverToMultiview(candidate) &&
        (!PlaybackService.drawsNativeSurface(candidate) ||
            await NativeMultiviewTiles.adopt(
                SubtitleTracks.playerIdOf(candidate)));
    var handover = movable ? _playback.releaseLive() : null;
    if (handover != null && handover.controller != candidate) {

      await handover.controller.dispose();
      handover = null;
    }
    if (handover == null) await _playback.stop();
    if (!mounted) {
      unawaited(handover?.controller.dispose());
      return;
    }
    Widget page(BuildContext _) => MultiviewScreen(
        initialChannel: handover == null ? channel : null,
        initialPosition: resumeAt,
        handover: handover);

    final glides = handover != null &&
        PlaybackService.drawsNativeSurface(handover.controller);
    final back = await Navigator.of(context).push<MultiviewReturn>(glides
        ? PageRouteBuilder<MultiviewReturn>(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (context, _, __) => page(context))
        : MaterialPageRoute<MultiviewReturn>(builder: page));
    if (back == null) return;
    final kept = back.controller;
    if (!mounted) {
      unawaited(kept?.dispose());
      return;
    }
    if (kept != null) {
      await _playback.adoptLive(back.channel, kept);
    } else {
      unawaited(_playback.play(back.channel));
    }
  }

  void _revealBottomOnTap() {

    if (_panelOpen) {
      _closePanel();
      return;
    }
    if (_scheduleOpen) {
      _closeSchedule();
      return;
    }
    if ((_playback.currentChannel ?? widget.channel).mediaFileInfo != null) {
      _fileInfoRequests.value++;
    }

    if (_touch) {
      final show = !(_topVisible && _bottomVisible);
      if (show) {
        _resetHideTimer();

        _checkGame();
      } else {
        _hideTimer?.cancel();
      }
      setState(() {
        _topVisible = show;
        _bottomVisible = show;
        if (!show) _moreVisible = false;
      });
      return;
    }
    _resetHideTimer();
    setState(() => _bottomVisible = true);
  }

  void _handlePlayPause() {
    if (_playback.controller == null) return;
    _resetHideTimer();

    _playback.togglePlayPause();
  }

  void _handleFastForward() => _skipKey(1);

  void _handleRewind() => _skipKey(-1);

  Duration? _skipTarget;
  bool _skipLive = false;
  int _skipSteps = 0;

  final _scrubSteps = ScrubSteps();
  Timer? _skipCommit;

  static int _liveStepMinutes(int steps) => steps == 0
      ? 2
      : steps < 4
          ? 1
          : steps < 8
              ? 5
              : 15;

  void _skipKey(int sign) {
    if (_panelOpen || _scheduleOpen) return;
    final controller = _playback.controller;
    if (controller == null) return;
    final channel = _playback.currentChannel ?? widget.channel;
    final duration = controller.value.duration;
    final seekable = !channel.isLive && duration > Duration.zero;
    if (seekable) {
      if (_skipLive) _skipTarget = null;
      _skipLive = false;

      final step = _scrubSteps.next();
      if (step == null) return;
      final from = _skipTarget ?? controller.value.position;
      final next = from + step * sign;
      _skipTarget = next < Duration.zero
          ? Duration.zero
          : next > duration
              ? duration
              : next;
    } else if (_playback.catchup == null &&
        _playback.timeshift.value?.on == true) {

      final step = _scrubSteps.next();
      if (step == null) return;
      _playback.timeshiftNudge(step * sign);
      _resetHideTimer();
      return;
    } else {
      final live = _playback.liveChannel ?? channel;
      if (sign > 0 || !live.isLive || !live.hasCatchup) return;
      if (!_skipLive) _skipTarget = null;
      _skipLive = true;
      final back = (_skipTarget ?? Duration.zero) +
          Duration(minutes: _liveStepMinutes(_skipSteps++));
      final most = Duration(days: live.catchupDays);
      _skipTarget = back > most ? most : back;
    }
    _resetHideTimer();
    setState(() {});
    _skipCommit?.cancel();
    _skipCommit = Timer(const Duration(milliseconds: 700), _commitSkip);
  }

  void _commitSkip() {
    _skipCommit?.cancel();
    final target = _skipTarget;
    final live = _skipLive;
    _skipTarget = null;
    _skipSteps = 0;
    _scrubSteps.reset();
    if (mounted) setState(() {});
    final controller = _playback.controller;
    if (target == null || controller == null) return;
    if (live) {
      final channel = _playback.liveChannel ?? widget.channel;
      _playback.playCatchup(channel, DateTime.now().subtract(target),
          toProgrammeEnd: false);
      return;
    }

    if (_playback.catchup != null &&
        controller.value.duration - target < const Duration(seconds: 5)) {
      _playback.backToLive();
      return;
    }

    unawaited(_playback.seekPlayer(controller, target));
  }

  void _zapChannel(int step) {
    if (_panelOpen || _scheduleOpen || _sourceDrawerOpen) return;

    final current = _playback.liveChannel ?? widget.channel;
    if (!current.isLive) return;

    int indexIn(List<Channel> l) {
      final exact = l.indexWhere((c) => identical(c, current));
      return exact >= 0 ? exact : l.indexWhere((c) => c.id == current.id);
    }

    var list = _playback.zapList ?? const <Channel>[];
    var i = indexIn(list);
    if (i < 0) {
      list = context.read<PlaylistManager>().visibleChannels(
          playlistId: current.playlistId,
          groupTitle: current.group,
          category: 'tv');
      i = indexIn(list);
    }
    if (i < 0) return;
    Channel? next;
    for (var n = 1; n < list.length; n++) {
      final c = list[(i + step * n) % list.length];
      if (c.id != current.id) {
        next = c;
        break;
      }
    }
    final target = next;
    if (target == null) return;
    _zapTo(target);
  }

  DateTime? _arrowAt;

  void _runArrow(PlayerArrow arrow) {

    if (_sourceDrawerOpen) return;
    final buttons = RemoteButtons.instance;
    if (buttons.arrowHold(arrow) != PlayerArrow.defaultHold) {

      if (_heldArrow != arrow) _startArrowHold(arrow);
      return;
    }
    final action = buttons.arrowAction(arrow);

    if (action != 'channel_up' && action != 'channel_down') {
      HeldKeySwallow.restOfPress(_arrowKey(arrow));
    }
    _runArrowAction(action);
  }

  static const _arrowHoldTime = Duration(milliseconds: 550);
  PlayerArrow? _heldArrow;
  Timer? _arrowHoldTimer;
  bool _arrowHoldRan = false;

  void _startArrowHold(PlayerArrow arrow) {
    _endArrowHold();
    _heldArrow = arrow;
    _arrowHoldRan = false;

    HardwareKeyboard.instance.addHandler(_onArrowHoldKey);
    _arrowHoldTimer = Timer(_arrowHoldTime, () {
      if (!mounted || _heldArrow != arrow) return;
      _arrowHoldRan = true;

      HeldKeySwallow.restOfPress(_arrowKey(arrow));
      _runArrowAction(RemoteButtons.instance.arrowHold(arrow));
    });
  }

  static LogicalKeyboardKey _arrowKey(PlayerArrow arrow) => switch (arrow) {
        PlayerArrow.left => LogicalKeyboardKey.arrowLeft,
        PlayerArrow.right => LogicalKeyboardKey.arrowRight,
        PlayerArrow.up => LogicalKeyboardKey.arrowUp,
        PlayerArrow.down => LogicalKeyboardKey.arrowDown,
      };

  bool _onArrowHoldKey(KeyEvent event) {
    final arrow = _heldArrow;
    if (arrow == null || event is! KeyUpEvent) return false;
    if (event.logicalKey != _arrowKey(arrow)) return false;
    final held = _arrowHoldRan;
    _endArrowHold();
    if (!held && mounted) {
      _runArrowAction(RemoteButtons.instance.arrowAction(arrow));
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
    if (_sourceDrawerOpen) return;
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
      return;
    }
    if (PlayerArrow.optionTileOf(action) case final tile?) {

      PlayerOptionsOrder.activate(tile);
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
        _openBar();
      case 'back':

        unawaited(Navigator.of(context).maybePop());
    }
  }

  @override
  void lastChannel() => _lastChannel();
  @override
  void zap(int step) => _zapChannel(step);
  @override
  void skip(int step) => _skipKey(step);
  @override
  void showInfo() => _toggleInfoCard();
  @override
  void cycleFit() => unawaited(_cycleFit());
  @override
  void openMultiview() {
    final channel = _playback.currentChannel ?? widget.channel;
    if (_multiviewable(channel) &&
        !context.read<AppPreferences>().hideMultiview) {
      unawaited(_openMultiview(channel));
    }
  }

  Future<void> _openExternalPlayer() async {
    final channel = _playback.currentChannel ?? widget.channel;
    if (!ExternalPlayer.instance.canOpen(channel)) return;
    final c = _playback.controller;
    final at = !channel.isLive && c != null && c.value.isInitialized
        ? c.value.position
        : null;
    final nav = Navigator.of(context);
    final sources = widget.sources;
    _hideAll();

    await _playback.stop();
    if (!mounted) return;
    close();
    if (await ExternalPlayer.instance.handOff(channel, force: true, from: at)) {
      return;
    }
    if (!nav.mounted) return;
    unawaited(nav.push(PlayerPageRoute(
        builder: (_) => PlayerScreen(channel: channel, sources: sources))));
  }

  @override
  void close() {
    final route = ModalRoute.of(context);
    if (!mounted || route == null || !route.isActive) return;

    final nav = Navigator.of(context);
    nav.popUntil((r) => r == route);
    nav.pop();
  }

  @override
  bool get takesNumbers {
    if (!mounted ||
        !context.read<AppPreferences>().providerChannelNumbers ||
        ModalRoute.of(context)?.isCurrent != true ||
        _panelOpen ||
        _scheduleOpen ||
        _sourceDrawerOpen) {
      return false;
    }
    return (_playback.liveChannel ?? widget.channel).isLive;
  }

  @override
  List<Channel> get numberedList {
    final current = _playback.liveChannel ?? widget.channel;
    final list = _playback.zapList;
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
  String? get numberPlaylistId =>
      (_playback.liveChannel ?? widget.channel).playlistId;

  @override
  void playNumbered(Channel channel) {

    if (_playback.catchup == null &&
        _playback.currentChannel?.id == channel.id) {
      return;
    }
    _zapTo(channel);
  }

  void _lastChannel() {
    if (_panelOpen || _scheduleOpen || _sourceDrawerOpen) return;
    final current = _playback.liveChannel ?? widget.channel;
    if (!current.isLive) return;
    final target = _playback.recentlyPlayed
        .where((c) => c.isLive && c.id != current.id)
        .firstOrNull;
    if (target != null) _zapTo(target);
  }

  void _zapTo(Channel target) {

    _zapInfoTimer?.cancel();
    setState(() => _zapInfoVisible = true);
    _playback.play(target).whenComplete(() {
      if (!mounted || _playback.currentChannel?.id != target.id) return;
      _zapInfoTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _zapInfoVisible = false);
      });
    });
  }

  void _showDataPool() {
    _hideAll();
    _dataPoolTimer?.cancel();
    setState(() => _dataPoolVisible = true);
    _dataPoolTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _dataPoolVisible = false);
    });
  }

  void _toggleTouchDataPool() {
    if (_dataPoolVisible) {
      _dataPoolTimer?.cancel();
      setState(() => _dataPoolVisible = false);
      return;
    }
    _showDataPool();
  }

  void _toggleInfoCard() {
    if (_panelOpen || _scheduleOpen) return;
    final current = _playback.currentChannel ?? widget.channel;
    if (current.mediaFileInfo != null) _fileInfoRequests.value++;

    final live = current.isLive || _playback.catchup != null;
    final dataPool = context.read<AppPreferences>().dataPool;
    if (!live && !dataPool) return;
    _zapInfoTimer?.cancel();
    _dataPoolTimer?.cancel();
    if (_zapInfoVisible || _dataPoolVisible) {
      setState(() {
        _zapInfoVisible = false;
        _dataPoolVisible = false;
      });
      return;
    }
    setState(() {
      _zapInfoVisible = live;
      _dataPoolVisible = dataPool;
    });
    if (live) {
      _zapInfoTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _zapInfoVisible = false);
      });
    }
    if (dataPool) {
      _dataPoolTimer = Timer(const Duration(seconds: 10), () {
        if (mounted) setState(() => _dataPoolVisible = false);
      });
    }
  }

  Future<void> _cycleFit() async {
    final prefs = context.read<AppPreferences>();
    final wasFill = prefs.videoFill;
    final fit = prefs.videoFit.next;
    prefs.setVideoFit(fit);
    _resetHideTimer();
    _fitPillTimer?.cancel();
    setState(() {
      _fitPill = fit;
      _fitPillVisible = true;
    });
    _fitPillTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _fitPillVisible = false);
    });
    final next = prefs.videoFill;
    if (next == wasFill) return;
    setState(() => _immersive = next);
    _barsHidden = next;
    _barsFor = null;
    if (next) {
      if (!_isTvLayout) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await _restoreChrome();
    }
  }

  Future<void> _toggleRotation() async {
    final toLandscape =
        MediaQuery.of(context).orientation == Orientation.portrait;
    _rotated = true;
    _resetHideTimer();
    await SystemChrome.setPreferredOrientations(toLandscape
        ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
        : [DeviceOrientation.portraitUp]);
  }

  Future<void> _restoreChrome() async {
    if (!_isTvLayout) {

      await SystemChrome.setPreferredOrientations([]);
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    RemoteButtons.instance.unregisterPlayer(this);
    ChannelNumberKeys.instance.unregister(this);
    _fitPillTimer?.cancel();
    _sourceBackGuard.dispose();
    if (identical(_playback.hubSources, widget.sources)) {
      _playback.hubSources = null;
    }

    final ch = _playback.currentChannel;

    final shouldStopVod = ch != null && !ch.isLive && _playback.catchup == null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (shouldStopVod) unawaited(_playback.stop());
      _playback.setFullscreenActive(false);
    });
    _endArrowHold();
    _hideTimer?.cancel();
    _zapInfoTimer?.cancel();
    _dataPoolTimer?.cancel();
    _skipCommit?.cancel();
    _skip.removeListener(_onSkipChanged);
    _skip.dispose();
    _skipFocus.dispose();
    WatchGameOffer.current.removeListener(_onWatchOfferChanged);
    Tuliprox.instance.fallbackNotice.removeListener(_onTuliproxFallback);
    Tuliprox.instance.eventNotice.removeListener(_onTuliproxEvent);
    PlayingGame.changes.removeListener(_onPlayingGameChanged);
    _playback.removeListener(_onGameChannel);
    _gameLookup?.cancel();
    _watchTimer?.cancel();
    _watchFocus.dispose();
    _fileInfoRequests.dispose();
    _topScope.removeListener(_onBarFocusChange);
    _bottomScope.removeListener(_onBarFocusChange);
    _switchButtonFocus.removeListener(_onBarFocusChange);
    _scheduleChipFocus.removeListener(_onBarFocusChange);
    _scheduleChipFocus.dispose();
    _topScope.dispose();
    _bottomScope.dispose();
    _optionsScope.dispose();
    _playFocus.dispose();
    _switchButtonFocus.dispose();
    _rootFocus.dispose();

    if (_immersive || _rotated || _barsHidden) _restoreChrome();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhonePictureInPicture(
        controller: context.watch<PlaybackService>().controller,
        isTelevision: context.watch<AppPreferences>().isTelevision,
        builder: _buildPlayer,
      );

  Widget _buildPlayer(BuildContext context, bool inPip) {
    final playback = context.watch<PlaybackService>();
    final controller = playback.controller;
    final prefs = context.watch<AppPreferences>();
    final dataOverlay =
        !inPip && controller != null && prefs.dataOverlayVisible;
    if (WatchGameOffer.current.value != null ||
        (dataOverlay && !DataOverlayOptions.isTop(prefs.dataOverlayCorner))) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureBottomBar());
    }

    final playlist = context.watch<PlaylistManager>();

    final channel = playback.currentChannel ?? widget.channel;
    final storage = context.read<StorageService>();

    final statsGame = _statsGame(channel);
    _skip.attach(controller, channel.id,
        enabled: storage.getSkipSegments(),
        episodeCandidate: !channel.isLive &&
            !channel.transientPlayback &&
            playback.catchup == null,
        tmdbKey: storage.getTmdbApiKey());

    final session = playback.catchup;
    final catchupAt = session == null || controller == null
        ? null
        : session.playhead(controller.value.position);

    final channelLink = playlist.channelLinkFor(channel);
    final linkedChannel =
        channelLink == null ? null : playlist.resolveChannelLink(channelLink);

    _hasSwitchButton = playback.error != null && linkedChannel != null;
    _touch = !prefs.isTelevision;
    _infoBar = !_touch && channel.isLive;

    final infoBarShown =
        _infoBar && (_bottomVisible || (_zapInfoVisible && !_optionsVisible));
    final phoneTouch =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && _touch;
    final touchLocked = phoneTouch && _touchLocked && !inPip;
    if (_touch && !inPip) _syncSystemBars(MediaQuery.orientationOf(context));
    _isTvLayout = prefs.layoutMode == 'tv' ||
        (prefs.layoutMode == 'auto' &&
            (prefs.isTelevision ||
                MediaQuery.of(context).size.width >=
                    AppConstants.tvLayoutWidthThreshold));

    final player = withTvThemeIfNeeded(
        context,
        (context) => PopScope(

            canPop: !_panelOpen &&
                !_scheduleOpen &&
                !_scheduleChipFocus.hasFocus &&
                !_sourceBackGuard.blocksBack &&
                (_touch || (!_bottomVisible && !_optionsVisible)),
            onPopInvokedWithResult: (didPop, _) {
              if (didPop || touchLocked || _sourceBackGuard.blocksBack) return;
              if (_scheduleOpen) {
                _closeSchedule();
              } else if (_scheduleChipFocus.hasFocus) {
                _leaveScheduleChip();
              } else if (_panelOpen) {
                _closePanel();
              } else if (_optionsVisible && PlayerOptionsOrder.isMoving) {

                PlayerOptionsOrder.endMove();
              } else if (_optionsVisible) {
                _closeOptions();
              } else if (!_touch && _bottomVisible) {
                _hideAll();
              }
            },
            child: Scaffold(
              backgroundColor: Colors.black,
              body: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.arrowUp): _handleUp,
                  const SingleActivator(LogicalKeyboardKey.arrowDown):
                      _handleDown,

                  const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
                      _handlePlayPause,
                  const SingleActivator(LogicalKeyboardKey.mediaPlay):
                      _handlePlayPause,
                  const SingleActivator(LogicalKeyboardKey.mediaPause):
                      _handlePlayPause,
                  const SingleActivator(LogicalKeyboardKey.mediaFastForward):
                      _handleFastForward,
                  const SingleActivator(LogicalKeyboardKey.mediaRewind):
                      _handleRewind,
                  const SingleActivator(LogicalKeyboardKey.channelUp): () =>
                      _zapChannel(-1),
                  const SingleActivator(LogicalKeyboardKey.channelDown): () =>
                      _zapChannel(1),
                  const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                      _zapChannel(-1),
                  const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                      _zapChannel(1),
                  if (!_focusInBar) ...{

                    const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
                      if (channel.isLive || playback.catchup != null) {
                        _runArrow(PlayerArrow.left);
                      }
                    },

                    const SingleActivator(LogicalKeyboardKey.arrowRight,
                        includeRepeats: false): () {
                      if (channel.isLive || playback.catchup != null) {
                        _runArrow(PlayerArrow.right);
                      } else {
                        _openSources();
                      }
                    },

                    const SingleActivator(LogicalKeyboardKey.select,
                        includeRepeats: false): _onOk,
                    const SingleActivator(LogicalKeyboardKey.enter,
                        includeRepeats: false): _onOk,
                    const SingleActivator(LogicalKeyboardKey.numpadEnter,
                        includeRepeats: false): _onOk,
                  },
                },
                child: Focus(
                  focusNode: _rootFocus,
                  autofocus: true,

                  onKeyEvent: (_, event) {
                    if (event is! KeyUpEvent &&
                        (_bottomVisible || _optionsVisible)) {
                      _resetHideTimer();
                    }
                    return KeyEventResult.ignored;
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _revealBottomOnTap,

                    onHorizontalDragEnd: _touch
                        ? (d) {
                            final v = d.primaryVelocity ?? 0;
                            if (v > 300 &&
                                !_panelOpen &&
                                !_scheduleOpen &&
                                channel.isLive) {
                              _openPanel();
                            } else if (v < -300 && _panelOpen) {
                              _closePanel();
                            }
                          }
                        : null,

                    child: Stack(
                      children: [
                        Positioned.fill(

                          child: VideoPlayerPane(
                            key: ValueKey(channel.id),
                            showControls: false,
                            showEpgBar: false,
                            fit: prefs.videoFit,
                            fullScreen: !inPip,
                            switchButtonFocusNode: _switchButtonFocus,
                          ),
                        ),
                        if (!inPip)
                          Positioned(
                            top: 56,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                key: const ValueKey('video-fit-pill'),
                                opacity: _fitPillVisible ? 1 : 0,
                                duration: const Duration(milliseconds: 180),
                                child: Center(child: _FitPill(fit: _fitPill)),
                              ),
                            ),
                          ),

                        if (dataOverlay)
                          DataPoolOverlay.positioned(
                            corner: prefs.dataOverlayCorner,
                            top: _dataOverlayTop(prefs, infoBarShown),
                            bottom: _dataOverlayBottom(infoBarShown),
                            child: AndroidDataPoolOverlay(
                              key: ValueKey('data-overlay-${channel.id}'),
                              controller: controller,
                              items: prefs.dataOverlayItems,
                              transparency: prefs.dataOverlayTransparency,
                              size: prefs.dataOverlaySize,
                              onDemand:
                                  !channel.isLive && !channel.transientPlayback,
                              fileSizeBytes: channel.mediaFileInfo?.sizeBytes,
                            ),
                          ),
                        if (!inPip) ...[

                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,

                            child: IgnorePointer(
                              ignoring: !_topVisible || !_touch,
                              child: ExcludeFocus(
                                excluding: !_topVisible || !_touch,
                                child: AnimatedOpacity(
                                  opacity: _topVisible && _touch ? 1 : 0,
                                  duration: const Duration(milliseconds: 200),
                                  child: FocusTraversalGroup(
                                    child: FocusScope(
                                      node: _topScope,

                                      child: Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              Colors.black
                                                  .withValues(alpha: 0.7),
                                              Colors.transparent,
                                            ],
                                          ),
                                        ),
                                        padding: const EdgeInsets.fromLTRB(
                                            4, 4, 4, 20),
                                        child: SafeArea(
                                          bottom: false,
                                          child: Row(
                                            children: [
                                              _TopBarIconButton(
                                                icon: Icons.arrow_back,
                                                tooltip: tr('Back'),
                                                onPressed: () =>
                                                    Navigator.of(context).pop(),
                                              ),

                                              Expanded(
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    PlayerBarTitle(
                                                      title: channel.name,
                                                      style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 16,
                                                          fontWeight:
                                                              FontWeight.w600),
                                                    ),
                                                    if (channel.isLive ||
                                                        catchupAt != null)
                                                      DefaultTextStyle.merge(
                                                        style: const TextStyle(
                                                            color:
                                                                Colors.white70),

                                                        child: EpgGuide(
                                                            channelId:
                                                                channel.epgId,
                                                            compact: true,
                                                            at: catchupAt),
                                                      ),
                                                  ],
                                                ),
                                              ),

                                              if (playback.episodeList != null)
                                                _TopBarIconButton(
                                                  icon: Icons
                                                      .video_library_outlined,
                                                  tooltip: tr('Episodes'),
                                                  onPressed: _openEpisodes,
                                                ),
                                              if (widget.sources != null)
                                                _TopBarIconButton(
                                                  icon: Icons.swap_horiz,
                                                  tooltip: tr('Sources'),
                                                  onPressed: _openSources,
                                                )

                                              else if (channel.isLive &&
                                                  playback.catchup == null)
                                                _TopBarIconButton(
                                                  icon: Icons.swap_horiz,
                                                  tooltip: tr('Sources'),
                                                  onPressed: _openLiveSources,
                                                ),
                                              _TopBarIconButton(
                                                icon: Icons.search,
                                                tooltip: tr('Search'),
                                                onPressed: () =>
                                                    Navigator.of(context).push(
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        SearchScreen(
                                                            initialScope:
                                                                _searchScope),
                                                  ),
                                                ),
                                              ),
                                              if (_touch)
                                                _TopBarIconButton(
                                                  icon: Icons.screen_rotation,
                                                  tooltip: tr('Rotate'),
                                                  onPressed: _toggleRotation,
                                                ),
                                              if (phoneTouch)
                                                _TopBarIconButton(
                                                  icon: Icons.lock_open,
                                                  tooltip:
                                                      tr('Lock touch controls'),
                                                  onPressed: () =>
                                                      _setTouchLocked(true),
                                                ),
                                              _TopBarIconButton(
                                                icon: prefs.videoFit.icon,
                                                tooltip:
                                                    tr(prefs.videoFit.label),
                                                onPressed: _cycleFit,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),

                          if (prefs.playerClock)
                            PlayerClockPill(
                                top: 6,

                                visible:
                                    !(_touch && _topVisible) && !infoBarShown),
                          if (channel.mediaFileInfo case final info?)
                            MediaFileInfoOverlay(
                              key: ValueKey('file-info-${channel.id}'),
                              top: (_touch ? 72 : 16) +
                                  (prefs.playerClock && !_touch
                                      ? PlayerClockPill.height
                                      : 0),
                              info: info,
                              requests: _fileInfoRequests,
                            ),

                          if (channel.mediaFileInfo != null && !_touch)
                            MediaTitleCue.forChannel(
                              key: ValueKey('title-cue-${channel.id}'),
                              seriesName: channel.seriesName,
                              name: channel.name,
                              requests: _fileInfoRequests,
                            ),

                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 48,
                            left: 0,
                            right: 0,
                            child: AnimatedOpacity(
                              opacity: _zapInfoVisible && !_infoBar ? 1 : 0,
                              duration: const Duration(milliseconds: 200),
                              child: IgnorePointer(
                                ignoring: !_zapInfoVisible || _infoBar,
                                child: ExcludeFocus(
                                  excluding: !_zapInfoVisible || _infoBar,
                                  child: Center(
                                      child: LiveChannelInfoCard(
                                    channel: channel,
                                    at: catchupAt,
                                    touch: _touch,
                                    scheduleFocus: _scheduleChipFocus,
                                    onScheduleKey: _onScheduleChipKey,
                                    onSchedule: _openSchedule,
                                  )),
                                ),
                              ),
                            ),
                          ),

                          if (controller != null)
                            AnimatedPositioned(
                              duration: const Duration(milliseconds: 200),
                              left: 0,
                              right: 0,
                              bottom: infoBarShown
                                  ? PlayerControls.liveInfoBarHeight + 8
                                  : 48,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IgnorePointer(
                                    child:
                                        SubtitleOverlay(controller: controller),
                                  ),
                                  if (_dataPoolVisible)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          16, 8, 16, 0),
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxHeight: MediaQuery.sizeOf(context)
                                                  .height *
                                              0.45,
                                        ),
                                        child: SingleChildScrollView(
                                          child: DataPoolCard(
                                            controller: controller,
                                            since: playback.playingSince,
                                            showFileSize: !channel.isLive &&
                                                !channel.transientPlayback,
                                            fileSizeBytes: channel
                                                .mediaFileInfo?.sizeBytes,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),

                          if (controller != null)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: ExcludeFocus(
                                key: _bottomBarKey,
                                excluding: !_bottomVisible,
                                child: AnimatedOpacity(
                                  opacity:
                                      _bottomVisible || infoBarShown ? 1 : 0,
                                  duration: const Duration(milliseconds: 200),
                                  child: FocusTraversalGroup(
                                    child: FocusScope(
                                      node: _bottomScope,
                                      child: PlayerControls(
                                        active: _bottomVisible || infoBarShown,
                                        liveInfoBar: _infoBar,
                                        infoBarButtons: _bottomVisible,
                                        onSchedule: _openSchedule,
                                        insetForSystemBars: true,
                                        controller: controller,
                                        title: channel.name,

                                        channelId: channel.epgId,
                                        isLive: channel.isLive,
                                        isFavorite: channel.isFavorite,
                                        onToggleFavorite: () =>
                                            playlist.toggleFavorite(channel),
                                        onPrevious:
                                            playback.previousUpChannel != null
                                                ? () => playback.play(
                                                    playback.previousUpChannel!)
                                                : null,
                                        onNext: playback.nextUpChannel != null
                                            ? () => playback
                                                .play(playback.nextUpChannel!)
                                            : null,
                                        onActivity: _resetHideTimer,
                                        linkedChannel: linkedChannel,
                                        channel: channel,
                                        showMore: _moreVisible,
                                        onToggleMore: () => setState(
                                            () => _moreVisible = !_moreVisible),
                                        playFocusNode: _playFocus,
                                        showActions: _touch,
                                        touchLayout: _touch,
                                        onStreamInfo: _touch && prefs.dataPool
                                            ? _toggleTouchDataPool
                                            : null,
                                        onToggleDataOverlay:
                                            _touch && prefs.dataOverlay
                                                ? prefs.toggleDataOverlayShown
                                                : null,
                                        dataOverlayShown:
                                            prefs.dataOverlayShown,
                                        onGameStats: _touch && statsGame != null
                                            ? () => unawaited(_openGameStats())
                                            : null,
                                        onPlayOnTv: _touch &&
                                                PlayOnTv.canSend &&
                                                playback.catchup == null &&
                                                PlayOnTvItems.channel(
                                                        context.read<
                                                            PlaylistManager>(),
                                                        channel) !=
                                                    null
                                            ? () =>
                                                unawaited(_playOnTv(channel))
                                            : null,
                                        onOpenMultiview:
                                            _multiviewable(channel) &&
                                                    !prefs.hideMultiview
                                                ? () => _openMultiview(channel)
                                                : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          if (controller != null && _touch && !touchLocked)
                            Positioned.fill(
                              child: IgnorePointer(
                                ignoring: !_bottomVisible,
                                child: ExcludeFocus(
                                  child: AnimatedOpacity(
                                    opacity: _bottomVisible ? 1 : 0,
                                    duration: const Duration(milliseconds: 200),
                                    child: Center(
                                      child: PlayerTouchTransport(
                                        controller: controller,
                                        isLive: channel.isLive,
                                        onActivity: _resetHideTimer,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          if (controller != null && !_touch)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                key: _optionsRowKey,
                                ignoring: !_optionsVisible,
                                child: ExcludeFocus(
                                  excluding: !_optionsVisible,
                                  child: AnimatedOpacity(
                                    opacity: _optionsVisible ? 1 : 0,
                                    duration: const Duration(milliseconds: 200),
                                    child: FocusTraversalGroup(
                                      child: FocusScope(
                                        node: _optionsScope,
                                        child: PlayerControls(
                                          active: _optionsVisible,
                                          optionsRow: true,

                                          insetForSystemBars: false,
                                          controller: controller,
                                          title: channel.name,
                                          channelId: channel.epgId,
                                          isLive: channel.isLive,
                                          channel: channel,
                                          linkedChannel: linkedChannel,
                                          onActivity: _resetHideTimer,
                                          onToggleMore: () {},
                                          onOpenMultiview:
                                              _multiviewable(channel) &&
                                                      !prefs.hideMultiview
                                                  ? () =>
                                                      _openMultiview(channel)
                                                  : null,
                                          leadingOptions: [
                                            if (playback.episodeList != null)
                                              PlayerOption(
                                                id: 'episodes',
                                                icon: Icons
                                                    .video_library_outlined,
                                                label: tr('Episodes'),
                                                onPressed: _openEpisodes,
                                              ),
                                            if (channel.isLive ||
                                                playback.catchup != null) ...[
                                              PlayerOption(
                                                id: 'channels',
                                                icon: Icons.list,
                                                label: tr('Channels'),
                                                onPressed: _openPanel,
                                              ),
                                              if (channel.isLive &&
                                                  playback.catchup == null)
                                                PlayerOption(
                                                  id: 'live_sources',
                                                  icon: Icons.swap_horiz,
                                                  label: tr('Sources'),
                                                  onPressed: _openLiveSources,
                                                ),

                                              if (statsGame != null)
                                                PlayerOption(
                                                  id: 'game_stats',
                                                  icon:
                                                      Icons.scoreboard_outlined,
                                                  label: tr('Game stats'),
                                                  onPressed: () => unawaited(
                                                      _openGameStats()),
                                                ),
                                            ],
                                            if (prefs.dataPool)
                                              PlayerOption(
                                                id: 'stream_info',
                                                icon: Icons.analytics_outlined,
                                                label: tr('Stream info'),
                                                onPressed: _showDataPool,
                                              ),

                                            if (prefs.dataOverlay)
                                              PlayerOption(
                                                id: 'data_overlay',
                                                icon: Icons.speed,
                                                label: prefs.dataOverlayShown
                                                    ? tr('Hide overlay')
                                                    : tr('Show overlay'),
                                                onPressed: prefs
                                                    .toggleDataOverlayShown,
                                              ),
                                          ],
                                          trailingOptions: [
                                            if (widget.sources != null)
                                              PlayerOption(
                                                id: 'sources',
                                                icon: Icons.swap_horiz,
                                                label: tr('Sources'),
                                                onPressed: _openSources,
                                              ),
                                            PlayerOption(
                                              id: 'picture',
                                              icon: prefs.videoFit.icon,
                                              label: tr(prefs.videoFit.label),
                                              onPressed: _cycleFit,
                                            ),
                                            PlayerOption(
                                              id: 'search',
                                              icon: Icons.search,
                                              label: tr('Search'),
                                              onPressed: () {
                                                _hideAll();
                                                Navigator.of(context).push(
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        SearchScreen(
                                                            initialScope:
                                                                _searchScope),
                                                  ),
                                                );
                                              },
                                            ),

                                            if (ExternalPlayer.instance
                                                .showsPlayerButtonFor(channel))
                                              PlayerOption(
                                                id: 'external_player',
                                                icon: Icons.open_in_new,
                                                label: tr('External player'),
                                                onPressed: () => unawaited(
                                                    _openExternalPlayer()),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          ValueListenableBuilder<Duration?>(
                            valueListenable: playback.timeshiftTarget,

                            builder: (context, target, _) => Positioned.fill(
                              child: IgnorePointer(
                                child: target == null
                                    ? const SizedBox.shrink()
                                    : Center(
                                        child: TimeshiftCue(
                                          target: target,
                                          from:
                                              playback.timeshift.value?.away ??
                                                  Duration.zero,
                                        ),
                                      ),
                              ),
                            ),
                          ),

                          if (_skipTarget case final target?
                              when controller != null)
                            Positioned(
                              top: 0,
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: IgnorePointer(
                                child: Center(
                                  child: SkipCue(
                                    target: target,
                                    live: _skipLive,
                                    position: controller.value.position,
                                    duration: controller.value.duration,
                                  ),
                                ),
                              ),
                            ),

                          if (!touchLocked)
                            SkipSegmentButton(
                              watcher: _skip,
                              controlsVisible: _bottomVisible,
                              hasNext: playback.nextUpChannel != null,
                              hint: _touch
                                  ? SkipHint.none
                                  : _bottomScope.hasFocus
                                      ? SkipHint.up
                                      : _focusInBar
                                          ? SkipHint.none
                                          : SkipHint.ok,
                              onSkip: _skipSegment,
                              focusNode: _skipFocus,
                              onDown: _focusBottomBar,
                              onUp: _watchOffer == null
                                  ? null
                                  : _watchFocus.requestFocus,
                            ),

                          if (!touchLocked)
                            WatchGameButton(
                              offer: _watchOffer,

                              bottom: _skipShowing
                                  ? 262
                                  : _bottomVisible || infoBarShown
                                      ? _bottomBarHeight + 8
                                      : 28,
                              showUpHint: !_touch &&
                                  _bottomScope.hasFocus &&
                                  !_skipShowing,
                              onWatch: _watchGame,
                              focusNode: _watchFocus,
                              onDown: _skipShowing
                                  ? _skipFocus.requestFocus
                                  : _focusBottomBar,
                            ),

                          if (controller != null && !touchLocked)
                            UpNextBubble(
                              mode: context
                                  .read<StorageService>()
                                  .getUpNextMode(),
                              progress: () => (
                                position: controller.value.position,
                                duration: controller.value.duration
                              ),
                              nextChannel: playback.nextUpChannel,
                              onPlayNow: () {
                                final next = playback.nextUpChannel;
                                if (next != null) playback.play(next);
                              },
                              onDismiss: playback.dismissAutoAdvance,
                            ),

                          if (_touch && channel.isLive)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                ignoring: !_topVisible || _panelOpen,
                                child: AnimatedOpacity(
                                  opacity: _topVisible && !_panelOpen ? 1 : 0,
                                  duration: const Duration(milliseconds: 200),
                                  child: SafeArea(
                                    right: false,
                                    child: Center(
                                      child:
                                          PlayerSidePanelTab(onTap: _openPanel),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          if (_touch &&
                              channel.isLive &&
                              playback.catchup == null)
                            Positioned(
                              right: 0,
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                ignoring: !_topVisible ||
                                    _panelOpen ||
                                    _sourceDrawerOpen,
                                child: AnimatedOpacity(
                                  opacity: _topVisible && !_panelOpen ? 1 : 0,
                                  duration: const Duration(milliseconds: 200),
                                  child: SafeArea(
                                    left: false,
                                    child: Center(
                                      child: PlayerSidePanelTab(
                                        onTap: _openLiveSources,
                                        rightEdge: true,
                                        icon: Icons.swap_horiz,
                                        label: tr('Sources'),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: _panelOpen
                                ? math.min(PlayerSidePanel.width,
                                    MediaQuery.sizeOf(context).width * 0.88)
                                : 0,
                            child: _panelOpen
                                ? GestureDetector(

                                    onTap: () {},
                                    child: PlayerSidePanel(
                                        current: channel,
                                        onClose: _closePanel,
                                        startOnFavourites: _panelFavourites),
                                  )
                                : const SizedBox.shrink(),
                          ),

                          if (_scheduleOpen)
                            Positioned.fill(
                              child: ChannelSchedulePanel(
                                channel: playback.liveChannel ?? channel,
                                at: catchupAt,
                                onClose: _closeSchedule,

                                onCatchup: (start) {
                                  final live = playback.liveChannel ?? channel;
                                  final reopened =
                                      CatchupResume.reopen(live, start);
                                  if (reopened.notice case final notice?) {
                                    TopNotice.show(notice);
                                  }
                                  _playback.playCatchup(live, reopened.at);
                                },
                                onLive: () {
                                  if (_playback.catchup != null) {
                                    _playback.backToLive();
                                  }
                                },
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            )));

    return PlayerTouchLock(
      locked: touchLocked,
      onUnlock: () => _setTouchLocked(false),
      child: player,
    );
  }
}

class _TopBarIconButton extends StatefulWidget {
  const _TopBarIconButton(
      {required this.icon, required this.onPressed, this.tooltip});

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  State<_TopBarIconButton> createState() => _TopBarIconButtonState();
}

class _TopBarIconButtonState extends State<_TopBarIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final button = Padding(
      padding: const EdgeInsets.all(4),
      child: Container(

        decoration: BoxDecoration(
          shape: BoxShape.circle,

          gradient: _focused
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.black,
                    Color.lerp(Colors.black, scheme.primaryContainer, 0.4)!,
                    Colors.black,
                  ],
                  stops: const [0.0, 0.5, 1.0],
                )
              : null,
          boxShadow: GlassBlur.shadows(_focused
              ? [
                  BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.45),
                      blurRadius: 12)
                ]
              : const []),
        ),
        child: Material(
          color: Colors.transparent,
          shape: _focused
              ? CircleBorder(side: BorderSide(color: scheme.primary, width: 2))
              : const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onPressed,
            onFocusChange: (f) => setState(() => _focused = f),
            child: Padding(
              padding: const EdgeInsets.all(10),

              child: Icon(widget.icon,
                  color: _focused ? scheme.tertiary : Colors.white, size: 22),
            ),
          ),
        ),
      ),
    );
    return widget.tooltip != null
        ? Tooltip(message: widget.tooltip!, child: button)
        : button;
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
