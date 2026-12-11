import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/channel.dart';
import '../models/xtream_series.dart';
import '../services/app_preferences.dart';
import '../services/catalog_database.dart';
import '../services/external_player.dart';
import '../services/gone_series.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playlist_manager.dart';
import '../services/search_title_groups.dart';
import '../services/storage_service.dart';
import '../services/tmdb_enrichment_service.dart';
import '../utils/catalog_sort.dart';
import '../utils/catalog_year_filter.dart';
import '../utils/tv_theme.dart';
import '../utils/display_title.dart';
import '../widgets/glass_filter_chip.dart';
import '../widgets/glass_menu.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/title_hold_menu.dart';
import '../widgets/detail_header.dart';
import '../widgets/poster_card.dart';
import '../widgets/tv_dialog_option.dart';
import 'movie_detail_screen.dart';
import 'external_player_open.dart';
import 'series_detail_screen.dart';
import '../l10n/l10n.dart';
import '../utils/refined_finish.dart';

class GroupCatalogScreen extends StatefulWidget {
  const GroupCatalogScreen({
    super.key,
    required this.category,
    required this.playlistId,
    required this.title,
  });

  final String category;
  final String playlistId;
  final String title;

  @override
  State<GroupCatalogScreen> createState() => _GroupCatalogScreenState();
}

class _GroupCatalogScreenState extends State<GroupCatalogScreen> {

  late final FocusNode _backButtonFocus = FocusNode(
      debugLabel: 'catalog-back',
      onKeyEvent: (node, event) => _onHeaderKey(node, event));

  final FocusNode _sortNode = FocusNode(debugLabel: 'catalog-sort');
  final FocusNode _yearNode = FocusNode(debugLabel: 'catalog-year');

  CatalogSort _sort = CatalogSort.none;

  CatalogYearFilter? _yearFilter;
  static final Map<String, CatalogYearFilter> _lastYear = {};

  String get _yearKey =>
      '${widget.playlistId}|${widget.category}|${widget.title}';

  List<int?>? _nameYears;

  bool _enrichmentStarted = false;

  int? _enrichDone;
  int? _enrichTotal;

  final ValueNotifier<_Spot?> _spot = ValueNotifier(null);

  List<Channel> _vodItems = [];
  List<XtreamSeries> _seriesItems = [];
  bool _loading = true;

  final Map<int, FocusNode> _gridNodes = {};
  final ScrollController _gridScroll = ScrollController();
  double _rowExtent = 0;

  FocusNode _gridNode(int index) => _gridNodes[index] ??= FocusNode();

  @override
  void initState() {
    super.initState();
    final saved =
        context.read<StorageService>().getCatalogSort(widget.category);
    _sort = catalogSortFrom(saved);
    _yearFilter = _lastYear[_yearKey];
    _loadItems();
  }

  String _sortLabel(CatalogSort mode) => switch (mode) {
        CatalogSort.none => tr('Default'),
        CatalogSort.aToZ => tr('A to Z'),
        CatalogSort.zToA => tr('Z to A'),
        CatalogSort.rating => tr('Rating (high to low)'),
        CatalogSort.addedDate => tr('Date added/updated'),
        CatalogSort.tmdb => 'TMDB',
      };

  Future<void> _loadItems() async {
    final db = context.read<CatalogDatabase>();
    if (widget.category == 'vod') {
      final items = await db.getVodCategory(widget.playlistId, widget.title);
      if (!mounted) return;
      setState(() {
        _vodItems = items;
        _nameYears = null;
        _loading = false;
      });
    } else {
      final items = GoneSeries.without(
          await db.getSeriesCategory(widget.playlistId, widget.title),
          (s) => s.id);
      if (!mounted) return;
      setState(() {
        _seriesItems = items;
        _nameYears = null;
        _loading = false;
      });
    }
    _spotFirst();
    _resumeTmdbSort();
  }

  void _spotFirst() {
    if (widget.category == 'vod') {
      final first = _shownVod().firstOrNull;
      _spot.value = first == null ? null : _Spot.vod(first);
    } else {
      final first = _shownSeries().firstOrNull;
      _spot.value = first == null ? null : _Spot.series(first);
    }
  }

  List<int?> _years() => widget.category == 'vod'
      ? catalogYears(
          _vodItems,
          _nameYears ??= catalogNameYears(_vodItems, (c) => c.name),
          (c) => c.knownYear)
      : catalogYears(
          _seriesItems,
          _nameYears ??= catalogNameYears(_seriesItems, (s) => s.name),
          (s) => s.knownYear);

  List<Channel> _shownVod() => _sortedChannels(_yearFilter == null
      ? _vodItems
      : keepCatalogYear(_vodItems, _years(), _yearFilter));

  List<XtreamSeries> _shownSeries() => _sortedSeries(_yearFilter == null
      ? _seriesItems
      : keepCatalogYear(_seriesItems, _years(), _yearFilter));

  @override
  void dispose() {
    _backButtonFocus.dispose();
    _sortNode.dispose();
    _yearNode.dispose();
    _spot.dispose();
    for (final node in _gridNodes.values) {
      node.dispose();
    }
    _gridScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vod = widget.category == 'vod';
    final shownVod = _loading || !vod ? const <Channel>[] : _shownVod();
    final shownSeries =
        _loading || vod ? const <XtreamSeries>[] : _shownSeries();
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return withTvThemeIfNeeded(
        context,
        (context) => Stack(
              children: [
                const Positioned.fill(child: ColoredBox(color: Colors.black)),

                Positioned.fill(
                  child: ValueListenableBuilder<_Spot?>(
                    valueListenable: _spot,
                    builder: (context, spot, _) =>
                        DetailBackdrop(url: spot?.backdrop, fadeLeft: true),
                  ),
                ),
                Scaffold(
                  backgroundColor: Colors.transparent,
                  appBar: AppBar(
                    backgroundColor: Colors.transparent,
                    elevation: 0,
                    leading: IconButton(
                      tooltip: tr('Back'),
                      focusNode: _backButtonFocus,
                      autofocus: true,
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () => Navigator.maybePop(context),
                    ),
                    toolbarHeight: 64,

                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                            _loading
                                ? widget.title
                                : '${widget.title}   ·   ${tr('{n} titles', {
                                        'n': vod
                                            ? shownVod.length
                                            : shownSeries.length
                                      })}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13, color: Colors.white70)),
                        ValueListenableBuilder<_Spot?>(
                          valueListenable: _spot,
                          builder: (context, spot, _) =>
                              _spotLine(context, spot),
                        ),
                      ],
                    ),

                    actions: narrow
                        ? null
                        : [

                            Center(child: _chips(narrow: false)),
                            const SizedBox(width: 16),
                          ],
                    bottom: narrow
                        ? PreferredSize(
                            preferredSize: const Size.fromHeight(46),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                padding:
                                    const EdgeInsets.fromLTRB(16, 0, 16, 8),
                                child: _chips(narrow: true),
                              ),
                            ),
                          )
                        : null,
                  ),
                  body: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : Column(
                          children: [
                            if (_enrichDone != null && _enrichTotal != null)
                              _buildEnrichmentBanner(context),
                            Expanded(
                              child: vod
                                  ? _buildVodGrid(context, shownVod)
                                  : _buildSeriesGrid(context, shownSeries),
                            ),
                          ],
                        ),
                ),
              ],
            ));
  }

  void _resumeTmdbSort() {
    if (_sort == CatalogSort.tmdb && !_enrichmentStarted) {
      _enrichmentStarted = true;
      _startEnrichment();
    }
  }

  void _onSortSelected(CatalogSort mode) {
    setState(() => _sort = mode);
    context
        .read<StorageService>()
        .setCatalogSort(widget.category, mode.name)
        .then((_) {
      if (mounted) {
        context.read<PlaylistManager>().applyCatalogSort(widget.category);
      }
    });
    if (mode == CatalogSort.tmdb && !_enrichmentStarted) {
      _enrichmentStarted = true;
      _startEnrichment();
    }
  }

  Widget _chips({required bool narrow}) {
    String label(String name, String? value) =>
        value == null ? name : (narrow ? value : '$name  ·  $value');
    final maxLabel = narrow ? 150.0 : 220.0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      GlassFilterChip(
        focusNode: _sortNode,
        icon: Icons.sort,
        label: label(
            tr('Sort'), _sort == CatalogSort.none ? null : _sortLabel(_sort)),
        maxLabelWidth: maxLabel,
        selected: _sort != CatalogSort.none,
        onSelect: _pickSort,
        onKey: (e) => _onHeaderKey(_sortNode, e),
      ),
      const SizedBox(width: 6),
      GlassFilterChip(
        focusNode: _yearNode,
        icon: Icons.calendar_month,
        label: label(tr('Year'), _yearFilter?.label),
        maxLabelWidth: maxLabel,
        selected: _yearFilter != null,
        onSelect: _pickYear,
        onKey: (e) => _onHeaderKey(_yearNode, e),
      ),
    ]);
  }

  Future<void> _pickSort() async {
    final picked = await showGlassMenu<CatalogSort>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(tr('Sort')),
          maxWidth: 420,
          children: [
            for (final mode in CatalogSort.values)
              TvDialogOption(
                autofocus: mode == _sort,
                onPressed: () => Navigator.of(dialogContext).pop(mode),
                child:
                    GlassMenuChoice(label: _sortLabel(mode), on: mode == _sort),
              ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null || picked == _sort) return;
    _onSortSelected(picked);
  }

  Future<void> _pickYear() async {
    if (_loading) return;
    final choices = catalogYearChoices(_years());
    final current = _yearFilter;

    final listed = current != null &&
        [...choices.decades, ...choices.years].any((c) => c.filter == current);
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
              autofocus: filter == null ? !listed : filter == current,
              onPressed: () =>
                  Navigator.of(dialogContext).pop((filter: filter)),
              child: GlassMenuChoice(
                  label: label,
                  on: filter == current,
                  detail: count == null ? null : '$count'),
            );
        return SwallowHeldActivate(
          child: GlassMenuDialog(
            title: Text(tr('Year')),
            maxWidth: 420,
            children: [
              option(null, tr('All years')),
              if (choices.decades.isNotEmpty) ...[
                section(tr('Decade')),
                for (final c in choices.decades)
                  option(c.filter, c.filter.label, c.count),
              ],
              if (choices.years.isNotEmpty) ...[
                section(tr('Year')),
                for (final c in choices.years)
                  option(c.filter, c.filter.label, c.count),
              ] else
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(tr('These titles carry nothing to filter by.'),
                      style: const TextStyle(color: Colors.white70)),
                ),
            ],
          ),
        );
      },
    );
    if (!mounted || picked == null || picked.filter == _yearFilter) return;
    _setYearFilter(picked.filter);
  }

  void _setYearFilter(CatalogYearFilter? filter) {
    if (filter == null) {
      _lastYear.remove(_yearKey);
    } else {
      _lastYear[_yearKey] = filter;
    }

    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
    setState(() => _yearFilter = filter);
    _spotFirst();
  }

  KeyEventResult _onHeaderKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final header = [_backButtonFocus, _sortNode, _yearNode];
    final i = header.indexOf(node);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (i > 0) header[i - 1].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (i >= 0 && i < header.length - 1) header[i + 1].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusFirstTitle();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  void _focusFirstTitle() {
    if (!_gridScroll.hasClients) return;
    if (_gridScroll.offset > 0) _gridScroll.jumpTo(0);
    _gridNode(0).requestFocus();
  }

  void _startEnrichment() {
    final storage = context.read<StorageService>();
    final db = context.read<CatalogDatabase>();
    final service = TmdbEnrichmentService(storage, db);

    var lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    const uiThrottle = Duration(milliseconds: 400);
    void onProgress(int done, int total) {
      if (!mounted) return;
      final isDone = done >= total;
      final now = DateTime.now();
      if (!isDone && now.difference(lastUiUpdate) < uiThrottle) return;
      lastUiUpdate = now;
      setState(() {
        if (isDone) {

          _enrichDone = null;
          _enrichTotal = null;
        } else {
          _enrichDone = done;
          _enrichTotal = total;
        }
      });
    }

    if (widget.category == 'vod') {
      service.enrichVod(_vodItems, onProgress: onProgress);
    } else {
      service.enrichSeries(_seriesItems, onProgress: onProgress);
    }
  }

  Widget _buildEnrichmentBanner(BuildContext context) {
    final done = _enrichDone!;
    final total = _enrichTotal!;
    return Container(
      width: double.infinity,
      color: Colors.black.withValues(alpha: 0.4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              tr('Fetching TMDB release dates... {done}/{total}',
                  {'done': done, 'total': total}),
              style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 4),
          LinearProgressIndicator(value: total == 0 ? null : done / total),
        ],
      ),
    );
  }

  bool _wide(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final portraitPhone = size.width < 600 && size.height > size.width;
    return context.watch<AppPreferences>().wideCards && !portraitPhone;
  }

  PlaylistManager _playlist(BuildContext context) {
    context.select<PlaylistManager, int>((p) => p.favoritesVersion);
    return context.read<PlaylistManager>();
  }

  Widget _buildVodGrid(BuildContext context, List<Channel> items) {
    final playlist = _playlist(context);
    final storage = context.read<StorageService>();
    final wide = _wide(context);
    return _posterGrid(
      items,
      wide: wide,
      (c, node) => PosterCard(
        focusNode: node,
        title: c.name,

        imageUrl: c.posterUrl ?? c.logoUrl,
        rating: c.rating,
        cardWidth: wide ? PosterCard.wideStyleWidth : PosterCard.width,
        cardPosterHeight:
            wide ? PosterCard.wideStylePosterHeight : PosterCard.posterHeight,
        wideStyle: wide,
        backdropUrl: c.anyBackdropUrl,
        artKey: c.id,

        loadBackdrop: wide && c.rawId.startsWith('xt_vod_')
            ? () async {
                await playlist.getHeroVodDescription(c);
                return c.anyBackdropUrl;
              }
            : null,
        watched: storage.isFullyWatched(c.id),
        progressFraction: storage.getWatchedFraction(c.id),
        isFavorite: playlist.isChannelFavorited(c.id),
        onToggleFavorite: () => _holdMovie(context, playlist, storage, c),
        onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => MovieDetailScreen(channel: c))),
        onFocusGained: () => _spot.value = _Spot.vod(c),
      ),
    );
  }

  Widget _buildSeriesGrid(BuildContext context, List<XtreamSeries> items) {
    final playlist = _playlist(context);
    final wide = _wide(context);
    return _posterGrid(
      items,
      wide: wide,
      (s, node) => PosterCard(
        focusNode: node,
        title: s.name,
        imageUrl: s.posterUrl ?? s.coverUrl,
        rating: s.rating,
        cardWidth: wide ? PosterCard.wideStyleWidth : PosterCard.width,
        cardPosterHeight:
            wide ? PosterCard.wideStylePosterHeight : PosterCard.posterHeight,
        wideStyle: wide,
        backdropUrl: s.anyBackdropUrl,
        artKey: s.id,
        loadBackdrop: wide
            ? () async {
                await playlist.getHeroSeriesDescription(s);
                return s.anyBackdropUrl;
              }
            : null,
        isFavorite: playlist.isSeriesFavorited(s.id),
        onToggleFavorite: () => _holdSeries(context, playlist, s),
        onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => SeriesDetailScreen(series: s))),
        onFocusGained: () => _spot.value = _Spot.series(s),
      ),
    );
  }

  List<Channel> _sortedChannels(List<Channel> items) =>
      sortCatalogChannels(items, _sort);

  List<XtreamSeries> _sortedSeries(List<XtreamSeries> items) =>
      sortCatalogSeries(items, _sort);

  void _toggleFavoriteWithFeedback(
      BuildContext context, PlaylistManager playlist, Channel channel) {
    playlist.toggleFavorite(channel);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(channel.isFavorite
          ? tr('Added to Favorites')
          : tr('Removed from Favorites')),
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _holdMovie(BuildContext context, PlaylistManager playlist,
      StorageService storage, Channel movie) async {
    final action = await showTitleHoldMenu(context,
        title: movie.name,
        isFavorite: playlist.isChannelFavorited(movie.id),
        watched: storage.isFullyWatched(movie.id),
        external: ExternalPlayer.instance.canOpen(movie),
        playOnTv: PlayOnTvItems.channel(playlist, movie));
    if (!context.mounted || action == null) return;
    if (action == TitleHoldAction.external) {
      await openInExternalPlayer(context, movie);
      if (mounted) setState(() {});
      return;
    }
    if (action == TitleHoldAction.favorite) {
      _toggleFavoriteWithFeedback(context, playlist, movie);
      return;
    }
    await setMovieWatched(context, movie,
        watched: action == TitleHoldAction.watched);
    if (mounted) setState(() {});
  }

  Future<void> _holdSeries(BuildContext context, PlaylistManager playlist,
      XtreamSeries series) async {
    final action = await showTitleHoldMenu(context,
        title: series.name,
        isFavorite: playlist.isSeriesFavorited(series.id),
        playOnTv: PlayOnTvItems.show(playlist, series));
    if (!context.mounted || action == null) return;
    if (action == TitleHoldAction.favorite) {
      _toggleSeriesFavoriteWithFeedback(playlist, series);
      return;
    }
    await setSeriesWatched(context, series,
        watched: action == TitleHoldAction.watched);
  }

  void _toggleSeriesFavoriteWithFeedback(
      PlaylistManager playlist, XtreamSeries series) {
    playlist.toggleSeriesFavorite(series);
    setState(() {});
  }

  Widget _posterGrid<T>(
      List<T> items, Widget Function(T, FocusNode) posterBuilder,
      {bool wide = false}) {
    if (items.isEmpty) {
      final group = widget.category == 'vod' ? _vodItems : _seriesItems;
      return Center(
          child: Text(group.isEmpty
              ? tr('No items in this group.')
              : tr('No titles match these filters.')));
    }
    const padding = 24.0, spacing = 8.0;
    final maxExtent =
        (wide ? PosterCard.wideStyleWidth : PosterCard.width) + 12;
    final mainExtent =
        (wide ? PosterCard.wideStyleHeight : PosterCard.height) + 10;
    _rowExtent = mainExtent + spacing;
    return LayoutBuilder(builder: (context, box) {

      final columns = ((box.maxWidth - 2 * padding) / (maxExtent + spacing))
          .ceil()
          .clamp(1, 1000);
      return GridView.builder(
        controller: _gridScroll,
        padding: const EdgeInsets.fromLTRB(padding, 4, padding, padding),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: maxExtent,
          mainAxisExtent: mainExtent,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
        ),
        itemCount: items.length,
        itemBuilder: (context, i) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) => _rowWrap(event, i, columns, items.length),
          child: posterBuilder(items[i], _gridNode(i)),
        ),
      );
    });
  }

  KeyEventResult _rowWrap(KeyEvent event, int i, int columns, int count) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp && i < columns) {
      _sortNode.requestFocus();
      return KeyEventResult.handled;
    }
    final lastInRow = i % columns == columns - 1 || i == count - 1;
    if (key == LogicalKeyboardKey.arrowRight && lastInRow) {
      if (i + 1 < count) _focusTitle(i + 1, down: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft && i % columns == 0 && i > 0) {
      _focusTitle(i - 1, down: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusTitle(int index, {required bool down}) {
    void show(FocusNode node) {
      node.requestFocus();
      Scrollable.ensureVisible(node.context!,
          alignmentPolicy: down
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }

    final node = _gridNodes[index];
    if (node != null && node.context != null) {
      show(node);
      return;
    }

    final position = _gridScroll.position;
    _gridScroll.jumpTo((position.pixels + (down ? _rowExtent : -_rowExtent))
        .clamp(position.minScrollExtent, position.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final built = _gridNodes[index];
      if (mounted && built != null && built.context != null) show(built);
    });
  }

  Widget _spotLine(BuildContext context, _Spot? spot) {
    if (spot == null) return const SizedBox.shrink();
    final meta = [
      if (spot.year != null) '${spot.year}',
      if (spot.rating != null) '★ ${spot.rating}',
    ];
    return Row(children: [
      Flexible(
        child: Text(spot.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                shadows: GlassBlur.shadows(
                    [const Shadow(color: Colors.black, blurRadius: 8)]))),
      ),
      if (meta.isNotEmpty) ...[
        const SizedBox(width: 14),
        Text(meta.join('   ·   '),
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.primary)),
      ],
    ]);
  }
}

class _Spot {
  const _Spot(this.title, this.backdrop, this.year, this.rating);

  factory _Spot.vod(Channel c) => _Spot(
      cleanDisplayTitle(c.name),
      c.anyBackdropUrl,
      searchTitleYear(c.name) ?? c.knownYear,
      _ratingOf(c.rating));
  factory _Spot.series(XtreamSeries s) => _Spot(
      cleanDisplayTitle(s.name),
      s.anyBackdropUrl,
      searchTitleYear(s.name) ?? s.knownYear,
      _ratingOf(s.rating));

  final String title;
  final String? backdrop;
  final int? year;
  final String? rating;

  static String? _ratingOf(String? raw) {
    final v = double.tryParse(raw ?? '');
    if (v == null || v <= 0) return null;
    return v.toStringAsFixed(1);
  }
}
