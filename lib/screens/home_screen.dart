import '../widgets/baked_backdrop.dart';
import '../widgets/native_video_hole.dart';
import '../widgets/glass_menu.dart';
import '../widgets/tv_top_pill.dart';
import '../widgets/phone_pill_bar.dart';
import '../utils/hub_title_order.dart';
import '../utils/refined_finish.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show NoVideoControls, Video;
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/hub_collection.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/sports.dart';
import '../models/viewer_profile.dart';
import '../models/xtream_series.dart';
import '../services/app_preferences.dart';
import '../services/archive_service.dart';
import '../services/desktop_mini_player.dart';
import '../services/epg_service.dart';
import '../services/episode_alerts.dart';
import '../services/external_player.dart';
import '../services/home_rows.dart';
import '../services/home_wallpaper.dart';
import '../services/logo_colors.dart';
import '../services/multiview_sports.dart';
import '../services/playback_service.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playlist_manager.dart';
import '../widgets/play_on_tv_sheet.dart';
import '../services/recording_service.dart';
import '../services/remote_buttons.dart';
import '../services/startup_jobs.dart';
import '../services/storage_service.dart';
import '../services/tracker_sync.dart';
import '../services/viewer_profile_service.dart';
import '../utils/image_urls.dart';
import '../utils/time_format.dart';
import '../widgets/hd_network_image.dart';
import '../widgets/trimmed_logo.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/top_notice_overlay.dart';
import '../widgets/player_controls.dart' show VideoPlayerPane;
import '../widgets/tv_dialog_option.dart';
import '../widgets/video_tap_layer.dart';
import 'archive_detail_screen.dart';
import 'archive_playback.dart';
import 'external_player_open.dart';
import '../widgets/card_trailer.dart';
import '../widgets/hub_spotlight.dart';
import '../widgets/hub_row_label.dart';
import 'archive_catalog_screen.dart';
import 'hub_folder_screen.dart';
import 'desktop_player_screen.dart';
import 'movie_detail_screen.dart';
import 'player_screen.dart';
import 'series_detail_screen.dart';
import 'settings/profile_editor_screen.dart';
import 'settings/settings_menu_screen.dart';
import '../widgets/profile_card.dart';
import 'sports_screen.dart';
import '../services/vesper_ai/watch_list.dart';
import '../services/apple_tv_render_size.dart';
import '../utils/desktop_platform.dart';
import '../widgets/ink_layer.dart';
import '../widgets/desktop_video_status.dart';
import '../widgets/plane_video.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen(
      {super.key, this.embedded = false, this.phoneHeader, this.topPill});

  final bool embedded;

  final Widget? phoneHeader;

  final TopPillSpec? topPill;

  static final rootPill = ValueNotifier<TopPillSpec? Function()?>(null);

  static const miniPlayerMinWidth = 720.0;

  static bool showsMiniPlayer(BuildContext context) =>
      context.read<AppPreferences>().homeMiniPlayer &&
      MediaQuery.sizeOf(context).width >= miniPlayerMinWidth;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeItem {
  const _HomeItem({
    required this.key,
    required this.title,
    required this.open,
    this.subtitle,
    this.imageUrl,
    this.backdropUrl,
    this.description,
    this.progress,
    this.live = false,
    this.game,
    this.removeFromHistory,
    this.removeLabel = 'Remove from history',
    this.tag,
    this.tagHighlight = false,
    this.preview,
    this.logoUrl,
    this.programme,
    this.focusImageUrl,
    this.titleLogoUrl,
    this.expand,
    this.resume,
    this.done = false,
    this.toggleDone,
  });

  final String key;

  final bool done;
  final Future<void> Function()? toggleDone;

  final Channel? resume;

  final Future<void> Function(BuildContext context)? expand;

  final String? titleLogoUrl;

  final String? focusImageUrl;

  final Channel? preview;

  final String? logoUrl;
  final EpgProgram? programme;
  final String title;
  final String? subtitle;
  final String? imageUrl;
  final String? backdropUrl;
  final String? description;
  final double? progress;
  final bool live;
  final SportsGame? game;
  final Future<void> Function()? removeFromHistory;

  final String removeLabel;

  final String? tag;
  final bool tagHighlight;
  final Future<void> Function(BuildContext context) open;
}

enum _CardShape { poster, wide }

class _HomeRow {
  _HomeRow(this.kind, this.shape, this.items, {String? id, this.title})
      : id = id ?? kind.id;
  final HomeRowKind kind;
  final _CardShape shape;
  final List<_HomeItem> items;

  final String id;

  final String? title;
}

class _HomeScreenState extends State<HomeScreen> {
  static const _posterW = 100.0, _posterH = 150.0;
  static const _wideW = 176.0, _wideH = 99.0;
  static const _gap = 14.0;
  static const _sidePad = 40.0;

  static const _phonePad = 12.0;

  late HomeRows _rowsConfig;
  List<_HomeRow> _rows = const [];
  bool _loading = true;

  int _loadId = 0;

  bool _inProfiles = false;
  int _profileIndex = 0;
  int _row = 0;
  final Map<String, int> _cardIndex = {};
  _HomeItem? _focused;

  final _focusTick = ValueNotifier<int>(0);

  final _spotScope = FocusScopeNode(debugLabel: 'home-spotlight');
  final _spotPlay = FocusNode(debugLabel: 'home-spotlight-play');
  final _spotUp = ValueNotifier<bool>(true);
  List<ArchiveMeta> _spotItems = const [];
  bool _spotAsked = false;

  bool _switching = false;

  bool _userMoved = false;

  final _pageScroll = ScrollController();
  final Map<String, ScrollController> _rowScrolls = {};
  final Map<String, FocusNode> _nodes = {};
  final Map<String, GlobalKey> _rowKeys = {};
  final List<FocusNode> _profileNodes = [];
  final _addProfileNode = FocusNode(debugLabel: 'home add profile');

  final _settingsNode = FocusNode(debugLabel: 'home settings');
  bool _gearShown = false;
  final _emptyFocus = FocusNode(debugLabel: 'home empty');

  final _pillScope = FocusScopeNode(debugLabel: 'home-top-pill');
  bool _pillFocused = false;

  TopPillSpec? get _pill =>
      widget.topPill ??
      (widget.embedded ? null : HomeScreen.rootPill.value?.call());

  bool _focusPill() {
    if (_pill == null) return false;
    _pillScope.requestFocus();
    return true;
  }

  void _rootPillChanged() {
    if (!mounted || widget.topPill != null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _leavePill() => _focusProfiles();
  bool _profilesHidden = false;
  Timer? _hubProgressRefresh;

  Uint8List? _wallpaper;

  Future<void> _loadWallpaper() async {
    final viewer = context.read<ViewerProfileService>().active.id;
    final bytes = await HomeWallpaper.instance.load(viewer);
    if (mounted) setState(() => _wallpaper = bytes);
  }

  static const _miniDelay = Duration(milliseconds: 800);
  static const _miniHistoryAfter = Duration(seconds: 10);
  static final _navKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };
  DateTime _lastKeyAt = DateTime(0);
  DateTime _lastNavKeyAt = DateTime(0);
  Timer? _miniTimer;
  Timer? _miniHistory;

  static bool _miniOff = false;

  EpisodeAlerts? _episodeAlerts;
  bool? _continueApart;

  void _episodesChanged() {
    if (!mounted || _loading) return;
    final visible = _rowsConfig.visible;
    if (!visible.contains(HomeRowKind.continueWatching) &&
        !visible.contains(HomeRowKind.hubContinue)) {
      return;
    }
    final rows = <HomeRowKind, _HomeRow?>{
      for (final row in _rows) row.kind: row,
      ..._continueRows(),
    };
    _apply(_loadId, rows, focusFirst: false, done: true);
  }

  @override
  void initState() {
    super.initState();
    try {
      _episodeAlerts = context.read<EpisodeAlerts>()
        ..addListener(_episodesChanged);
    } on ProviderNotFoundException {
      _episodeAlerts = null;
    }

    TrackerSync.instance.pausedMoviesChanged.addListener(_episodesChanged);
    StartupJobs.settled.addListener(_launchSettled);
    _rowsConfig = HomeRows.load(context.read<StorageService>());
    HardwareKeyboard.instance.addHandler(_noteKey);
    RemoteButtons.instance.home = _onRemoteAction;
    _playback = context.read<PlaybackService>()..addListener(_historyChanged);
    _historyLoads = _playback.historyLoads;
    WatchList.instance.changes.addListener(_watchListChanged);
    HomeScreen.rootPill.addListener(_rootPillChanged);
    HomeWallpaper.instance.changes.addListener(_loadWallpaper);
    unawaited(_loadWallpaper());
    _hub = context.read<ArchiveService?>()?..addListener(_hubChanged);
    _hubSig = _homeCollectionsSig();
    unawaited(_load(focusFirst: true));

    if (_rowsConfig.visible.contains(HomeRowKind.hubContinue)) {
      unawaited(
          context.read<ArchiveService>().refreshHistoryDetails(onProgress: () {
        if (!mounted) return;
        final rows = <HomeRowKind, _HomeRow?>{
          for (final row in _rows) row.kind: row,
          ..._continueRows(),
        };
        _apply(_loadId, rows, focusFirst: false, done: !_loading);
      }));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    AppleTvRenderSize.markVideoRoute(ModalRoute.of(context));
    final prefs = context.watch<AppPreferences>();

    final apart = prefs.homeContinueApart;
    if (_continueApart != null && apart != _continueApart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _episodesChanged();
      });
    }
    _continueApart = apart;
    final hidden = prefs.hideProfiles;
    if (hidden != _profilesHidden) {
      _profilesHidden = hidden;
      if (_inProfiles || _rows.isEmpty) {
        _inProfiles = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusProfiles();
        });
      }
    }
  }

  @override
  void dispose() {
    _focusTick.dispose();
    _spotScope.dispose();
    _spotPlay.dispose();
    _spotUp.dispose();
    _pillScope.dispose();
    HomeScreen.rootPill.removeListener(_rootPillChanged);
    HardwareKeyboard.instance.removeHandler(_noteKey);
    if (RemoteButtons.instance.home == _onRemoteAction) {
      RemoteButtons.instance.home = null;
    }
    _playback.removeListener(_historyChanged);

    _miniTimer?.cancel();
    WatchList.instance.changes.removeListener(_watchListChanged);
    HomeWallpaper.instance.changes.removeListener(_loadWallpaper);
    _episodeAlerts?.removeListener(_episodesChanged);
    TrackerSync.instance.pausedMoviesChanged.removeListener(_episodesChanged);
    StartupJobs.settled.removeListener(_launchSettled);
    _gameRest?.cancel();
    _hub?.removeListener(_hubChanged);
    _hubProgressRefresh?.cancel();
    _pageScroll.dispose();
    for (final c in _rowScrolls.values) {
      c.dispose();
    }
    for (final n in _nodes.values) {
      n.dispose();
    }
    for (final n in _profileNodes) {
      n.dispose();
    }
    _addProfileNode.dispose();
    _settingsNode.dispose();
    _emptyFocus.dispose();
    super.dispose();
  }

  late final PlaybackService _playback;
  int _historyLoads = 0;

  void _historyChanged() {
    if (_playback.historyLoads == _historyLoads) return;
    _historyLoads = _playback.historyLoads;
    if (mounted) unawaited(_load(focusFirst: !_userMoved));
  }

  FocusNode _node(String rowId, int i) =>
      _nodes.putIfAbsent('$rowId#$i', () => FocusNode());

  ScrollController _rowScroll(String rowId) =>
      _rowScrolls.putIfAbsent(rowId, ScrollController.new);

  GlobalKey _rowKey(String rowId) => _rowKeys.putIfAbsent(rowId, GlobalKey.new);

  List<_HomeRow> _collectionRows() {
    final hub = context.read<ArchiveService?>();
    if (hub == null) return const [];
    return [
      for (final (c, folders) in hub.homeCollections())
        _HomeRow(
          HomeRowKind.collections,
          folders.first.shape == HubTileShape.landscape
              ? _CardShape.wide
              : _CardShape.poster,
          [
            for (final f in folders)
              _HomeItem(
                key: 'col:${c.id}:${f.id}',
                title: f.title,
                subtitle: c.label,
                description: tr('{n} catalogs', {'n': f.sources.length}),
                imageUrl: f.coverUrl,
                backdropUrl: f.backdropUrl,
                focusImageUrl: f.focusUrl,
                titleLogoUrl: f.logoUrl,
                open: (ctx) => Navigator.of(ctx).push(MaterialPageRoute(
                    builder: (_) =>
                        HubFolderScreen(folder: f, collection: c.label))),
                expand: (ctx) => Navigator.of(ctx).push(MaterialPageRoute(
                    builder: (_) => ArchiveCatalogScreen.folder(
                        folder: f, collection: c.label))),
              ),
          ],
          id: 'collection|${c.id}',
          title: c.label,
        ),
    ];
  }

  String _homeCollectionsSig() {
    final hub = context.read<ArchiveService?>();
    if (hub == null) return '';
    return [
      for (final (c, folders) in hub.homeCollections())
        '${c.id}:${folders.map((f) => f.id).join(',')}',

      for (final row in hub.homeRows())
        'h:${row.key}:${row.items.length}:${row.items.first.id}:'
            '${row.customTitle ?? ''}',
    ].join('|');
  }

  bool _hubOpened = false;

  List<_HomeRow> _hubHomeRows() {
    final hub = context.read<ArchiveService?>();
    if (hub == null) return const [];
    if (!_hubOpened && hub.homeRowKeys.isNotEmpty) {
      _hubOpened = true;
      unawaited(hub.open());
    }
    return [
      for (final row in hub.homeRows())
        _HomeRow(
          HomeRowKind.hubRows,
          _CardShape.poster,
          [
            for (var i = 0; i < row.items.length && i < _hubRowMax; i++)
              _hubItem(row, i),
          ],
          id: 'hub|${row.key}',
          title: hubRowLabel(row),
        ),
    ];
  }

  static const _hubRowMax = 30;

  _HomeItem _hubItem(ArchiveRow row, int i) {
    final meta = row.items[i];
    final source = row.sourceAt(i);
    return _HomeItem(
      key: 'hub:${row.key}:${meta.id}',
      title: meta.name,
      subtitle: meta.year,
      imageUrl: meta.posterUrl,
      backdropUrl: meta.backgroundUrl,
      titleLogoUrl: meta.logoUrl,
      description: meta.description,
      open: (ctx) async {
        if (meta.type == ArchiveType.series) {
          await openArchiveSeries(ctx, source, meta);
        } else {
          await Navigator.of(ctx).push(MaterialPageRoute(
              builder: (_) =>
                  ArchiveDetailScreen(source: source, preview: meta)));
        }
      },
    );
  }

  ArchiveService? _hub;
  String _hubSig = '';

  void _hubChanged() {
    if (!mounted || _loading) return;
    final sig = _homeCollectionsSig();
    if (sig == _hubSig) return;
    _hubSig = sig;
    unawaited(_load());
  }

  bool _gamesPending = false;

  _HomeRow? _lateGames;
  Future<void>? _gamesMatching;
  Timer? _gameRest;

  Future<void> _matchGames() =>
      _gamesMatching ??= _doMatchGames().whenComplete(() {
        _gamesMatching = null;
      });

  Future<void> _doMatchGames() async {
    if (!mounted || !_gamesPending) return;
    StartupJobs.sportsAsked = true;
    final _HomeRow? row;
    try {
      row = await _gamesRow(context.read<StorageService>(),
          context.read<PlaylistManager>(), context.read<EpgService>());
    } catch (e) {
      debugPrint('HomeScreen: game channels failed: $e');
      return;
    }
    if (!mounted || row == null) return;
    _gamesPending = false;
    _lateGames = row;
    final at = _rows.indexWhere((r) => r.kind == HomeRowKind.games);
    if (at < 0 || row.items.isEmpty) return;
    setState(() {
      _rows[at] = row!;
      if (_focused case final f? when f.game != null) {
        _focused = _gameItem(f.key) ?? f;
      }
    });
  }

  _HomeItem? _gameItem(String key) {
    for (final r in _rows) {
      if (r.kind != HomeRowKind.games) continue;
      for (final item in r.items) {
        if (item.key == key) return item;
      }
    }
    return null;
  }

  void _noteGameCard(_HomeItem item) {
    _gameRest?.cancel();
    if (!_gamesPending || item.game == null) return;
    final armedAt = DateTime.now();

    if (armedAt.difference(_lastNavKeyAt) > const Duration(milliseconds: 500)) {
      return;
    }
    _gameRest = Timer(const Duration(milliseconds: 600), () async {
      if (!mounted || _focused?.key != item.key) return;
      await _matchGames();

      if (!mounted || _inProfiles || _lastKeyAt.isAfter(armedAt)) return;
      final fresh = _gameItem(item.key);
      if (fresh != null && _focused?.key == item.key) {
        _scheduleMini(fresh, byKey: false);
      }
    });
  }

  void _launchSettled() {
    if (!StartupJobs.settled.value || !_gamesPending) return;
    unawaited(StartupJobs.run('homeGames', _matchGames));
  }

  Future<void> _load({bool focusFirst = false}) async {
    final id = ++_loadId;
    _lateGames = null;
    final storage = context.read<StorageService>();
    final playlist = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    final prefs = context.read<AppPreferences>();
    final visible = _rowsConfig.visible;

    final quick = <HomeRowKind, _HomeRow?>{
      ..._continueRows(),
      if (visible.contains(HomeRowKind.recentChannels))
        HomeRowKind.recentChannels: _recentRow(epg),
      if (visible.contains(HomeRowKind.watchList))
        HomeRowKind.watchList: _watchListRow(storage),
      if (visible.contains(HomeRowKind.favourites))
        HomeRowKind.favourites: _favouritesRow(epg, playlist, prefs),
    };
    _apply(id, quick, focusFirst: focusFirst, done: false);

    final slow = <HomeRowKind, _HomeRow?>{...quick};

    void arrived(HomeRowKind kind, _HomeRow? row) {
      slow[kind] = row;
      _apply(id, slow, focusFirst: focusFirst, done: false);
    }

    await Future.wait(<Future<void>>[

      if (visible.contains(HomeRowKind.favourites))
        playlist.ensureLiveChannelsLoaded().then((_) => arrived(
            HomeRowKind.favourites, _favouritesRow(epg, playlist, prefs))),
      if (visible.contains(HomeRowKind.games))
        () async {
          arrived(HomeRowKind.games,
              await _gamesRow(storage, playlist, epg, match: false));

          if (StartupJobs.launching && !StartupJobs.sportsAsked) {
            if (id == _loadId) _gamesPending = true;
            return;
          }
          final matched = await _gamesRow(storage, playlist, epg);
          if (id == _loadId) _gamesPending = false;
          arrived(HomeRowKind.games, matched);
        }(),
      if (visible.contains(HomeRowKind.newMovies))
        _newMoviesRow(playlist).then((r) => arrived(HomeRowKind.newMovies, r)),
      if (visible.contains(HomeRowKind.newShows))
        _newShowsRow(playlist).then((r) => arrived(HomeRowKind.newShows, r)),
    ].map((f) => f.catchError((Object e, StackTrace st) {

          final where = st.toString().split('\n').take(6).join(' | ');
          debugPrint('HomeScreen: row failed: $e [$where]');
          return null;
        })));
    _apply(id, slow, focusFirst: focusFirst, done: true);
  }

  void _apply(int id, Map<HomeRowKind, _HomeRow?> byKind,
      {required bool focusFirst, required bool done}) {
    if (!mounted || id != _loadId) return;
    final hadFocus = _rows.isNotEmpty;
    final previous =
        _rows.isEmpty ? null : _rows[_row.clamp(0, _rows.length - 1)].id;
    setState(() {
      _rows = [
        for (final k in _rowsConfig.visible)
          if (k == HomeRowKind.collections)
            ..._collectionRows()
          else if (k == HomeRowKind.hubRows)
            ..._hubHomeRows()
          else if ((k == HomeRowKind.games
                  ? _lateGames ?? byKind[k]
                  : byKind[k])
              case final r? when r.items.isNotEmpty)
            r,
      ];
      _loading = !done;

      final keep =
          previous == null ? -1 : _rows.indexWhere((r) => r.id == previous);
      _row = keep >= 0
          ? keep
          : _row.clamp(0, _rows.isEmpty ? 0 : _rows.length - 1);

      if (_focused?.key case final key?
          when key.startsWith('col:') || key.startsWith('hub:')) {
        final key = _focused!.key;
        if (!_rows.any((r) => r.items.any((it) => it.key == key))) {
          _focused = null;
        }
      }
      if (_focused == null && _rows.isNotEmpty) {
        _focused = _rows[_row].items.first;
      }
    });
    if (focusFirst && done && hadFocus && !_userMoved && _rows.isNotEmpty) {
      _row = 0;
      _focused = _rows.first.items.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _userMoved) return;

        _spotlightOn ? _focusSpotlight() : _focusCard(0, 0);
      });
    } else if (focusFirst && !hadFocus && _rows.isNotEmpty) {

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (!_inProfiles || !_userMoved)) {
          if (_spotlightOn && !_userMoved) {
            _focusSpotlight();
          } else {
            _focusCard(_row, _cardIndex[_rows[_row].id] ?? 0);
          }
        }
      });
    } else if (focusFirst && _rows.isEmpty && !_inProfiles) {

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _rows.isEmpty) _focusProfiles();
      });
    }
  }

  Map<HomeRowKind, _HomeRow?> _continueRows() {
    final visible = _rowsConfig.visible;
    final playlists = visible.contains(HomeRowKind.continueWatching);
    final hub = visible.contains(HomeRowKind.hubContinue);
    if (context.read<AppPreferences>().homeContinueApart) {
      return {
        HomeRowKind.continueWatching:
            playlists ? _continueRow(HomeRowKind.continueWatching) : null,
        HomeRowKind.hubContinue: hub
            ? _continueRow(HomeRowKind.hubContinue, playlists: false, hub: true)
            : null,
      };
    }
    final kind =
        playlists ? HomeRowKind.continueWatching : HomeRowKind.hubContinue;
    return {
      HomeRowKind.continueWatching: null,
      HomeRowKind.hubContinue: null,
      if (playlists || hub)
        kind: _continueRow(kind, playlists: playlists, hub: hub),
    };
  }

  _HomeRow? _continueRow(HomeRowKind kind,
      {bool playlists = true, bool hub = false}) {
    final playback = context.read<PlaybackService>();
    final storage = context.read<StorageService>();
    final archive = context.read<ArchiveService>();
    final items = <({num at, _HomeItem item})>[];
    final played = playback.recentlyPlayed;

    final alerts = _episodeAlerts;
    final notices = alerts?.notices ?? const <EpisodeNotice>[];
    final noticeAt = {
      for (final (i, n) in notices.indexed) n.showKey: i - notices.length
    };
    final now = DateTime.now();
    final tagged = <String>{};
    EpisodeNotice? noticeFor(String showKey) {
      final at = noticeAt[showKey];
      if (at == null || !tagged.add(showKey)) return null;
      return notices[at + notices.length];
    }

    String? airsFor(String showKey) {
      final next = alerts?.show(showKey)?.next;
      return next != null && next.upcoming(now)
          ? _airsIn(next.displayDate, now)
          : null;
    }

    final seenSeries = <String>{};
    for (var i = 0; playlists && i < played.length; i++) {
      final c = played[i];
      if (c.isLive ||
          c.playlistId == ArchiveService.playlistId ||
          storage.getLastPosition(c.id) <= 0) {
        continue;
      }
      final isEpisode = c.rawId.startsWith('xt_ep_');
      final finished = storage.isFullyWatched(c.id);

      if (finished && (!isEpisode || c.seriesId == null)) continue;
      if (isEpisode && c.seriesId != null) {
        if (!seenSeries.add('${c.playlistId}:${c.seriesId}')) continue;
        final after = finished ? playback.episodeAfter(c) : null;
        if (after != null && after.known && after.next == null) continue;
        final nextCode = after?.next == null
            ? null
            : RegExp(r'^S(\d+)\s*E(\d+)', caseSensitive: false)
                .firstMatch(after!.next!.name);
        final series = XtreamSeries(
          seriesId: c.seriesId!,
          playlistId: c.playlistId,
          name: c.seriesName ?? c.name,
          categoryId: '',
          coverUrl: c.seriesCoverUrl,
        );
        final showKey = FollowedShow.iptvKey(c.playlistId, c.seriesId!);
        final notice = noticeFor(showKey);
        items.add((
          at: notice != null ? noticeAt[showKey]! : i,
          item: _HomeItem(
            key: 'cw:${c.id}',
            removeFromHistory: () async {
              if (notice != null) await alerts?.dismiss(showKey);
              await playback.removeFromHistory(c);
            },
            title: c.seriesName ?? c.name,
            subtitle: notice != null
                ? _noticeLine(notice)
                : !finished
                    ? c.name
                    : nextCode != null
                        ? tr('Next: {p}', {
                            'p':
                                'S${int.parse(nextCode.group(1)!)} E${int.parse(nextCode.group(2)!)}'
                          })
                        : (c.seriesName ?? c.name),
            description: notice?.episodeTitle,
            tag: notice != null ? tr('NEW') : airsFor(showKey),
            tagHighlight: notice != null,
            imageUrl: c.backdropUrl ?? c.seriesCoverUrl ?? c.logoUrl,
            backdropUrl: c.backdropUrl,
            progress: finished ? null : storage.getWatchedFraction(c.id),

            resume: notice == null && !finished ? c : null,
            open: (ctx) => Navigator.of(ctx).push(MaterialPageRoute(
                builder: (_) => SeriesDetailScreen(series: series))),
          )
        ));
      } else if (!isEpisode) {
        items.add((
          at: i,
          item: _HomeItem(
            key: 'cw:${c.id}',
            removeFromHistory: () => playback.removeFromHistory(c),
            title: c.name,
            subtitle: tr('Movie'),
            imageUrl: c.backdropUrl ?? c.posterUrl ?? c.logoUrl,
            backdropUrl: c.backdropUrl,
            progress: storage.getWatchedFraction(c.id),
            resume: c,
            open: (ctx) => Navigator.of(ctx).push(MaterialPageRoute(
                builder: (_) => MovieDetailScreen(channel: c))),
          )
        ));
      }
    }

    if (playlists) {
      final paused =
          TrackerSync.instance.pausedMoviesFor(storage.getActiveViewerId());
      final playedAt =
          paused.isEmpty ? const <String, int>{} : storage.getPlayedAt();
      final here = {for (final c in played) c.id};
      for (final m in paused) {
        final c = m.channel;
        if (here.contains(c.id) || storage.isFullyWatched(c.id)) continue;
        final when = m.pausedAt.millisecondsSinceEpoch;

        num at = played.length;
        for (var i = 0; i < played.length; i++) {
          final t = playedAt[played[i].id];
          if (t != null && t < when) {
            at = i - 0.5;
            break;
          }
        }
        items.add((
          at: at,
          item: _HomeItem(
            key: 'cw:${c.id}',
            removeFromHistory: () =>
                TrackerSync.instance.hidePausedMovie(storage, c.id),
            title: c.name,
            subtitle: tr('Movie'),
            imageUrl: c.backdropUrl ?? c.posterUrl ?? c.logoUrl,
            backdropUrl: c.backdropUrl,
            progress: storage.getWatchedFraction(c.id) ?? m.progress,
            resume: c,
            open: (ctx) => Navigator.of(ctx).push(MaterialPageRoute(
                builder: (_) => MovieDetailScreen(channel: c))),
          )
        ));
      }
    }

    for (final entry in [
      if (hub) ...[
        ...archive.continueWatching(ArchiveType.movie),
        ...archive.continueWatching(ArchiveType.series),
      ],
    ]) {
      final source = entry.source, meta = entry.meta;

      final vod = 'arc_vod_${source.key}_${meta.id}';
      final ep = 'arc_ep_${source.key}_';
      final episodes = {
        for (final v in meta.videos) '$ep${v.id}',
        if (entry.episode case final ArchiveVideo v) '$ep${v.id}',
      };
      var at = played.indexWhere((c) =>
          c.rawId == vod ||
          episodes.contains(c.rawId) ||
          c.rawId.startsWith('$ep${meta.id}'));
      if (at < 0) at = played.length;
      final showKey = FollowedShow.hubKey(source.manifestUrl, meta.id);
      final series = meta.type == ArchiveType.series;
      final notice = series ? noticeFor(showKey) : null;
      final followed = notice == null ? null : alerts?.show(showKey);
      items.add((
        at: notice != null ? noticeAt[showKey]! : at,
        item: _HomeItem(
          key: 'hub:${source.key}:${meta.id}',
          removeFromHistory: () async {
            await alerts?.dismiss(showKey);
            await archive.removeFromHistory(source, meta);
          },
          title: meta.name,
          subtitle: notice != null
              ? _noticeLine(notice)
              : entry.episodeLabel.isNotEmpty
                  ? entry.episodeLabel
                  : source.name,
          tag: tr('NEW'),
          tagHighlight: notice != null,
          imageUrl: meta.backgroundUrl ?? meta.posterUrl,
          backdropUrl: meta.backgroundUrl,
          description: notice?.episodeTitle ?? meta.description,
          progress: entry.progress,

          open: followed != null
              ? (ctx) => _openFollowed(ctx, followed)
              : (ctx) => openArchiveContinuation(ctx, entry),
        )
      ));
    }

    for (final n in notices) {
      if (tagged.contains(n.showKey)) continue;
      final show = alerts?.show(n.showKey);
      if (show == null || (show.isMediaHub ? !hub : !playlists)) continue;
      items.add((
        at: noticeAt[n.showKey]!,
        item: _HomeItem(
          key: 'ne:${n.showKey}',
          title: n.title,
          subtitle: _noticeLine(n),
          description: n.episodeTitle,
          imageUrl: show.backdropUrl ?? show.posterUrl,
          backdropUrl: show.backdropUrl,
          tag: tr('NEW'),
          tagHighlight: true,
          removeLabel: 'Dismiss',
          removeFromHistory: () => alerts!.dismiss(n.showKey),
          open: (ctx) => _openFollowed(ctx, show),
        )
      ));
    }
    items.sort((a, b) => a.at.compareTo(b.at));
    return _HomeRow(
        kind, _CardShape.wide, [for (final e in items.take(20)) e.item]);
  }

  static String _noticeLine(EpisodeNotice n) => n.count > 1
      ? tr('{count} new episodes - {code} is available',
          {'count': '${n.count}', 'code': n.code})
      : tr('{code} is available', {'code': n.code});

  static String _airsIn(DateTime date, DateTime now) {
    final days = DateTime(date.year, date.month, date.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    if (days <= 0) return tr('Airs today');
    if (days == 1) return tr('Airs tomorrow');
    return tr('Airs in {count} days', {'count': '$days'});
  }

  Future<void> _openFollowed(BuildContext ctx, FollowedShow show) async {
    if (!show.isMediaHub) {
      final playlistId = show.playlistId, seriesId = show.seriesId;
      if (playlistId == null || seriesId == null) return;
      await Navigator.of(ctx).push(MaterialPageRoute(
          builder: (_) => SeriesDetailScreen(
              series: XtreamSeries(
                  seriesId: seriesId,
                  playlistId: playlistId,
                  name: show.title,
                  categoryId: show.categoryId ?? '',
                  coverUrl: show.posterUrl,
                  backdropUrl: show.backdropUrl,
                  tmdbId: show.tmdbId))));
      return;
    }
    final hub = ctx.read<ArchiveService>();
    ArchiveSource? source;
    for (final s in hub.sources) {
      if (s.manifestUrl == show.sourceUrl) source = s;
    }
    final meta = show.meta == null ? null : ArchiveMeta.fromJson(show.meta!);
    if (source == null || meta == null) {
      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
          content: Text(tr("This show's Media Hub source was removed."))));
      return;
    }
    await openArchiveSeries(ctx, source, meta);
  }

  Future<void> _openHubTitle(BuildContext ctx, HubTitle title) async {
    ArchiveSource? source;
    for (final s in ctx.read<ArchiveService>().enabledSources) {
      if (s.manifestUrl == title.sourceUrl) source = s;
    }
    if (source == null) {
      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
          content:
              Text(tr("This title's Media Hub source is not available."))));
      return;
    }
    if (title.meta.type == ArchiveType.series) {
      await openArchiveSeries(ctx, source, title.meta);
    } else {
      await Navigator.of(ctx).push(MaterialPageRoute(
          builder: (_) =>
              ArchiveDetailScreen(source: source!, preview: title.meta)));
    }
  }

  _HomeItem _channelItem(Channel c, EpgService epg, String prefix) {
    final now = epg.getCurrentProgram(c.epgId);
    return _HomeItem(
      key: '$prefix:${c.id}',
      removeFromHistory: prefix == 'rc'
          ? () => context.read<PlaybackService>().removeFromHistory(c)
          : null,
      title: c.name,
      subtitle: now?.title ?? c.group,
      imageUrl: c.logoUrl,
      logoUrl: c.logoUrl,
      programme: now,
      live: true,
      preview: c,
      open: (ctx) => _playChannel(ctx, c),
    );
  }

  void _watchListChanged() {
    if (mounted) unawaited(_load());
  }

  _HomeRow? _watchListRow(StorageService storage) {
    final list = WatchList.instance;
    return _HomeRow(HomeRowKind.watchList, _CardShape.poster, [
      for (final i in list.load(storage).take(40))
        _HomeItem(
          key: 'wl:${i.id}',
          title: i.title,
          subtitle: i.note,
          imageUrl: i.posterUrl,
          backdropUrl: i.backdropUrl,
          removeFromHistory: () => list.remove(storage, i.id),
          removeLabel: 'Remove from watch list',
          done: i.isDone,
          toggleDone: () => list.setDone(storage, i.id, !i.isDone),

          tag: i.isDone ? null : i.hub?.meta.releaseTag?.label,
          tagHighlight: i.hub?.meta.releaseTag == HubReleaseTag.isNew,
          preview: (i.channel?.isLive ?? false) ? i.channel : null,
          open: (ctx) {
            if (i.hub case final h?) return _openHubTitle(ctx, h);
            if (i.series case final s?) {
              return Navigator.of(ctx).push(MaterialPageRoute(
                  builder: (_) => SeriesDetailScreen(series: s)));
            }
            final c = i.channel!;
            if (c.isLive) return _playChannel(ctx, c);
            return Navigator.of(ctx).push(MaterialPageRoute(
                builder: (_) => MovieDetailScreen(channel: c)));
          },
        ),
    ]);
  }

  _HomeRow? _recentRow(EpgService epg) {
    final seen = <String>{};
    final live = [
      for (final c in context.read<PlaybackService>().recentlyPlayed)
        if (c.isLive && seen.add(c.id)) c,
    ];
    return _HomeRow(HomeRowKind.recentChannels, _CardShape.wide,
        [for (final c in live.take(20)) _channelItem(c, epg, 'rc')]);
  }

  _HomeRow? _favouritesRow(
      EpgService epg, PlaylistManager playlist, AppPreferences prefs) {
    final channels = playlist.orderedFavoriteLiveChannels(
        mixPlaylists: prefs.mixFavoritePlaylists);
    return _HomeRow(HomeRowKind.favourites, _CardShape.wide,
        [for (final c in channels.take(30)) _channelItem(c, epg, 'fav')]);
  }

  Future<_HomeRow?> _gamesRow(
      StorageService storage, PlaylistManager playlist, EpgService epg,
      {bool match = true}) async {
    final games = await MultiviewSports.todaysGames(
        storage: storage, playlist: playlist, epg: epg, match: match);
    final hideScores = storage.getSportsHideScores();
    return _HomeRow(HomeRowKind.games, _CardShape.wide, [
      for (final g in games.take(20))
        _HomeItem(
          key: 'game:${g.game.id}',
          title: g.game.title,
          subtitle: g.matches.isEmpty
              ? g.game.league.name
              : '${g.game.league.name} · ${g.matches.first.channel.name}',
          live: g.game.state == GameState.live,
          game: g.game,

          preview: g.matches.isEmpty || g.game.state != GameState.live
              ? null
              : g.matches.first.channel,
          description: hideScores ? null : _scoreLine(g.game),
          open: (ctx) async {
            if (g.matches.isEmpty) {
              await Navigator.of(ctx).push(
                  MaterialPageRoute(builder: (_) => const SportsScreen()));
            } else {
              await MultiviewSports.rememberPick(
                  storage, g.game, g.matches.first.channel);
              if (ctx.mounted) await _playChannel(ctx, g.matches.first.channel);
            }
          },
        ),
    ]);
  }

  Future<_HomeRow?> _newMoviesRow(PlaylistManager playlist) async {
    final movies = await playlist.whatsNewVod(limit: 20);
    return _HomeRow(HomeRowKind.newMovies, _CardShape.poster, [
      for (final c in movies)
        _HomeItem(
          key: 'nm:${c.id}',
          title: c.name,
          subtitle: c.rating,
          imageUrl: c.posterUrl ?? c.logoUrl,
          backdropUrl: c.anyBackdropUrl,
          open: (ctx) => Navigator.of(ctx).push(
              MaterialPageRoute(builder: (_) => MovieDetailScreen(channel: c))),
        ),
    ]);
  }

  Future<_HomeRow?> _newShowsRow(PlaylistManager playlist) async {
    final shows = await playlist.whatsNewSeries(limit: 20);
    return _HomeRow(HomeRowKind.newShows, _CardShape.poster, [
      for (final s in shows)
        _HomeItem(
          key: 'ns:${s.id}',
          title: s.name,
          subtitle: s.rating,
          imageUrl: s.posterUrl ?? s.coverUrl,
          backdropUrl: s.anyBackdropUrl,
          open: (ctx) => Navigator.of(ctx).push(
              MaterialPageRoute(builder: (_) => SeriesDetailScreen(series: s))),
        ),
    ]);
  }

  static String? _scoreLine(SportsGame g) {
    if (g.state == GameState.pre) return null;
    final a = g.first.score, b = g.second.score;
    if (a == null || b == null) return null;
    return '${g.first.abbreviation} $a – $b ${g.second.abbreviation}';
  }

  static Future<void> _playChannel(BuildContext context, Channel c) async {
    if (usesMediaKit) {
      final mini = DesktopMiniPlayer.instance;
      final session = mini.channel.value?.id == c.id ? mini.take() : null;
      if (session == null) mini.clear();
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DesktopPlayerScreen(
              channel: c,
              existingPlayer: session?.$1,
              existingController: session?.$2)));
      return;
    }
    final playback = context.read<PlaybackService>();

    if (await ExternalPlayer.instance.handOff(c)) return;

    if (playback.currentChannel?.id == c.id) {
      unawaited(playback.recordWatched(c));
    }

    await playback.play(c);
    if (!context.mounted) return;

    await Navigator.of(context)
        .push(PlayerGlideRoute.open(playback, (_) => PlayerScreen(channel: c)));
  }

  bool _noteKey(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    final now = DateTime.now();
    _lastKeyAt = now;
    if (_navKeys.contains(event.logicalKey)) _lastNavKeyAt = now;

    if (event is KeyDownEvent &&
        (_navKeys.contains(event.logicalKey) ||
            event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter) &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        !_focusOnHome()) {
      _restoreFocus();
      return true;
    }
    return false;
  }

  void _syncFromFocus() {
    for (final e in _nodes.entries) {
      if (!e.value.hasPrimaryFocus) continue;
      final hash = e.key.lastIndexOf('#');
      final id = e.key.substring(0, hash);
      final i = int.tryParse(e.key.substring(hash + 1));
      final r = _rows.indexWhere((x) => x.id == id);
      if (r >= 0 && i != null) {
        _row = r;
        _cardIndex[id] = i;
        if (_inProfiles) setState(() => _inProfiles = false);
      }
      return;
    }
  }

  bool _focusOnHome() {
    final f = FocusManager.instance.primaryFocus;
    if (f == null || f is FocusScopeNode || f == _emptyFocus) {
      return f == _emptyFocus && _rows.isEmpty;
    }
    final ctx = f.context;
    return ctx != null &&
        ctx.mounted &&
        ctx.findAncestorStateOfType<_HomeScreenState>() == this;
  }

  void _restoreFocus() {
    if (!mounted) return;
    if (_inProfiles || _rows.isEmpty) {
      _focusProfiles(_inProfiles ? _profileIndex : null);
    } else {
      final r = _row.clamp(0, _rows.length - 1);
      _focusCard(r, _cardIndex[_rows[r].id] ?? 0);
    }
  }

  void _refocusAfterReturn() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!_focusOnHome()) _restoreFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _scheduleMini(_HomeItem item, {bool byKey = true}) {
    _miniTimer?.cancel();
    _miniTimer = null;
    final channel = item.preview;
    if (channel == null ||
        !HomeScreen.showsMiniPlayer(context) ||
        !context.read<AppPreferences>().guideFocusPreview) {
      return;
    }
    final armedAt = DateTime.now();
    if (byKey &&
        armedAt.difference(_lastNavKeyAt) > const Duration(milliseconds: 500)) {
      return;
    }
    _miniTimer = Timer(_miniDelay, () {
      _miniTimer = null;

      if (_lastKeyAt.isAfter(armedAt)) return;
      if (!mounted || _inProfiles || _focused?.key != item.key) return;
      if (_miniOff) {
        if (_miniChannelId() == null) return;
        _miniOff = false;
      }
      unawaited(_miniPlay(channel));
    });
  }

  Future<bool> _miniPlay(Channel channel) async {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    final playback = context.read<PlaybackService>();
    if (usesMediaKitTarget) {
      final mini = DesktopMiniPlayer.instance;
      if (mini.channel.value?.id == channel.id) return true;
      mini.play(channel);
      unawaited(context.read<StorageService>().setLastChannelId(channel.id));
      _recordAfterWatching(playback, channel,
          () => DesktopMiniPlayer.instance.channel.value?.id == channel.id);
      return true;
    }
    if (playback.liveChannel?.id == channel.id) return true;

    final profiles = context.read<PlaylistManager>().profiles;
    if (RecordingService.instance.conflictFor(channel, profiles) != null) {
      return false;
    }
    _recordAfterWatching(
        playback, channel, () => playback.currentChannel?.id == channel.id);
    await playback.play(channel, recordHistory: false);
    return true;
  }

  void _recordAfterWatching(
      PlaybackService playback, Channel channel, bool Function() stillPlaying) {
    _miniHistory?.cancel();
    _miniHistory = Timer(_miniHistoryAfter, () {
      _miniHistory = null;
      if (stillPlaying()) unawaited(playback.recordWatched(channel));
    });
  }

  static final _playKeys = {
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaStop,
  };

  void _onPlayKey(LogicalKeyboardKey key) {
    _miniTimer?.cancel();
    _miniTimer = null;
    final card = _inProfiles ? null : _focused?.preview;
    final playing = _miniChannelId();
    if (key != LogicalKeyboardKey.mediaStop &&
        card != null &&
        playing == null) {
      debugPrint('HomeMini: Play/Pause plays ${card.name}');
      _miniOff = false;
      unawaited(_miniPlay(card));
    } else {
      debugPrint('HomeMini: Play/Pause turns the mini player off '
          '(${playing == null ? 'nothing playing' : 'was playing'}, '
          '${card == null ? 'not on a live card' : 'on ${card.name}'})');
      unawaited(_stopMini());
    }
  }

  bool _onRemoteAction(String action) {
    if (!mounted || !HomeScreen.showsMiniPlayer(context)) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    _onPlayKey(action == 'stop'
        ? LogicalKeyboardKey.mediaStop
        : LogicalKeyboardKey.mediaPlayPause);
    return true;
  }

  String? _miniChannelId() {
    if (usesMediaKitTarget) return DesktopMiniPlayer.instance.channel.value?.id;
    final playback = context.read<PlaybackService>();
    final channel = playback.currentChannel;
    if (channel == null || (!channel.isLive && playback.catchup == null)) {
      return null;
    }
    return playback.liveChannel?.id;
  }

  void _setPhoneMini(bool on) {
    if (on) {
      _miniOff = false;
    } else {
      unawaited(_stopMini());
    }
    context.read<AppPreferences>().setHomeMiniPlayer(on);
  }

  Future<void> _stopMini() async {
    _miniOff = true;
    _miniHistory?.cancel();
    _miniHistory = null;
    if (_miniChannelId() == null) return;
    if (usesMediaKitTarget) {
      DesktopMiniPlayer.instance.clear();
      return;
    }
    final playback = context.read<PlaybackService>();
    if (playback.isFullscreenActive) return;
    await playback.stop();
  }

  Future<void> _parkMini() async {
    if (usesMediaKitTarget) return;
    final playback = context.read<PlaybackService>();
    final channel = playback.currentChannel;
    final resumeTo = playback.catchup?.live ?? channel;
    if (channel == null ||
        playback.isFullscreenActive ||
        (!channel.isLive && playback.catchup == null)) {
      return;
    }
    await playback.stop();
    playback.setPendingResumeChannel(resumeTo);
  }

  Future<void> _open(_HomeItem item) async {
    _miniTimer?.cancel();
    if (item.game != null && _gamesPending) {

      final pressedAt = DateTime.now();
      final looking = tr('Looking for the channel…');
      TopNotice.show(looking, duration: const Duration(seconds: 60));
      await _matchGames();
      TopNotice.hide(looking);

      if (!mounted ||
          _lastKeyAt.isAfter(pressedAt) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      item = _gameItem(item.key) ?? item;
    }

    final channel = item.preview;
    if (channel != null &&
        HomeScreen.showsMiniPlayer(context) &&
        _miniChannelId() != channel.id) {
      _miniOff = false;

      if (await _miniPlay(channel)) return;
      if (!mounted) return;
    }
    if (item.preview == null && item.game == null) await _parkMini();
    if (!mounted) return;
    await item.open(context);

    if (mounted) {
      _refocusAfterReturn();
      unawaited(_load().then((_) {
        if (mounted) _refocusAfterReturn();
      }));
      _hubProgressRefresh?.cancel();
      _hubProgressRefresh = Timer(const Duration(milliseconds: 600), () {
        if (mounted) unawaited(_load());
      });
    }
  }

  double _extent(_CardShape s) =>
      (s == _CardShape.poster ? _posterW : _wideW) + _gap;

  void _focusCard(int r, int i) {
    if (_rows.isEmpty) return;
    _spotUp.value = false;
    r = r.clamp(0, _rows.length - 1);
    final row = _rows[r];
    i = i.clamp(0, row.items.length - 1);
    _row = r;

    if (_inProfiles) setState(() => _inProfiles = false);
    final c = _rowScrolls[row.id];
    if (c != null && c.hasClients) {
      final pos = c.position;
      final ext = _extent(row.shape);
      final start = i * ext;
      double? to;
      if (start - ext < pos.pixels) {
        to = start - ext;
      } else if (start + 2 * ext > pos.pixels + pos.viewportDimension) {
        to = start + 2 * ext - pos.viewportDimension;
      }
      if (to != null) c.jumpTo(to.clamp(0.0, pos.maxScrollExtent));
    }
    final ctx = _rowKey(row.id).currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: 0.0, duration: Duration.zero);
    }
    _focusWhenBuilt(_node(row.id, i));
  }

  void _focusWhenBuilt(FocusNode node, [int framesLeft = 4]) {
    if (node.context != null) {
      node.requestFocus();
    } else if (framesLeft > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusWhenBuilt(node, framesLeft - 1);
      });
    }
  }

  bool get _spotlightOn =>
      context.read<AppPreferences>().homeWhatsNew &&
      _spotItems.isNotEmpty &&
      _hub?.whatsNewSource != null &&
      _miniChannelId() == null;

  Widget _phoneSpotlight(double width, double pad) => Padding(
        padding: EdgeInsets.fromLTRB(pad, 4, pad, 12),
        child: FocusScope(
          node: _spotScope,
          child: HubSpotlight(
            items: _spotItems,
            height: ((width - 2 * pad) * 0.8).clamp(240.0, 340.0),
            compact: true,
            playFocusNode: _spotPlay,
            onOpen: _openSpotlight,
            onPlay: _playSpotlight,
            findTrailer:
                CardTrailer.canFindForSlides ? _spotlightTrailer : null,
            trailerFor: CardTrailer.slideCanHave,
          ),
        ),
      );

  void _loadSpotlight() {
    final hub = _hub;
    if (_spotAsked ||
        hub == null ||
        !context.read<AppPreferences>().homeWhatsNew ||
        hub.whatsNewSource == null) {
      return;
    }
    _spotAsked = true;
    () async {
      final movies = await hub.whatsNew(ArchiveType.movie);
      final shows = await hub.whatsNew(ArchiveType.series);
      final mixed = <ArchiveMeta>[];
      for (var i = 0;
          i < math.max(movies.length, shows.length) &&
              mixed.length < HubSpotlight.maxSlides;
          i++) {
        if (i < movies.length) mixed.add(movies[i]);
        if (i < shows.length && mixed.length < HubSpotlight.maxSlides) {
          mixed.add(shows[i]);
        }
      }
      if (!mounted || mixed.isEmpty) return;
      setState(() => _spotItems = mixed);

      if (!_userMoved && !_inProfiles && _spotlightOn) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_userMoved) _focusSpotlight();
        });
      }
    }();
  }

  void _focusSpotlight() {
    _spotUp.value = true;

    setState(() => _inProfiles = false);
    if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
    _focusWhenBuilt(_spotPlay);
  }

  Future<Uri?> _spotlightTrailer(ArchiveMeta meta) async {
    final source = _hub?.whatsNewSource;
    if (source == null) return null;
    return CardTrailer.findForSlide(context, meta, source);
  }

  Future<void> _openSpotlight(ArchiveMeta meta) async {
    final source = _hub?.whatsNewSource;
    if (source == null) return;
    if (meta.type == ArchiveType.series) {
      await openArchiveSeries(context, source, meta);
    } else {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ArchiveDetailScreen(source: source, preview: meta)));
    }
  }

  void _playSpotlight(ArchiveMeta meta) {
    final source = _hub?.whatsNewSource;
    if (source == null) return;
    if (meta.type == ArchiveType.series) {
      unawaited(_openSpotlight(meta));
    } else {
      unawaited(playArchiveTitle(context, source: source, meta: meta));
    }
  }

  void _focusProfiles([int? index]) {
    if (context.read<AppPreferences>().hideProfiles) {
      if (_inProfiles) setState(() => _inProfiles = false);
      if (_rows.isEmpty) {
        _emptyFocus.requestFocus();
      } else {
        _focusCard(0, _cardIndex[_rows.first.id] ?? 0);
      }
      return;
    }
    final count = context.read<ViewerProfileService>().profiles.length;

    _profileIndex =
        (index ?? _activeProfileIndex()).clamp(_gearShown ? -1 : 0, count);
    setState(() => _inProfiles = true);
    if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
    _focusWhenBuilt(_profileIndex < 0
        ? _settingsNode
        : _profileIndex == count
            ? _addProfileNode
            : _profileNode(_profileIndex));
  }

  int _activeProfileIndex() {
    final viewers = context.read<ViewerProfileService>();
    final i = viewers.profiles.indexWhere((p) => p.id == viewers.active.id);
    return i < 0 ? 0 : i;
  }

  FocusNode _profileNode(int i) {
    while (_profileNodes.length <= i) {
      _profileNodes.add(FocusNode(debugLabel: 'home profile $i'));
    }
    return _profileNodes[i];
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }

    if (_playKeys.contains(key) &&
        (_spotScope.hasFocus || _pillScope.hasFocus)) {
      if (event is KeyDownEvent &&
          _spotScope.hasFocus &&
          (key == LogicalKeyboardKey.mediaPlayPause ||
              key == LogicalKeyboardKey.mediaPlay)) {
        final button = FocusManager.instance.primaryFocus?.context;
        debugPrint('HomeMini: Play/Pause on the slideshow presses its '
            'focused button');
        if (button != null) Actions.maybeInvoke(button, const ActivateIntent());
      }
      return KeyEventResult.handled;
    }
    if (_playKeys.contains(key) && HomeScreen.showsMiniPlayer(context)) {
      if (event is KeyDownEvent) _onPlayKey(key);
      return KeyEventResult.handled;
    }

    if ((key == LogicalKeyboardKey.mediaPlayPause ||
            key == LogicalKeyboardKey.mediaPlay) &&
        !_inProfiles &&
        _focused != null) {
      if (event is KeyDownEvent) {
        final item = _focused!;
        debugPrint('HomeMini: Play/Pause opens ${item.title} '
            '(no mini player on Home)');
        unawaited(_open(item));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _userMoved = true;
    }
    if (_spotScope.hasFocus) {

      if (key == LogicalKeyboardKey.arrowLeft && _spotPlay.hasFocus) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_inProfiles) {
      final count = context.read<ViewerProfileService>().profiles.length;
      if (key == LogicalKeyboardKey.arrowRight) {
        if (_profileIndex < count) _focusProfiles(_profileIndex + 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {

        if (_profileIndex > 0 || (_profileIndex == 0 && _gearShown)) {
          _focusProfiles(_profileIndex - 1);
        } else {
          Navigator.of(context).maybePop();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (_spotlightOn) {
          _focusSpotlight();
        } else if (_rows.isNotEmpty) {
          _focusCard(0, _cardIndex[_rows.first.id] ?? 0);
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _focusPill();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_rows.isEmpty) {
      if (key == LogicalKeyboardKey.arrowUp) _focusPill();
      if (key == LogicalKeyboardKey.arrowLeft) Navigator.of(context).maybePop();
      if ([
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown
      ].contains(key)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    _syncFromFocus();
    final row = _rows[_row.clamp(0, _rows.length - 1)];
    final i = _cardIndex[row.id] ?? 0;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_row < _rows.length - 1) {
        _focusCard(_row + 1, _cardIndex[_rows[_row + 1].id] ?? 0);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (_row > 0) {
        _focusCard(_row - 1, _cardIndex[_rows[_row - 1].id] ?? 0);
      } else if (_spotlightOn) {
        _focusSpotlight();
      } else if (!(context.read<AppPreferences>().hideProfiles &&
          _focusPill())) {
        _focusProfiles();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (i < row.items.length - 1) _focusCard(_row, i + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {

      if (i > 0) _focusCard(_row, i - 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onProfileFocus(int i) {
    if (!_inProfiles || _profileIndex != i) {
      setState(() {
        _inProfiles = true;
        _profileIndex = i;
      });
    }
  }

  Future<void> _switchProfile(ViewerProfile p) async {
    final viewers = context.read<ViewerProfileService>();
    if (p.id == viewers.active.id) {
      if (_rows.isNotEmpty) _focusCard(0, 0);
      return;
    }
    setState(() => _switching = true);
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    final switched = await viewers.switchTo(context, p.id);
    if (!mounted) return;
    if (switched) {
      _rowsConfig = HomeRows.load(context.read<StorageService>());
      _cardIndex.clear();
      _focused = null;
      _row = 0;
      _rows = const [];
      _loading = true;
      for (final c in _rowScrolls.values) {
        if (c.hasClients) c.jumpTo(0);
      }
      unawaited(_loadWallpaper());
      unawaited(_load());
    }
    setState(() => _switching = false);
    _focusProfiles();
  }

  Future<void> _manageProfiles() async {
    final viewers = context.read<ViewerProfileService>();
    if (!await viewers.requireUnlock(context) || !mounted) return;
    final id = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const AddProfileScreen()));
    if (mounted) {
      final index = viewers.profiles.indexWhere((p) => p.id == id);
      _focusProfiles(index < 0 ? null : index);
    }
  }

  Future<void> _editProfile(ViewerProfile profile) async {
    await openProfileEditor(context, profile.id);
    if (mounted) _focusProfiles();
  }

  Future<void> _openSettings() async {
    final viewers = context.read<ViewerProfileService>();
    if (!await viewers.requireUnlock(context) || !mounted) return;
    await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SettingsMenuScreen()));
    if (mounted) _focusProfiles(-1);
  }

  Future<void> _rowMenu(HomeRowKind kind,
      [_HomeItem? item, _HomeRow? homeRow]) async {
    final storage = context.read<StorageService>();
    final viewer = storage.getActiveViewerId();
    final shown = _rowsConfig.visible;
    final i = shown.indexOf(kind);

    final stopMini =
        HomeScreen.showsMiniPlayer(context) && _miniChannelId() != null;
    final onHomeRow = homeRow != null &&
        (kind == HomeRowKind.collections || kind == HomeRowKind.hubRows);
    final firstFree = !stopMini &&
        item?.removeFromHistory == null &&
        item?.toggleDone == null &&
        item?.expand == null &&
        !onHomeRow;

    final channel = item?.game == null ? (item?.resume ?? item?.preview) : null;

    final tvItem = channel == null
        ? null
        : PlayOnTvItems.channel(context.read<PlaylistManager>(), channel);
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(homeRow?.title ?? tr(kind.title)),
        children: [
          if (item?.expand != null)
            TvDialogOption(
              autofocus: !stopMini,
              onPressed: () => Navigator.of(context).pop('expand'),
              child: Text(tr('Expand collection')),
            ),
          if (onHomeRow)
            TvDialogOption(
              autofocus: !stopMini && item?.expand == null,
              onPressed: () => Navigator.of(context).pop('unhome'),
              child: Text(tr('Remove from Home')),
            ),
          if (stopMini)
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('stopmini'),
              child: Text(tr('Stop mini player')),
            ),

          if (item?.toggleDone != null)
            TvDialogOption(
              autofocus: !stopMini,
              onPressed: () => Navigator.of(context).pop('done'),
              child: Text(
                  item!.done ? tr('Mark as not done') : tr('Mark as done')),
            ),
          if (item?.removeFromHistory != null)
            TvDialogOption(
              autofocus: !stopMini && item?.toggleDone == null,
              onPressed: () => Navigator.of(context).pop('remove'),
              child: Text(tr(item!.removeLabel)),
            ),
          if (playOnTvOption(context, tvItem, 'tv') case final option?) option,
          if (externalPlayerOption(context, channel, 'external')
              case final option?)
            option,
          if (i > 0)
            TvDialogOption(
              autofocus: firstFree,
              onPressed: () => Navigator.of(context).pop('up'),
              child: Text(tr('Move row up')),
            ),
          if (i < shown.length - 1)
            TvDialogOption(
              autofocus: i == 0 && firstFree,
              onPressed: () => Navigator.of(context).pop('down'),
              child: Text(tr('Move row down')),
            ),
          TvDialogOption(
            autofocus: shown.length == 1 && firstFree,
            onPressed: () => Navigator.of(context).pop('hide'),
            child: Text(tr('Hide this row')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('edit'),
            child: Text(tr('Edit Home rows…')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || storage.getActiveViewerId() != viewer) {
      return;
    }
    if (choice == 'stopmini') {
      _miniTimer?.cancel();
      await _stopMini();
      return;
    }
    if (choice == 'external' && channel != null) {
      _miniTimer?.cancel();
      await openInExternalPlayer(context, channel);
      return;
    }
    if (choice == 'tv' && tvItem != null && channel != null) {

      final at = channel.isLive ? 0 : storage.getLastPosition(channel.id);
      await showPlayOnTvSheet(context, tvItem, positionMs: at > 0 ? at : null);
      return;
    }
    if (choice == 'expand') {

      await _parkMini();
      if (!mounted) return;
      await item?.expand?.call(context);

      if (mounted) _refocusAfterReturn();
      return;
    }
    if (choice == 'unhome') {
      final id = homeRow?.id ?? '';
      final hub = context.read<ArchiveService>();
      if (id.startsWith('collection|')) {
        await hub.setCollectionOnHome(
            id.substring('collection|'.length), false);
      } else if (id.startsWith('hub|')) {
        await hub.setRowOnHome(id.substring('hub|'.length), false);
      }
      if (!mounted) return;
      _focused = null;
      await _load();
      if (mounted && _rows.isNotEmpty) _focusCard(0, 0);
      return;
    }
    if (choice == 'remove' || choice == 'done') {

      await (choice == 'done' ? item?.toggleDone : item?.removeFromHistory)
          ?.call();
      if (!mounted || storage.getActiveViewerId() != viewer) return;
      _focused = null;

      unawaited(_load());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || storage.getActiveViewerId() != viewer) return;
        if (_rows.isEmpty) {
          _focusProfiles();
        } else {
          final id = homeRow?.id ?? kind.id;
          final row = _rows.indexWhere((r) => r.id == id);
          _focusCard(row < 0 ? 0 : row, _cardIndex[id] ?? 0);
        }
      });
      return;
    }
    switch (choice) {
      case 'up' || 'down':
        _rowsConfig.move(kind, choice == 'up' ? -1 : 1);
      case 'hide':
        _rowsConfig.setHidden(kind, true);

        if (!context.read<AppPreferences>().homeContinueApart &&
            (kind == HomeRowKind.continueWatching ||
                kind == HomeRowKind.hubContinue)) {
          _rowsConfig
            ..setHidden(HomeRowKind.continueWatching, true)
            ..setHidden(HomeRowKind.hubContinue, true);
        }
      case 'edit':
        await _editRows();
        return;
    }
    await _saveRows(keep: choice == 'hide' ? null : kind);
  }

  Future<void> _editRows() async {
    await showGlassMenu<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => GlassMenuDialog(
          title: Text(tr('Home rows')),
          children: [
            for (final (n, k) in _rowsConfig.order.indexed)
              TvDialogOption(
                autofocus: n == 0,
                onPressed: () => setDialog(() =>
                    _rowsConfig.setHidden(k, !_rowsConfig.hidden.contains(k))),
                child: Row(children: [
                  Icon(
                      _rowsConfig.hidden.contains(k)
                          ? Icons.check_box_outline_blank
                          : Icons.check_box,
                      size: 20),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tr(k.title))),
                ]),
              ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Done')),
            ),
          ],
        ),
      ),
    );
    if (mounted) await _saveRows();
  }

  Future<void> _saveRows({HomeRowKind? keep}) async {
    await _rowsConfig.save(context.read<StorageService>());
    if (!mounted) return;
    await _load();
    if (!mounted || _rows.isEmpty) return;
    final r = keep == null ? 0 : _rows.indexWhere((x) => x.kind == keep);
    _focusCard(r < 0 ? 0 : r,
        keep == null || r < 0 ? 0 : (_cardIndex[_rows[r].id] ?? 0));
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences>();
    final hideProfiles = prefs.hideProfiles;
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);

    final heroHeight = (size.height * 0.34).clamp(150.0, 380.0);

    final portraitPhone = size.width < 600 && size.height > size.width;

    final phone = portraitPhone ||
        (!prefs.isTelevision && !isDesktopTarget && size.shortestSide < 500);
    final pad = phone ? _phonePad : _sidePad;
    final phoneMini =
        phone && !portraitPhone && size.width >= HomeScreen.miniPlayerMinWidth
            ? _PhoneMini(on: prefs.homeMiniPlayer, onChanged: _setPhoneMini)
            : null;

    final mini =
        prefs.homeMiniPlayer && size.width >= HomeScreen.miniPlayerMinWidth;
    _gearShown =
        !hideProfiles && phoneMini == null && widget.phoneHeader == null;
    final miniHeight = heroHeight - 16;
    _loadSpotlight();
    final spotOn = !phone && _spotlightOn;

    final spotHeight = (size.height * 0.58).clamp(240.0, 620.0);
    final miniWidth = math.min(miniHeight * 16 / 9, size.width * 0.38);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _emptyFocus,
        canRequestFocus: hideProfiles && _rows.isEmpty,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Stack(
          fit: StackFit.expand,
          children: [

            RepaintBoundary(
              child: ListenableBuilder(
                listenable: Listenable.merge([_focusTick, _spotUp]),
                builder: (_, __) => _Backdrop(
                    item: phone || (spotOn && _spotUp.value) ? null : _focused,
                    wallpaper: _wallpaper,

                    cut: NativeVideoSurface.active && _miniChannelId() != null),
              ),
            ),
            AnimatedOpacity(
              opacity: _switching ? 0 : 1,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,

              child: SafeArea(
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_pill case final pill?)

                      ClipRect(
                        child: AnimatedAlign(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          heightFactor: pill.slides && !_pillFocused ? 0 : 1,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                            child: Center(
                              child: TvTopPill(
                                items: pill.items(context),
                                scope: _pillScope,
                                trailing: pill.trailing,
                                slotWidth: prefs.compactUi
                                    ? 64
                                    : (prefs.largeUi ? 84 : 72),
                                onDown: _leavePill,
                                onFocusChange: (has) {
                                  if (has != _pillFocused) {
                                    setState(() => _pillFocused = has);
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (phoneMini != null)
                      Row(children: [
                        Expanded(
                          child: hideProfiles
                              ? const SizedBox.shrink()
                              : _ProfilesStrip(
                                  compact: true,
                                  showBack: needsBackArrow && !widget.embedded,
                                  nodes: _profileNode,
                                  addNode: _addProfileNode,
                                  onPick: _switchProfile,
                                  onEdit: _editProfile,
                                  onAdd: _manageProfiles,
                                  onFocus: _onProfileFocus,
                                ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(8, 6, pad, 4),
                          child: phoneMini,
                        ),
                      ])
                    else ...[
                      if (hideProfiles && (isDesktop || size.width >= 800))
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 6),
                          child: Row(children: [
                            if (needsBackArrow && !widget.embedded)
                              ExcludeFocus(
                                  child: IconButton(
                                tooltip: tr('Back'),
                                icon: const Icon(Icons.arrow_back,
                                    color: Colors.white),
                                onPressed: () =>
                                    Navigator.of(context).maybePop(),
                              )),
                            const Spacer(),
                            if (size.width >= 800) const _HomeClock(),
                          ]),
                        ),
                      if (widget.phoneHeader case final actions?)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
                          child: Row(children: [
                            Text(tr('Home'),
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600)),
                            Expanded(
                              child: hideProfiles
                                  ? const SizedBox.shrink()
                                  : _ProfilesStrip(
                                      inline: true,
                                      compact: true,
                                      nodes: _profileNode,
                                      addNode: _addProfileNode,
                                      onPick: _switchProfile,
                                      onEdit: _editProfile,
                                      onAdd: _manageProfiles,
                                      onFocus: _onProfileFocus,
                                    ),
                            ),
                            actions,
                          ]),
                        )
                      else if (!hideProfiles)
                        _ProfilesStrip(
                          compact: !_inProfiles,
                          showBack: needsBackArrow && !widget.embedded,
                          nodes: _profileNode,
                          settingsNode: _settingsNode,
                          onSettings: _openSettings,
                          addNode: _addProfileNode,
                          onPick: _switchProfile,
                          onEdit: _editProfile,
                          onAdd: _manageProfiles,
                          onFocus: _onProfileFocus,
                        ),
                    ],
                    Expanded(
                      child: LayoutBuilder(builder: (context, box) {

                        final spot = math.min(
                            spotHeight, math.max(200.0, box.maxHeight - 150));
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!phone)
                              ValueListenableBuilder<bool>(
                                valueListenable: _spotUp,
                                builder: (context, up, _) => spotOn && up

                                    ? SizedBox(
                                        height: spot,
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              _sidePad, 8, _sidePad, 12),
                                          child: FocusScope(
                                            node: _spotScope,
                                            child: HubSpotlight(
                                              items: _spotItems,
                                              height: spot - 20,
                                              playFocusNode: _spotPlay,
                                              onUp: () {
                                                if (context
                                                    .read<AppPreferences>()
                                                    .hideProfiles) {
                                                  _focusPill();
                                                } else {
                                                  _focusProfiles();
                                                }
                                              },
                                              onDown: () {
                                                if (_rows.isNotEmpty) {
                                                  _focusCard(
                                                      0,
                                                      _cardIndex[
                                                              _rows.first.id] ??
                                                          0);
                                                }
                                              },
                                              onOpen: _openSpotlight,
                                              onPlay: _playSpotlight,

                                              findTrailer:
                                                  CardTrailer.canFindForSlides
                                                      ? _spotlightTrailer
                                                      : null,
                                              trailerFor:
                                                  CardTrailer.slideCanHave,
                                            ),
                                          ),
                                        ),
                                      )
                                    : SizedBox(
                                        height: heroHeight,
                                        child: Row(children: [
                                          Expanded(
                                              child:
                                                  ValueListenableBuilder<int>(
                                                      valueListenable:
                                                          _focusTick,
                                                      builder: (_, __, ___) =>
                                                          _Hero(
                                                              item: _focused,
                                                              scheme: scheme))),
                                          if (mini)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                      0, 8, _sidePad, 8),
                                              child: ValueListenableBuilder<
                                                      int>(
                                                  valueListenable: _focusTick,
                                                  builder: (_, __, ___) =>
                                                      _MiniPlayer(
                                                          width: miniWidth,
                                                          height: miniHeight,
                                                          focusedChannelId:
                                                              _focused?.preview
                                                                  ?.id)),
                                            ),
                                        ]),
                                      ),
                              ),
                            Expanded(
                              child: SingleChildScrollView(
                                controller: _pageScroll,

                                padding: EdgeInsets.only(
                                    bottom: 40 + PhonePillInset.of(context)),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (_rows.isEmpty)
                                      Padding(
                                        padding: EdgeInsets.symmetric(
                                            horizontal: pad, vertical: 24),
                                        child: _loading
                                            ? const SizedBox(
                                                width: 28,
                                                height: 28,
                                                child:
                                                    CircularProgressIndicator(
                                                        strokeWidth: 2.5))
                                            : Text(
                                                tr(
                                                    'Nothing here yet. Watch a channel, a movie or a show and it shows up on Home.'),
                                                style: const TextStyle(
                                                    color: Colors.white70,
                                                    fontSize: 16)),
                                      ),

                                    if (phone && _spotlightOn)
                                      _phoneSpotlight(size.width, pad),
                                    for (var r = 0; r < _rows.length; r++)
                                      _buildRow(r, scheme, pad),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(int r, ColorScheme scheme, double pad) {
    final row = _rows[r];
    final poster = row.shape == _CardShape.poster;
    final w = poster ? _posterW : _wideW;
    final h = poster ? _posterH : _wideH;
    return Column(
      key: _rowKey(row.id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 10, pad, 8),
          child: ValueListenableBuilder<int>(
            valueListenable: _focusTick,
            builder: (_, __, child) => AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: !_inProfiles && r == _row
                      ? scheme.primary
                      : Colors.white),
              child: child!,
            ),
            child: Text(row.title ?? tr(row.kind.title)),
          ),
        ),
        SizedBox(

          height: h + 48,
          child: ListView.builder(
            controller: _rowScroll(row.id),
            scrollDirection: Axis.horizontal,

            padding: EdgeInsets.symmetric(horizontal: pad - _gap / 2),
            itemExtent: w + _gap,
            clipBehavior: Clip.none,
            itemCount: row.items.length,
            itemBuilder: (_, i) {
              final item = row.items[i];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: _gap / 2),
                child: _HomeCard(
                  item: item,
                  width: w,
                  height: h,
                  poster: poster,
                  focusNode: _node(row.id, i),
                  onTap: () => _open(item),
                  onHold: () => _rowMenu(row.kind, item, row),
                  onFocus: () {

                    final now = _rows.indexWhere((x) => x.id == row.id);
                    final at = now >= 0 ? now : r;
                    final current = now >= 0 && i < _rows[now].items.length
                        ? _rows[now].items[i]
                        : item;
                    _cardIndex[row.id] = i;
                    _scheduleMini(current);
                    _noteGameCard(current);
                    if (identical(_focused, current) &&
                        _row == at &&
                        !_inProfiles) {
                      return;
                    }

                    if (_inProfiles) {
                      setState(() {
                        _row = at;
                        _inProfiles = false;
                        _focused = current;
                      });
                      return;
                    }
                    _row = at;
                    _focused = current;
                    _focusTick.value++;
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.item, this.wallpaper, this.cut = false});
  final _HomeItem? item;

  final bool cut;

  final Uint8List? wallpaper;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    final url = item?.backdropUrl;
    final game = item?.game;
    final size = MediaQuery.sizeOf(context);
    final teamGame = game != null && game.league.kind == SportsKind.team;
    final art = url != null && url.isNotEmpty;
    final wall = !teamGame && !art ? wallpaper : null;
    final glow = !teamGame && !art && wall == null && (item?.live ?? false);
    final Widget child;
    if (teamGame) {
      child = _GameBackdrop(key: ValueKey('game:${game.id}'), game: game);
    } else if (art) {
      child = Align(
        key: ValueKey(url),
        alignment: Alignment.topRight,
        child: FractionallySizedBox(
          widthFactor: 0.75,
          heightFactor: 0.7,
          alignment: Alignment.topRight,
          child: HdNetworkImage(
            url: url,
            kind: ImageKind.backdrop,
            decodeWidth: (size.width * 0.75).round(),
            errorWidget: (_) => const SizedBox.shrink(),
          ),
        ),
      );
    } else if (wall != null) {
      child = Image.memory(
        wall,
        key: ValueKey(wall),
        fit: BoxFit.cover,
        width: size.width,
        height: size.height,
        cacheWidth: HdNetworkImage.screenDecodeWidth(context, size.width),
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
    } else if (glow) {

      child = _ChannelGlow(key: const ValueKey('glow'), logoUrl: item!.logoUrl);
    } else {
      child = const SizedBox.expand(key: ValueKey('none'));
    }

    final List<Decoration> scrim = wall != null
        ? _wallScrim
        : glow
            ? _glowScrim
            : _artScrim;
    return Stack(fit: StackFit.expand, children: [
      AnimatedSwitcher(
        duration: cut ? Duration.zero : const Duration(milliseconds: 450),
        switchInCurve: Curves.easeOut,
        child: child,
      ),
      BakedBackdrop(layers: scrim),
    ]);
  }

  static const List<Decoration> _wallScrim = [
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Color(0xB3000000), Color(0x00000000)],
        stops: [0, 0.6],
      ),
    ),
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0x40000000),
          Color(0x00000000),
          Color(0x99000000),
          Color(0xE6000000)
        ],
        stops: [0, 0.25, 0.55, 1],
      ),
    ),
  ];

  static const List<Decoration> _glowScrim = [
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x00000000), Color(0x00000000), Colors.black],
        stops: [0, 0.3, 0.66],
      ),
    ),
  ];

  static const List<Decoration> _artScrim = [
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Colors.black, Color(0xCC000000), Color(0x33000000)],
        stops: [0.25, 0.5, 1],
      ),
    ),
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x66000000), Colors.transparent, Colors.black],
        stops: [0, 0.3, 0.68],
      ),
    ),
  ];
}

class _ChannelGlow extends StatefulWidget {
  const _ChannelGlow({super.key, required this.logoUrl});
  final String? logoUrl;

  @override
  State<_ChannelGlow> createState() => _ChannelGlowState();
}

class _ChannelGlowState extends State<_ChannelGlow> {
  List<Color>? _colors;
  String? _url;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(_ChannelGlow old) {
    super.didUpdateWidget(old);
    if (old.logoUrl != widget.logoUrl) _read();
  }

  void _read() {
    final url = widget.logoUrl;
    _url = url;
    if (url == null || url.isEmpty) {
      _colors = const [];
      return;
    }
    LogoColors.of(url).then((c) {
      if (mounted && _url == url) setState(() => _colors = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colors;
    final accent = Theme.of(context).colorScheme.primary;
    final first = colors == null
        ? null
        : colors.isEmpty
            ? accent.withValues(alpha: 0.32)
            : LogoColors.glow(colors.first).withValues(alpha: 0.55);
    final second = colors == null
        ? null
        : colors.length > 1
            ? LogoColors.glow(colors[1]).withValues(alpha: 0.4)
            : (colors.isEmpty ? accent : LogoColors.glow(colors.first))
                .withValues(alpha: 0.18);

    if (first == null || second == null) return const SizedBox.expand();
    final layers = <Decoration>[
      BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(-0.7, -1.0),
          radius: 1.25,
          colors: [first, first.withValues(alpha: 0)],
        ),
      ),
      BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0.45, -1.1),
          radius: 1.0,
          colors: [second, second.withValues(alpha: 0)],
        ),
      ),
    ];
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      child:
          BakedBackdrop(key: ValueKey(Object.hashAll(layers)), layers: layers),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.item, required this.scheme});
  final _HomeItem? item;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 8, 48, 8),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
              position: Tween(begin: const Offset(0, 0.04), end: Offset.zero)
                  .animate(a),
              child: child),
        ),
        child: item == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : Align(
                key: ValueKey(item.key),
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: item.live && item.game == null
                      ? _LiveHero(item: item)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (item.live)
                              const Padding(
                                padding: EdgeInsets.only(bottom: 10),
                                child: _LivePill(),
                              ),
                            if (item.titleLogoUrl case final logo?)
                              TrimmedLogo(
                                key: ValueKey(logo),
                                url: logo,
                                height: 64,
                                maxWidth: 320,
                                tint: TrimmedLogo.brandColor(item.title),
                                fallback: _HeroName(item.title),
                              )
                            else
                              _HeroName(item.title),
                            if (item.game?.statusText.isNotEmpty ?? false)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                    [
                                      if (item.description != null)
                                        item.description!,
                                      item.game!.state == GameState.pre
                                          ? TimeFormat.hm.format(
                                              item.game!.start.toLocal())
                                          : item.game!.statusText,
                                    ].join('  ·  '),
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.primary)),
                              ),
                            if (item.subtitle != null &&
                                item.subtitle!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(item.subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 14, color: Colors.white70)),
                              ),
                            if (item.game == null &&
                                (item.description?.isNotEmpty ?? false))
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text(item.description!,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 13,
                                        height: 1.35,
                                        color: Colors.white70)),
                              ),
                          ],
                        ),
                ),
              ),
      ),
    );
  }
}

class _HeroName extends StatelessWidget {
  const _HeroName(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => Text(name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
          fontSize: 28,
          height: 1.1,
          fontWeight: FontWeight.w700,
          color: Colors.white));
}

class _LiveHero extends StatelessWidget {
  const _LiveHero({required this.item});
  final _HomeItem item;

  @override
  Widget build(BuildContext context) {
    final now = item.programme;
    final logo = item.logoUrl;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      final h = box.maxHeight.isFinite ? box.maxHeight : 200.0;
      final logoH = (h * 0.32).clamp(28.0, 72.0);
      final title = now?.title ?? item.title;
      final line = now == null
          ? item.subtitle
          : '${item.title}  ·  ${TimeFormat.hm.format(now.start.toLocal())} – '
              '${TimeFormat.hm.format(now.stop.toLocal())}';
      final description = now?.description?.trim();

      final room = h - logoH - 10 - 32 - 24 - 10;
      final lines = (room / 18).floor().clamp(0, 3);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (logo != null && logo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(maxWidth: logoH * 4, maxHeight: logoH),
                  child: CachedNetworkImage(
                    imageUrl: logo,
                    height: logoH,
                    fit: BoxFit.contain,
                    alignment: Alignment.centerLeft,
                    memCacheHeight: (logoH * dpr).round(),
                    fadeInDuration: const Duration(milliseconds: 200),
                    errorWidget: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            const _LivePill(),
          ]),
          const SizedBox(height: 10),
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 28,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  color: Colors.white)),
          if (line != null && line.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: Colors.white70)),
            ),
          if (lines > 0 && description != null && description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(description,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, height: 1.35, color: Colors.white70)),
            ),
        ],
      );
    });
  }
}

class _PhoneMini extends StatelessWidget {
  const _PhoneMini({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  static const _height = 90.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final button = ExcludeFocus(
      child: Tooltip(
        message:
            on ? tr('Turn off the mini player') : tr('Turn on the mini player'),
        child: Material(
          color: on ? scheme.primary : Colors.white.withValues(alpha: 0.1),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => onChanged(!on),
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                  on
                      ? Icons.picture_in_picture_alt
                      : Icons.picture_in_picture_alt_outlined,
                  size: 20,
                  color: on ? scheme.onPrimary : Colors.white60),
            ),
          ),
        ),
      ),
    );
    if (!on) return button;
    Widget slot(bool playing) => Row(mainAxisSize: MainAxisSize.min, children: [
          button,
          if (playing) ...[
            const SizedBox(width: 10),
            const _MiniPlayer(width: _height * 16 / 9, height: _height),
          ],
        ]);
    if (usesMediaKitTarget) {
      return ValueListenableBuilder<Channel?>(
          valueListenable: DesktopMiniPlayer.instance.channel,
          builder: (_, channel, __) => slot(channel != null));
    }
    final playback = context.watch<PlaybackService>();
    final channel = playback.currentChannel;
    return slot(channel != null &&
        playback.liveChannel != null &&
        (channel.isLive || playback.catchup != null));
  }
}

class _MiniPlayer extends StatelessWidget {
  const _MiniPlayer(
      {required this.width, required this.height, this.focusedChannelId});

  final double width;
  final double height;
  final String? focusedChannelId;

  @override
  Widget build(BuildContext context) {
    if (usesMediaKitTarget) {
      final mini = DesktopMiniPlayer.instance;
      return ValueListenableBuilder<Channel?>(
        valueListenable: mini.channel,
        builder: (context, channel, _) {
          final controller = mini.controller;
          if (channel == null || controller == null) return _empty();
          return _frame(
            context,
            name: channel.name,
            live: true,
            showName: channel.id != focusedChannelId,
            video: DesktopVideoWithSpinner(
                player: controller.player,
                video: PlaneVideo(
                    player: controller.player,
                    why: 'Home',
                    child: Video(
                        controller: controller,
                        controls: NoVideoControls,
                        pauseUponEnteringBackgroundMode:
                            mediaKitPausesInBackground))),
            onTap: () => _HomeScreenState._playChannel(context, channel),
          );
        },
      );
    }
    final playback = context.watch<PlaybackService>();
    final channel = playback.currentChannel;
    final live = playback.liveChannel;
    if (channel == null ||
        live == null ||
        (!channel.isLive && playback.catchup == null)) {
      return _empty();
    }
    final failed = playback.error != null;
    return _frame(
      context,
      name: live.name,
      live: playback.catchup == null,
      showName: failed || live.id != focusedChannelId,

      video: failed
          ? const Center(
              child: Icon(Icons.error_outline, color: Colors.white54, size: 28))

          : VideoPlayerPane(
              key: ValueKey(channel.id),
              showEpgBar: false,
              showControls: false),
      onTap: () => _HomeScreenState._playChannel(context, channel),
    );
  }

  Widget _empty() => SizedBox(width: width, height: height);

  Widget _frame(BuildContext context,
      {required String name,
      required bool live,
      required bool showName,
      required Widget video,
      required VoidCallback onTap}) {
    return SizedBox(
      width: width,
      height: height,

      child: ExcludeFocus(
        child: VideoTapLayer(
          onTap: onTap,

          child: DecoratedBox(

            decoration: BoxDecoration(
              color: Colors.black,
              border: Border.all(
                  color: Colors.white.withValues(alpha: 0.7), width: 2),
              borderRadius: BorderRadius.circular(6),
              boxShadow: GlassBlur.shadows(const [
                BoxShadow(color: Color(0x99000000), blurRadius: 14),
              ]),
            ),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Stack(fit: StackFit.expand, children: [
                video,
                if (showName)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: Row(children: [
                      if (live) ...[
                        const _LivePill(),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                shadows: GlassBlur.shadows([
                                  const Shadow(
                                      blurRadius: 4, color: Colors.black)
                                ]))),
                      ),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _GameBackdrop extends StatelessWidget {
  const _GameBackdrop({super.key, required this.game});
  final SportsGame game;

  static Color? _teamColor(String? hex) {
    final v = int.tryParse(hex ?? '', radix: 16);
    return v == null || hex!.length != 6 ? null : Color(0xFF000000 | v);
  }

  @override
  Widget build(BuildContext context) {
    final hideScores = context.read<StorageService>().getSportsHideScores();
    return Align(
      alignment: Alignment.topRight,
      child: FractionallySizedBox(
        widthFactor: 0.62,
        heightFactor: 0.62,
        alignment: Alignment.topRight,
        child: LayoutBuilder(builder: (context, box) {
          final logoSize = box.maxHeight * 0.46;
          Widget side(SportsTeam t, Alignment glowAt) {
            final glow = _teamColor(t.color);
            return Expanded(
              child: Stack(fit: StackFit.expand, children: [

                if (glow != null)
                  BakedBackdrop(layers: [
                    BoxDecoration(
                      gradient: RadialGradient(
                        center: glowAt,
                        radius: 0.9,
                        colors: [
                          glow.withValues(alpha: 0.35),
                          glow.withValues(alpha: 0)
                        ],
                      ),
                    ),
                  ]),
                Center(
                  child: SizedBox.square(
                    dimension: logoSize,
                    child: t.logoUrl == null
                        ? const Icon(Icons.shield_outlined,
                            color: Colors.white24, size: 96)
                        : HdNetworkImage(
                            url: t.logoUrl!,
                            kind: ImageKind.poster,
                            decodeWidth: (logoSize * 1.5).round(),
                            fit: BoxFit.contain,
                            errorWidget: (_) => const SizedBox.shrink(),
                          ),
                  ),
                ),
              ]),
            );
          }

          return Opacity(
            opacity: 0.55,
            child: Row(children: [
              side(game.first, Alignment.centerLeft),
              Text(_gameMiddle(game, hideScores),
                  style: TextStyle(
                      fontSize: (logoSize * 0.3).clamp(28.0, 64.0),
                      fontWeight: FontWeight.w800,
                      color: Colors.white)),
              side(game.second, Alignment.centerRight),
            ]),
          );
        }),
      ),
    );
  }
}

String _gameMiddle(SportsGame game, bool hideScores) =>
    game.state == GameState.pre
        ? TimeFormat.hm.format(game.start.toLocal())
        : hideScores || game.first.score == null
            ? game.statusText
            : '${game.first.score} – ${game.second.score}';

class _LivePill extends StatelessWidget {
  const _LivePill();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
            color: const Color(0xFFE50914),
            borderRadius: BorderRadius.circular(4)),
        child: Text(tr('LIVE'),
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: Colors.white)),
      );
}

class _CornerTag extends StatelessWidget {
  const _CornerTag(this.text, {this.highlight = false});
  final String text;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final gold = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
          color: highlight ? gold : Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(6)),
      child: Text(text,
          style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: highlight ? Colors.black : Colors.white)),
    );
  }
}

class _HomeCard extends StatefulWidget {
  const _HomeCard({
    required this.item,
    required this.width,
    required this.height,
    required this.poster,
    required this.focusNode,
    required this.onTap,
    required this.onHold,
    required this.onFocus,
  });

  final _HomeItem item;
  final double width;
  final double height;
  final bool poster;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onHold;
  final VoidCallback onFocus;

  @override
  State<_HomeCard> createState() => _HomeCardState();
}

class _HomeCardState extends State<_HomeCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final item = widget.item;
    final url = item.imageUrl;

    final logo = item.live && !widget.poster && item.backdropUrl == null;
    final art = url == null || url.isEmpty
        ? Center(
            child: item.game != null
                ? _GameCardFace(game: item.game!)
                : Icon(widget.poster ? Icons.movie_outlined : Icons.live_tv,
                    color: Colors.white38, size: 36))
        : Padding(
            padding: logo ? const EdgeInsets.all(22) : EdgeInsets.zero,
            child: HdNetworkImage(
              url: url,
              kind: widget.poster ? ImageKind.poster : ImageKind.backdrop,
              decodeWidth: (widget.width * 2).round(),
              fit: logo ? BoxFit.contain : BoxFit.cover,
              errorWidget: (_) => const Center(
                  child: Icon(Icons.image_not_supported_outlined,
                      color: Colors.white24)),
            ),
          );
    final progress = item.progress;
    final card = AnimatedScale(
      scale: _focused ? 1.08 : 1.0,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: widget.width,
        height: widget.height,
        foregroundDecoration: RefinedFinish.artworkRim(
            context, BorderRadius.circular(10),
            focused: _focused),
        decoration: RefinedFinish.decorate(
            context,
            BoxDecoration(
              color: const Color(0xFF16161A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: _focused ? scheme.primary : Colors.white10,
                  width: _focused ? 3 : 1),
              boxShadow: GlassBlur.shadows(_focused
                  ? [
                      BoxShadow(
                          color: scheme.primary.withValues(alpha: 0.35),
                          blurRadius: 18,
                          spreadRadius: 1)
                    ]
                  : const []),
            ),
            focused: _focused,
            artwork: true),
        clipBehavior: Clip.antiAlias,
        child: Stack(fit: StackFit.expand, children: [
          art,
          if (_focused && item.focusImageUrl != null)
            HdNetworkImage(
              key: ValueKey(item.focusImageUrl),
              url: item.focusImageUrl!,
              kind: ImageKind.backdrop,
              decodeWidth: (widget.width * 2).round(),
              fit: BoxFit.cover,
              fadeInDuration: const Duration(milliseconds: 200),
              errorWidget: (_) => const SizedBox.shrink(),
            ),
          if (item.live) const Positioned(left: 8, top: 8, child: _LivePill()),
          if (item.done)

            Positioned(
              right: 6,
              top: 6,
              child: Icon(Icons.check_circle,
                  color: scheme.primary,
                  size: 22,
                  shadows: GlassBlur.shadows(const [
                    Shadow(color: Colors.black, blurRadius: 4),
                  ])),
            )
          else if (item.tag case final tag?)
            Positioned(
                right: 8,
                top: 8,
                child: _CornerTag(tag, highlight: item.tagHighlight)),
          if (progress != null && progress > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: Colors.black54,
                color: scheme.primary,
              ),
            ),
        ]),
      ),
    );
    return HoldToActivate(
      onTap: widget.onTap,
      onHold: widget.onHold,
      child: InkLayer(
          child: InkWell(
        focusNode: widget.focusNode,
        onTap: widget.onTap,
        onLongPress: widget.onHold,
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) widget.onFocus();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            card,
            const SizedBox(height: 8),
            Text(item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _focused ? Colors.white : Colors.white70)),
            if (!widget.poster &&
                item.subtitle != null &&
                item.subtitle!.isNotEmpty)
              Text(item.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white54)),
          ],
        ),
      )),
    );
  }
}

class _GameCardFace extends StatelessWidget {
  const _GameCardFace({required this.game});
  final SportsGame game;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hideScores = context.read<StorageService>().getSportsHideScores();
    Widget team(SportsTeam t) => Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 34,
              height: 34,
              child: t.logoUrl == null
                  ? const Icon(Icons.shield_outlined, color: Colors.white38)
                  : HdNetworkImage(
                      url: t.logoUrl!,
                      kind: ImageKind.poster,
                      decodeWidth: 68,
                      fit: BoxFit.contain,
                      errorWidget: (_) => const Icon(Icons.shield_outlined,
                          color: Colors.white38),
                    ),
            ),
            const SizedBox(height: 6),
            Text(t.abbreviation.isEmpty ? t.shortName : t.abbreviation,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ]),
        );
    final middle = _gameMiddle(game, hideScores);
    if (game.league.kind != SportsKind.team) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.emoji_events_outlined, color: Colors.white54),
          const SizedBox(height: 6),
          Text(game.title,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Colors.white)),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [
        team(game.first),
        Text(middle,
            style: TextStyle(
                fontSize: game.state == GameState.pre ? 13 : 18,
                fontWeight: FontWeight.w800,
                color: game.state == GameState.live
                    ? scheme.primary
                    : Colors.white)),
        team(game.second),
      ]),
    );
  }
}

class _ProfilesStrip extends StatelessWidget {
  const _ProfilesStrip(
      {required this.nodes,
      required this.addNode,
      required this.onPick,
      required this.onEdit,
      required this.onAdd,
      required this.onFocus,
      this.settingsNode,
      this.onSettings,
      this.showBack = false,
      this.inline = false,
      this.compact = false});
  final bool compact;
  final bool showBack;

  final FocusNode? settingsNode;
  final VoidCallback? onSettings;

  final bool inline;
  final FocusNode Function(int) nodes;
  final FocusNode addNode;
  final void Function(ViewerProfile) onPick, onEdit;
  final VoidCallback onAdd;
  final void Function(int) onFocus;
  @override
  Widget build(BuildContext context) {
    final viewers = context.watch<ViewerProfileService>();
    final scale = MediaQuery.sizeOf(context).width < 600 ? .8 : 1.0;
    final cards = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: inline
            ? const EdgeInsets.symmetric(vertical: 2, horizontal: 10)
            : EdgeInsets.symmetric(vertical: compact ? 4 : 12, horizontal: 12),
        child: Row(children: [
          for (final (i, p) in viewers.profiles.indexed)
            Builder(
                builder: (cardContext) => ProfileCard(
                    profile: p,
                    label: p.displayName,
                    focusNode: nodes(i),
                    active: p.id == viewers.active.id,
                    scale: scale,
                    compact: compact,
                    onTap: () => onPick(p),
                    onHold: () => onEdit(p),
                    onFocused: () {
                      onFocus(i);
                      Scrollable.ensureVisible(cardContext,
                          duration: Duration.zero,
                          alignmentPolicy:
                              ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
                    })),
          Builder(
              builder: (cardContext) => ProfileCard(
                  label: tr('Add Profile'),
                  focusNode: addNode,
                  scale: scale,
                  compact: compact,
                  onTap: onAdd,
                  onFocused: () {
                    onFocus(viewers.profiles.length);
                    Scrollable.ensureVisible(cardContext,
                        duration: Duration.zero,
                        alignmentPolicy:
                            ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
                  })),
        ]));
    if (inline) return cards;
    return AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: Alignment.topLeft,
        child: Padding(
            padding: EdgeInsets.fromLTRB(20, compact ? 6 : 14, 20, 0),
            child: Row(children: [
              if (showBack)
                ExcludeFocus(
                  child: IconButton(
                    tooltip: tr('Back'),
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              if (settingsNode case final node?)
                _SettingsGear(
                    focusNode: node,
                    compact: compact,
                    scale: scale,
                    onTap: onSettings!,
                    onFocused: () => onFocus(-1)),
              Expanded(child: cards),
              if (MediaQuery.sizeOf(context).width >= 800) const _HomeClock(),
            ])));
  }
}

class _SettingsGear extends StatefulWidget {
  const _SettingsGear(
      {required this.focusNode,
      required this.onTap,
      required this.onFocused,
      this.compact = false,
      this.scale = 1});
  final FocusNode focusNode;
  final VoidCallback onTap, onFocused;
  final bool compact;
  final double scale;

  static const double tabWidth = 6;

  @override
  State<_SettingsGear> createState() => _SettingsGearState();
}

class _SettingsGearState extends State<_SettingsGear> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final open = _focused || _hovered;
    final size = widget.compact ? 30.0 : 44.0 * widget.scale;
    final tabHeight = widget.compact ? 16.0 : 26.0 * widget.scale;
    return Padding(

      padding: EdgeInsets.only(
          right: 2, bottom: widget.compact ? 0 : 20 * widget.scale),
      child: InkLayer(
        child: InkWell(
          focusNode: widget.focusNode,
          onTap: widget.onTap,
          onHover: (h) => setState(() => _hovered = h),
          borderRadius: BorderRadius.circular(size / 2),
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          onFocusChange: (f) {
            setState(() => _focused = f);
            if (f) widget.onFocused();
          },
          child: Tooltip(
            message: tr('Settings'),
            child: Padding(

              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                width: open ? size : _SettingsGear.tabWidth,
                height: open ? size : tabHeight,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: open ? primary : Colors.white38,
                  borderRadius: BorderRadius.circular(
                      open ? size / 2 : _SettingsGear.tabWidth / 2),
                  border: Border.all(
                      width: 2,
                      color: _focused ? Colors.white : Colors.transparent),
                ),
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: const Duration(milliseconds: 160),

                  child: OverflowBox(
                    minWidth: 0,
                    minHeight: 0,
                    maxWidth: size,
                    maxHeight: size,
                    child: Icon(Icons.settings_outlined,
                        size: size * 0.55,
                        color: ThemeData.estimateBrightnessForColor(primary) ==
                                Brightness.dark
                            ? Colors.white
                            : Colors.black),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeClock extends StatelessWidget {
  const _HomeClock();

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
      stream: Stream<void>.periodic(const Duration(seconds: 20)),
      builder: (context, _) => Text(TimeFormat.hm.format(DateTime.now()),
          style: const TextStyle(fontSize: 20, color: Colors.white70)));
}
