import 'utils/refined_finish.dart';
import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/legacy.dart';

import 'services/music/music_car.dart';
import 'services/music/music_library.dart';
import 'services/music/music_now_playing_apple.dart';
import 'services/music/music_player.dart';
import 'services/music/music_server_catalog.dart';
import 'services/music_server/music_server.dart';
import 'services/youtube_streams.dart';
import 'services/music/music_sound.dart';
import 'services/music/ytm_account.dart';
import 'services/music/ytm_client.dart';
import 'services/music/ytm_library.dart';
import 'services/music/ytm_link.dart';
import 'screens/music/music_now_playing.dart';
import 'screens/music/music_screen.dart';
import 'screens/music/music_settings_screen.dart';
import 'screens/catalog_sync_prompt_screen.dart';
import 'screens/catalog_sync_screen.dart';
import 'screens/desktop_player_screen.dart';
import 'services/aether/player_engine.dart';
import 'services/desktop_mini_player.dart';
import 'services/desktop_tray.dart';
import 'services/desktop_window.dart';
import 'screens/player_screen.dart';
import 'screens/remote_button_actions.dart';
import 'screens/settings/add_playlist_screen.dart';
import 'screens/tv_home_screen.dart';
import 'screens/home_screen.dart';
import 'screens/archive_screen.dart';
import 'screens/sports_screen.dart';
import 'screens/welcome_add_playlist_screen.dart';
import 'screens/from_another_device_screen.dart';
import 'screens/startup_profile_screen.dart';
import 'services/app_log.dart';
import 'services/audio_track_preferences.dart';
import 'services/apple_tv_comeback.dart' show appleTvRelaunchDue;
import 'services/apple_tv_menu.dart';
import 'services/apple_tv_render_size.dart';
import 'services/apple_tv_storage.dart';
import 'services/held_ok_repeat.dart';
import 'services/app_exit.dart';
import 'services/remote_buttons.dart';
import 'services/channel_numbers.dart';
import 'services/startup_jobs.dart';
import 'services/user_activity.dart';
import 'services/startup_quiet.dart';
import 'services/launcher_channels.dart';
import 'services/launcher_search.dart';
import 'services/sync_link.dart';
import 'screens/settings/sync_screen.dart' show openSyncLink;
import 'screens/launcher_open.dart';
import 'services/app_preferences.dart';
import 'services/archive_posters.dart';
import 'services/dispatcharr.dart';
import 'services/tuliprox.dart';
import 'services/stream_badges.dart';
import 'services/my_live_styles.dart';
import 'services/catalog_database.dart';
import 'services/cloud_sync_service.dart';
import 'services/background_refresh.dart';
import 'services/content_updates.dart';
import 'services/device_defaults.dart';
import 'services/device_memory_service.dart';
import 'services/extra_root_certs.dart';
import 'services/external_player.dart';
import 'services/epg_service.dart';
import 'services/parental_pin.dart';
import 'services/persistent_image_cache.dart';
import 'models/sports.dart';
import 'services/playback_service.dart';
import 'services/player_user_agent.dart';
import 'services/guide_key.dart';
import 'services/profile_gate.dart';
import 'services/archive_ready_watch.dart';
import 'services/catchup_resume.dart';
import 'services/real_4k_channels.dart';
import 'services/recording_service.dart';
import 'services/sleep_timer.dart';
import 'services/sports_channel_library.dart';
import 'services/watch_game_offer.dart';
import 'services/sports_channel_matcher.dart';
import 'services/sports_service.dart';
import 'models/channel.dart';
import 'widgets/recording_conflict_dialog.dart';
import 'widgets/sleep_timer_picker.dart';
import 'widgets/tv_canvas.dart';
import 'services/ci_tour.dart';
import 'services/playlist_manager.dart';
import 'services/playlist_session.dart';
import 'services/storage_service.dart';
import 'services/game_reminders.dart';
import 'services/programme_reminders.dart';
import 'widgets/programme_reminder_overlay.dart';
import 'widgets/provider_expiry_overlay.dart';
import 'services/goals_alerts.dart';
import 'services/episode_alert_lookup.dart';
import 'services/episode_alerts.dart';
import 'services/episode_alerts_background.dart';
import 'services/sports_phone_notifications.dart';
import 'services/sports_goal_background.dart' show sportsGoalBackgroundMain;
import 'widgets/game_reminder_overlay.dart';
import 'widgets/goals_alert_overlay.dart';
import 'widgets/top_notice_overlay.dart';
import 'widgets/channel_number_overlay.dart';
import 'widgets/native_video_hole.dart';
import 'services/viewer_profile_service.dart';
import 'models/cyberpunk_palette.dart';
import 'utils/app_store.dart';
import 'utils/constants.dart';
import 'utils/startup_routes.dart';
import 'utils/route_observer.dart';
import 'utils/splash_greeting.dart';
import 'utils/tv_theme.dart';
import 'widgets/desktop_live_resume_hint.dart';
import 'widgets/live_resume_hint.dart';
import 'widgets/splash_stars.dart';
import 'l10n/l10n.dart';
import 'services/archive_service.dart';
import 'services/hub_iptv_sources.dart';
import 'services/backup_service.dart';
import 'services/tracker_sync.dart';
import 'services/silo_api.dart';
import 'services/apple_tv_remote.dart';
import 'services/watch_tracker.dart';
import 'services/perf_diagnostics.dart';
import 'services/desktop_live_recovery.dart';
import 'services/desktop_audio.dart';
import 'services/desktop_player_control.dart';
import 'services/desktop_back_key.dart';
import 'services/desktop_stream_setup.dart';
import 'services/subtitle_delay.dart';
import 'services/vesper_ai/mcp_bridge.dart';
import 'services/play_on_tv/play_on_tv.dart';
import 'screens/play_on_tv/play_on_tv_host.dart';
import 'services/hub_remote.dart';
import 'services/vesper_ai/vesper_ai.dart';
import 'services/vesper_ai/vesper_tools.dart';
import 'services/vesper_ai/watch_list.dart';
import 'services/usenet_streams.dart';
import 'screens/vesper_ai/vesper_host.dart';
import 'screens/vesper_ai/vesper_hub.dart';
import 'utils/desktop_platform.dart';
import 'utils/eastern_time.dart';
import 'services/connection_check.dart';
import 'utils/alpha_build.dart';
import 'services/playlist_dns.dart';
import 'services/playlist_wireguard.dart';
import 'widgets/wireguard_down_dialog.dart';

@pragma('vm:entry-point')
void sportsPhoneGoalMain() => sportsGoalBackgroundMain();

Future<void> main() =>
    AppLog.capture(_main, setup: isAppleTv ? _appleTvSetup : null);

Future<void> _appleTvSetup() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppleTvStorage.install();
}

Future<void> _main() async {
  PerfDiagnostics.markLaunch();
  WidgetsFlutterBinding.ensureInitialized();

  EasternTime.ensureInitialized();

  if (Platform.isAndroid) {
    try {
      await const MethodChannel('com.tekartik.sqflite')
          .invokeMethod<void>('options', {'androidThreadCount': 4});
      debugPrint('Sqflite: 4 database worker threads');
    } catch (e) {
      debugPrint('Sqflite: thread count not set: $e');
    }

    await ExtraRootCerts.installIfNeeded();

    if (!kAppStoreBinary) unawaited(UsenetStreams.instance.init());
  }

  if (Platform.isWindows || Platform.isLinux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  if (isAppleTv) {

    HeldOkRepeat.install();

    try {
      MediaKit.ensureInitialized(libmpv: 'Mpv.framework/Mpv');
      appleTvMediaKitReady = true;
      debugPrint('MediaKit: libmpv loaded on Apple TV');
    } catch (e) {
      debugPrint('MediaKit: no libmpv on Apple TV, Apple player instead: $e');
    }
  } else if (usesMediaKit) {

    MediaKit.ensureInitialized();
  }
  if (isDesktop) {

    await DesktopWindow.init(await SharedPreferences.getInstance());
  }

  try {
    final prefs = await SharedPreferences.getInstance();

    AppleTvRemote.apply(prefs.getString(AppConstants.keyAppleTvTouch));
    AppleTvMenu.listen();
    AppleTvRenderSize.miniPlayer = () => DesktopMiniPlayer.instance.player;

    GlassBlur.movingVideo = () {
      if (!isAppleTv) return false;
      final p = DesktopMiniPlayer.instance.player;
      return p != null && p.state.playing && !AppleTvRenderSize.isCovered(p);
    };
    await L10n.apply(prefs.getString(AppConstants.keyLanguage) ?? 'auto');
    await SplashGreeting.pickNext(prefs);
  } catch (_) {
    await L10n.apply('auto');
  }
  await _configureImageCache();

  CachedNetworkImageProvider.defaultCacheManager = persistentImageCacheManager;

  runApp(isAppleTv ? const TvCanvas(child: NoxIptvApp()) : const NoxIptvApp());

  if (CiTour.enabled) unawaited(CiTour.run());
}

Future<void> _configureImageCache() async {
  final info = await DeviceMemoryService.getMemoryInfo();
  final int maxBytes;
  if (info == null || info.isLowRamDevice || info.totalMemGB < 2.0) {
    maxBytes =
        100 << 20;
  } else if (info.totalMemGB < 3.0) {
    maxBytes = 175 << 20;
  } else if (info.totalMemGB < 4.0) {
    maxBytes = 250 << 20;
  } else {

    maxBytes = 500 << 20;
  }

  PaintingBinding.instance.imageCache.maximumSize = 2000;
  PaintingBinding.instance.imageCache.maximumSizeBytes = maxBytes;
}

class NoxIptvApp extends StatefulWidget {
  const NoxIptvApp({super.key});

  @override
  State<NoxIptvApp> createState() => _NoxIptvAppState();
}

class _NoxIptvAppState extends State<NoxIptvApp>
    with SingleTickerProviderStateMixin, WindowListener {
  late final StorageService _storage;
  late final CatalogDatabase _catalogDb;
  late final AppPreferences _preferences;
  late final PlaylistManager _playlistManager;
  late final EpgService _epgService;
  late final PlaybackService _playbackService;
  late final ViewerProfileService _viewerProfileService;
  late final ParentalPin _parentalPin;
  late final ArchiveService _archiveService;
  AppLifecycleListener? _musicServerLifecycle;
  AppLifecycleListener? _musicLeaveLifecycle;
  late final CloudSyncService _cloudSync;
  AppLifecycleListener? _syncLifecycle;
  AppLifecycleListener? _vesperLifecycle;
  AppLifecycleListener? _playOnTvLifecycle;
  AppLifecycleListener? _launcherLifecycle;
  AppLifecycleListener? _comebackLifecycle;
  bool _ready = false;

  final _resumeCover = ValueNotifier<bool>(false);

  bool _fullscreenResumePlanned({bool launch = false}) =>

      (Platform.isAndroid || (launch && isAppleTv)) &&
      !_preferences.launchWithProfiles &&
      _profileSelection == null &&
      !_preferences.sportsMode &&
      !_preferences.hideLiveTv &&
      _preferences.effectiveStartSection == 'tv' &&
      _storage.getResumeLastChannelAtStartup() &&
      _storage.getLastChannelId() != null &&

      !ExternalPlayer.takesLiveTv(_storage);

  bool _historyReadEarly = false;

  ({Channel channel, Future<void> started})? _earlyResume;

  Future<bool> _openedFromOutside() async =>
      (Platform.isAndroid &&
          (await _episodeBackground?.pendingTap == true ||
              await _sportsNotifications?.pendingTap == true ||
              _episodeNotificationOpened)) ||
      await LauncherChannels.instance.hasPendingLink ||
      LauncherChannels.instance.openedRecently;

  Future<bool> _musicPlaying() async =>
      !kAppStoreBinary &&
      Platform.isAndroid &&
      MusicPlayer.supported &&
      await MusicCar.musicPlaying();

  static void _startupLog(String what) =>
      debugPrint('StartupResume: +${PerfDiagnostics.sinceLaunchMs}ms $what');

  String _whyNoFullscreenPlan() {
    if (!(Platform.isAndroid || isAppleTv)) {
      return usesMediaKit
          ? 'early resume is Apple TV only: after the live lists'
          : 'not this player';
    }
    if (_preferences.launchWithProfiles || _profileSelection != null) {
      return "Who's watching first";
    }
    if (_preferences.sportsMode) return 'Sports Mode';
    if (_preferences.hideLiveTv) return 'Live TV hidden';
    if (_preferences.effectiveStartSection != 'tv') {
      return 'Open on ${_preferences.effectiveStartSection}';
    }
    if (!_storage.getResumeLastChannelAtStartup()) {
      return 'Resume last channel in full screen is off';
    }
    if (_storage.getLastChannelId() == null) return 'no last channel';
    return '?';
  }

  void _coverForResume({bool launch = false}) {
    if (!_fullscreenResumePlanned(launch: launch)) return;
    _resumeCover.value = true;
    Future<void>.delayed(const Duration(seconds: 8), _dropResumeCover);
  }

  void _dropResumeCover() {
    if (!_resumeCover.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumeCover.value = false;
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Completer<void>? _profileSelection;

  bool _resumeAfterSelection = false;

  String? _resumeIfViewer;

  Future<void> _finishProfileSelection() async {
    final selection = _profileSelection;

    _startupRoutes.reopen(_storage);
    setState(() => _profileSelection = null);

    await WidgetsBinding.instance.endOfFrame;
    if (selection != null && !selection.isCompleted) selection.complete();
    final sameViewer = _resumeIfViewer != null &&
        _resumeIfViewer == _storage.getActiveViewerId();
    final resume = _resumeAfterSelection || sameViewer;
    _resumeAfterSelection = false;
    _resumeIfViewer = null;
    if (resume && mounted) {
      if (sameViewer) debugPrint('Resume: same viewer picked again');
      unawaited(_autoResumeLastChannel());
    }
    unawaited(_episodeBackground?.openPending());
    unawaited(_sportsNotifications?.openPending());
    unawaited(LauncherChannels.instance.openPending());
    unawaited(SyncLinks.instance.openPending());
    unawaited(YtmLinks.instance.openPending());
  }

  bool _onVoiceKey(KeyEvent _) => false;

  bool _onGuideKey(KeyEvent event) {

    if (AppPreferences.musicOnly) return false;
    final buttons = RemoteButtons.instance;
    if (buttons.learning != null || buttons.owns(event)) return false;
    return GuideKey.handle(event,
        navigator: _ready && _profileSelection == null
            ? _navigatorKey.currentState
            : null);
  }

  Future<void> _returnToProfiles() async {
    if (!_ready || _profileSelection != null) return;

    _resumeIfViewer = _storage.getActiveViewerId();

    _viewerProfileService.lockActive();
    if (usesMediaKit) {
      DesktopMiniPlayer.instance.clear();
    } else {
      await _playbackService.stop();
    }
    if (!mounted) return;
    setState(() => _profileSelection = Completer<void>());
  }

  DateTime? _leftAt;
  AppLifecycleListener? _lockLifecycle;

  void _buildCatalogIndexesWhenIdle([int waited = 0, int held = 0]) {

    if ((PerfDiagnostics.activeJobs.isNotEmpty ||
            StartupJobs.launching ||
            _epgService.isLoading) &&
        waited < 10) {
      unawaited(Future<void>.delayed(const Duration(minutes: 1),
          () => _buildCatalogIndexesWhenIdle(waited + 1, held)));
      return;
    }

    if (UserActivity.holdBuild(held)) {
      unawaited(Future<void>.delayed(const Duration(seconds: 30),
          () => _buildCatalogIndexesWhenIdle(waited, held + 1)));
      return;
    }
    unawaited(StartupJobs.run('searchIndex', _catalogDb.buildSearchIndexes));
  }

  void _useMusicServer() {
    final source = _archiveService.musicServer;
    final login = source?.server;
    final before = ServerMusicCatalog.active;

    if (before != null && (source == null || login == null)) {
      unawaited(MusicPlayer.instance.stop());
    }
    ServerMusicCatalog.use(source == null || login == null
        ? null
        : ServerMusicCatalog(
            base: source.manifestUrl.split('#').first,
            token: login.token,
            others: login.addresses,

            onAddresses: (others) => unawaited(_archiveService
                .setMusicServerAddresses(source.manifestUrl, others)),

            serverId: login.serverId,
            proves: login.proves,
            onIdentity: (id, proves) => unawaited(
                _archiveService.updateMusicServer(source.manifestUrl,
                    serverId: id, proves: proves)),
            name: source.name,
            deviceId: login.deviceId,
          ));
  }

  bool get _relockPending {
    final left = _leftAt;
    final active = _viewerProfileService.active;
    return left != null &&
        active.isLocked &&

        !active.isRestricted &&
        profileRelockDue(
            DateTime.now().difference(left), _preferences.profileRelockMinutes);
  }

  void _relockIfDue() {

    if (!_relockNow()) unawaited(LauncherChannels.instance.openPending());
  }

  bool _relockNow() {
    final left = _leftAt;
    _leftAt = null;
    if (left == null || !_ready || _profileSelection != null) return false;
    final away = DateTime.now().difference(left);

    if (_playlistManager.hasOpenedGroupLocks &&
        profileRelockDue(away, _preferences.profileRelockMinutes)) {
      _playlistManager.closeGroupLocks();
      unawaited(_stopLockedChannel());
    }
    if (!_viewerProfileService.active.isLocked) return false;
    if (!profileRelockDue(away, _preferences.profileRelockMinutes)) {
      return false;
    }
    if (!_viewerProfileService.lockActive()) return false;
    debugPrint("ProfileLock: back after ${away.inSeconds} s, Who's watching");
    _resumeIfViewer = _storage.getActiveViewerId();

    final selection = Completer<void>();
    _profileSelection = selection;
    unawaited(() async {
      if (usesMediaKit) {
        DesktopMiniPlayer.instance.clear();
      } else {
        await _playbackService.stop();
      }
      if (mounted && _profileSelection == selection) setState(() {});
    }());
    return true;
  }

  DateTime? _hiddenAt;
  DateTime? _menuLeftAt;
  AppLifecycleListener? _relaunchLifecycle;

  bool _relaunching = false;

  bool _relaunchedOnLeave = false;

  void _relaunchOnLeave() {
    _menuLeftAt = DateTime.now();
    if (!_ready ||
        _profileSelection != null ||
        _relaunching ||
        _preferences.launchWithProfiles) {
      return;
    }
    debugPrint('Relaunch: Menu left the app: built again from '
        '${_preferences.effectiveStartSection} now, the resume waits for the '
        'return');
    DesktopMiniPlayer.instance.clear();
    _startupRoutes.reopen(_storage);
    _relaunchedOnLeave = true;
    setState(() => _relaunching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _relaunching = false);
    });
  }

  void _relaunchIfDue() {
    final at = _hiddenAt;
    final menuAt = _menuLeftAt;
    _hiddenAt = null;
    _menuLeftAt = null;
    if (_relaunchedOnLeave) {
      _relaunchedOnLeave = false;
      debugPrint('Relaunch: back after Menu: the start page is up, Startup '
          'resume now');
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_autoResumeLastChannel()));
      return;
    }
    if (at == null || !_ready || _profileSelection != null || _relaunching) {
      return;
    }
    final now = DateTime.now();
    final away = now.difference(at);
    final (:due, :byMenu) =
        appleTvRelaunchDue(hiddenAt: at, backAt: now, menuLeftAt: menuAt);
    if (!due) return;
    debugPrint('Relaunch: back after ${away.inSeconds} s '
        '(${byMenu ? 'left with Menu' : 'away a long time'}): opens like a '
        'launch (${_preferences.launchWithProfiles ? "Who's watching, then " : ''}'
        '${_preferences.effectiveStartSection})');
    if (_preferences.launchWithProfiles) {
      unawaited(_returnToProfiles());
      return;
    }
    DesktopMiniPlayer.instance.clear();
    _startupRoutes.reopen(_storage);
    setState(() => _relaunching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _relaunching = false);
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_autoResumeLastChannel()));
    });
  }

  final _startupRoutes = StartupRoutes();
  GameReminders? _gameReminders;
  ProgrammeReminders? _programmeReminders;
  GoalsAlerts? _goalsAlerts;
  EpisodeAlerts? _episodeAlerts;
  EpisodeAlertsBackground? _episodeBackground;
  SportsPhoneNotifications? _sportsNotifications;
  bool _episodeNotificationOpened = false;

  final bool _syncing = false;

  final _contentRefresh = BackgroundRefresh();
  final _liveListRefresh = BackgroundRefresh();

  Completer<void>? _syncSkip;

  void _skipSync() {
    final skip = _syncSkip;
    if (skip != null && !skip.isCompleted) {
      debugPrint('CatalogSync: Back, updating in the background');
      skip.complete();
    }
  }

  bool _syncPromptPending = false;
  Completer<bool>? _syncPromptCompleter;

  void _respondToSyncPrompt(bool confirmed) {
    if (mounted) setState(() => _syncPromptPending = false);
    _syncPromptCompleter?.complete(confirmed);
    _syncPromptCompleter = null;
  }

  bool _newUserPromptPending = false;
  Completer<WelcomeChoice>? _newUserPromptCompleter;

  WelcomeChoice _welcomeChoice = WelcomeChoice.skip;

  void _respondToNewUserPrompt(WelcomeChoice choice) {
    if (mounted) setState(() => _newUserPromptPending = false);
    _newUserPromptCompleter?.complete(choice);
    _newUserPromptCompleter = null;
  }

  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  final String _splashStatus = tr('Starting...');
  String? _bootstrapError;

  late final AnimationController _splashController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onGuideKey);
    HardwareKeyboard.instance.addHandler(_onVoiceKey);

    RemoteButtons.instance
      ..isActive = (() => _ready && _profileSelection == null)
      ..install();

    ChannelNumberKeys.instance
      ..isActive = (() => _ready && _profileSelection == null)
      ..install();
    _bootstrap();

    if (isDesktop) windowManager.addListener(this);

    if (isDesktop) DesktopBackKey.install(_navigatorKey);

    SleepTimer.instance.onExpire = _sleepNow;
    SleepTimer.instance.warning.addListener(_onSleepWarning);
  }

  void _onSleepWarning() {
    if (!SleepTimer.instance.warning.value) return;
    final nav = _navigatorKey.currentState;
    if (nav == null || !_ready || _profileSelection != null) return;
    unawaited(SleepTimerPrompt.show(nav));
  }

  Future<void> _stopLockedChannel() async {

    final playing = usesMediaKit
        ? DesktopPlayerControl.current?.channel
        : _playbackService.currentChannel;
    if (playing == null || !_playlistManager.isChannelLocked(playing)) return;
    debugPrint('GroupLock: the channel playing is locked again, stopping');
    await _sleepNow();
  }

  Future<void> _sleepNow() async {
    if (!_ready) return;
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);

    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (usesMediaKit) {
      DesktopMiniPlayer.instance.clear();
    } else {
      await _playbackService.stop();
    }
  }

  @override
  void dispose() {
    _contentRefresh.stop();
    _liveListRefresh.stop();
    _splashController.dispose();
    _startupRoutes.dispose();
    final selection = _profileSelection;
    if (selection != null && !selection.isCompleted) selection.complete();
    ProfileGate.unregister();
    HardwareKeyboard.instance.removeHandler(_onGuideKey);
    HardwareKeyboard.instance.removeHandler(_onVoiceKey);
    _syncLifecycle?.dispose();
    _lockLifecycle?.dispose();
    _musicServerLifecycle?.dispose();
    _musicLeaveLifecycle?.dispose();
    _relaunchLifecycle?.dispose();
    _vesperLifecycle?.dispose();
    _playOnTvLifecycle?.dispose();
    PlayOnTv.instance.pause();
    _launcherLifecycle?.dispose();
    _comebackLifecycle?.dispose();
    McpBridge.instance.stop();
    _gameReminders?.dispose();
    _programmeReminders?.dispose();
    _sportsNotifications?.dispose();
    _episodeBackground?.dispose();
    _episodeAlerts?.dispose();
    RecordingService.instance.prepareProgramme = null;
    _goalsAlerts?.dispose();
    SleepTimer.instance.warning.removeListener(_onSleepWarning);
    SleepTimer.instance.onExpire = null;
    if (isDesktop) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowRestore() {
    if (isDesktop) DesktopWindow.onRestore();
  }

  @override
  void onWindowResized() => DesktopWindow.onBoundsChanged();

  @override
  void onWindowMoved() => DesktopWindow.onBoundsChanged();

  Future<bool> _confirmOverRecording(Channel channel) async {
    final rec = RecordingService.instance
        .conflictFor(channel, _playlistManager.profiles);
    final context = _navigatorKey.currentContext;
    if (rec == null || context == null) return true;
    final stop = await showRecordingConflictDialog(context, rec);
    if (!stop) return false;
    await RecordingService.instance.stop(rec);

    await Future<void>.delayed(const Duration(seconds: 2));
    return true;
  }

  Future<bool> _confirmTunnel(Channel channel, int play) async {
    if (!Platform.isAndroid) return true;

    return PlaylistWireGuard.instance
        .prepareToPlay(channel.playlistId, Uri.tryParse(channel.url),
            wanted: () => _playbackService.playGeneration == play,
            ask: (tunnel, reason) async {
              final context = _navigatorKey.currentContext;
              if (context == null) return false;
              return showWireGuardDownDialog(context, tunnel, reason);
            });
  }

  Future<bool> _confirmOpen(Channel channel) async {
    final play = _playbackService.playGeneration;
    if (!await _confirmOverRecording(channel)) return false;
    if (!await _confirmTunnel(channel, play)) return false;
    await RecordingService.instance.yieldConnection(channel);
    return true;
  }

  Future<String?> _recordingTapUrl(Channel channel) =>
      RecordingService.instance.playbackUrl(channel);

  void _reportPlayback() {
    final c = _playbackService.currentChannel;
    final rs = RecordingService.instance;
    final network = c != null &&
        !Channel.isRecordingId(c.rawId) &&
        c.url.startsWith('http') &&
        rs.recordingOf(c) == null;
    final account =
        c != null && _playlistManager.profiles.any((p) => p.id == c.playlistId)
            ? c.playlistId
            : '';
    rs.playerChanged(playing: network, account: account);
  }

  Future<void> _prepareProgrammeRecording(RecordingEntry entry) async {
    if (!mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final channel = _playbackService.currentChannel;
    if (channel == null ||
        channel.id != entry.channelId ||
        channel.transientPlayback) {
      return;
    }
    final viewer = _storage.getActiveViewerId();
    await _playbackService.handOverScheduledRecording(channel, () async {
      await RecordingService.instance.waitStarted(entry);
      await RecordingService.instance.refreshStatus();
    },
        canResume: () =>
            mounted &&
            _storage.getActiveViewerId() == viewer &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed);
  }

  Future<void> _offerStartingGame(GameReminder reminder) async {
    final split = reminder.key.indexOf(':');
    if (split <= 0) return;
    final league = sportsLeagueById(reminder.key.substring(0, split));
    final id = reminder.key.substring(split + 1);
    if (league == null) return;
    final viewer = _storage.getActiveViewerId();
    try {
      await _playlistManager.ensureLiveChannelsLoaded();
      final start = reminder.start.toLocal();
      final games = await SportsService.instance
          .gamesForDay([league], DateTime(start.year, start.month, start.day));
      final game = games.where((g) => g.id == id).firstOrNull;
      if (game == null) return;
      final live = _playlistManager.sportsChannels();
      final matcher = SportsChannelMatcher.shared(_epgService);
      await matcher.prepare(live,
          hidden: _playlistManager.sportsHiddenChannels());
      final picks = SportsChannelPicks.load(_storage);
      final key = SportsChannelPicks.eventKey(game);
      final found = (await matcher.matchDay([game], picks))[key] ?? [];
      final saved = SportsChannelLists(_storage).sourcesFor(game, key);
      final channel = (picks.channelIdFor(game) == null
              ? live.where((c) => saved.contains(c.id)).firstOrNull
              : null) ??
          picks
              .orderMatches(found, countries: picks.countryPreferences)
              .firstOrNull
              ?.channel;
      if (channel == null ||
          !mounted ||
          _storage.getActiveViewerId() != viewer) {
        debugPrint('WatchGame: ${reminder.key} no channel');
        return;
      }
      debugPrint('WatchGame: ${reminder.key} -> ${channel.name}');
      final offer = WatchGameOffer(
          title: '${reminder.home} vs ${reminder.away}',
          channel: channel,
          until: DateTime.now().add(WatchGameOffer.lifetime));
      WatchGameOffer.current.value = offer;
      Timer(WatchGameOffer.lifetime, () {
        if (WatchGameOffer.current.value == offer) {
          WatchGameOffer.current.value = null;
        }
      });
    } catch (e) {
      debugPrint('WatchGame: ${reminder.key} failed: $e');
    }
  }

  Future<void> _refreshAutoRecordings() async {
    final service = RecordingService.instance;
    if (service.autoTeam == null) return;
    await _epgService.init();
    await _playlistManager.ensureLiveChannelsLoaded();
    await service.refreshAutoTeam(
      viewerLeagues: savedSportsLeagues(_storage),
      matcher: SportsChannelMatcher.shared(_epgService),
      picks: SportsChannelPicks.load(_storage),
      channels: _playlistManager.sportsChannels(),
      hiddenChannels: _playlistManager.sportsHiddenChannels(),
    );
  }

  Future<void> _refreshSeriesRecordings() async {
    final service = RecordingService.instance;
    await service.init();
    if (service.series.isEmpty) return;
    await _epgService.init();
    await _playlistManager.ensureLiveChannelsLoaded();
    final channels = {
      for (final c in [
        ..._playlistManager.visibleChannels(category: 'tv'),
        ..._playlistManager.hiddenLiveChannels(),
      ])
        c.id: c,
    };
    await service.refreshSeries(
      channels: channels,
      programmes: (c) => _epgService.upcomingPrograms(c.epgId),
      maxConnections: (id) =>
          _playlistManager.profiles
              .where((p) => p.id == id)
              .firstOrNull
              ?.maxConnections ??
          1,
    );
  }

  DateTime? _seriesGuideStamp;

  void _guideUpdatedForSeries() {
    final stamp = _epgService.lastUpdated;
    if (stamp == null || stamp == _seriesGuideStamp) return;
    _seriesGuideStamp = stamp;
    unawaited(_refreshSeriesRecordings());
  }

  static const _minSplashDuration = Duration(milliseconds: 2600);

  Future<void> _bootstrap() async {
    setState(() => _bootstrapError = null);
    final started = DateTime.now();
    try {
      _storage = StorageService();
      await _storage.init();

      if (PlaylistDns.supported) installPlaylistDns(_storage);

      if (Platform.isAndroid) {
        await _storage.loadWireGuard();
        PlaylistWireGuard.instance.attach(_storage);
      }
      if (CiTour.enabled) await CiTour.seed(_storage);

      await ContentUpdates.waitForBackgroundRun(_storage,
          max: const Duration(milliseconds: 400));
      PerfDiagnostics.mark('prefs');

      _cloudSync = CloudSyncService(_storage);

      try {
        await _cloudSync.applyHeldBeforeLoad();
      } catch (e) {
        debugPrint('Sync: held settings not written at launch: $e');
      }
      final syncBehindLaunch = _storage.getFastStartup();
      if (!syncBehindLaunch) {
        try {
          await _cloudSync.init();
          await _cloudSync.syncBeforeLoad();
        } catch (e) {
          debugPrint('Sync: startup failed: $e');
        }
      }
      PerfDiagnostics.mark('sync');
      _gameReminders = GameReminders(_storage);
      _programmeReminders = ProgrammeReminders(_storage);
      _goalsAlerts = GoalsAlerts(_storage,
          persistSamples: Platform.isAndroid,
          sampleFreshness: const Duration(minutes: 3));
      LiveResumeHint.pillEnabled.value = _storage.getShowResumePill();
      ArchivePosters.pattern = _storage.getArchivePosterPattern();

      StreamBadges.instance.attach(_storage);

      MyLiveStyles.instance.attach(_storage);
      Dispatcharr.instance.attach(_storage);
      Tuliprox.instance.attach(_storage);

      Real4kChannels.init(_storage);

      CatchupResume.init(_storage);
      ArchiveReadyWatch.instance.init(_storage);
      _preferences = AppPreferences(_storage);
      await _preferences.init();

      AppPreferences.musicOnly =
          !kAppStoreBinary && MusicPlayer.supported && _storage.getMusicOnly();
      if (AppPreferences.musicOnly) {
        debugPrint('MusicOnly: on: V-Musik alone, no live TV / catalog / '
            'guide work');
      }

      final television = DeviceTypeService.isTelevision();
      final sdk = Platform.isAndroid
          ? DeviceTypeService.sdkInt()
          : Future<int>.value(0);
      final agent =
          Platform.isAndroid ? PlayerUserAgent.init() : Future<void>.value();
      final defaults = DeviceDefaults.load(_storage.getDeviceDefaults());
      _preferences.isTelevision = await television;
      if (_preferences.isTelevision) SiloApi.formFactor = 'tv';

      if (_preferences.isTelevision) {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
      }
      if (Platform.isAndroid) {
        _preferences.androidSdk = await sdk;
        await agent;
      } else {
        unawaited(agent);
      }
      await defaults;

      unawaited(StartupQuiet.after(const Duration(seconds: 6))
          .then((_) => _preferences.refreshDeviceDefaults()));
      PlaybackService.textureVideo = _preferences.compatVideo;
      NativeVideoSurface.active =
          Platform.isAndroid && _preferences.nativeVideoSurface;
      if (NativeVideoSurface.active) {
        unawaited(NativeVideoSurface.configure());
        debugPrint('NativeSurface: beta ON at launch (SDK '
            '${_preferences.androidSdk}, compatibility video '
            '${_preferences.compatVideo ? 'on: native surface unused' : 'off'})');
      }
      unawaited(
          PlaybackService.setAudioPassthrough(_preferences.audioPassthrough));
      unawaited(PlaybackService.setAudioDelay(_preferences.audioDelayMs));
      if (_preferences.audioDelayMs != 0) {
        debugPrint('AudioDelay: ${_preferences.audioDelayMs} ms');
      }
      unawaited(
          PlaybackService.setVideoMediaOverlay(_preferences.videoMediaOverlay));

      _catalogDb = CatalogDatabase();

      _playlistManager = PlaylistManager(_storage, _catalogDb);
      desktopPlaylistOff = _playlistManager.isPlaylistOffForViewer;
      desktopChannelLocked = _playlistManager.isChannelLocked;
      desktopLiveAudio = (player, channel) async {
        if (!AudioTrackPreferences.hasOwnChoice(_storage, channel)) return;
        try {
          await DesktopAudio.applyRemembered(_storage, channel, player,
              isCurrent: () => desktopChannelOf(player)?.id == channel.id);
        } catch (_) {

        }
      };

      desktopSubtitleDelayOf =
          (channel) => SubtitleDelay.instance.of(_storage, channel);
      if (usesMediaKit) {
        SubtitleDelay.instance.addListener(desktopSubtitleDelayChanged);
      }
      aetherAudioLanguages = (channel) {
        final lang = AudioTrackPreferences.choice(_storage, channel)?['lang'];
        return lang is String && lang.trim().isNotEmpty
            ? [lang.trim()]
            : const <String>[];
      };
      _epgService = EpgService(_storage)
        ..catchupDaysProvider = _playlistManager.catchupDaysByEpgId
        ..nameEventsProvider = _playlistManager.channelNameEventsByEpgId
        ..idleEventIdsProvider = _playlistManager.idleEventChannelEpgIds
        ..beforeRefresh = _playlistManager.ensureLiveChannelsLoaded

        ..guideFilters = _playlistManager.guideFilters
        ..streamGuideListings = _playlistManager.streamGuideListings
        ..showGuideChannels = _playlistManager.showGuideChannels
        ..applyShowGuideLinks = _playlistManager.applyShowGuideLinks;

      _playlistManager.onGuidesFound =
          (sources) => unawaited(_epgService.loadAdded(sources));

      if (!AppPreferences.musicOnly) unawaited(_epgService.init());

      ConnectionCheck.instance
        ..enabled = _storage.getConnectionCheck
        ..accountOf = _playlistManager.connectionAccountOf
        ..copiesOf = ((c) =>
            _playlistManager.failoverCandidatesFor(c, crossPlaylist: true))
        ..myStreams = (usesMediaKit
            ? desktopStreamsByPlaylist
            : () => RecordingService.instance.streamsInUse)
        ..serverInMiddle = ((c) =>
            Tuliprox.instance.refOf(c) != null ||
            Dispatcharr.instance.refOf(c) != null);

      desktopSoftwareVideo = _storage.getDesktopSoftwareVideo();

      if (isAppleTv || isIosTarget) {
        PlayerEngine.choice =
            PlayerEngineChoice.parse(_storage.getPlayerEngine());
        unawaited(PlayerEngine.check());
      }
      DesktopAudio.passthrough = _storage.getAudioPassthrough();
      DesktopAudio.delayMs = _storage.getAudioDelayMs();
      DesktopLiveRecovery.copiesOf = (channel) => _storage.getCopyFallback()
          ? _playlistManager.failoverCandidatesFor(channel)
          : const [];

      DesktopLiveRecovery.playlistOf = (id) =>
          _playlistManager.profiles.where((p) => p.id == id).firstOrNull;
      DesktopLiveRecovery.rememberServer = (id, server) =>
          unawaited(_playlistManager.rememberWorkingServer(id, server));

      DesktopLiveRecovery.recordMeasured = (channel, measured) =>
          unawaited(_playlistManager.recordMeasured(channel, measured));
      PerfDiagnostics.start({
        'catalog': _playlistManager.pingCatalog,
        'epg': _epgService.pingDatabase,
      });
      if (!AppPreferences.musicOnly) {
        unawaited(Future<void>.delayed(const Duration(seconds: 90)).then((_) =>
            StartupJobs.run('catalogSize', _playlistManager.logCatalogSize)));

        unawaited(Future<void>.delayed(
            const Duration(minutes: 3), _buildCatalogIndexesWhenIdle));
      }

      unawaited(Future<void>.delayed(const Duration(seconds: 60), () async {
        final dir = Directory(
            '${(await getApplicationSupportDirectory()).path}/auto_subtitles');
        if (await dir.exists()) {
          await dir.delete(recursive: true);
          debugPrint('AutoSubs: removed the old speech models');
        }
      }).catchError((Object _) {}));
      _playbackService = PlaybackService(_storage, _playlistManager)
        ..catchupGuide = ((live) => _epgService.getPrograms(live.epgId));

      ExternalPlayer.instance.attach(_storage, _playbackService);
      if (RecordingService.supported) {
        PlaybackService.confirmOpen = _confirmOpen;
        _playbackService.addListener(_reportPlayback);
        PlaybackService.openUrlFor = _recordingTapUrl;
        RecordingService.instance.prepareProgramme = _prepareProgrammeRecording;
      }
      _parentalPin = ParentalPin(_storage);
      _archiveService = ArchiveService(_storage)
        ..iptvStreams = HubIptvSources(_playlistManager).streams;

      WatchTracker.instance
          .attach(_archiveService, tmdbKey: _storage.getTmdbApiKey);
      TrackerSync.instance.attach(_archiveService);

      _episodeAlerts = EpisodeAlerts(_storage);
      EpisodeAlertLookup(_storage, _playlistManager, _archiveService)
          .attach(_episodeAlerts!);
      _episodeBackground = EpisodeAlertsBackground(_episodeAlerts!, onOpen: () {
        final navigator = _navigatorKey.currentState;
        if (!mounted ||
            !_ready ||
            _profileSelection != null ||
            navigator == null) {
          return false;
        }
        _episodeNotificationOpened = true;
        navigator.popUntil((route) => route.isFirst);
        unawaited(navigator
            .push(MaterialPageRoute<void>(builder: (_) => const HomeScreen())));
        return true;
      });
      unawaited(_episodeBackground!.start());

      if (!AppPreferences.musicOnly) _episodeAlerts!.start();
      _sportsNotifications = SportsPhoneNotifications(
          _storage, _gameReminders!, _goalsAlerts!, onOpen: (target) {
        final navigator = _navigatorKey.currentState;
        if (!mounted ||
            !_ready ||
            _profileSelection != null ||
            navigator == null) {
          return false;
        }
        _episodeNotificationOpened = true;
        navigator.popUntil((route) => route.isFirst);
        unawaited(navigator.push(MaterialPageRoute<void>(
            builder: (_) => SportsScreen(
                initialGameKey: target.key, initialDay: target.start))));
        return true;
      });
      if (!AppPreferences.musicOnly) _sportsNotifications!.start();
      _viewerProfileService = ViewerProfileService(
          _storage, _playlistManager, _playbackService, onViewerChanged: () {
        _preferences.reloadPaletteForViewer();

        unawaited(
            TrackerSync.instance.viewerChanged(_storage, _playlistManager));

        if (!kAppStoreBinary && MusicPlayer.supported) {
          unawaited(MusicPlayer.instance.switchViewer());
          YtmAccounts.instance.viewerChanged();
        } else if (MusicPlayer.serverOnly) {

          _useMusicServer();
          unawaited(MusicPlayer.instance.switchViewer());
        }
      });
      _lockLifecycle = AppLifecycleListener(
          onHide: () => _leftAt ??= DateTime.now(), onResume: _relockIfDue);

      if (isAppleTv) {
        AppleTvMenu.onLeftApp = _relaunchOnLeave;
        _relaunchLifecycle = AppLifecycleListener(
            onHide: () => _hiddenAt ??= DateTime.now(),
            onResume: _relaunchIfDue);
      }

      _cloudSync.onApplied = (keys) {
        _playlistManager.applyActiveViewer();
        unawaited(_playbackService.reloadForViewer());
        _preferences.reloadPaletteForViewer();
        if (keys.any(isHistoryKey)) _archiveService.historyChanged();
      };
      _cloudSync.startAutomatic();
      if (syncBehindLaunch) {
        unawaited(_cloudSync
            .initAndPullAfterLaunch()
            .catchError((Object e) => debugPrint('Sync: startup failed: $e')));
      }

      unawaited(StartupQuiet.after(const Duration(seconds: 8))
          .then((_) => _cloudSync.pushPending()));
      _playlistManager.addListener(_cloudSync.noteLocalChange);
      _archiveService.addListener(_cloudSync.noteLocalChange);
      _playbackService.addListener(_cloudSync.noteLocalChange);
      _syncLifecycle = AppLifecycleListener(onResume: () {
        _cloudSync.onResumed();
        Tuliprox.instance.onResumed();
        AppExit.resumed();
      });

      AppExit.beforeWarm = () async {

        _episodeNotificationOpened = false;
        await _playbackService.stop();
        if (!kAppStoreBinary &&
            (MusicPlayer.supported || MusicPlayer.serverOnly)) {
          await MusicPlayer.instance.stopBecauseAppLeft();
        }

        _coverForResume();
        if (_resumeCover.value) await WidgetsBinding.instance.endOfFrame;
      };

      AppExit.beforeQuit = () async {
        if (!kAppStoreBinary &&
            (MusicPlayer.supported || MusicPlayer.serverOnly)) {
          await MusicPlayer.instance.stopBecauseAppLeft();
        }
        await disposeAllDesktopPlayers();
      };

      if (!kAppStoreBinary && MusicPlayer.supported) {

        AppPreferences.musicSupported = true;

        wireYouTubeMusicAccount(_storage.getActiveViewerId);

        YtmClient.kidsProfile = () => _viewerProfileService.isActiveRestricted;

        MusicServer.instance = MusicServer(
          storage: _storage,
          profiles: _storage.getViewerProfiles,
          catalogFor: (id) => YtmClient(
            signIn: () => YtmAccounts.instance.activeFor(id),
            kids: () => _storage
                .getViewerProfiles()
                .any((p) => p.id == id && p.isRestricted),
          ),
          audio: YouTubeStreams.instance.resolveAudio,
          forgetAudio: YouTubeStreams.instance.forgetAudio,
          deviceName: () async => (await describeSyncDevice()).name,
        );
        unawaited(MusicServer.instance!.load());

        DesktopTray.attach(
          storage: _storage,
          server: MusicServer.instance!,
          stopVideo: () async {
            _navigatorKey.currentState?.popUntil((route) => route.isFirst);
            DesktopMiniPlayer.instance.clear();
          },
          stopMusic: () => MusicPlayer.instance.stopBecauseAppLeft(),
        );

        _musicServerLifecycle = AppLifecycleListener(
            onResume: () => unawaited(MusicServer.instance?.resumed()));
      }

      if (MusicPlayer.supported || MusicPlayer.serverOnly) {
        MusicLibrary.instance = MusicLibrary(_storage);
        MusicPlayer.storageHook = _storage;

        MusicSound.instance.load();
        MusicPlayer.stopVideo = () async {
          if (usesMediaKit) {
            DesktopMiniPlayer.instance.clear();
          } else {
            await _playbackService.stop();
          }
        };
        MusicPlayer.notice = (message) => TopNotice.show(message);
        MusicPlayer.openNowPlaying = () {
          final nav = _navigatorKey.currentState;
          if (nav != null) unawaited(openNowPlayingOn(nav));
        };

        if (Platform.isAndroid) {
          MusicPlayer.carKeepsMusic = MusicCar.carConnected;
          unawaited(MusicCar.attach());
        }

        _musicLeaveLifecycle = AppLifecycleListener(onHide: () {
          if (isDesktop) return;
          unawaited(MusicPlayer.instance.stopBecauseAppLeft());
        });
      }

      if (MusicPlayer.serverOnly) {

        AppPreferences.musicFromServer = true;

        AppleNowPlaying.attach(MusicPlayer.instance);

        ServerMusicCatalog.wireAccount();
        _archiveService.addListener(_useMusicServer);
        ServerMusicCatalog.changes.addListener(_preferences.musicSourceChanged);
        _useMusicServer();

        _musicServerLifecycle = AppLifecycleListener(
            onResume: () => unawaited(
                ServerMusicCatalog.active?.recheck() ?? Future.value()));
      }
      AppExit.askFirst = () => _preferences.askBeforeExit;
      AppExit.hint = (message) => _scaffoldMessengerKey.currentState
          ?.showSnackBar(SnackBar(content: Text(message)));
      AppExit.afterWarm = () {
        if (!mounted || !_ready) return _dropResumeCover();
        if (_profileSelection != null) {
          _dropResumeCover();
          _resumeAfterSelection = true;
          debugPrint("Resume: after Who's watching");
          return;
        }
        unawaited(_autoResumeLastChannel());
      };

      VesperAi.instance.attach(VesperToolbox(
        playlist: _playlistManager,
        playback: _playbackService,
        epg: _epgService,
        storage: _storage,
        prefs: _preferences,
        findHubTitle: (name) async {
          final found = await _archiveService.findTitle(name);
          return found == null
              ? null
              : HubTitle(found.$1.manifestUrl, found.$2);
        },
        clearHubHistory: _archiveService.clearHistory,
        hub:
            AppVesperHub(navigatorKey: _navigatorKey, archive: _archiveService),
        archive: _archiveService,
        profiles: AppVesperProfiles(
            navigatorKey: _navigatorKey,
            viewers: _viewerProfileService,
            pin: _parentalPin),
        host: AppVesperHost(
            navigatorKey: _navigatorKey,
            playback: _playbackService,
            prefs: _preferences),
      ));
      RemoteButtons.instance
        ..attach(_storage)
        ..runner = RemoteButtonActions(
          navigatorKey: _navigatorKey,
          playback: _playbackService,
          prefs: _preferences,
          epg: _epgService,
          toolbox: () => VesperAi.instance.toolbox,
          toast: _showToast,
        ).run;

      HubRemote.instance.attach(_archiveService, _storage);

      final playOnTvHost = PlayOnTvHost(
        navigatorKey: _navigatorKey,
        playlist: _playlistManager,
        playback: _playbackService,
        archive: _archiveService,
        storage: _storage,
        pin: _parentalPin,
        host: AppVesperHost(
            navigatorKey: _navigatorKey,
            playback: _playbackService,
            prefs: _preferences),
        hub:
            AppVesperHub(navigatorKey: _navigatorKey, archive: _archiveService),
      );
      PlayOnTv.instance
        ..handler = playOnTvHost.handle
        ..askAllow = playOnTvHost.askAllow

        ..ready = (() =>
            _ready &&
            _profileSelection == null &&
            _navigatorKey.currentState != null)
        ..onNotReady = (phone) {
          if (_profileSelection == null) return;
          TopNotice.show(tr(
              '{phone} wants to play something. Pick a profile first.',
              {'phone': phone.isEmpty ? tr('Phone') : phone}));
        }
        ..attach(_storage, _cloudSync);
      _playOnTvLifecycle = AppLifecycleListener(
        onHide: PlayOnTv.instance.pause,
        onShow: PlayOnTv.instance.resume,
      );

      SyncLinks.instance
        ..arrived = (() {
          if (_newUserPromptPending) {
            _respondToNewUserPrompt(WelcomeChoice.skip);
          }
        })
        ..canOpen = (() =>
            mounted &&
            _ready &&
            _profileSelection == null &&
            _navigatorKey.currentState != null)
        ..open = (code) async {
          final nav = _navigatorKey.currentState;
          if (nav != null) await openSyncLink(nav, code);
        }
        ..attach();

      if (!kAppStoreBinary && MusicPlayer.supported) {
        YtmLinks.instance
          ..canOpen = (() =>
              mounted &&
              _ready &&
              _profileSelection == null &&
              _navigatorKey.currentState != null)
          ..open = (code) async {
            final nav = _navigatorKey.currentState;
            if (nav != null) await openMusicLinkForTv(nav, code);
          }
          ..attach();
      }

      LauncherChannels.instance
        ..attach(
            storage: _storage,
            playback: _playbackService,
            playlist: _playlistManager,
            hub: _archiveService,
            prefs: _preferences,
            alerts: _episodeAlerts,
            epg: _epgService)
        ..canOpen = (() =>
            mounted &&
            _ready &&
            _profileSelection == null &&

            !_relockPending &&
            _navigatorKey.currentState != null)
        ..open = ((card) async {
          final nav = _navigatorKey.currentState;
          if (nav != null) await openLauncherCard(nav, card);
        });

      if (Platform.isAndroid) {
        _comebackLifecycle = AppLifecycleListener(
            onHide: _playbackService.noteHidden,
            onResume: () => unawaited(_playbackService.comeBack()));
      }

      LauncherSearch.instance.attach(
          storage: _storage,
          playlist: _playlistManager,
          hub: _archiveService,
          prefs: _preferences,
          catalog: _catalogDb);
      _launcherLifecycle = AppLifecycleListener(
          onHide: () {
            if (AppPreferences.musicOnly) return;
            LauncherChannels.instance.appHidden();
            LauncherSearch.instance.appHidden();
          },
          onShow: LauncherChannels.instance.appShown);

      if (kDebugMode && !AppPreferences.musicOnly) {
        await _storage.forgetPlaylistsForLaunch();
      }

      final catalogs = _playlistManager.init();
      await _playlistManager.profilesReady;
      unawaited(_primeLastChannel());
      await catalogs;
      if (kDebugMode &&
          !AppPreferences.musicOnly &&
          _playlistManager.profiles.isNotEmpty) {
        for (final id in _playlistManager.profiles.map((p) => p.id).toList()) {
          await _playlistManager.removePlaylist(id);
        }
      }
      if (PlaylistDns.supported) {

        _playlistManager.addListener(() {
          PlaylistDns.instance.notePlaylists(_playlistManager.profiles);
          if (!PlaylistWireGuard.supported) return;
          unawaited(PlaylistWireGuard.instance
              .keepPlaylists(_playlistManager.profiles.map((p) => p.id)));
        });
      }
      PerfDiagnostics.mark('playlistInit');

      if (kDebugMode && !AppPreferences.musicOnly) {

        _welcomeChoice = WelcomeChoice.addPlaylist;
      } else if (!AppPreferences.musicOnly &&
          _playlistManager.profiles.isEmpty &&
          !await SyncLinks.instance.hasPending) {

        _welcomeChoice = WelcomeChoice.addPlaylist;
      }

      final fast = _preferences.fastStartup || AppPreferences.musicOnly;

      final catalogDb = _playlistManager.hasCatalogDb;
      if (AppPreferences.musicOnly) {

      } else if (catalogDb && fast) {
        StartupJobs.preloadBehindUi(
            guide: _epgService.init,
            preload: () => _preloadCatalogs(gentle: true));
      } else if (catalogDb) {
        await _preloadCatalogs();
      }
      PerfDiagnostics.mark('preload');

      if (!fast) await _waitForCategoriesToSettle();

      final floor = fast ? Duration.zero : _minSplashDuration;
      final elapsed = DateTime.now().difference(started);
      if (elapsed < floor) {
        await Future.delayed(floor - elapsed);
      }
      if (!mounted) return;
      PerfDiagnostics.mark('splashEnd');

      final locked = _viewerProfileService.lockActive();
      if (locked) debugPrint("ProfileLock: locked profile, Who's watching");
      if (_preferences.launchWithProfiles || locked) {
        _profileSelection = Completer<void>();
      }
      ProfileGate.register(
          enabled: () => _preferences.launchWithProfiles,
          show: _returnToProfiles);
      final selection = _profileSelection;
      _coverForResume(launch: true);
      if (!mounted) return;
      setState(() => _ready = true);

      final player = usesMediaKit ? 'media_kit' : 'Android';
      if (_resumeCover.value && await _musicPlaying()) {
        _resumeCover.value = false;
        _startupLog('$player: V-Musik is playing, no channel resumes');
      } else if (!_resumeCover.value) {
        _startupLog('$player: no full-screen resume planned '
            '(${_whyNoFullscreenPlan()})');
      }
      if (_resumeCover.value &&
          _earlyResume == null &&
          !await _openedFromOutside()) {
        await _playbackService.init();
        _historyReadEarly = true;
        final lastId = _storage.getLastChannelId();
        final early = _playbackService.recentlyPlayed
            .where((c) => c.id == lastId && c.isLive)
            .firstOrNull;
        _startupLog('$player: cover up, last channel $lastId '
            '${early == null ? 'not in the history (${_playbackService.recentlyPlayed.length} items)' : 'found in the history'}');
        if (early == null) {
          if (usesMediaKit) {
            _resumeCover.value = false;
            _startupLog('media_kit: cover dropped, the resume waits for the '
                'live lists');
          }
        } else if (!usesMediaKit) {
          PerfDiagnostics.mark('earlyPlay');
          _startupLog('Android: playing ${early.id} before the UI');
          _earlyResume =
              (channel: early, started: _playbackService.play(early));
        } else {
          _startupLog('media_kit: the player opens on ${early.id} once the '
              'navigator is there');
        }
      } else if (_resumeCover.value) {
        _startupLog('$player: a notification or launcher card opened the '
            'app${usesMediaKit ? ', cover dropped' : ''}');
        if (usesMediaKit) _resumeCover.value = false;
      }

      if (MusicPlayer.serverOnly && _preferences.startSection == 'music') {
        _startupLog('StartupRoute: Open on V-Musik, V-Musik server '
            '${ServerMusicCatalog.active == null ? 'none: opens on ${_preferences.effectiveStartSection}' : 'ready'}');
      }
      if (selection != null) {
        await selection.future;
        PerfDiagnostics.mark('profilePicked');
      }
      if (!mounted) return;
      PerfDiagnostics.mark('ui');
      StartupQuiet.uiShown();
      StartupJobs.begin();
      UserActivity.begin();
      final welcome = switch (_welcomeChoice) {
        WelcomeChoice.addPlaylist => const AddPlaylistScreen(),
        WelcomeChoice.fromAnotherDevice => const FromAnotherDeviceScreen(),
        WelcomeChoice.skip => null,
      };
      if (welcome != null) {

        _welcomeChoice = WelcomeChoice.skip;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          for (var i = 0; i < 30 && mounted; i++) {
            final nav = _navigatorKey.currentState;
            if (nav != null) {
              await nav.push(MaterialPageRoute(builder: (_) => welcome));
              return;
            }
            await WidgetsBinding.instance.endOfFrame;
          }
        });
      }

      if (selection != null) WidgetsBinding.instance.ensureVisualUpdate();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_episodeBackground?.openPending());
        unawaited(_sportsNotifications?.openPending());
        unawaited(LauncherChannels.instance.openPending());
        unawaited(SyncLinks.instance.openPending());
        unawaited(YtmLinks.instance.openPending());
      });
      WidgetsBinding.instance.scheduleFrame();

      if (!AppPreferences.musicOnly) {
        unawaited(Future<void>.delayed(const Duration(seconds: 20)).then((_) =>
            StartupJobs.run(
                'trackers',
                () => TrackerSync.instance
                    .syncCatalog(_storage, _playlistManager))));
      }

      unawaited(Future<void>.delayed(const Duration(seconds: 40)).then((_) =>
          StartupJobs.run(
              'backup', () => BackupService(_storage).maybeAutoBackup())));

      if (RecordingService.downloadsSupported ||
          RecordingService.networkBrowseOnly) {
        unawaited(StartupQuiet.after(const Duration(seconds: 4))
            .then((_) => RecordingService.instance.init()));
      }
      if (RecordingService.supported && !AppPreferences.musicOnly) {
        unawaited(Future<void>.delayed(const Duration(seconds: 60)).then(
            (_) => StartupJobs.run('autoRecordings', _refreshAutoRecordings)));
        unawaited(
            Future<void>.delayed(const Duration(seconds: 75)).then((_) async {
          if (!mounted) return;
          _seriesGuideStamp = _epgService.lastUpdated;
          _epgService.addListener(_guideUpdatedForSeries);
          await StartupJobs.run('seriesRecordings', _refreshSeriesRecordings);
        }));
      }
      unawaited(() async {
        if (!_historyReadEarly) await _playbackService.init();
        PerfDiagnostics.mark('playbackInit');
        if (AppPreferences.musicOnly) {

          await ContentUpdates.cancelForMusicOnly();
          await StartupQuiet.after(const Duration(seconds: 20));
          await StartupJobs.run(
              'launcherSearch', () => LauncherSearch.instance.refresh());
          return;
        }

        unawaited(StartupQuiet.after(const Duration(seconds: 20)).then((_) =>
            StartupJobs.run(
                'launcherRows', () => LauncherChannels.instance.publish())));

        unawaited(StartupQuiet.after(const Duration(seconds: 45)).then((_) =>
            StartupJobs.run(
                'launcherSearch', () => LauncherSearch.instance.refresh())));
        await Future.wait([
          _autoResumeLastChannel(),
          PerfDiagnostics.task('epgInit', _epgService.init),
        ]);
        PerfDiagnostics.mark('epgInit');
        _epgService.startAutoRefresh(
            _storage.getRefreshInterval(), _epgSources);

        ContentUpdates.attachApp(
          storage: _storage,
          refreshGuide: () =>
              _epgService.refreshOnce(_playlistManager.epgSources()),
          syncPlaylists: (stop) =>
              _playlistManager.runDueCatalogSync(stop: stop, early: true),
        );
        _startBackgroundRefresh();

        await StartupQuiet.after(const Duration(seconds: 10));
        await StartupJobs.run(
            'whatsNewTmdb', _playlistManager.refreshWhatsNewTmdbIfDue);

        await StartupQuiet.after(const Duration(seconds: 14));
        await StartupJobs.run(
            'liveRefresh', _playlistManager.startEventChannelRefresh);
      }());
    } catch (e) {

      if (mounted) setState(() => _bootstrapError = e.toString());
    }
  }

  Future<void> _preloadCatalogs({bool gentle = false}) async {

    final loads = <Future<void> Function()>[];
    for (final profile in _playlistManager.profiles
        .where((p) => p.enabled && _playlistManager.catalogInDbFor(p.id))) {
      final vodNames = _playlistManager.vodGroups
          .where((g) => g.playlistId == profile.id && !g.isHidden)
          .map((g) => g.title)
          .toList();
      final seriesNames = _playlistManager.seriesGroups
          .where((g) => g.playlistId == profile.id && !g.isHidden)
          .map((g) => g.title)
          .toList();
      loads.add(() => _playlistManager
          .ensureCategoriesLoaded(profile.id, vodNames, 'vod', gentle: gentle));
      loads.add(() => _playlistManager.ensureCategoriesLoaded(
          profile.id, seriesNames, 'series',
          gentle: gentle));
    }
    try {
      await PerfDiagnostics.task('preload', () async {
        if (gentle) {
          for (final load in loads) {
            await load();
          }
        } else {
          await Future.wait([for (final load in loads) load()]);
        }
      });
    } catch (e) {
      debugPrint('Catalog preload: $e');
    }
    if (gentle) PerfDiagnostics.mark('preload');
  }

  static const _categorySettleTimeout = Duration(seconds: 30);

  Future<void> _waitForCategoriesToSettle([DateTime? until]) async {
    final deadline = until ?? DateTime.now().add(_categorySettleTimeout);
    while (_playlistManager.isLoadingCategories &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  Route<void> _resumeRoute(NavigatorState navigator, Channel channel) {
    Widget player(BuildContext _) => PlayerScreen(channel: channel);
    final size = MediaQuery.maybeSizeOf(navigator.context);
    if (NativeVideoSurface.active &&
        !PlaybackService.textureVideo &&
        size != null) {
      return PlayerGlideRoute(
          builder: player, from: Offset.zero & size, instant: true);
    }
    return PlayerPageRoute(instant: true, builder: player);
  }

  Future<void> _checkResumedStillVisible(String id,
      {bool mediaKit = false}) async {
    await PerfDiagnostics.task(
        'liveList', _playlistManager.ensureLiveChannelsLoaded);
    PerfDiagnostics.mark('liveList');
    final visible =
        _playlistManager.visibleChannels(category: 'tv').any((c) => c.id == id);
    _startupLog(
        'live lists in: $id ${visible ? 'still visible' : 'no longer in the live list'}');
    if (visible || !mounted) return;
    if (mediaKit && _storage.getLastChannelId() != id) {
      _startupLog('media_kit: the viewer moved on to another channel, kept');
      return;
    }
    debugPrint('Resume: stopped (no longer in the live list)');
    _startupLog('stopped $id (its group is hidden now)');
    if (mediaKit) {
      final mini = DesktopMiniPlayer.instance;
      if (mini.channel.value?.id == id) mini.clear();
    } else {
      await _playbackService.stop();
    }

    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  Future<void> _primeLastChannel() async {
    if (!_fullscreenResumePlanned(launch: true)) return;
    try {
      final history = _playbackService.init();
      final outside = _openedFromOutside();
      final music = _musicPlaying();
      await history;
      if (await outside || await music || !mounted) return;
      _historyReadEarly = true;
      final lastId = _storage.getLastChannelId();
      if (lastId == null || usesMediaKit) return;
      final early = _playbackService.recentlyPlayed
          .where((c) => c.id == lastId && c.isLive)
          .firstOrNull;
      if (early == null) return;
      _startupLog('Android: last channel ${early.id} starts with the catalog');
      _earlyResume = (channel: early, started: _playbackService.play(early));
    } catch (e) {
      debugPrint('Resume: early start failed: $e');
    }
  }

  Future<void> _autoResumeLastChannel() async {
    try {
      await _resumeLastChannel();
    } finally {
      _dropResumeCover();
    }
  }

  Future<void> _resumeLastChannel() async {

    void skipped(String why) {
      debugPrint('Resume: skipped ($why)');
      _startupLog('skipped ($why)');
    }

    _startupLog('resume asked (${usesMediaKit ? 'media_kit' : 'Android'}, '
        'cover ${_resumeCover.value ? 'up' : 'down'})');

    final early = _earlyResume;
    _earlyResume = null;
    if (early != null) {
      try {
        await early.started;
      } catch (e) {
        debugPrint('Resume: early start failed: $e');
      }
      var navigator = _navigatorKey.currentState;

      for (var i = 0; navigator == null && mounted && i < 30; i++) {
        await WidgetsBinding.instance.endOfFrame;
        navigator = _navigatorKey.currentState;
      }
      if (navigator == null || !mounted) {
        debugPrint('Resume: early play, no navigator to open the player');
      }
      if (navigator != null && mounted) {
        debugPrint('Resume: full screen (started before the UI)');
        _startupLog('Android: full screen on ${early.channel.id} (started '
            'before the UI)');
        PerfDiagnostics.mark('playerPushed');
        GuideKey.guideLayoutBehindPlayer();
        unawaited(navigator.push(_resumeRoute(navigator, early.channel)));
        _dropResumeCover();
        await _checkResumedStillVisible(early.channel.id);
      }
      return;
    }

    if (await _openedFromOutside()) {
      return skipped('a notification or launcher card opened the app');
    }
    if (await _musicPlaying()) return skipped('V-Musik is playing');

    if (_preferences.sportsMode || _preferences.hideLiveTv) {
      return skipped('sports mode or Live TV hidden');
    }

    if (_preferences.effectiveStartSection == 'music') {
      return skipped('Open on V-Musik');
    }
    if (_playbackService.isPlayingSomething) {
      return skipped('already playing');
    }
    final lastId = _storage.getLastChannelId();
    if (lastId == null) return skipped('no last channel');

    final elsewhere = _preferences.effectiveStartSection != 'tv';

    final external = ExternalPlayer.takesLiveTv(_storage);
    final fullscreen =
        _storage.getResumeLastChannelAtStartup() && !elsewhere && !external;
    final inGuide = !fullscreen &&
        (_storage.getResumeLastChannelInGuide() ||
            (elsewhere && _storage.getResumeLastChannelAtStartup()));

    if (fullscreen && !usesMediaKit && !_playbackService.isPlayingSomething) {
      final early = _playbackService.recentlyPlayed
          .where((c) => c.id == lastId && c.isLive)
          .firstOrNull;
      final navigator = _navigatorKey.currentState;
      if (early != null && navigator != null) {
        debugPrint('Resume: full screen (from history)');
        PerfDiagnostics.mark('playerPushed');
        GuideKey.guideLayoutBehindPlayer();
        unawaited(navigator.push(_resumeRoute(navigator, early)));
        _dropResumeCover();
        await _checkResumedStillVisible(lastId);
        return;
      }
    }
    if (usesMediaKit) {
      _startupLog('media_kit: last channel $lastId, '
          '${fullscreen ? 'full screen' : inGuide ? 'in the guide' : 'nothing'}'
          '${elsewhere ? ' (Open on ${_preferences.effectiveStartSection})' : ''}');
    }
    if (fullscreen &&
        usesMediaKit &&
        DesktopMiniPlayer.instance.channel.value != null) {
      _startupLog('media_kit: the preview already plays '
          '${DesktopMiniPlayer.instance.channel.value?.id}: no early resume');
    }

    if (fullscreen &&
        isAppleTv &&
        DesktopMiniPlayer.instance.channel.value == null) {
      final early = _playbackService.recentlyPlayed
          .where((c) => c.id == lastId && c.isLive)
          .firstOrNull;
      var navigator = _navigatorKey.currentState;

      var frames = 0;
      for (;
          early != null && navigator == null && mounted && frames < 30;
          frames++) {
        await WidgetsBinding.instance.endOfFrame;
        navigator = _navigatorKey.currentState;
      }
      if (early == null) {
        _startupLog('media_kit: $lastId not in the history '
            '(${_playbackService.recentlyPlayed.length} items): falls back '
            'to the live lists');
      } else if (navigator == null || !mounted) {
        _startupLog('media_kit: no navigator after $frames frame(s): falls '
            'back to the live lists');
      }
      if (early != null && navigator != null && mounted) {
        debugPrint('Resume: full screen (from history)');
        _startupLog('media_kit: full screen on ${early.id} from the history '
            '(early, ${frames == 0 ? 'navigator ready' : 'after $frames frame(s)'})');
        PerfDiagnostics.mark('playerPushed');

        final route = PlayerPageRoute<void>(
            instant: true,
            builder: (_) =>
                DesktopPlayerScreen(channel: early, turnSideways: false));
        unawaited(navigator.push(route));
        GuideKey.showPlayingGroupOnHome();
        _dropResumeCover();
        await _checkResumedStillVisible(lastId, mediaKit: true);
        return;
      }
    }
    await PerfDiagnostics.task(
        'liveList', _playlistManager.ensureLiveChannelsLoaded);
    PerfDiagnostics.mark('liveList');
    if (_episodeNotificationOpened ||
        LauncherChannels.instance.openedRecently) {
      return skipped('a notification or launcher card opened the app');
    }

    for (final channel in _playlistManager.visibleChannels(category: 'tv')) {
      if (channel.id == lastId) {
        debugPrint(
            'Resume: ${fullscreen ? 'full screen' : inGuide ? 'in the guide' : 'pill only'}');
        _startupLog(
            '${fullscreen ? 'full screen' : inGuide ? 'in the guide' : 'pill only'} '
            'on ${channel.id} after the live lists');
        if (usesMediaKit) {
          if (fullscreen) {

            _navigatorKey.currentState?.push(MaterialPageRoute(
                builder: (_) => DesktopPlayerScreen(
                    channel: channel, turnSideways: false)));
            GuideKey.showPlayingGroupOnHome();
          } else if (inGuide &&
              DesktopMiniPlayer.instance.channel.value == null) {
            DesktopMiniPlayer.instance.play(channel);
            if (!elsewhere) GuideKey.showPlayingGroupOnHome();
          }
        } else if (inGuide) {
          if (_playbackService.isPlayingSomething) return;
          await _playbackService.play(channel);
          if (!elsewhere) GuideKey.focusPlayingOnHome();
        } else if (fullscreen) {

          if (_playbackService.isPlayingSomething) return;
          PerfDiagnostics.mark('playerPushed');
          GuideKey.guideLayoutBehindPlayer();
          final navigator = _navigatorKey.currentState;
          if (navigator != null) {
            unawaited(navigator.push(_resumeRoute(navigator, channel)));
          }
        } else {
          _playbackService.setPendingResumeChannel(channel);
        }
        return;
      }
    }
    skipped('last channel not in the live list');
  }

  DateTime? _oldestLastFullSyncAt() {
    DateTime? oldest;
    for (final profile
        in _playlistManager.profiles.where((p) => p.enabled && p.isXtream)) {
      final at = _storage.getLastFullSyncAt(profile.id);
      if (at == null) return null;
      if (oldest == null || at.isBefore(oldest)) oldest = at;
    }
    return oldest;
  }

  List<EpgSource> _epgSources() => _playlistManager.epgSources();

  void _startBackgroundRefresh() {
    unawaited(StartupQuiet.after(const Duration(seconds: 45)).then((_) {
      if (!mounted || AppPreferences.musicOnly) return;
      unawaited(StartupJobs.run(
          'liveListRefresh', () => _playlistManager.refreshLiveLists()));
      _liveListRefresh.start(
          () => StartupJobs.run(
              'liveListRefresh', () => _playlistManager.refreshLiveLists()),
          every: const Duration(minutes: 5));
      _contentRefresh
          .start(() => StartupJobs.run('contentRefresh', _refreshContent));
    }));
  }

  Future<void> _refreshContent() async {
    if (!mounted || AppPreferences.musicOnly) return;
    final (synced, due) = await _playlistManager.runDueCatalogSync(
        stop: () => !mounted);
    debugPrint('BackgroundRefresh: catalog $synced of $due');
  }

  void _showToast(String message) {
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  void _syncSplashPulse(bool splash) {
    if (splash == _splashController.isAnimating) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (splash && !_splashController.isAnimating) {
        _splashController.repeat(reverse: true);
      } else if (!splash && _splashController.isAnimating) {
        _splashController.stop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _syncSplashPulse(_bootstrapError == null &&
        !_ready &&
        !_newUserPromptPending &&
        !_syncPromptPending &&
        !_syncing);
    if (_bootstrapError != null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline,
                      color: Colors.white70, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    tr('Startup failed:\n{bootstrapError}',
                        {'bootstrapError': _bootstrapError}),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _bootstrap, child: Text(tr('Retry'))),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (!_ready && !_newUserPromptPending && !_syncPromptPending && !_syncing) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              const SplashStars(),
              Center(
                child: AnimatedBuilder(
                  animation: _splashController,
                  builder: (context, child) {

                    final t =
                        Curves.easeInOut.transform(_splashController.value);
                    final scale = 0.94 + (t * 0.12);
                    final glow = 0.25 + (t * 0.45);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: GlassBlur.shadows([
                              BoxShadow(
                                color: const Color(0xFFF0C75E)
                                    .withValues(alpha: glow),
                                blurRadius: 40,
                                spreadRadius: 6,
                              ),
                            ]),
                          ),
                          child: Transform.scale(
                            scale: scale,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(28),
                              child: Image.asset(
                                'assets/icon/icon_flat.png',
                                width: 120,
                                height: 120,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        ShaderMask(
                          blendMode: BlendMode.srcIn,
                          shaderCallback: (bounds) => const LinearGradient(
                            colors: [Color(0xFFF0C75E), Color(0xFFC9781A)],
                          ).createShader(bounds),
                          child: const Text(
                            kAppDisplayName,
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 28,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                        const SizedBox(height: 10),

                        Text(SplashGreeting.text,
                            style: const TextStyle(
                                color: Color(0xFFF0C75E),
                                fontSize: 16,
                                fontStyle: FontStyle.italic)),
                        const SizedBox(height: 20),
                        ValueListenableBuilder<String?>(
                          valueListenable: PlaylistSession.startupNote,
                          builder: (context, note, _) => Text(
                              note ?? _splashStatus,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70)),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    }

    return MultiProvider(
      providers: [
        Provider<StorageService>.value(value: _storage),
        ChangeNotifierProvider<CloudSyncService>.value(value: _cloudSync),
        ChangeNotifierProvider<GameReminders>.value(value: _gameReminders!),
        ChangeNotifierProvider<ProgrammeReminders>.value(
            value: _programmeReminders!),
        ChangeNotifierProvider<GoalsAlerts>.value(value: _goalsAlerts!),
        ChangeNotifierProvider<EpisodeAlerts>.value(value: _episodeAlerts!),
        Provider<CatalogDatabase>.value(value: _catalogDb),
        ChangeNotifierProvider<AppPreferences>.value(value: _preferences),
        ChangeNotifierProvider<PlaylistManager>.value(value: _playlistManager),
        ChangeNotifierProvider<EpgService>.value(value: _epgService),
        ChangeNotifierProvider<PlaybackService>.value(value: _playbackService),
        Provider<ParentalPin>.value(value: _parentalPin),
        ChangeNotifierProvider<ArchiveService>.value(value: _archiveService),
        ChangeNotifierProvider<ViewerProfileService>.value(
            value: _viewerProfileService),
      ],
      child: _buildReadyContent(context),
    );
  }

  Widget _buildReadyContent(BuildContext context) {
    if (_newUserPromptPending) {
      return WelcomeAddPlaylistScreen(onRespond: _respondToNewUserPrompt);
    }

    if (_syncPromptPending) {
      return CatalogSyncPromptScreen(
        lastSyncedAt: _oldestLastFullSyncAt(),
        onRespond: _respondToSyncPrompt,
      );
    }

    if (_syncing) {
      return CatalogSyncScreen(playlist: _playlistManager, onBack: _skipSync);
    }

    return Consumer<AppPreferences>(
      builder: (context, prefs, _) {
        if (_profileSelection != null) {
          return MaterialApp(
            key: const ValueKey('startup-profile-selector'),
            title: kAppDisplayName,
            debugShowCheckedModeBanner: false,
            locale: L10n.locale,
            supportedLocales: L10n.supportedLocales,
            // ignore: deprecated_member_use
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: _appTheme(prefs.palette, prefs.isTelevision),

            builder: (context, child) => Stack(
              children: [
                if (child != null) child,
                const TopNoticeOverlay(),
              ],
            ),
            home: StartupProfileScreen(onSelected: _finishProfileSelection),
          );
        }

        if (_relaunching) return const ColoredBox(color: Colors.black);
        return MaterialApp(
          key: const ValueKey('application'),
          title: kAppDisplayName,
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: _scaffoldMessengerKey,
          navigatorKey: _navigatorKey,
          navigatorObservers: [
            appRouteObserver,
            AppleTvMenu.observer,
            AppleTvRenderSize.coverObserver,
          ],

          actions: Platform.isMacOS
              ? {
                  ...WidgetsApp.defaultActions,
                  DismissIntent: CallbackAction<DismissIntent>(
                      onInvoke: (_) => _navigatorKey.currentState?.maybePop()),
                }
              : null,
          onGenerateInitialRoutes: (_) => _startupRoutes.generate(
            preferences: prefs,
            storage: _storage,
            portraitPhone: _isPortraitPhone(context),
            rootBuilder: _buildTvRoot,
            destinations: {
              'home': (_) => const HomeScreen(),
              'hub': (_) => const ArchiveScreen(),
              'sports': (_) => const SportsScreen(),

              if ((!kAppStoreBinary && MusicPlayer.supported) ||
                  MusicPlayer.serverOnly)
                'music': (_) => const MusicScreen(),
            },
          ),

          locale: L10n.locale,
          supportedLocales: L10n.supportedLocales,
          // ignore: deprecated_member_use
          localizationsDelegates: GlobalMaterialLocalizations.delegates,

          builder: (context, child) => Stack(
            children: [
              if (child != null) child,
              Positioned.fill(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _resumeCover,
                  builder: (_, cover, __) => IgnorePointer(
                    ignoring: !cover,
                    child: cover
                        ? const ColoredBox(color: Colors.black)
                        : const SizedBox.shrink(),
                  ),
                ),
              ),

              if (!AppPreferences.musicOnly) ...[
                LiveResumeHint(navigatorKey: _navigatorKey),

                if (usesMediaKit)
                  DesktopLiveResumeHint(navigatorKey: _navigatorKey),
                GameReminderOverlay(onGameStarting: _offerStartingGame),
                const ProgrammeReminderOverlay(),
                const ProviderExpiryOverlay(),
                const GoalsAlertOverlay(),
              ],
              const TopNoticeOverlay(),
              if (!AppPreferences.musicOnly) const ChannelNumberOverlay(),
            ],
          ),

          theme: RefinedFinish.apply(
              _appTheme(prefs.palette, prefs.isTelevision), prefs.refinedFinish,
              quiet: prefs.quietFocus),
          routes: {Navigator.defaultRouteName: _buildTvRoot},
        );
      },
    );
  }

  static ThemeData _appTheme(CyberpunkPalette palette, bool tv) {
    final key = (palette, tv);
    final cached = _appThemes[key];
    if (cached != null) return cached;
    if (_appThemes.length >= 16) _appThemes.clear();
    final scheme = buildPaletteColorScheme(palette, Brightness.dark);
    return _appThemes[key] = ThemeData(
      brightness: Brightness.dark,
      colorScheme: scheme,
      useMaterial3: true,
      filledButtonTheme:
          tv ? FilledButtonThemeData(style: tvFilledButtonStyle(scheme)) : null,

      appBarTheme: tv ? const AppBarTheme(centerTitle: false) : null,
    );
  }

  static final _appThemes = <(CyberpunkPalette, bool), ThemeData>{};

  static bool _isPortraitPhone(BuildContext context) {
    final size = MediaQueryData.fromView(View.of(context)).size;
    return size.width < 600 && size.height > size.width;
  }

  Widget _buildTvRoot(BuildContext context) {

    return Consumer2<ViewerProfileService, AppPreferences>(
      builder: (context, viewerService, prefs, _) {

        final key = ValueKey('${viewerService.active.id}|${L10n.code}');
        final section = _startupRoutes.takeRootSection();

        if (AppPreferences.musicOnly) {
          return MusicScreen(key: key, home: true);
        }
        if (prefs.sportsMode) {
          return SportsScreen(key: key, home: true);
        }
        return TvHomeScreen(
          key: key,
          initialTab: switch (section) {
            'home' when prefs.hideLiveTv || _startupRoutes.homeInRoot => 'Home',
            'movies' => 'Movies',
            'series' => 'TV Shows',
            _ => 'TV',
          },
          startupSportsCovered: section == 'sports',
          startupBrowseCovered: (section == 'home' &&
                  !prefs.hideLiveTv &&
                  !_startupRoutes.homeInRoot) ||
              section == 'hub',
        );
      },
    );
  }
}
