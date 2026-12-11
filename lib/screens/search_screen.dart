import '../models/archive_library.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/xtream_series.dart';
import '../services/app_preferences.dart';
import '../services/archive_ready_watch.dart';
import '../services/archive_service.dart';
import '../services/catalog_database.dart';
import '../services/desktop_mini_player.dart';
import '../services/epg_service.dart';
import '../services/programme_search.dart';
import '../widgets/programme_actions.dart';
import '../services/external_player.dart';
import 'external_player_open.dart';
import '../services/playback_service.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playlist_manager.dart';
import '../services/search_sort.dart';
import '../services/search_title_groups.dart';
import '../services/user_activity.dart';
import '../utils/catalog_year_filter.dart';
import '../widgets/glass_filter_chip.dart';
import '../widgets/glass_menu.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/tv_dialog_option.dart';
import '../services/storage_service.dart';
import '../services/tmdb_enrichment_service.dart';
import '../utils/tv_theme.dart';
import '../utils/title_search.dart';
import '../widgets/title_hold_menu.dart';
import '../widgets/poster_card.dart';
import '../widgets/search_list_tiles.dart';
import '../widgets/search_source_menu.dart';
import '../widgets/settings_scaffold.dart';
import '../widgets/tv_text_field_gate.dart';
import 'archive_detail_screen.dart';
import 'archive_playback.dart';
import 'movie_detail_screen.dart';
import 'desktop_player_screen.dart';
import 'player_screen.dart';
import 'series_detail_screen.dart';
import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';
import '../utils/hub_title_order.dart';

class SearchScreen extends StatefulWidget {

  @visibleForTesting
  static TmdbEnrichmentService Function(StorageService, CatalogDatabase)?
      debugYearService;

  @visibleForTesting
  static void debugForgetYears() => _SearchScreenState._yearFilters.clear();

  const SearchScreen({
    super.key,
    required this.initialScope,
    this.initialQuery,
  });

  final String? initialQuery;

  final String initialScope;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _ResultRow {
  _ResultRow(
    this.label,
    this.rowKey,
    this.firstFocusNode,
    this.children, {
    this.section,
    this.hasSource = false,
    required this.posterHeight,
    required this.view,
    required this.switchNode,
    this.list = false,
    this.columns = 0,
    this.itemNodes = const [],
    this.total = 0,
  });
  final String label;

  final String view;

  final FocusNode switchNode;

  final bool list;
  final List<FocusNode> itemNodes;

  final int columns;
  bool get grid => columns > 0;

  final int total;

  final double posterHeight;

  final String? section;

  final bool hasSource;

  final GlobalKey rowKey;
  final FocusNode firstFocusNode;
  final List<Widget> children;
}

class _SearchScreenState extends State<SearchScreen> {

  double _scale = 1;
  double get _cardWidth => PosterCard.width * _scale;
  double get _posterHeight => PosterCard.posterHeight * _scale;

  bool _wideGrid = false;
  double _pageWidth = 0;
  double get _gridCardWidth =>
      _wideGrid ? PosterCard.wideStyleWidth * _scale : _cardWidth;
  double get _gridPosterHeight =>
      _wideGrid ? PosterCard.wideStylePosterHeight * _scale : _posterHeight;

  int get _gridColumns => ((_pageWidth - 20) / (_gridCardWidth + 12))
      .floor()
      .clamp(1, 1000)
      .toInt();

  final _controller = TextEditingController();
  final _searchFieldFocus = FocusNode();

  final _recentFirstFocus = FocusNode(debugLabel: 'recent-search-0');

  final _resultsHolder = FocusNode(
    debugLabel: 'search-results-holder',
    skipTraversal: true,
  );

  bool _focusResultsWhenReady = false;
  String _query = '';

  String _shown = '';

  static const _settleDelay = Duration(milliseconds: 350);

  static const _chipViews = {'movies', 'shows', 'hub_movies', 'hub_shows'};

  Map<String, String> _sortIds = const {};

  static final Map<String, CatalogYearFilter> _yearFilters = {};

  final Map<String, List<int?>> _matchedYears = {};
  final Map<String, CatalogYearFilter?> _yearInEffect = {};

  final Map<String, FocusNode> _chipNodes = {};
  FocusNode _chipNode(String id) => _chipNodes.putIfAbsent(id, FocusNode.new);

  SearchSort _sortOf(String view) => SearchSort.of(_sortIds[view]);

  final Map<String, (Object, SearchSort, CatalogYearFilter?, Object)> _refined =
      {};

  List<T> _refine<T>(String view, List<T> items,
      {required String Function(T) name,
      required int? Function(T) year,
      DateTime? Function(T)? added}) {
    final sort = _sortOf(view);
    final picked = _yearFilters[view];
    final hit = _refined[view];
    if (hit != null &&
        identical(hit.$1, items) &&
        hit.$2 == sort &&
        hit.$3 == picked) {
      return hit.$4 as List<T>;
    }
    final years = [for (final i in items) year(i)];
    _matchedYears[view] = years;
    var filter = picked;
    if (filter != null && !years.any(filter.keeps)) filter = null;
    _yearInEffect[view] = filter;
    final kept = keepCatalogYear(items, years, filter);
    final out =
        sortSearchResults(kept, sort, name: name, year: year, added: added);
    _refined[view] = (items, sort, picked, out);
    return out;
  }

  static int? _yearOfName(String name, int? known) =>
      searchTitleYear(name) ?? known;

  static const _yearLookupMax = 200;

  final Set<String> _findingYears = {};

  final ValueNotifier<int> _yearsTick = ValueNotifier(0);

  void _findYears(String view) {
    if (view != 'movies' && view != 'shows') return;
    if (_findingYears.contains(view)) return;
    final StorageService storage;
    final CatalogDatabase db;
    try {
      storage = context.read<StorageService>();
      db = context.read<CatalogDatabase>();
    } catch (_) {
      return;
    }
    final key = storage.getTmdbApiKey();
    if (key == null || key.isEmpty) return;
    final items = _refined[view]?.$1;
    if (items is! List) return;
    final service = (SearchScreen.debugYearService ??
        TmdbEnrichmentService.new)(storage, db);

    bool stop() => !mounted || !identical(_refined[view]?.$1, items);
    Future<void> Function()? run;
    if (items is List<Channel>) {
      final pending = [
        for (final c in items)
          if (_yearOfName(c.name, c.knownYear) == null) c,
      ].take(_yearLookupMax).toList();

      if (pending.isNotEmpty && view == 'movies') {
        run = () => service.enrichVod(pending,
            stop: stop,
            onProgress: _yearsProgress(
                view,
                () =>
                    [for (final c in items) _yearOfName(c.name, c.knownYear)]));
      }
    } else if (items is List<XtreamSeries>) {
      final pending = [
        for (final s in items)
          if (_yearOfName(s.name, s.knownYear) == null) s,
      ].take(_yearLookupMax).toList();
      if (pending.isNotEmpty) {
        run = () => service.enrichSeries(pending,
            stop: stop,
            onProgress: _yearsProgress(
                view,
                () =>
                    [for (final s in items) _yearOfName(s.name, s.knownYear)]));
      }
    }
    if (run == null) return;
    setState(() => _findingYears.add(view));
    _yearsTick.value++;
    unawaited(run().whenComplete(() {
      if (!mounted) return;
      setState(() {
        _findingYears.remove(view);

        _refined.remove(view);
        _titleGroups.remove(view == 'movies' ? 'vod' : 'series');
      });
      _countYearsAgain();
    }));
  }

  void Function(int, int) _yearsProgress(
      String view, List<int?> Function() years) {
    var last = DateTime.fromMillisecondsSinceEpoch(0);
    return (done, total) {
      if (!mounted || done >= total) return;
      final now = DateTime.now();
      if (now.difference(last) < const Duration(milliseconds: 400)) return;
      last = now;
      _matchedYears[view] = years();
      _yearsTick.value++;
    };
  }

  void _countYearsAgain() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _yearsTick.value++;
      });

  Future<void> _pickSort(String view) async {
    final current = _sortOf(view);
    final picked = await showGlassMenu<SearchSort>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(tr('Sort')),
          maxWidth: 420,
          children: [
            for (final s in SearchSort.values)
              TvDialogOption(
                autofocus: s == current,
                onPressed: () => Navigator.of(dialogContext).pop(s),
                child: GlassMenuChoice(label: s.label, on: s == current),
              ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null || picked == current) return;
    final storage = context.read<StorageService>();
    setState(() => _sortIds = {..._sortIds, view: picked.id});
    unawaited(storage.setSearchSort(view, picked.id));
    if (picked == SearchSort.newest || picked == SearchSort.oldest) {
      _findYears(view);
    }
  }

  Future<void> _pickYear(String view) async {
    _findYears(view);
    final current = _yearInEffect[view];
    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Text(title,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white60)),
        );
    final picked = await showGlassMenu<({CatalogYearFilter? filter})>(
      context: context,
      builder: (dialogContext) {
        Widget option(CatalogYearFilter? filter, String label, [int? count]) =>
            TvDialogOption(
              key: ValueKey(filter ?? 'all'),
              autofocus: filter == current,
              onPressed: () =>
                  Navigator.of(dialogContext).pop((filter: filter)),
              child: GlassMenuChoice(
                  label: label,
                  on: filter == current,
                  detail: count == null ? null : '$count'),
            );

        return ValueListenableBuilder<int>(
          valueListenable: _yearsTick,
          builder: (context, _, __) {
            final choices = catalogYearChoices(_matchedYears[view] ?? const []);
            final finding = _findingYears.contains(view);
            return SwallowHeldActivate(
              child: GlassMenuDialog(
                title: Text(tr('Year')),
                maxWidth: 420,
                children: [
                  option(null, tr('All years')),
                  if (finding)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                      child: Text(tr('Finding years…'),
                          style: const TextStyle(color: Colors.white60)),
                    ),
                  if (choices.decades.isNotEmpty) ...[
                    section(tr('Decade')),
                    for (final c in choices.decades)
                      option(c.filter, c.filter.label, c.count),
                  ],
                  if (choices.years.isNotEmpty) ...[
                    section(tr('Year')),
                    for (final c in choices.years)
                      option(c.filter, c.filter.label, c.count),
                  ] else if (!finding)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                          tr('These titles carry nothing to filter by.'),
                          style: const TextStyle(color: Colors.white70)),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
    if (!mounted || picked == null) return;
    setState(() {
      final f = picked.filter;
      if (f == null) {
        _yearFilters.remove(view);
      } else {
        _yearFilters[view] = f;
      }
    });
  }

  List<Widget> _chips(_ResultRow row, int rowIndex) {
    final view = row.view;
    final sortNode = _chipNode('sort|$view'),
        yearNode = _chipNode('year|$view');
    KeyEventResult key(FocusNode? left, FocusNode? right, KeyEvent e) {
      if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
        return e.logicalKey == LogicalKeyboardKey.arrowLeft ||
                e.logicalKey == LogicalKeyboardKey.arrowRight
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
        left?.requestFocus();
        return KeyEventResult.handled;
      }
      if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
        right?.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final sort = _sortOf(view);
    final year = _yearInEffect[view];
    return [
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (on) {
          if (!on) return;
          _focusedZone = rowIndex;
          _ensureRowVisible(row.rowKey);
        },
        child: Wrap(spacing: 6 * _scale, children: [
          GlassFilterChip(
            focusNode: sortNode,
            icon: Icons.sort,
            label: sort == SearchSort.best ? tr('Sort') : sort.label,
            maxLabelWidth: 180 * _scale,
            selected: sort != SearchSort.best,
            onSelect: () => unawaited(_pickSort(view)),
            onKey: (e) => key(row.switchNode, yearNode, e),
          ),
          GlassFilterChip(
            focusNode: yearNode,
            icon: Icons.calendar_month,
            label: year?.label ?? tr('Year'),
            maxLabelWidth: 140 * _scale,
            selected: year != null,
            onSelect: () => unawaited(_pickYear(view)),
            onKey: (e) => key(sortNode, null, e),
          ),
        ]),
      ),
    ];
  }

  bool _headingFocused(_ResultRow row) =>
      row.switchNode.hasPrimaryFocus ||
      (_chipViews.contains(row.view) &&
          (_chipNode('sort|${row.view}').hasPrimaryFocus ||
              _chipNode('year|${row.view}').hasPrimaryFocus));
  List<String> _recentSearches = [];

  List<Channel>? _dbVodResults;
  List<XtreamSeries>? _dbSeriesResults;
  Timer? _searchDebounce;

  List<(EpgProgram, Channel)>? _programmes;
  EpgService? _guide;

  List<(ArchiveSource, ArchiveMeta)> _hubMovies = const [];
  List<(ArchiveSource, ArchiveMeta)> _hubShows = const [];
  bool _hubSearching = false;
  Timer? _hubDebounce;

  static const _hubPublishGap = Duration(milliseconds: 350);
  Timer? _hubPublish;
  void Function()? _pendingHubUpdate;

  static const _hubRowMax = 100;

  final Map<String, GlobalKey> _rowKeys = {};
  final Map<String, FocusNode> _rowNodes = {};
  GlobalKey _rowKey(String id) => _rowKeys.putIfAbsent(id, GlobalKey.new);
  FocusNode _rowNode(String id) => _rowNodes.putIfAbsent(id, FocusNode.new);

  final Map<String, FocusNode> _switchNodes = {};
  final Map<String, FocusNode> _itemNodes = {};
  FocusNode _switchNode(String view) =>
      _switchNodes.putIfAbsent(view, FocusNode.new);
  FocusNode _itemNode(String key) => _itemNodes.putIfAbsent(key, FocusNode.new);

  late Map<String, String> _views =
      context.read<StorageService>().getSearchViews();
  bool _isList(String view) => (_views[view] ?? 'row') == 'list';
  void _setView(String view, bool list) {
    setState(() => _views = {..._views, view: list ? 'list' : 'row'});
    unawaited(context.read<StorageService>().setSearchViews(_views));
  }

  static const _listMax = 150;

  int _lastDelta = 1;

  final _foldedNames = Expando<(String, FoldedTitle)>('search names');

  FoldedTitle _foldedName(Channel c) {
    final name = c.name;
    final hit = _foldedNames[c];
    if (hit != null && identical(hit.$1, name)) return hit.$2;
    final folded = TitleSearch.prepare(name);
    _foldedNames[c] = (name, folded);
    return folded;
  }

  final Map<String, (Object, List<Channel>)> _localMatches = {};
  List<Channel> _matching(
    PlaylistManager playlist,
    String category,
    TitleSearch search,
  ) {
    final all = playlist.visibleChannels(category: category);
    final signature = (
      search.folded,
      all.length,
      all.isEmpty ? 0 : identityHashCode(all.first),
      all.isEmpty ? 0 : identityHashCode(all.last),
    );
    final cached = _localMatches[category];
    if (cached != null && cached.$1 == signature) return cached.$2;

    final ranked = <(int, int, Channel)>[
      for (final (i, c) in all.indexed)
        if (search.rankFolded(_foldedName(c)) case final r?) (r, i, c),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    final found = [for (final r in ranked) r.$3];
    _localMatches[category] = (signature, found);
    return found;
  }

  final Map<String, (Object, Object)> _titleGroups = {};
  List<SearchTitleGroup<T>> _grouped<T>(
    String row,
    List<T> items,
    String Function(T) nameOf,
    int? Function(T) yearOf,
  ) {
    final hit = _titleGroups[row];
    if (hit != null && identical(hit.$1, items)) {
      return hit.$2 as List<SearchTitleGroup<T>>;
    }
    final groups = groupSearchTitles(items, nameOf: nameOf, yearOf: yearOf);
    _titleGroups[row] = (items, groups);
    return groups;
  }

  List<SearchTitleGroup<Channel>> _channelGroups(
    String row,
    List<Channel> items,
  ) =>
      _grouped(row, items, (c) => c.name, (c) => c.knownYear);

  int _focusedZone = -1;

  Map<String, String>? _sourceNames;

  @override
  void initState() {
    super.initState();
    _recentSearches = context.read<StorageService>().getRecentSearches();

    final playlist = context.read<PlaylistManager>();
    unawaited(
      playlist.ensureLiveChannelsLoaded().then((_) => _foldLiveNames(playlist)),
    );

    _sortIds = context.read<StorageService>().getSearchSorts();
    try {
      _guide = context.read<EpgService>();
    } catch (_) {
      _guide = null;
    }
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSearch(initial);
      });
    }
  }

  Future<void> _foldLiveNames(PlaylistManager playlist) async {
    if (!mounted) return;
    final all = playlist.visibleChannels(category: 'tv');
    for (var i = 0; i < all.length; i++) {
      _foldedName(all[i]);
      if (i % 2000 == 1999) {
        await Future<void>.delayed(Duration.zero);
        if (!mounted) return;
      }
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _hubDebounce?.cancel();
    _hubPublish?.cancel();
    for (final node in [
      ..._rowNodes.values,
      ..._switchNodes.values,
      ..._chipNodes.values,
      ..._itemNodes.values,
    ]) {
      node.dispose();
    }
    _controller.dispose();
    _searchFieldFocus.dispose();
    _recentFirstFocus.dispose();
    _resultsHolder.dispose();
    _yearsTick.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    final wasEmpty = _query.isEmpty;
    _query = value;
    UserActivity.note();

    if (wasEmpty != value.isEmpty) setState(() {});
    _searchDebounce?.cancel();
    _hubDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _applyQuery('');
      return;
    }
    _searchDebounce = Timer(_settleDelay, () => _applyQuery(trimmed));
  }

  void _submit(String value) {
    _recordSearch(value);
    final trimmed = value.trim();
    if (trimmed == _shown) return;
    _searchDebounce?.cancel();
    _applyQuery(trimmed);
  }

  void _applyQuery(String trimmed) {
    if (!mounted) return;
    _clearHub();
    final programmes =
        TitleSearch(trimmed).compact.runes.length >= programmeSearchMinLetters;
    final catalog =
        trimmed.isNotEmpty && context.read<PlaylistManager>().hasCatalogDb;
    setState(() {
      _shown = trimmed;
      if (!programmes) _programmes = null;
      if (!catalog) {
        _dbVodResults = null;
        _dbSeriesResults = null;
      }
    });
    if (trimmed.isEmpty) return;
    if (programmes) _askOneAtATime('programmes', trimmed, _runProgrammeSearch);
    if (catalog) _askOneAtATime('catalog', trimmed, _runDbSearch);

    _hubDebounce = Timer(
      const Duration(milliseconds: 150),
      () => _runHubSearch(trimmed),
    );
  }

  final Map<String, String?> _waitingAsk = {};
  final Set<String> _asking = {};

  void _askOneAtATime(
    String kind,
    String query,
    Future<void> Function(String) ask,
  ) {
    if (_asking.contains(kind)) {
      _waitingAsk[kind] = query;
      return;
    }
    _asking.add(kind);
    unawaited(
      ask(query).catchError((Object e) {
        debugPrint('Search: $kind failed: $e');
      }).whenComplete(() {
        _asking.remove(kind);
        final next = _waitingAsk.remove(kind);
        if (next != null && mounted && next == _query.trim()) {
          _askOneAtATime(kind, next, ask);
        }
      }),
    );
  }

  Future<void> _runDbSearch(String query) async {

    if (context.read<AppPreferences>().hideMoviesShows) return;
    final playlist = context.read<PlaylistManager>();

    final playlistIds = playlist.shownProfiles.map((p) => p.id).toList();

    final vod = await playlist.searchVisibleVod(query, playlistIds);
    final series = await playlist.searchVisibleSeries(query, playlistIds);

    if (!mounted || _query.trim() != query) return;
    setState(() {
      _dbVodResults = vod;
      _dbSeriesResults = series;
    });
  }

  int _hubSearchGeneration = 0;
  void _clearHub() {
    _hubSearchGeneration++;
    _hubPublish?.cancel();
    _hubPublish = null;
    _pendingHubUpdate = null;
    _hubMovies = const [];
    _hubShows = const [];
    _hubSearching = false;
  }

  Future<void> _runHubSearch(String query) async {
    if (context.read<AppPreferences>().hideArchive) return;
    final service = context.read<ArchiveService>();
    if (service.enabledSources.isEmpty) return;
    final generation = ++_hubSearchGeneration;
    setState(() {
      _hubSearching = true;
      _hubMovies = [];
      _hubShows = [];
    });
    final viewer = context.read<StorageService>().viewerGeneration;
    bool current() =>
        mounted &&
        _query.trim() == query &&
        generation == _hubSearchGeneration &&
        context.read<StorageService>().viewerGeneration == viewer;
    List<(ArchiveSource, ArchiveMeta)> flatten(List<ArchiveRow> rows) {
      final seen = <String>{};
      return [
        for (final row in rows)
          for (final meta in row.items)
            if (seen.add(archiveTitleIdentity(row.source, meta)))
              (row.source, meta),
      ];
    }

    List<(ArchiveSource, ArchiveMeta)> merge(
      List<(ArchiveSource, ArchiveMeta)> previous,
      List<(ArchiveSource, ArchiveMeta)> incoming,
    ) {
      final byId = {
        for (final item in previous)
          archiveTitleIdentity(item.$1, item.$2): item,
      };
      for (final item in incoming) {
        final id = archiveTitleIdentity(item.$1, item.$2);
        if (byId[id] == null ||
            byId[id]!.$1.manifestUrl == item.$1.manifestUrl) {
          byId[id] = item;
        }
      }
      return byId.values.toList();
    }

    Future<List<(ArchiveSource, ArchiveMeta)>> find(ArchiveType type) async {
      final seen = <String>{};
      return [
        for (final row in await service.searchRows(
          type,
          query,
          underOther: false,
          isCurrent: current,
          onRows: (rows) {
            if (!current()) return;
            final incoming = flatten(rows);
            final previous = _pendingHubUpdate;
            _pendingHubUpdate = () {
              previous?.call();
              if (type == ArchiveType.movie) {
                _hubMovies = merge(_hubMovies, incoming);
              } else {
                _hubShows = merge(_hubShows, incoming);
              }
            };
            _hubPublish ??= Timer(_hubPublishGap, () {
              _hubPublish = null;
              final update = _pendingHubUpdate;
              _pendingHubUpdate = null;
              if (update != null && current()) setState(update);
            });
          },
        ))
          for (final m in row.items)
            if (seen.add(archiveTitleIdentity(row.source, m))) (row.source, m),
      ];
    }

    final List<(ArchiveSource, ArchiveMeta)> movies, shows;
    try {
      (movies, shows) = await (
        find(ArchiveType.movie),
        find(ArchiveType.series),
      ).wait;
    } catch (e) {
      debugPrint('SearchScreen: Media Hub search failed=${e.runtimeType}');
      if (current()) {
        setState(() => _hubSearching = false);
      }
      return;
    }

    if (!current()) return;
    _hubPublish?.cancel();
    _hubPublish = null;
    final pending = _pendingHubUpdate;
    _pendingHubUpdate = null;
    setState(() {
      pending?.call();
      _hubMovies = merge(_hubMovies, movies);
      _hubShows = merge(_hubShows, shows);
      _hubSearching = false;
    });
  }

  void _openHubTitle(ArchiveSource source, ArchiveMeta meta) {
    _recordSearch(_query);
    if (meta.type == ArchiveType.series) {
      openArchiveSeries(context, source, meta);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ArchiveDetailScreen(source: source, preview: meta),
      ),
    );
  }

  void _recordSearch(String query) {
    if (query.trim().isEmpty) return;
    context.read<StorageService>().addRecentSearch(query).then((_) {
      if (mounted) {
        setState(
          () => _recentSearches =
              context.read<StorageService>().getRecentSearches(),
        );
      }
    });
  }

  void _runSearch(String query) {
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    _query = query;
    _searchDebounce?.cancel();
    _hubDebounce?.cancel();
    _applyQuery(query.trim());
  }

  Future<void> _runProgrammeSearch(String query) async {
    final epg = _guide;
    if (!mounted || epg == null) return;
    if (TitleSearch(query).compact.runes.length < programmeSearchMinLetters) {
      return;
    }
    final playlist = context.read<PlaylistManager>();
    final found = await epg.searchProgrammes(query);
    if (!mounted || _query.trim() != query) return;
    final byEpg = <String, Channel>{};
    for (final c in playlist.visibleChannels(category: 'tv')) {
      byEpg.putIfAbsent(normalizeEpgId(c.epgId), () => c);
    }
    final out = <(EpgProgram, Channel)>[
      for (final p in found)
        if (byEpg[normalizeEpgId(p.channelId)] case final c?) (p, c),
    ];
    setState(() => _programmes = out);
  }

  void _openProgramme(EpgProgram programme, Channel channel) {
    if (programmeOnNow(programme, DateTime.now())) {
      unawaited(_openChannel(channel));
    } else {
      unawaited(_programmeMenu(programme, channel));
    }
  }

  Future<void> _programmeMenu(EpgProgram programme, Channel channel) {
    _recordSearch(_query);
    return openProgrammeActions(
      context,
      channel: channel,
      programme: programme,
    );
  }

  Future<void> _openChannel(Channel channel) async {
    _recordSearch(_query);

    if (usesMediaKit) {
      DesktopMiniPlayer.instance.clear();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DesktopPlayerScreen(channel: channel),
        ),
      );
      return;
    }

    if (await ExternalPlayer.instance.handOff(channel)) return;
    if (!mounted) return;

    await context.read<PlaybackService>().play(channel);
    if (!mounted) return;
    Navigator.of(context)
        .push(PlayerPageRoute(builder: (_) => PlayerScreen(channel: channel)));
  }

  void _openSeries(XtreamSeries series) {
    _recordSearch(_query);
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SeriesDetailScreen(series: series)),
    );
  }

  void _toggleSeriesFavorite(XtreamSeries series) {
    context.read<PlaylistManager>().toggleSeriesFavorite(series);
    _favoriteFeedback(
      context.read<PlaylistManager>().isSeriesFavorited(series.id),
    );
  }

  Future<void> _toggleChannelFavorite(Channel channel) async {
    final playlist = context.read<PlaylistManager>();
    await playlist.toggleFavorite(channel);
    _favoriteFeedback(playlist.isChannelFavorited(channel.id));
  }

  Future<void> _holdMovie(Channel movie) async {
    final playlist = context.read<PlaylistManager>();
    final action = await showTitleHoldMenu(
      context,
      title: movie.name,
      isFavorite: playlist.isChannelFavorited(movie.id),
      watched: context.read<StorageService>().isFullyWatched(movie.id),
      external: ExternalPlayer.instance.canOpen(movie),
      playOnTv: PlayOnTvItems.channel(playlist, movie),
    );
    if (!mounted || action == null) return;
    if (action == TitleHoldAction.external) {
      await openInExternalPlayer(context, movie);
      if (mounted) setState(() {});
      return;
    }
    if (action == TitleHoldAction.favorite) {
      await _toggleChannelFavorite(movie);
      return;
    }
    await setMovieWatched(
      context,
      movie,
      watched: action == TitleHoldAction.watched,
    );
    if (mounted) setState(() {});
  }

  Future<void> _holdSeries(XtreamSeries series) async {
    final playlist = context.read<PlaylistManager>();
    final action = await showTitleHoldMenu(
      context,
      title: series.name,
      isFavorite: playlist.isSeriesFavorited(series.id),
      playOnTv: PlayOnTvItems.show(playlist, series),
    );
    if (!mounted || action == null) return;
    if (action == TitleHoldAction.favorite) {
      _toggleSeriesFavorite(series);
      return;
    }
    await setSeriesWatched(
      context,
      series,
      watched: action == TitleHoldAction.watched,
    );
  }

  Future<void> _holdHub(ArchiveSource source, ArchiveMeta meta) async {
    await holdHubTitleMenu(context, source, meta);
    if (mounted) setState(() {});
  }

  void _favoriteFeedback(bool added) {
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added ? tr('Added to Favorites') : tr('Removed from Favorites'),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openTitle(Channel channel) {
    _recordSearch(_query);
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MovieDetailScreen(channel: channel)),
    );
  }

  Future<void> _openTitleGroup(SearchTitleGroup<Channel> group) async {
    if (!group.hasCopies) return _openTitle(group.first);
    final recent = _recentlyPlayed();
    final ranks = {for (final (i, c) in recent.indexed) c.id: i};
    final pick = await _chooseSource(
      group.lastPlayedFirst((c) => ranks[c.id]),
      (c) => c.name,
      (c) => c.playlistId,
    );
    if (pick != null && mounted) _openTitle(pick);
  }

  Future<void> _openSeriesGroup(SearchTitleGroup<XtreamSeries> group) async {
    if (!group.hasCopies) return _openSeries(group.first);

    final recent = _recentlyPlayed();
    int? rankOf(XtreamSeries s) {
      for (final (i, c) in recent.indexed) {
        if (c.seriesId == s.seriesId && c.playlistId == s.playlistId) return i;
      }
      return null;
    }

    final pick = await _chooseSource(
      group.lastPlayedFirst(rankOf),
      (s) => s.name,
      (s) => s.playlistId,
    );
    if (pick != null && mounted) _openSeries(pick);
  }

  List<Channel> _recentlyPlayed() =>
      context.read<PlaybackService?>()?.recentlyPlayed ?? const [];

  Future<T?> _chooseSource<T>(
    SearchTitleGroup<T> group,
    String Function(T) nameOf,
    String Function(T) playlistOf,
  ) async {
    final playlists = {
      for (final p in context.read<PlaylistManager>().profiles) p.id: p.name,
    };
    final many = group.copies.map(playlistOf).toSet().length > 1;
    final index = await showSearchSourceMenu(
      context,
      title: group.displayTitle,
      options: [
        for (final (i, copy) in group.copies.indexed)
          SearchSourceOption(
            source: many ? playlists[playlistOf(copy)] ?? 'IPTV' : 'IPTV',
            title: nameOf(copy),
            quality: group.qualities[i].label,
          ),
      ],
    );
    if (index == null || !mounted) return null;
    return group.copies[index];
  }

  void _moveRowFocus(int delta, List<_ResultRow> rows) {
    final target = _focusedZone + delta;

    if (rows.isEmpty && _shown.isEmpty && _recentSearches.isNotEmpty) {
      if (target < -1 || target > 0) return;
      _focusedZone = target;
      (target == -1 ? _searchFieldFocus : _recentFirstFocus).requestFocus();
      return;
    }
    _lastDelta = delta;
    final zone = _focusedZone;
    if (zone >= 0 && zone < rows.length) {
      final row = rows[zone];

      if (_headingFocused(row)) {
        if (delta > 0) {
          row.firstFocusNode.requestFocus();
        } else {
          _enterZone(zone - 1, rows, fromBelow: true);
        }
        return;
      }

      if (!row.list && delta < 0 && row.switchNode.context != null) {
        row.switchNode.requestFocus();
        return;
      }

      if (row.list) {
        final i = row.itemNodes.indexWhere((n) => n.hasPrimaryFocus);
        if (i >= 0) {
          final step = row.grid ? row.columns : 1;
          final j = i + delta * step;
          if (j < 0) {
            row.switchNode.requestFocus();
            return;
          }
          if (j < row.itemNodes.length) {
            row.itemNodes[j].requestFocus();
            return;
          }
          final last = row.itemNodes.length - 1;
          if (row.grid && delta > 0 && i ~/ step < last ~/ step) {
            row.itemNodes[last].requestFocus();
            return;
          }
        }
      }
    }
    _enterZone(target, rows, fromBelow: delta < 0);
  }

  void _enterZone(
    int target,
    List<_ResultRow> rows, {
    required bool fromBelow,
  }) {
    if (target < -1 || target >= rows.length) return;

    _focusedZone = target;
    if (target == -1) {
      _searchFieldFocus.requestFocus();
      return;
    }
    final row = rows[target];

    final last = row.grid
        ? row.itemNodes[(row.itemNodes.length - 1) ~/ row.columns * row.columns]
        : row.itemNodes.lastOrNull;
    if (fromBelow && row.list && last?.context != null) {
      last!.requestFocus();
    } else {
      row.firstFocusNode.requestFocus();
    }
  }

  void _showListItem(GlobalKey rowKey, FocusNode node, int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (index == 0) {
        final heading = rowKey.currentContext;
        if (heading != null) Scrollable.ensureVisible(heading, alignment: 0);
        return;
      }
      final ctx = node.context;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignmentPolicy: _lastDelta < 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _ensureRowVisible(GlobalKey rowKey) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = rowKey.currentContext;
      if (ctx != null) {

        Scrollable.ensureVisible(ctx, alignment: 0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {

    context.select<PlaylistManager, int>(
      (p) => _shown.isEmpty ? 0 : p.notifyCount,
    );
    final playlist = context.read<PlaylistManager>();
    _scale = (isDesktopTarget ? 1.26 : 1.0) *
        (context.select<AppPreferences, bool>((p) => p.largeUi) ? 1.2 : 1.0);
    final size = MediaQuery.sizeOf(context);
    _pageWidth = size.width;
    _wideGrid = context.select<AppPreferences, bool>((p) => p.wideCards) &&
        !(size.width < 600 && size.height > size.width);
    final scheme = Theme.of(context).colorScheme;
    final q = _shown.toLowerCase();
    final rows = q.isEmpty ? const <_ResultRow>[] : _buildRows(playlist, q);
    if (_focusResultsWhenReady && rows.isNotEmpty) {
      _focusResultsWhenReady = false;
      final first = rows.first.firstFocusNode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_resultsHolder.hasFocus) return;
        _focusedZone = 0;
        first.requestFocus();
      });
    }

    return withTvThemeIfNeeded(
      context,
      (context) => Stack(
        children: [
          const Positioned.fill(child: SettingsGradientBackground()),

          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.topRight,
                    radius: 1.4,
                    colors: [
                      Colors.deepPurple.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),

          CallbackShortcuts(
            bindings: {
              const TvNavigationActivator(LogicalKeyboardKey.arrowUp): () =>
                  _moveRowFocus(-1, rows),
              const TvNavigationActivator(LogicalKeyboardKey.arrowDown): () =>
                  _moveRowFocus(1, rows),
            },
            child: Scaffold(
              backgroundColor: Colors.transparent,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                elevation: 0,

                title: TvTextFieldGate(
                  focusNode: _searchFieldFocus,
                  builder: (context, readOnly) => TextField(
                    controller: _controller,
                    focusNode: _searchFieldFocus,
                    readOnly: readOnly,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(

                      hintText: readOnly
                          ? tr('Search everything... (press OK to type)')
                          : tr('Search everything...'),
                      border: InputBorder.none,

                      focusedBorder: readOnly
                          ? OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(
                                color: Theme.of(context).colorScheme.primary,
                                width: 2,
                              ),
                            )
                          : InputBorder.none,
                      contentPadding:
                          context.read<AppPreferences>().isTelevision
                              ? const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                )
                              : null,
                      hintStyle: TextStyle(
                        color: Theme.of(context)
                            .appBarTheme
                            .foregroundColor
                            ?.withValues(alpha: 0.6),
                      ),
                    ),
                    style: TextStyle(
                      color: Theme.of(context).appBarTheme.foregroundColor,
                      fontSize: 18,
                    ),
                    onChanged: _onQueryChanged,
                    onSubmitted: _submit,
                    onTap: () => _focusedZone = -1,
                  ),
                ),
                actions: [
                  if (_query.isNotEmpty)
                    IconButton(
                      tooltip: tr('Clear'),
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchDebounce?.cancel();
                        _hubDebounce?.cancel();
                        setState(() {
                          _controller.clear();
                          _query = '';
                          _shown = '';
                          _dbVodResults = null;
                          _dbSeriesResults = null;
                          _programmes = null;
                          _clearHub();
                        });
                      },
                    ),
                ],
              ),
              body: Focus(
                focusNode: _resultsHolder,
                child: Column(
                  children: [
                    if (q.isEmpty) _buildSuggestionPills(scheme),
                    const _WarmupLine(),
                    Expanded(
                      child: q.isEmpty
                          ? (_recentSearches.isEmpty
                              ? Center(
                                  child: Text(
                                    tr(
                                      'Search Live TV, Movies, TV Shows & the Media Hub',
                                    ),
                                  ),
                                )
                              : const SizedBox())
                          : _buildResultRows(rows),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionPills(ColorScheme scheme) {
    if (_recentSearches.isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Recent searches'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              TextButton(
                onPressed: () {
                  context.read<StorageService>().clearRecentSearches();
                  setState(() => _recentSearches = []);
                },
                child: Text(tr('Clear')),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _recentSearches.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final term = _recentSearches[i];
                return ActionChip(
                  focusNode: i == 0 ? _recentFirstFocus : null,
                  avatar: const Icon(Icons.history, size: 16),
                  label: Text(term),
                  onPressed: () {
                    _resultsHolder.requestFocus();

                    _focusedZone = 0;
                    _focusResultsWhenReady = true;
                    _runSearch(term);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<_ResultRow> _buildRows(PlaylistManager playlist, String q) {
    final rows = <_ResultRow>[];
    final search = TitleSearch(q);

    final enabled = playlist.shownProfiles;
    _sourceNames =
        enabled.length > 1 ? {for (final p in enabled) p.id: p.name} : null;

    final channelMatches = _matching(playlist, 'tv', search);
    if (channelMatches.isNotEmpty) {
      rows.add(_buildChannelRow(rows.length, tr('Live TV'), channelMatches));
    }
    final programmes = _programmes;
    if (programmes != null && programmes.isNotEmpty) {
      rows.add(_buildProgrammeRow(rows.length, tr('Programmes'), programmes));
    }
    final prefs = context.read<AppPreferences>();
    if (prefs.hideMoviesShows) return rows..addAll(_buildHubRows(rows.length));

    final vodFound = playlist.hasCatalogDb
        ? _dbVodResults
        : _matching(playlist, 'vod', search);
    final vodMatches = vodFound == null
        ? null
        : _refine('movies', vodFound,
            name: (c) => c.name,
            year: (c) => _yearOfName(c.name, c.knownYear),
            added: (c) => c.addedAt);
    if (!prefs.hideMovies && vodMatches != null && vodMatches.isNotEmpty) {
      rows.add(
        _buildTitleRow(
          rows.length,
          tr('Movies'),
          _channelGroups('vod', vodMatches),
          view: 'movies',
        ),
      );
    }

    if (prefs.hideShows) {

    } else if (playlist.hasCatalogDb) {
      final seriesFound = _dbSeriesResults;
      final seriesMatches = seriesFound == null
          ? null
          : _refine('shows', seriesFound,
              name: (s) => s.name,
              year: (s) => _yearOfName(s.name, s.knownYear),
              added: (s) => s.addedAt);
      if (seriesMatches != null && seriesMatches.isNotEmpty) {
        rows.add(
          _buildSeriesRow(
            rows.length,
            tr('TV Shows'),
            _grouped(
              'series',
              seriesMatches,
              (s) => s.name,
              (s) => s.knownYear,
            ),
          ),
        );
      }
    } else {
      final seriesMatches = _refine(
          'shows', _matching(playlist, 'series', search),
          name: (c) => c.name,
          year: (c) => _yearOfName(c.name, c.knownYear),
          added: (c) => c.addedAt);
      if (seriesMatches.isNotEmpty) {
        rows.add(
          _buildTitleRow(
            rows.length,
            tr('TV Shows'),
            _channelGroups('m3u_series', seriesMatches),
            view: 'shows',
          ),
        );
      }
    }

    return rows..addAll(_buildHubRows(rows.length));
  }

  List<_ResultRow> _buildHubRows(int firstIndex) {
    final rows = <_ResultRow>[];
    final watch = ArchiveReadyWatch.instance;
    final hub = context.read<ArchiveService>();
    for (final (id, label, found) in [
      ('hub_movies', tr('Movies'), _hubMovies),
      ('hub_shows', tr('TV Shows'), _hubShows),
    ]) {
      if (found.isEmpty) continue;
      final all = _refine(id, found,
          name: (e) => e.$2.name,
          year: (e) =>

              int.tryParse(
                  (e.$2.year ?? '').trim().split(RegExp(r'\D')).first) ??
              searchTitleYear(e.$2.name));
      final items = all.length > _hubRowMax ? all.sublist(0, _hubRowMax) : all;
      final rowIndex = firstIndex + rows.length;
      final rowKey = _rowKey(id);
      if (_isList(id)) {
        final nodes = [
          for (final (s, m) in items) _itemNode('$id|${s.key}|${m.id}'),
        ];
        final columns = _gridColumns;
        rows.add(
          _ResultRow(
            label,
            rowKey,
            nodes.first,
            [
              for (var i = 0; i < items.length; i++)
                PosterCard(
                  key: ValueKey('hubg_${items[i].$1.key}_${items[i].$2.id}'),
                  focusNode: nodes[i],
                  title: items[i].$2.name,
                  sourceLabel: items[i].$1.name,
                  imageUrl: items[i].$2.posterUrl,
                  cardWidth: _gridCardWidth,
                  cardPosterHeight: _gridPosterHeight,
                  wideStyle: _wideGrid,
                  backdropUrl: items[i].$2.backgroundUrl,
                  artKey: '${items[i].$1.key}|${items[i].$2.id}',
                  rating: items[i].$2.year,
                  tag: items[i].$2.releaseTag?.label,
                  tagStrong: items[i].$2.releaseTag == HubReleaseTag.isNew,
                  ready: watch.isReady(items[i].$2.id),
                  fetching: watch.fetching.value.contains(items[i].$2.id),
                  isFavorite: hub.isFavorite(items[i].$1, items[i].$2),
                  onToggleFavorite: () => _holdHub(items[i].$1, items[i].$2),
                  onTap: () => _openHubTitle(items[i].$1, items[i].$2),
                  onFocusGained: () {
                    _focusedZone = rowIndex;
                    _showListItem(rowKey, nodes[i], i < columns ? 0 : i);
                  },
                ),
            ],
            section: rows.isEmpty ? tr('Media Hub') : null,
            hasSource: true,
            posterHeight: _gridPosterHeight,
            view: id,
            switchNode: _switchNode(id),
            list: true,
            columns: columns,
            itemNodes: nodes,
            total: items.length,
          ),
        );
        continue;
      }
      final firstFocusNode = _rowNode(id);
      rows.add(
        _ResultRow(
          label,
          rowKey,
          firstFocusNode,
          [
            for (var i = 0; i < items.length; i++)
              PosterCard(
                key: ValueKey(
                  'hub_${label}_${items[i].$1.key}_${items[i].$2.id}',
                ),
                focusNode: i == 0 ? firstFocusNode : null,
                title: items[i].$2.name,
                sourceLabel: items[i].$1.name,
                imageUrl: items[i].$2.posterUrl,
                cardWidth: _cardWidth,
                cardPosterHeight: _posterHeight,
                rating: items[i].$2.year,
                tag: items[i].$2.releaseTag?.label,
                tagStrong: items[i].$2.releaseTag == HubReleaseTag.isNew,
                ready: watch.isReady(items[i].$2.id),
                fetching: watch.fetching.value.contains(items[i].$2.id),
                isFavorite: hub.isFavorite(items[i].$1, items[i].$2),
                onToggleFavorite: () => _holdHub(items[i].$1, items[i].$2),
                onTap: () => _openHubTitle(items[i].$1, items[i].$2),
                onFocusGained: () {
                  _focusedZone = rowIndex;
                  _ensureRowVisible(rowKey);
                },
              ),
          ],
          section: rows.isEmpty ? tr('Media Hub') : null,
          hasSource: true,
          posterHeight: _posterHeight,
          view: id,
          switchNode: _switchNode(id),
          total: items.length,
        ),
      );
    }
    return rows;
  }

  _ResultRow _buildChannelRow(int rowIndex, String label, List<Channel> items) {
    final rowKey = _rowKey('local_$label');
    if (_isList('live')) {
      final shown =
          items.length > _listMax ? items.sublist(0, _listMax) : items;
      final nodes = [for (final c in shown) _itemNode('live|${c.id}')];
      final playlist = context.read<PlaylistManager>();
      return _ResultRow(
        label,
        rowKey,
        nodes.first,
        [
          for (var i = 0; i < shown.length; i++)
            SearchChannelTile(
              key: ValueKey('livel_${shown[i].id}'),
              channel: shown[i],
              focusNode: nodes[i],
              scale: _scale,
              source: _sourceNames?[shown[i].playlistId],
              starred: playlist.isChannelFavorited(shown[i].id),
              onTap: () => _openChannel(shown[i]),
              onHold: () => _toggleChannelFavorite(shown[i]),
              onFocusGained: () {
                _focusedZone = rowIndex;
                _showListItem(rowKey, nodes[i], i);
              },
              onLeft: () => _switchNode('live').requestFocus(),
            ),
        ],
        posterHeight: 64 * _scale,
        view: 'live',
        switchNode: _switchNode('live'),
        list: true,
        itemNodes: nodes,
        total: items.length,
      );
    }
    final firstFocusNode = _rowNode('local_$label');
    final children = <Widget>[
      for (var i = 0; i < items.length; i++)
        PosterCard(
          key: ValueKey('${label}_${items[i].id}'),
          focusNode: i == 0 ? firstFocusNode : null,
          title: items[i].name,
          sourceLabel: _sourceNames?[items[i].playlistId],
          imageUrl: items[i].logoUrl,

          cardWidth: _cardWidth,
          cardPosterHeight: 64 * _scale,
          fit: BoxFit.contain,
          isFavorite: context.read<PlaylistManager>().isChannelFavorited(
                items[i].id,
              ),
          onToggleFavorite: () => _toggleChannelFavorite(items[i]),
          onTap: () => _openChannel(items[i]),
          onFocusGained: () {
            _focusedZone = rowIndex;
            _ensureRowVisible(rowKey);
          },
        ),
    ];
    return _ResultRow(
      label,
      rowKey,
      firstFocusNode,
      children,
      posterHeight: 64 * _scale,
      view: 'live',
      switchNode: _switchNode('live'),
      total: items.length,
    );
  }

  _ResultRow _buildProgrammeRow(
    int rowIndex,
    String label,
    List<(EpgProgram, Channel)> items,
  ) {
    const view = 'programmes';
    final rowKey = _rowKey(view);
    final shown = items.length > _listMax ? items.sublist(0, _listMax) : items;
    String idOf((EpgProgram, Channel) e) =>
        '${e.$2.id}|${e.$1.start.millisecondsSinceEpoch}';
    if (_isList(view)) {
      final nodes = [for (final e in shown) _itemNode('prog|${idOf(e)}')];
      return _ResultRow(
        label,
        rowKey,
        nodes.first,
        [
          for (var i = 0; i < shown.length; i++)
            SearchProgrammeTile(
              key: ValueKey('progl_${idOf(shown[i])}'),
              programme: shown[i].$1,
              channel: shown[i].$2,
              focusNode: nodes[i],
              scale: _scale,
              source: _sourceNames?[shown[i].$2.playlistId],
              onTap: () => _openProgramme(shown[i].$1, shown[i].$2),
              onHold: () => unawaited(_programmeMenu(shown[i].$1, shown[i].$2)),
              onFocusGained: () {
                _focusedZone = rowIndex;
                _showListItem(rowKey, nodes[i], i);
              },
              onLeft: () => _switchNode(view).requestFocus(),
            ),
        ],
        posterHeight: 64 * _scale,
        view: view,
        switchNode: _switchNode(view),
        list: true,
        itemNodes: nodes,
        total: items.length,
      );
    }
    final firstFocusNode = _rowNode(view);
    return _ResultRow(
      label,
      rowKey,
      firstFocusNode,
      [
        for (var i = 0; i < shown.length; i++)
          PosterCard(
            key: ValueKey('prog_${idOf(shown[i])}'),
            focusNode: i == 0 ? firstFocusNode : null,
            title: shown[i].$1.title,
            sourceLabel: '${programmeWhen(shown[i].$1)} · ${shown[i].$2.name}',
            imageUrl: shown[i].$2.logoUrl,
            cardWidth: _cardWidth,
            cardPosterHeight: 64 * _scale,
            fit: BoxFit.contain,
            onToggleFavorite: () =>
                unawaited(_programmeMenu(shown[i].$1, shown[i].$2)),
            onTap: () => _openProgramme(shown[i].$1, shown[i].$2),
            onFocusGained: () {
              _focusedZone = rowIndex;
              _ensureRowVisible(rowKey);
            },
          ),
      ],
      hasSource: true,
      posterHeight: 64 * _scale,
      view: view,
      switchNode: _switchNode(view),
      total: items.length,
    );
  }

  PosterCard _titleCard<T>(
    SearchTitleGroup<T> group, {
    required Key key,
    required FocusNode? focusNode,
    required String Function(T) nameOf,
    required String playlistId,
    required String? Function(T) imageOf,
    String? Function(T)? ratingOf,
    required bool Function(T) isStarred,
    required void Function(T) onHold,
    required VoidCallback onTap,
    required int rowIndex,
    required GlobalKey rowKey,
    bool grid = false,
    String? Function(T)? backdropOf,
    Future<String?> Function(T)? loadBackdrop,
    VoidCallback? onFocused,
  }) {
    final many = group.hasCopies;
    String? firstOf(String? Function(T) of) {
      for (final copy in group.copies) {
        final value = of(copy);
        if (value != null && value.isNotEmpty) return value;
      }
      return null;
    }

    final wide = grid && _wideGrid;
    final load = loadBackdrop;

    final starred = group.copies.where(isStarred).firstOrNull;
    return PosterCard(
      key: key,
      focusNode: focusNode,
      title: many ? group.displayTitle : nameOf(group.first),
      sourceLabel: many
          ? tr('{n} sources', {'n': group.copies.length})
          : _sourceNames?[playlistId],
      imageUrl: many ? firstOf(imageOf) : imageOf(group.first),
      rating: ratingOf == null
          ? null
          : (many ? firstOf(ratingOf) : ratingOf(group.first)),
      tag: many ? group.best.label : null,
      cardWidth: grid ? _gridCardWidth : _cardWidth,
      cardPosterHeight: grid ? _gridPosterHeight : _posterHeight,
      wideStyle: wide,
      backdropUrl: wide && backdropOf != null ? firstOf(backdropOf) : null,
      artKey: wide ? '$key' : null,
      loadBackdrop: wide && load != null ? () => load(group.first) : null,
      isFavorite: starred != null,
      onToggleFavorite: () => onHold(starred ?? group.first),
      onTap: onTap,
      onFocusGained: onFocused ??
          () {
            _focusedZone = rowIndex;
            _ensureRowVisible(rowKey);
          },
    );
  }

  _ResultRow _buildTitleRow(
    int rowIndex,
    String label,
    List<SearchTitleGroup<Channel>> groups, {
    required String view,
  }) {
    final rowKey = _rowKey('local_$label');
    final playlist = context.read<PlaylistManager>();
    if (_isList(view)) {
      final shown =
          groups.length > _listMax ? groups.sublist(0, _listMax) : groups;
      final nodes = [for (final g in shown) _itemNode('$view|${g.first.id}')];
      final columns = _gridColumns;
      return _ResultRow(
        label,
        rowKey,
        nodes.first,
        [
          for (final (i, group) in shown.indexed)
            _titleCard<Channel>(
              group,
              key: ValueKey('${view}g_${group.first.id}'),
              focusNode: nodes[i],
              nameOf: (c) => c.name,
              playlistId: group.first.playlistId,
              imageOf: (c) => c.logoUrl,
              ratingOf: (c) => c.rating,
              isStarred: (c) => playlist.isChannelFavorited(c.id),
              onHold: _holdMovie,
              onTap: () => _openTitleGroup(group),
              rowIndex: rowIndex,
              rowKey: rowKey,
              grid: true,
              backdropOf: (c) => c.anyBackdropUrl,

              loadBackdrop: (c) async {
                if (!c.rawId.startsWith('xt_vod_')) return c.anyBackdropUrl;
                await playlist.getHeroVodDescription(c);
                return c.anyBackdropUrl;
              },
              onFocused: () {
                _focusedZone = rowIndex;
                _showListItem(rowKey, nodes[i], i < columns ? 0 : i);
              },
            ),
        ],
        hasSource: shown.any((g) => g.hasCopies),
        posterHeight: _gridPosterHeight,
        view: view,
        switchNode: _switchNode(view),
        list: true,
        columns: columns,
        itemNodes: nodes,
        total: groups.length,
      );
    }
    final firstFocusNode = _rowNode('local_$label');
    final children = <Widget>[
      for (final (i, group) in groups.indexed)
        _titleCard<Channel>(
          group,
          key: ValueKey('${label}_${group.first.id}'),
          focusNode: i == 0 ? firstFocusNode : null,
          nameOf: (c) => c.name,
          playlistId: group.first.playlistId,
          imageOf: (c) => c.logoUrl,
          ratingOf: (c) => c.rating,
          isStarred: (c) => playlist.isChannelFavorited(c.id),
          onHold: _holdMovie,
          onTap: () => _openTitleGroup(group),
          rowIndex: rowIndex,
          rowKey: rowKey,
        ),
    ];
    return _ResultRow(
      label,
      rowKey,
      firstFocusNode,
      children,
      hasSource: groups.any((g) => g.hasCopies),
      posterHeight: _posterHeight,
      view: view,
      switchNode: _switchNode(view),
      total: groups.length,
    );
  }

  _ResultRow _buildSeriesRow(
    int rowIndex,
    String label,
    List<SearchTitleGroup<XtreamSeries>> groups,
  ) {
    final rowKey = _rowKey('series_$label');
    final playlist = context.read<PlaylistManager>();
    if (_isList('shows')) {
      final shown =
          groups.length > _listMax ? groups.sublist(0, _listMax) : groups;
      final nodes = [for (final g in shown) _itemNode('shows|${g.first.id}')];
      final columns = _gridColumns;
      return _ResultRow(
        label,
        rowKey,
        nodes.first,
        [
          for (final (i, group) in shown.indexed)
            _titleCard<XtreamSeries>(
              group,
              key: ValueKey('showsg_${group.first.id}'),
              focusNode: nodes[i],
              nameOf: (s) => s.name,
              playlistId: group.first.playlistId,
              imageOf: (s) => s.coverUrl,
              isStarred: (s) => playlist.isSeriesFavorited(s.id),
              onHold: _holdSeries,
              onTap: () => _openSeriesGroup(group),
              rowIndex: rowIndex,
              rowKey: rowKey,
              grid: true,
              backdropOf: (s) => s.anyBackdropUrl,
              loadBackdrop: (s) async {
                await playlist.getHeroSeriesDescription(s);
                return s.anyBackdropUrl;
              },
              onFocused: () {
                _focusedZone = rowIndex;
                _showListItem(rowKey, nodes[i], i < columns ? 0 : i);
              },
            ),
        ],
        hasSource: shown.any((g) => g.hasCopies),
        posterHeight: _gridPosterHeight,
        view: 'shows',
        switchNode: _switchNode('shows'),
        list: true,
        columns: columns,
        itemNodes: nodes,
        total: groups.length,
      );
    }
    final firstFocusNode = _rowNode('series_$label');
    final children = <Widget>[
      for (final (i, group) in groups.indexed)
        _titleCard<XtreamSeries>(
          group,
          key: ValueKey('series_${group.first.id}'),
          focusNode: i == 0 ? firstFocusNode : null,
          nameOf: (s) => s.name,
          playlistId: group.first.playlistId,
          imageOf: (s) => s.coverUrl,
          isStarred: (s) => playlist.isSeriesFavorited(s.id),
          onHold: _holdSeries,
          onTap: () => _openSeriesGroup(group),
          rowIndex: rowIndex,
          rowKey: rowKey,
        ),
    ];
    return _ResultRow(
      label,
      rowKey,
      firstFocusNode,
      children,
      hasSource: groups.any((g) => g.hasCopies),
      posterHeight: _posterHeight,
      view: 'shows',
      switchNode: _switchNode('shows'),
      total: groups.length,
    );
  }

  TextScaler _labelScaler(BuildContext context) {
    final base = MediaQuery.textScalerOf(context);
    return _scale == 1 ? base : TextScaler.linear(base.scale(1) * _scale);
  }

  KeyEventResult _keepInRow(
    FocusNode row,
    KeyEvent event, {
    VoidCallback? atStart,
  }) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final right = key == LogicalKeyboardKey.arrowRight;
    if (!right && key != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused.context == null) {
      return KeyEventResult.ignored;
    }
    final here = focused.rect;
    final more = row.traversalDescendants.any(
      (n) =>
          n != focused &&
          n.context != null &&
          (right
              ? n.rect.left >= here.right - 1
              : n.rect.right <= here.left + 1),
    );
    if (more) return KeyEventResult.ignored;

    if (!right && event is KeyDownEvent) atStart?.call();
    return KeyEventResult.handled;
  }

  Widget _heading(_ResultRow row, int rowIndex) => Padding(
        key: row.rowKey,
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (row.section != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Row(
                  children: [
                    Text(
                      row.section!,
                      textScaler: _labelScaler(context),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Divider(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),

              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 6,
                children: [
                  Text(
                    row.label,
                    textScaler: _labelScaler(context),
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${row.total}',
                    textScaler: _labelScaler(context),
                    style: const TextStyle(color: Colors.white54),
                  ),
                  const SizedBox(width: 14),
                  SearchViewSwitch(
                    focusNode: row.switchNode,
                    list: row.list,

                    grid: row.view != 'live' && row.view != 'programmes',
                    scale: _scale,
                    onChanged: (list) => _setView(row.view, list),
                    onFocusGained: () {
                      _focusedZone = rowIndex;
                      _ensureRowVisible(row.rowKey);
                    },
                    onRight: _chipViews.contains(row.view)
                        ? () => _chipNode('sort|${row.view}').requestFocus()
                        : null,
                  ),
                  if (_chipViews.contains(row.view)) ...[
                    const SizedBox(width: 10),
                    ..._chips(row, rowIndex),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );

  List<Widget> _gridLines(_ResultRow row) {
    final cols = row.columns;
    final count = row.children.length;
    final height = row.posterHeight +
        PosterCard.titleHeight *
            (_wideGrid ? PosterCard.wideStyleScale : 1) *
            _scale +
        12 +
        (_sourceNames == null && !row.hasSource
            ? 0
            : PosterCard.sourceHeight * _scale);
    KeyEventResult step(int i, KeyEvent event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.arrowRight) {
        if (i + 1 < count) row.itemNodes[i + 1].requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (i == 0) {
          if (event is KeyDownEvent) row.switchNode.requestFocus();
        } else {
          row.itemNodes[i - 1].requestFocus();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return [
      for (var start = 0; start < count; start += cols)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = start; i < start + cols && i < count; i++)
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, event) => step(i, event),
                    child: row.children[i],
                  ),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _buildResultRows(List<_ResultRow> rows) {
    if (rows.isEmpty && _hubSearching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off,
                size: 48,
                color: Theme.of(context).disabledColor,
              ),
              const SizedBox(height: 12),
              Text(tr('Nothing found')),
            ],
          ),
        ),
      );
    }

    final entries = <Widget>[];
    for (final (rowIndex, row) in rows.indexed) {
      entries.add(_heading(row, rowIndex));
      if (row.list) {
        if (row.grid) {
          entries.addAll(_gridLines(row));
        } else {
          entries.addAll(row.children);
        }
        if (row.total > row.children.length) {
          entries.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                tr('Showing {shown} of {total}: type more to narrow it down', {
                  'shown': row.children.length,
                  'total': row.total,
                }),
                style: const TextStyle(color: Colors.white54),
              ),
            ),
          );
        }
        entries.add(const SizedBox(height: 16));
        continue;
      }
      entries.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: SizedBox(
            height: row.posterHeight +
                PosterCard.titleHeight * _scale +
                12 +
                (_sourceNames == null && !row.hasSource
                    ? 0
                    : PosterCard.sourceHeight * _scale),
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (node, event) => _keepInRow(
                node,
                event,
                atStart: () => row.switchNode.requestFocus(),
              ),
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),

                scrollCacheExtent: ScrollCacheExtent.pixels(_cardWidth * 2),
                children: row.children,
              ),
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      itemCount: entries.length,
      itemBuilder: (context, i) => entries[i],
    );
  }
}

class _WarmupLine extends StatelessWidget {
  const _WarmupLine();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
