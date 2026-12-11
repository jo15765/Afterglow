import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/cyberpunk_palette.dart';
import '../utils/constants.dart';
import '../utils/data_overlay_options.dart';
import '../utils/live_group_sort.dart';
import '../utils/time_format.dart';
import '../utils/video_fit.dart';
import 'audio_delay.dart';
import 'auto_start.dart';
import 'content_updates.dart';
import 'desktop_audio.dart';
import 'aether/player_engine.dart';
import 'apple_tv_display.dart';
import 'display_match.dart';
import 'device_defaults.dart';
import 'playback_service.dart';
import 'storage_service.dart';
import '../utils/desktop_platform.dart';
import '../utils/subtitle_style.dart';
import 'music/music_catalog.dart';

class AppPreferences extends ChangeNotifier {
  AppPreferences(this._storage);

  StorageService get storage => _storage;

  final StorageService _storage;

  late bool showClock;

  late bool playerClock;
  late CyberpunkPalette palette;
  late String layoutMode;
  late String guideViewMode;

  late bool guideFullVideo;

  late bool guideExpanded;

  late bool guideRowDetails;

  late bool guideChannelNumbers;

  late bool providerChannelNumbers;

  late bool guideTwoLineNames;

  late bool guideLogosOnly;

  late bool programmeArt;

  late String guideNameWidth;
  late bool guideCompact;

  late String uiSize;

  late String columnLines;

  bool frostedTabBar = false;
  bool get compactUi => uiSize == 'compact';
  bool get largeUi => uiSize == 'large';

  late String mainTabs;

  bool get topPill => mainTabs == 'pill' || mainTabs == 'pill_auto';

  bool get topPillSlides => mainTabs == 'pill_auto';

  late bool guideFocusPreview;
  late bool expandedBrowse;

  late bool wideCards;

  late bool hideMovies;
  late bool hideShows;
  late bool hideLiveTv;
  late bool hideSportsTrak;

  late bool sportsOff;

  bool get sportsTabHidden => hideSportsTrak || sportsOff;

  late bool hideWhatsNew;

  late bool hideArchive;

  late bool hideMusic;

  bool get musicTabHidden => hideMusic || !MusicCatalog.available;

  void musicSourceChanged() => notifyListeners();

  late bool hideRecordings;

  late bool hideCatchupGroup;

  late bool hideHistoryGroup;

  late bool recentChannelsGroup;

  late bool hideMultiview;

  late bool hideHome;
  bool get homeHidden => hideHome && fallbackTab != 'Home';

  late bool showFavouritesTab;

  static const favouritesTab = 'Favourites tab';

  bool get hideProfiles => _storage.getHideProfiles();

  void setHideProfiles(bool value) {
    _storage.setHideProfiles(value);
    notifyListeners();
  }

  bool get homeMiniPlayer => _storage.getHomeMiniPlayer();

  void setHomeMiniPlayer(bool value) {
    _storage.setHomeMiniPlayer(value);
    notifyListeners();
  }

  bool get homeWhatsNew => _storage.getHomeWhatsNew();

  void setHomeWhatsNew(bool value) {
    _storage.setHomeWhatsNew(value);
    notifyListeners();
  }

  bool get homeContinueApart => _storage.getHomeContinueApart();

  void setHomeContinueApart(bool value) {
    _storage.setHomeContinueApart(value);
    notifyListeners();
  }

  bool get hubWhatsNew => _storage.getHubWhatsNew();

  void setHubWhatsNew(bool value) {
    _storage.setHubWhatsNew(value);
    notifyListeners();
  }

  late VideoFit videoFit;

  bool get videoFill => videoFit != VideoFit.fit;

  late bool mixFavoritePlaylists;

  late bool showGroupCounts;

  late bool keepGroupsOpen;
  late bool groupsFollowFocus;

  late bool previewBadges;

  late bool panelKeepOpen;
  late bool panelZapOnMove;

  late bool dataPool;

  late bool dataOverlay;
  late Set<String> dataOverlayItems;
  late String dataOverlayCorner;
  late int dataOverlayTransparency;

  late int dataOverlaySize;

  late bool dataOverlayShown;

  bool get dataOverlayVisible =>
      dataOverlay && dataOverlayShown && dataOverlayItems.isNotEmpty;

  late bool dataOverlayMultiview;

  bool get hideVideoOnSports =>
      _storage.getHideVideoOnSports() ??
      DeviceDefaults.values[DeviceDefaults.hideVideoOnSports] ??
      false;

  bool isAutomaticOn(String setting) {
    if (DeviceDefaults.values[setting] != true) return false;
    return switch (setting) {
          DeviceDefaults.hideVideoOnSports => _storage.getHideVideoOnSports(),
          DeviceDefaults.compatVideo => _storage.getCompatVideo(),
          _ => true,
        } ==
        null;
  }

  Future<void> refreshDeviceDefaults() async {
    final json = await DeviceDefaults.fetch();
    if (json == null || json == _storage.getDeviceDefaults()) return;
    await _storage.setDeviceDefaults(json);
    DeviceDefaults.apply(json);
    PlaybackService.textureVideo = compatVideo;
    notifyListeners();
  }

  bool get hideMoviesShows => hideMovies && hideShows;

  bool isTabHidden(String tab) => switch (tab) {
        'TV' => hideLiveTv,
        'Movies' => hideMovies,
        'TV Shows' => hideShows,
        AppPreferences.favouritesTab => !showFavouritesTab || hideMoviesShows,
        _ => false,
      };

  String get fallbackTab =>
      ['TV', 'Movies', 'TV Shows']
          .where((tab) => !isTabHidden(tab))
          .firstOrNull ??
      'Home';

  String get fallbackStartSection => switch (fallbackTab) {
        'Movies' => 'movies',
        'TV Shows' => 'series',
        'Home' => 'home',
        _ => 'tv',
      };

  bool isTelevision = false;

  int androidSdk = 0;

  bool get compatVideo =>
      _storage.getCompatVideo() ??
      DeviceDefaults.values[DeviceDefaults.compatVideo] ??
      (androidSdk > 0 && androidSdk < 26);

  void setCompatVideo(bool value) {
    _storage.setCompatVideo(value);
    PlaybackService.textureVideo = value;
    notifyListeners();
  }

  bool get audioPassthrough => _storage.getAudioPassthrough();

  bool get vesperShortcut => _storage.getAiShortcut();
  Future<void> setVesperShortcut(bool value) async {
    await _storage.setAiShortcut(value);
    notifyListeners();
  }

  int get audioDelayMs => _storage.getAudioDelayMs();

  bool get videoMediaOverlay => _storage.getVideoMediaOverlay();

  bool get nativeVideoSurface =>
      _storage.getNativeVideoSurface(onByDefault: isTelevision);

  void setNativeVideoSurface(bool value) {
    _storage.setNativeVideoSurface(value);
    debugPrint('NativeSurface: setting turned ${value ? 'on' : 'off'} '
        '(applies after a restart)');
    notifyListeners();
  }

  void setVideoMediaOverlay(bool value) {
    _storage.setVideoMediaOverlay(value);
    unawaited(PlaybackService.setVideoMediaOverlay(value));
    notifyListeners();
  }

  void setAudioDelayMs(int value) {
    final ms = value.clamp(-AudioDelay.maxMs, AudioDelay.maxMs);
    _storage.setAudioDelayMs(ms);
    unawaited(PlaybackService.setAudioDelay(ms));
    if (usesMediaKit) DesktopAudio.set(delayMs: ms);
    notifyListeners();
  }

  void setAudioPassthrough(bool value) {
    _storage.setAudioPassthrough(value);
    unawaited(PlaybackService.setAudioPassthrough(value));
    if (usesMediaKit) DesktopAudio.set(passthrough: value);
    notifyListeners();
  }

  bool get matchFrameRate => _storage.getMatchFrameRate();

  PlayerEngineChoice get playerEngine =>
      PlayerEngineChoice.parse(_storage.getPlayerEngine());

  void setPlayerEngine(PlayerEngineChoice value) {
    unawaited(_storage.setPlayerEngine(value.id));
    PlayerEngine.choice = value;
    debugPrint('PlayerEngine: choice ${value.id} (from the next stream)');
    notifyListeners();
  }

  bool get match5060Only => _storage.getMatch5060Only();
  bool get matchResolution => _storage.getMatchResolution();

  void setMatchFrameRate(bool value) {
    _storage.setMatchFrameRate(value);
    if (!DisplayMatch.enabled(_storage)) unawaited(DisplayMatch.reset());
    if (!value) AppleTvDisplayMatch.reset(now: true);
    notifyListeners();
  }

  void setMatch5060Only(bool value) {
    _storage.setMatch5060Only(value);
    notifyListeners();
  }

  void setMatchResolution(bool value) {
    _storage.setMatchResolution(value);
    if (!DisplayMatch.enabled(_storage)) unawaited(DisplayMatch.reset());
    notifyListeners();
  }

  LiveGroupSort get liveGroupSort =>
      LiveGroupSort.values
          .where((s) => s.name == _storage.getLiveGroupSort())
          .firstOrNull ??
      LiveGroupSort.aToZ;

  void setLiveGroupSort(LiveGroupSort value) {
    _storage.setLiveGroupSort(value.name);
    notifyListeners();
  }

  String get startSection => _storage.getStartSection() ?? 'tv';

  void setStartSection(String value) {
    _storage.setStartSection(value);
    notifyListeners();
  }

  static const startSections = [
    ('home', 'Home'),
    ('tv', 'TV'),
    ('movies', 'Movies'),
    ('series', 'TV Shows'),
    ('hub', 'Media Hub'),
    ('sports', AppConstants.sportsTabName),
    ('music', 'V-Musik'),
  ];

  static bool musicSupported = false;

  static bool musicFromServer = false;

  static bool get musicOpens =>
      musicSupported || (musicFromServer && MusicCatalog.available);

  static bool musicOnly = false;

  bool get musicOnlyChosen => _storage.getMusicOnly();

  Future<void> setMusicOnly(bool value) => _storage.setMusicOnly(value);

  List<(String, String)> get availableStartSections => [
        for (final s in startSections)
          if (s.$1 != 'music' || (musicOpens && !hideMusic)) s
      ];

  String get effectiveStartSection => musicOnly
      ? 'music'
      : switch (startSection) {
          'home' when homeHidden => fallbackStartSection,
          'tv' when hideLiveTv => fallbackStartSection,
          'movies' when hideMovies => fallbackStartSection,
          'series' when hideShows => fallbackStartSection,
          'hub' when hideArchive => fallbackStartSection,
          'sports' when sportsTabHidden => fallbackStartSection,
          'music' when !musicOpens || hideMusic => fallbackStartSection,
          final s => s,
        };

  double get subtitleScale => _storage.getSubtitleScale();

  void setSubtitleScale(double value) {
    _storage.setSubtitleScale(value);
    notifyListeners();
  }

  SubtitleStyle get subtitleStyle => SubtitleStyle(
      background: _storage.getSubtitleBackground(),
      colour: _storage.getSubtitleColour(),
      font: _storage.getSubtitleFont());

  void setSubtitleBackground(String value) {
    _storage.setSubtitleBackground(value);
    notifyListeners();
  }

  void setSubtitleColour(String value) {
    _storage.setSubtitleColour(value);
    notifyListeners();
  }

  void setSubtitleFont(String value) {
    _storage.setSubtitleFont(value);
    notifyListeners();
  }

  static const subtitleSizes = [
    (0.6, 'Extra small'),
    (0.8, 'Small'),
    (1.0, 'Normal'),
    (1.25, 'Large'),
    (1.5, 'Extra large'),
  ];

  static String subtitleSizeName(double scale) => subtitleSizes
      .reduce((a, b) => (a.$1 - scale).abs() <= (b.$1 - scale).abs() ? a : b)
      .$2;

  bool get sportsMode => !sportsTabHidden && _storage.getSportsMode();
  Future<void> setSportsMode(bool value) async {
    if (value && hideSportsTrak) {
      hideSportsTrak = false;
      await _storage.setHideSportsTrak(false);
    }
    if (value && sportsOff) {
      sportsOff = false;
      await _storage.setSportsOff(false);
    }
    await _storage.setSportsMode(value);
    notifyListeners();
  }

  bool get sportsHideScores => _storage.getSportsHideScores();
  Future<void> setSportsHideScores(bool value) async {
    await _storage.setSportsHideScores(value);
    notifyListeners();
  }

  bool get transparentPopups => _storage.getTransparentPopups();
  void setTransparentPopups(bool value) {
    _storage.setTransparentPopups(value);
    notifyListeners();
  }

  bool get goalsAlert => _storage.getGoalsAlert();
  void setGoalsAlert(bool value) {
    _storage.setGoalsAlert(value);
    notifyListeners();
  }

  bool get fastStartup => _storage.getFastStartup();

  void setFastStartup(bool value) {
    _storage.setFastStartup(value);
    notifyListeners();
  }

  bool get askBeforeExit => _storage.getAskBeforeExit();

  void setAskBeforeExit(bool value) {
    _storage.setAskBeforeExit(value);
    notifyListeners();
  }

  bool get launcherRows => _storage.getLauncherRows();

  void setLauncherRows(bool value) {
    _storage.setLauncherRows(value);
    notifyListeners();
  }

  bool get launcherLive => _storage.getLauncherLive();

  bool get launcherSearch => _storage.getLauncherSearch();

  void setLauncherSearch(bool value) {
    _storage.setLauncherSearch(value);
    notifyListeners();
  }

  void setLauncherLive(bool value) {
    _storage.setLauncherLive(value);
    notifyListeners();
  }

  bool get backgroundSync => _storage.getBackgroundSync();

  void setBackgroundSync(bool value) {
    _storage.setBackgroundSync(value);
    notifyListeners();
  }

  bool get contentUpdates => _storage.getContentUpdates();

  Future<void> setContentUpdates(bool value) async {
    await _storage.setContentUpdates(value);
    notifyListeners();
    await ContentUpdates.schedule(_storage);
  }

  String get autoStart => _storage.getAutoStart();

  Future<void> setAutoStart(String value) async {
    await _storage.setAutoStart(value);
    notifyListeners();
    await AutoStart.changed();
  }

  bool get launchWithProfiles => _storage.getLaunchWithProfiles();

  void setLaunchWithProfiles(bool value) {
    _storage.setLaunchWithProfiles(value);
    notifyListeners();
  }

  int get profileRelockMinutes => _storage.getProfileRelockMinutes();

  void setProfileRelockMinutes(int minutes) {
    _storage.setProfileRelockMinutes(minutes);
    notifyListeners();
  }

  bool refinedFinish = false;

  bool quietFocus = false;

  void setQuietFocus(bool value) {
    quietFocus = value;
    _storage.setQuietFocus(value);
    notifyListeners();
  }

  void setRefinedFinish(bool value) {
    refinedFinish = value;
    _storage.setRefinedFinish(value);
    notifyListeners();
  }

  Future<void> init() async {
    refinedFinish = _storage.getRefinedFinish();
    quietFocus = _storage.getQuietFocus();
    showClock = _storage.getShowClock();
    playerClock = _storage.getPlayerClock();
    palette = _paletteById(_storage.getPaletteId());
    layoutMode = _storage.getLayoutMode();
    guideViewMode = _storage.getGuideViewMode();
    guideFullVideo = _storage.getGuideFullVideo();
    guideExpanded = _storage.getGuideExpanded();
    guideRowDetails = _storage.getGuideRowDetails();
    guideChannelNumbers = _storage.getGuideChannelNumbers();
    providerChannelNumbers = _storage.getProviderChannelNumbers();
    guideTwoLineNames = _storage.getGuideTwoLineNames();
    guideLogosOnly = _storage.getGuideLogosOnly();
    programmeArt = _storage.getProgrammeArt();
    guideNameWidth = _storage.getGuideNameWidth();
    guideCompact = _storage.getGuideCompact();
    uiSize = _storage.getUiSize();
    mainTabs = _storage.getMainTabs();
    columnLines = _storage.getColumnLines();
    frostedTabBar = _storage.getFrostedTabBar();
    guideFocusPreview = _storage.getGuideFocusPreview();
    expandedBrowse = _storage.getExpandedBrowse();
    wideCards = _storage.getWideCards();
    hideMovies = _storage.getHideMovies();
    hideShows = _storage.getHideShows();
    hideLiveTv = _storage.getHideLiveTv();
    hideSportsTrak = _storage.getHideSportsTrak();
    sportsOff = _storage.getSportsOff();
    hideWhatsNew = _storage.getHideWhatsNew();
    hideArchive = _storage.getHideArchive();
    hideMusic = _storage.getHideMusic();
    hideRecordings = _storage.getHideRecordings();
    hideCatchupGroup = _storage.getHideCatchupGroup();
    hideHistoryGroup = _storage.getHideHistoryGroup();
    recentChannelsGroup = _storage.getRecentChannelsGroup();
    hideMultiview = _storage.getHideMultiview();
    hideHome = _storage.getHideHome();
    showFavouritesTab = _storage.getShowFavouritesTab();
    onDemandDefault = _tabOfOnDemandId(_storage.getOnDemandDefault());
    _readTabLayout();
    videoFit = VideoFit.byName(_storage.getVideoFit());
    mixFavoritePlaylists = _storage.getMixFavoritePlaylists();
    showGroupCounts = _storage.getShowGroupCounts();
    keepGroupsOpen = _storage.getKeepGroupsOpen();
    groupsFollowFocus = _storage.getGroupsFollowFocus();
    previewBadges = _storage.getPreviewBadges();
    panelKeepOpen = _storage.getPanelKeepOpen();
    panelZapOnMove = _storage.getPanelZapOnMove();
    dataPool = _storage.getDataPool();
    dataOverlay = _storage.getDataOverlay();
    dataOverlayItems =
        DataOverlayOptions.parseItems(_storage.getDataOverlayItems());
    dataOverlayCorner =
        DataOverlayOptions.corner(_storage.getDataOverlayCorner());
    dataOverlayTransparency =
        DataOverlayOptions.transparency(_storage.getDataOverlayTransparency());
    dataOverlaySize = DataOverlayOptions.size(_storage.getDataOverlaySize());
    dataOverlayShown = _storage.getDataOverlayShown();
    dataOverlayMultiview = _storage.getDataOverlayMultiview();

    notifyListeners();
  }

  bool get use24h => TimeFormat.use24h;

  void setUse24h(bool value) {
    _storage.setTime24h(false);
    notifyListeners();
  }

  CyberpunkPalette _paletteById(String id) {

    final resolved = id == 'green_orange' || id == 'habs' ? 'blue' : id;
    return AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == resolved,
        orElse: () => AppConstants.cyberpunkPalettes.first);
  }

  void setShowClock(bool value) {
    showClock = value;
    _storage.setShowClock(value);
    notifyListeners();
  }

  void setPlayerClock(bool value) {
    playerClock = value;
    _storage.setPlayerClock(value);
    notifyListeners();
  }

  void reloadPaletteForViewer() {
    palette = _paletteById(_storage.getPaletteId());
    refinedFinish = _storage.getRefinedFinish();
    quietFocus = _storage.getQuietFocus();
    guideViewMode = _storage.getGuideViewMode();
    guideFullVideo = _storage.getGuideFullVideo();
    guideExpanded = _storage.getGuideExpanded();
    guideRowDetails = _storage.getGuideRowDetails();
    guideChannelNumbers = _storage.getGuideChannelNumbers();
    providerChannelNumbers = _storage.getProviderChannelNumbers();
    guideTwoLineNames = _storage.getGuideTwoLineNames();
    guideLogosOnly = _storage.getGuideLogosOnly();
    programmeArt = _storage.getProgrammeArt();
    guideNameWidth = _storage.getGuideNameWidth();
    guideCompact = _storage.getGuideCompact();
    uiSize = _storage.getUiSize();
    mainTabs = _storage.getMainTabs();
    columnLines = _storage.getColumnLines();
    frostedTabBar = _storage.getFrostedTabBar();
    guideFocusPreview = _storage.getGuideFocusPreview();

    hideMovies = _storage.getHideMovies();
    hideShows = _storage.getHideShows();
    hideLiveTv = _storage.getHideLiveTv();
    hideSportsTrak = _storage.getHideSportsTrak();
    hideWhatsNew = _storage.getHideWhatsNew();
    hideArchive = _storage.getHideArchive();
    hideMusic = _storage.getHideMusic();
    hideRecordings = _storage.getHideRecordings();
    hideMultiview = _storage.getHideMultiview();
    hideHome = _storage.getHideHome();
    showFavouritesTab = _storage.getShowFavouritesTab();
    onDemandDefault = _tabOfOnDemandId(_storage.getOnDemandDefault());
    _readTabLayout();
    hideHistoryGroup = _storage.getHideHistoryGroup();
    notifyListeners();
  }

  void setPalette(CyberpunkPalette newPalette) {
    palette = newPalette;
    _storage.setPaletteId(newPalette.id);
    notifyListeners();
  }

  void setLayoutMode(String mode) {
    layoutMode = mode;
    _storage.setLayoutMode(mode);
    notifyListeners();
  }

  String get language => L10n.setting;

  Future<void> setLanguage(String value) async {
    await L10n.apply(value);
    await _storage.setLanguage(value);
    notifyListeners();
  }

  void setGuideViewMode(String mode) {
    guideViewMode = mode;
    _storage.setGuideViewMode(mode);
    notifyListeners();
  }

  void setGuideFullVideo(bool value) {
    guideFullVideo = value;
    _storage.setGuideFullVideo(value);
    notifyListeners();
  }

  int get guideTransparency => _storage.getGuideTransparency();
  double get guideOverlayOpacity => 1 - guideTransparency / 100;

  void setGuideTransparency(int value) {
    _storage.setGuideTransparency(value);
    notifyListeners();
  }

  static const int defaultPlayerMenuTransparency = 15;
  int get playerBarTransparency => _storage.getPlayerBarTransparency();
  int get playerOptionsTransparency => _storage.getPlayerOptionsTransparency();

  void setPlayerBarTransparency(int value) {
    _storage.setPlayerBarTransparency(value);
    notifyListeners();
  }

  void setPlayerOptionsTransparency(int value) {
    _storage.setPlayerOptionsTransparency(value);
    notifyListeners();
  }

  bool get autoTrailers => _storage.getAutoTrailers();

  void setAutoTrailers(bool value) {
    _storage.setAutoTrailers(value);
    notifyListeners();
  }

  bool get cardTrailers => _storage.getCardTrailers();

  void setCardTrailers(bool value) {
    _storage.setCardTrailers(value);
    notifyListeners();
  }

  void setExpandedBrowse(bool value) {
    expandedBrowse = value;
    _storage.setExpandedBrowse(value);
    notifyListeners();
  }

  void setWideCards(bool value) {
    wideCards = value;
    _storage.setWideCards(value);
    notifyListeners();
  }

  void setUiSize(String value) {
    uiSize = value;
    _storage.setUiSize(value);
    notifyListeners();
  }

  void setMainTabs(String value) {
    mainTabs = value;
    _storage.setMainTabs(value);
    notifyListeners();
  }

  void setColumnLines(String value) {
    columnLines = value;
    _storage.setColumnLines(value);
    notifyListeners();
  }

  void setFrostedTabBar(bool value) {
    frostedTabBar = value;
    _storage.setFrostedTabBar(value);
    notifyListeners();
  }

  void setCompactUi(bool value) {
    if (value) {
      setUiSize('compact');
    } else if (compactUi) {
      setUiSize('normal');
    }
  }

  void setGuideCompact(bool value) {
    guideCompact = value;
    _storage.setGuideCompact(value);
    notifyListeners();
  }

  void setGuideFocusPreview(bool value) {
    guideFocusPreview = value;
    _storage.setGuideFocusPreview(value);
    notifyListeners();
  }

  void setGuideChannelNumbers(bool value) {
    guideChannelNumbers = value;
    _storage.setGuideChannelNumbers(value);
    notifyListeners();
  }

  void setProviderChannelNumbers(bool value) {
    providerChannelNumbers = value;
    _storage.setProviderChannelNumbers(value);
    notifyListeners();
  }

  void setGuideTwoLineNames(bool value) {
    guideTwoLineNames = value;
    _storage.setGuideTwoLineNames(value);
    notifyListeners();
  }

  void setGuideLogosOnly(bool value) {
    guideLogosOnly = value;
    _storage.setGuideLogosOnly(value);
    notifyListeners();
  }

  void setProgrammeArt(bool value) {
    programmeArt = value;
    _storage.setProgrammeArt(value);
    notifyListeners();
  }

  void setGuideNameWidth(String value) {
    guideNameWidth = value;
    _storage.setGuideNameWidth(value);
    notifyListeners();
  }

  void setGuideRowDetails(bool value) {
    guideRowDetails = value;
    _storage.setGuideRowDetails(value);
    notifyListeners();
  }

  void setGuideExpanded(bool value) {
    guideExpanded = value;
    _storage.setGuideExpanded(value);
    notifyListeners();
  }

  void setHideMovies(bool value) {
    hideMovies = value;
    _storage.setHideMovies(value);
    notifyListeners();
  }

  void setHideLiveTv(bool value) {
    hideLiveTv = value;
    _storage.setHideLiveTv(value);
    notifyListeners();
  }

  void setSportsOff(bool value) {
    sportsOff = value;
    _storage.setSportsOff(value);
    if (value) _storage.setSportsMode(false);
    notifyListeners();
  }

  void setHideSportsTrak(bool value) {
    hideSportsTrak = value;
    _storage.setHideSportsTrak(value);
    if (value) _storage.setSportsMode(false);
    notifyListeners();
  }

  void setHideShows(bool value) {
    hideShows = value;
    _storage.setHideShows(value);
    notifyListeners();
  }

  void setHideWhatsNew(bool value) {
    hideWhatsNew = value;
    _storage.setHideWhatsNew(value);
    notifyListeners();
  }

  void setVideoFill(bool value) =>
      setVideoFit(value ? VideoFit.crop : VideoFit.fit);

  void setVideoFit(VideoFit value) {
    videoFit = value;
    _storage.setVideoFit(value.name);
    notifyListeners();
  }

  void setHideVideoOnSports(bool value) {
    _storage.setHideVideoOnSports(value);
    notifyListeners();
  }

  void setDataPool(bool value) {
    dataPool = value;
    _storage.setDataPool(value);
    notifyListeners();
  }

  void setDataOverlay(bool value) {
    dataOverlay = value;
    _storage.setDataOverlay(value);
    notifyListeners();
  }

  void setDataOverlayItem(String id, bool shown) {
    final items = {...dataOverlayItems};
    shown ? items.add(id) : items.remove(id);
    dataOverlayItems = items;
    _storage.setDataOverlayItems(DataOverlayOptions.joinItems(items));
    notifyListeners();
  }

  void setDataOverlayCorner(String corner) {
    dataOverlayCorner = DataOverlayOptions.corner(corner);
    _storage.setDataOverlayCorner(dataOverlayCorner);
    notifyListeners();
  }

  void setDataOverlayTransparency(int percent) {
    dataOverlayTransparency = DataOverlayOptions.transparency(percent);
    _storage.setDataOverlayTransparency(dataOverlayTransparency);
    notifyListeners();
  }

  void setDataOverlaySize(int percent) {
    dataOverlaySize = DataOverlayOptions.size(percent);
    _storage.setDataOverlaySize(dataOverlaySize);
    notifyListeners();
  }

  void toggleDataOverlayShown() {
    dataOverlayShown = !dataOverlayShown;
    _storage.setDataOverlayShown(dataOverlayShown);
    notifyListeners();
  }

  void setDataOverlayMultiview(bool value) {
    dataOverlayMultiview = value;
    _storage.setDataOverlayMultiview(value);
    notifyListeners();
  }

  void setMixFavoritePlaylists(bool value) {
    mixFavoritePlaylists = value;
    _storage.setMixFavoritePlaylists(value);
    notifyListeners();
  }

  void setShowGroupCounts(bool value) {
    showGroupCounts = value;
    _storage.setShowGroupCounts(value);
    notifyListeners();
  }

  void setKeepGroupsOpen(bool value) {
    keepGroupsOpen = value;
    _storage.setKeepGroupsOpen(value);
    notifyListeners();
  }

  void setGroupsFollowFocus(bool value) {
    groupsFollowFocus = value;
    _storage.setGroupsFollowFocus(value);
    notifyListeners();
  }

  void setPreviewBadges(bool value) {
    previewBadges = value;
    _storage.setPreviewBadges(value);
    notifyListeners();
  }

  void setPanelKeepOpen(bool value) {
    panelKeepOpen = value;
    _storage.setPanelKeepOpen(value);
    notifyListeners();
  }

  void setPanelZapOnMove(bool value) {
    panelZapOnMove = value;
    _storage.setPanelZapOnMove(value);
    notifyListeners();
  }

  void setHideArchive(bool value) {
    hideArchive = value;
    _storage.setHideArchive(value);
    notifyListeners();
  }

  void setHideMusic(bool value) {
    hideMusic = value;
    _storage.setHideMusic(value);
    notifyListeners();
  }

  void setHideRecordings(bool value) {
    hideRecordings = value;
    _storage.setHideRecordings(value);
    notifyListeners();
  }

  void setRecentChannelsGroup(bool value) {
    recentChannelsGroup = value;
    _storage.setRecentChannelsGroup(value);
    notifyListeners();
  }

  void setHideCatchupGroup(bool value) {
    hideCatchupGroup = value;
    _storage.setHideCatchupGroup(value);
    notifyListeners();
  }

  void setHideHistoryGroup(bool value) {
    hideHistoryGroup = value;
    _storage.setHideHistoryGroup(value);
    notifyListeners();
  }

  void setHideMultiview(bool value) {
    hideMultiview = value;
    _storage.setHideMultiview(value);
    notifyListeners();
  }

  void setHideHome(bool value) {
    hideHome = value;
    _storage.setHideHome(value);
    notifyListeners();
  }

  void setShowFavouritesTab(bool value) {
    showFavouritesTab = value;
    _storage.setShowFavouritesTab(value);
    notifyListeners();
  }

  late String onDemandDefault;

  void setOnDemandDefault(String tab) {
    onDemandDefault = tab;
    _storage.setOnDemandDefault(onDemandIdOf(tab));
    notifyListeners();
  }

  static String onDemandIdOf(String tab) => switch (tab) {
        'TV Shows' => 'series',
        AppPreferences.favouritesTab => 'favourites',
        _ => 'movies',
      };

  static String _tabOfOnDemandId(String id) => switch (id) {
        'series' => 'TV Shows',
        'favourites' => AppPreferences.favouritesTab,
        _ => 'Movies',
      };

  static const mainTabIds = [
    'Home',
    'search',
    'multiview',
    'sports',
    'TV',
    'ondemand',
    'hub',
    'music',
    'recordings',
  ];

  static const defaultMoreTabs = ['recordings'];

  List<String> tabOrder = [
    for (final id in mainTabIds)
      if (!defaultMoreTabs.contains(id)) id
  ];

  List<String> moreTabs = [...defaultMoreTabs];

  bool get tabLayoutIsDefault =>
      _listEquals(tabOrder, _defaultTabs) &&
      _listEquals(moreTabs, defaultMoreTabs);

  static final _defaultTabs = [
    for (final id in mainTabIds)
      if (!defaultMoreTabs.contains(id)) id
  ];

  static bool _listEquals(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  String get tabLayoutJson => jsonEncode({'tabs': tabOrder, 'more': moreTabs});

  static (List<String>, List<String>) parseTabLayout(Object? raw) {
    Object? decoded = raw;
    if (raw is String) {
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        decoded = null;
      }
    }
    final map = decoded is Map ? decoded : const {};
    List<String> ids(Object? list) {
      final seen = <String>{};
      return [
        if (list is List)
          for (final id in list)
            if (mainTabIds.contains('$id') && seen.add('$id')) '$id'
      ];
    }

    final tabs = ids(map['tabs']);
    final more = [
      for (final id in ids(map['more']))
        if (!tabs.contains(id)) id
    ];

    for (final id in mainTabIds) {
      if (tabs.contains(id) || more.contains(id)) continue;
      (defaultMoreTabs.contains(id) ? more : tabs).add(id);
    }
    return (tabs, more);
  }

  void _readTabLayout() {
    final saved = _storage.getTabOrder();
    if (saved == null) {
      tabOrder = [..._defaultTabs];
      moreTabs = [...defaultMoreTabs];
      return;
    }
    final (tabs, more) = parseTabLayout(saved);
    tabOrder = tabs;
    moreTabs = more;
  }

  void setTabLayout(List<String> tabs, List<String> more) {
    final (cleanTabs, cleanMore) = parseTabLayout({'tabs': tabs, 'more': more});
    tabOrder = cleanTabs;
    moreTabs = cleanMore;
    _storage.setTabOrder(tabLayoutIsDefault ? null : tabLayoutJson);
    notifyListeners();
  }

  void resetTabLayout() => setTabLayout(_defaultTabs, defaultMoreTabs);

  List<String> get onDemandTabs => [
        'Movies',
        'TV Shows',
        AppPreferences.favouritesTab,
      ].where((t) => !isTabHidden(t)).toList();

  String? get onDemandOpens {
    final tabs = onDemandTabs;
    return tabs.contains(onDemandDefault) ? onDemandDefault : tabs.firstOrNull;
  }

  bool get minimalist => _storage.getMinimalist();

  bool get _onlyViewer => _storage.getViewerProfiles().length < 2;

  Future<void> setMinimalist(bool on) async {
    if (on == minimalist) return;
    if (on) {
      final device = _onlyViewer;
      await _storage.setMinimalistBefore(jsonEncode({
        'refinedFinish': refinedFinish,
        'guideViewMode': guideViewMode,
        'guideFullVideo': guideFullVideo,
        'guideCompact': guideCompact,
        if (device) 'keepGroupsOpen': keepGroupsOpen,
        'hideHome': hideHome,
        'hideProfiles': hideProfiles,
        'hideSportsTrak': hideSportsTrak,
        'sportsMode': _storage.getSportsMode(),
        'hideArchive': hideArchive,
        'hideMusic': hideMusic,
        if (device) 'launchWithProfiles': launchWithProfiles,
        if (device) 'startSection': _storage.getStartSection(),
      }));
      await _storage.setMinimalist(true);
      refinedFinish = false;
      await _storage.setRefinedFinish(false);
      guideViewMode = 'timeline';
      await _storage.setGuideViewMode('timeline');
      guideFullVideo = false;
      await _storage.setGuideFullVideo(false);
      guideCompact = true;
      await _storage.setGuideCompact(true);
      if (device) {
        keepGroupsOpen = false;
        await _storage.setKeepGroupsOpen(false);
      }
      hideHome = true;
      await _storage.setHideHome(true);
      await _storage.setHideProfiles(true);
      hideSportsTrak = true;
      await _storage.setHideSportsTrak(true);
      await _storage.setSportsMode(false);
      hideArchive = true;
      await _storage.setHideArchive(true);
      hideMusic = true;
      await _storage.setHideMusic(true);
      if (device) {
        await _storage.setLaunchWithProfiles(false);
        if (const {'home', 'hub', 'sports', 'music'}.contains(startSection)) {
          await _storage.setStartSection('tv');
        }
      }
      notifyListeners();
      return;
    }
    Map<String, dynamic> before = const {};
    try {
      final raw = _storage.getMinimalistBefore();
      if (raw != null) before = Map<String, dynamic>.from(jsonDecode(raw));
    } catch (_) {}
    T was<T>(String key, T fallback) =>
        before[key] is T ? before[key] as T : fallback;
    refinedFinish = was('refinedFinish', refinedFinish);
    await _storage.setRefinedFinish(refinedFinish);
    guideViewMode = was('guideViewMode', guideViewMode);
    await _storage.setGuideViewMode(guideViewMode);
    guideFullVideo = was('guideFullVideo', guideFullVideo);
    await _storage.setGuideFullVideo(guideFullVideo);
    guideCompact = was('guideCompact', guideCompact);
    await _storage.setGuideCompact(guideCompact);
    if (before.containsKey('keepGroupsOpen')) {
      keepGroupsOpen = was('keepGroupsOpen', keepGroupsOpen);
      await _storage.setKeepGroupsOpen(keepGroupsOpen);
    }
    hideHome = was('hideHome', false);
    await _storage.setHideHome(hideHome);
    await _storage.setHideProfiles(was('hideProfiles', false));
    hideSportsTrak = was('hideSportsTrak', false);
    await _storage.setHideSportsTrak(hideSportsTrak);
    await _storage.setSportsMode(!hideSportsTrak && was('sportsMode', false));
    hideArchive = was('hideArchive', false);
    await _storage.setHideArchive(hideArchive);
    hideMusic = was('hideMusic', false);
    await _storage.setHideMusic(hideMusic);
    if (before.containsKey('launchWithProfiles')) {
      await _storage.setLaunchWithProfiles(was('launchWithProfiles', false));
    }
    final start = before['startSection'];
    if (start is String) {
      await _storage.setStartSection(start);
    } else if (before.containsKey('startSection')) {
      await _storage.clearStartSection();
    }
    await _storage.setMinimalistBefore(null);
    await _storage.setMinimalist(false);
    notifyListeners();
  }
}
