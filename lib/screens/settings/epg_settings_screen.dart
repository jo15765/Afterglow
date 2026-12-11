import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/catalog_database.dart';
import '../../services/epg_service.dart';
import '../../services/playlist_manager.dart';
import '../../services/storage_service.dart';
import '../../utils/time_format.dart';
import '../../utils/constants.dart';
import '../../utils/tv_theme.dart';
import '../../utils/xtream.dart';
import '../../models/playlist_profile.dart';
import 'free_guides_screen.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/tv_dialog_option.dart';
import '../../widgets/settings_scaffold.dart';
import '../catalog_sync_screen.dart';
import 'channel_linking_screen.dart';
import 'epg_channel_matching_screen.dart';
import '../../l10n/l10n.dart';

class EpgSettingsScreen extends StatefulWidget {
  const EpgSettingsScreen({super.key});

  @override
  State<EpgSettingsScreen> createState() => _EpgSettingsScreenState();
}

class _EpgSettingsScreenState extends State<EpgSettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late int _refreshInterval;

  final List<FocusScopeNode> _tabScopes =
      List.generate(3, (i) => FocusScopeNode(debugLabel: 'epg-tab-$i'));

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this)

      ..addListener(() {
        if (mounted) setState(() {});
      });
    _refreshInterval = context.read<StorageService>().getRefreshInterval();
  }

  @override
  void dispose() {
    _tabController.dispose();
    for (final scope in _tabScopes) {
      scope.dispose();
    }
    super.dispose();
  }

  void _goToTab(int index) {
    final clamped = index.clamp(0, 2);
    if (clamped == _tabController.index) return;
    setState(() => _tabController.index = clamped);
    _tabScopes[clamped].requestFocus();
  }

  void _handleTabArrow(TraversalDirection direction, int tabDelta) {
    final moved =
        FocusManager.instance.primaryFocus?.focusInDirection(direction) ??
            false;
    if (!moved) _goToTab(_tabController.index + tabDelta);
  }

  List<EpgSource> _sources() => context.read<PlaylistManager>().epgSources();

  Future<void> _applyInterval(int minutes) async {
    setState(() => _refreshInterval = minutes);
    final storage = context.read<StorageService>();
    await storage.setRefreshInterval(minutes);
    if (mounted) {

      context.read<EpgService>().startAutoRefresh(
          minutes, context.read<PlaylistManager>().epgSources);
    }
  }

  Future<void> _updateNow() async {
    final sources = _sources();
    if (sources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr('No EPG URL set yet — add a playlist first.'))),
      );
      return;
    }
    await context.read<EpgService>().refreshAll();
  }

  Future<void> _clearCache() async {
    final storage = context.read<StorageService>();
    final catalogDb = context.read<CatalogDatabase>();
    final playlist = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    await storage.clearCache();

    await epg.clearAll();

    await catalogDb.clearAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Cache cleared.'))));

    if (playlist.isXtream && mounted) {
      await confirmAndRunFullCatalogSync(context, playlist);
    }
  }

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();

    return withTvThemeIfNeeded(
        context,
        (context) => SettingsScaffold(

              wide: true,
              title: tr('EPG'),
              bottom: TabBar(
                controller: _tabController,
                tabs: [
                  Tab(text: tr('General')),
                  Tab(text: tr('EPG Matching')),
                  Tab(text: tr('Channel Pairing')),
                ],
              ),
              body: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                      _handleTabArrow(TraversalDirection.left, -1),
                  const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                      _handleTabArrow(TraversalDirection.right, 1),
                  const SingleActivator(LogicalKeyboardKey.digit1): () =>
                      _goToTab(0),
                  const SingleActivator(LogicalKeyboardKey.digit2): () =>
                      _goToTab(1),
                  const SingleActivator(LogicalKeyboardKey.digit3): () =>
                      _goToTab(2),
                },
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    ExcludeFocus(
                      excluding: _tabController.index != 0,
                      child: FocusScope(
                        node: _tabScopes[0],
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            DropdownButtonFormField<int>(
                              initialValue: _refreshInterval,
                              decoration: InputDecoration(
                                labelText: tr('Auto-refresh interval'),
                                border: const OutlineInputBorder(),

                                helperText: _refreshInterval ==
                                        AppConstants.hourlyRefreshMinutes
                                    ? tr(
                                        'Each update downloads and reads the whole guide again, so every hour uses more of the box. On a slow box, pick 3 hours or more. While Afterglow TV is closed, the guide updates every 3 hours at most.')
                                    : null,
                                helperMaxLines: 3,
                              ),
                              items: AppConstants.refreshIntervalOptions
                                  .map((m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(m == 60
                                          ? tr('1 hour')
                                          : tr('{p} hours', {'p': m ~/ 60}))))
                                  .toList(),
                              onChanged: (value) {
                                if (value != null) _applyInterval(value);
                              },
                            ),
                            const SizedBox(height: 12),
                            Text(
                              epg.lastUpdated == null
                                  ? tr('EPG never updated')
                                  : tr('EPG last updated: {p}', {
                                      'p': TimeFormat.dateTime(epg.lastUpdated!)
                                    }),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              icon: epg.isLoading
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.calendar_month),
                              label: Text(tr('Update EPG Now')),
                              onPressed: epg.isLoading ? null : _updateNow,
                            ),
                            const Divider(height: 32),
                            const _CustomEpgSection(),
                            const Divider(height: 32),
                            OutlinedButton(
                              onPressed: _clearCache,
                              child: Text(tr('Clear Cache')),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tr('Clears the cached EPG and catalog data — playlist source, favorites, and group visibility are kept.'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    ExcludeFocus(
                      excluding: _tabController.index != 1,
                      child: FocusScope(
                        node: _tabScopes[1],
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                              child: _TabIntro(
                                title: tr('EPG Matching'),
                                body: tr(
                                    'Fixes a channel with no program data by manually assigning it to an entry in the loaded EPG feed — useful when a provider\'s own id doesn\'t match a third-party source.'),
                              ),
                            ),
                            const Expanded(child: EpgChannelMatchingScreen()),
                          ],
                        ),
                      ),
                    ),
                    ExcludeFocus(
                      excluding: _tabController.index != 2,
                      child: FocusScope(
                        node: _tabScopes[2],
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                              child: _TabIntro(
                                title: tr('Channel Pairing'),
                                body: tr(
                                    'Links a channel on one playlist to its equivalent on another. If a live channel fails to load, or you switch to it yourself from the player, playback can fall back to the paired channel on the other playlist instead.'),
                              ),
                            ),
                            const Expanded(child: ChannelLinkingScreen()),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ));
  }
}

class _TabIntro extends StatelessWidget {
  const _TabIntro({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(body, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _CustomEpgSection extends StatefulWidget {
  const _CustomEpgSection();

  @override
  State<_CustomEpgSection> createState() => _CustomEpgSectionState();
}

class _CustomEpgSectionState extends State<_CustomEpgSection> {
  final _controller = TextEditingController();
  final _fieldFocus = FocusNode(debugLabel: 'custom-epg-field');
  String? _playlistId;

  @override
  void dispose() {
    _controller.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  String _customUrlOf(PlaylistProfile p) {
    if (p.mode == 'xtream') {
      final auto = XtreamHelper.buildEpgUrl(
          server: p.xtreamServer ?? '',
          username: p.xtreamUsername ?? '',
          password: p.xtreamPassword ?? '');
      if (p.epgUrl == auto) return '';
    }
    return p.epgUrl ?? '';
  }

  void _select(PlaylistProfile? p) {
    setState(() => _playlistId = p?.id);
    _controller.text = p == null ? '' : _customUrlOf(p);
  }

  Future<void> _save(PlaylistProfile p) async {
    final manager = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    final custom = _controller.text.trim();
    final url = custom.isNotEmpty
        ? custom
        : p.mode == 'xtream'
            ? XtreamHelper.buildEpgUrl(
                server: p.xtreamServer ?? '',
                username: p.xtreamUsername ?? '',
                password: p.xtreamPassword ?? '')
            : '';
    await manager.updatePlaylist(p.copyWith(epgUrl: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(custom.isEmpty && url.isEmpty
            ? tr('Custom EPG URL cleared.')
            : tr('Custom EPG URL saved.'))));

    final listGuides = p.playlistEpgUrls?.isNotEmpty ?? false;
    if ((url.isNotEmpty || listGuides) && p.enabled) {

      await epg.refreshAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = context.watch<PlaylistManager>().profiles;
    PlaylistProfile? selected;
    for (final p in profiles) {
      if (p.id == _playlistId) selected = p;
    }

    final listGuides = selected == null || selected.isXtream
        ? const <String>[]
        : selected.playlistEpgUrls ?? const <String>[];
    final hint = listGuides.isEmpty
        ? null
        : listGuides.map(_ExtraGuidesState._shortName).join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Custom EPG (XMLTV) URL — optional'),
            style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: selected?.id,
          decoration: InputDecoration(
            labelText: tr('Use with playlist'),
            border: const OutlineInputBorder(),
          ),
          items: profiles
              .map((p) => DropdownMenuItem(value: p.id, child: Text(p.name)))
              .toList(),
          onChanged: (id) {
            PlaylistProfile? pick;
            for (final p in profiles) {
              if (p.id == id) pick = p;
            }
            _select(pick);
          },
        ),
        if (selected != null) ...[
          const SizedBox(height: 12),
          TvTextFieldGate(
            focusNode: _fieldFocus,
            builder: (context, readOnly) => TextField(
              controller: _controller,
              focusNode: _fieldFocus,
              readOnly: readOnly,
              decoration: InputDecoration(
                labelText: tr('Custom EPG (XMLTV) URL — optional'),
                hintText: hint,
                floatingLabelBehavior:
                    hint == null ? null : FloatingLabelBehavior.always,
                border: const OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.save_outlined),
            label: Text(tr('Save EPG URL')),
            onPressed: () => _save(selected!),
          ),
          const SizedBox(height: 20),
          _ExtraGuides(profile: selected),
          const SizedBox(height: 20),
          _GuideTimes(profile: selected),
        ],
        const SizedBox(height: 4),
        Text(
          tr('Pick a playlist, then paste a third-party XMLTV link. Leave it blank to use the guide of that playlist. A channel is only filled in when the ids in the feed match the playlist.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _ExtraGuides extends StatefulWidget {
  const _ExtraGuides({required this.profile});

  final PlaylistProfile profile;

  @override
  State<_ExtraGuides> createState() => _ExtraGuidesState();
}

class _ExtraGuidesState extends State<_ExtraGuides> {
  static const _max = PlaylistProfile.maxExtraGuides;
  final _controller = TextEditingController();
  final _fieldFocus = FocusNode(debugLabel: 'extra-epg-field');

  @override
  void dispose() {
    _controller.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  void _say(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _save(List<String> urls, {bool refresh = false}) async {
    final manager = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    await manager.updatePlaylist(widget.profile.copyWith(extraEpgUrls: urls));

    if (refresh && widget.profile.enabled) unawaited(epg.refreshAll());
  }

  Future<void> _add() async {
    final url = _controller.text.trim();
    final uri = Uri.tryParse(url);
    final urls = widget.profile.extraEpgUrls;
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      _say(tr('Enter a full http(s):// link to an XMLTV file.'));
      return;
    }
    if (widget.profile.mainEpgUrls.contains(url) || urls.contains(url)) {
      _say(tr('This guide is already in the list.'));
      return;
    }
    if (urls.length >= _max) {
      _say(tr('Up to {count} extra guides per playlist.', {'count': _max}));
      return;
    }
    _controller.clear();
    await _save([...urls, url], refresh: true);
    if (mounted) _say(tr('Guide added. Updating the guide…'));
  }

  Future<void> _remove(String url) async {
    await _save([...widget.profile.extraEpgUrls]..remove(url), refresh: true);
    if (mounted) _say(tr('Guide removed.'));
  }

  Future<void> _moveUp(int i) async {
    final urls = [...widget.profile.extraEpgUrls];
    final url = urls.removeAt(i);
    urls.insert(i - 1, url);
    await _save(urls, refresh: true);
  }

  static String _shortName(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final file = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return file == null ? uri.host : '${uri.host} / $file';
  }

  @override
  Widget build(BuildContext context) {
    final urls = widget.profile.extraEpgUrls;
    final text = Theme.of(context).textTheme;

    final first = widget.profile.mainEpgUrls.length + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('More guides for this playlist'), style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          tr('They load after the guide of the playlist, in this order. A channel an earlier guide already fills keeps it, so these only fill the gaps. A channel is filled when the ids in the feed match it, or once you assign it a guide channel.'),
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),

        OutlinedButton.icon(
          icon: const Icon(Icons.public),
          label: Text(tr('Free guides by country')),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => FreeGuidesScreen(playlistId: widget.profile.id))),
        ),
        const SizedBox(height: 8),
        for (final (i, url) in urls.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                SizedBox(
                    width: 28,
                    child: Text('${i + first}.', style: text.bodyMedium)),
                Expanded(
                  child: Text(_shortName(url),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium),
                ),
                if (i > 0)
                  IconButton(
                    icon: const Icon(Icons.arrow_upward),
                    tooltip: tr('Move up'),
                    onPressed: () => _moveUp(i),
                  ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: tr('Remove'),
                  onPressed: () => _remove(url),
                ),
              ],
            ),
          ),
        if (urls.length < _max) ...[
          const SizedBox(height: 4),
          TvTextFieldGate(
            focusNode: _fieldFocus,
            builder: (context, readOnly) => TextField(
              controller: _controller,
              focusNode: _fieldFocus,
              readOnly: readOnly,
              decoration: InputDecoration(
                labelText: tr('Another guide (XMLTV) URL'),
                border: const OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: Text(tr('Add guide')),
            onPressed: _add,
          ),
        ],
      ],
    );
  }
}

class _GuideTimes extends StatefulWidget {
  const _GuideTimes({required this.profile});

  final PlaylistProfile profile;

  @override
  State<_GuideTimes> createState() => _GuideTimesState();
}

class _GuideTimesState extends State<_GuideTimes> {
  static final _steps = [for (var m = -720; m <= 720; m += 30) m];

  Future<void> _pick(String url, int current) async {
    final picked = await showGlassMenu<int>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 300,
        title: Text(tr('Guide time')),
        children: [
          for (final m in _steps)
            TvDialogOption(
              autofocus: m == current,
              onPressed: () => Navigator.of(context).pop(m),
              child: Row(children: [
                Expanded(child: Text(guideShiftLabel(m))),
                if (m == current)
                  const Icon(Icons.check, size: 18, color: Colors.white),
              ]),
            ),
        ],
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    final storage = context.read<StorageService>();
    final manager = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    await storage.setGuideShift(url, picked);
    debugPrint('EpgService: guide shift $picked min for a guide of '
        '${widget.profile.name}');
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Guide time saved. Updating the guide…'))));
    if (widget.profile.enabled) {
      unawaited(epg.loadGuides(manager.epgSources(), {url}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final urls = widget.profile.guideUrls.where((u) => u.isNotEmpty).toList();
    if (urls.isEmpty) return const SizedBox.shrink();
    final shifts = context.read<StorageService>().getGuideShifts();
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Guide times'), style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          tr("If every programme of a guide starts too early or too late, move that guide's times here."),
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final url in urls)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(_ExtraGuidesState._shortName(url),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.schedule, size: 18),
                  label: Text(guideShiftLabel(shifts[url] ?? 0)),
                  onPressed: () => _pick(url, shifts[url] ?? 0),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

String guideShiftLabel(int minutes) {
  if (minutes == 0) return tr("Guide's own times");
  final sign = minutes > 0 ? '+' : '−';
  final m = minutes.abs();
  final h = m ~/ 60;
  final rest = m % 60;
  final amount = h == 0
      ? tr('{m} min', {'m': rest})
      : rest == 0
          ? tr('{h} h', {'h': h})
          : tr('{h} h {m} min', {'h': h, 'm': rest});
  return '$sign$amount';
}
