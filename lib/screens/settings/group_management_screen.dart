import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'dart:async';

import '../../models/m3u_group.dart';
import '../../services/app_preferences.dart';
import '../../services/playlist_editor_server.dart';
import '../../services/playlist_manager.dart';
import '../../utils/desktop_platform.dart' show isDesktopTarget;
import '../../widgets/phone_groups_dialog.dart';
import 'playlist_editor_screen.dart';
import '../../utils/adult_groups.dart';
import '../../utils/group_regions.dart';
import '../../utils/title_search.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_app_bar_button.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../../l10n/l10n.dart';
import 'group_regions_panel.dart';

class GroupManagementScreen extends StatefulWidget {
  const GroupManagementScreen(
      {super.key,
      required this.playlistId,
      this.deferLoading = false,
      this.openPhone = false});

  final bool openPhone;

  final String playlistId;

  final bool deferLoading;

  @override
  State<GroupManagementScreen> createState() => _GroupManagementScreenState();
}

class _GroupManagementScreenState extends State<GroupManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _searchControllers = List.generate(3, (_) => TextEditingController());
  final _searchNodes =
      List.generate(3, (i) => FocusNode(debugLabel: 'group-search-$i'));

  bool _allowPop = false;

  Future<bool> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Leave group selection?')),
        content: Text(
          tr('Your show/hide choices are saved, and anything still visible will start downloading — same as pressing Done.'),
        ),

        actions: [
          ModeButton(
            label: tr('Stay'),
            selected: false,
            onTap: () => Navigator.of(context).pop(false),
          ),
          ModeButton(
            label: tr('Leave'),
            selected: false,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  Future<void> _confirmDone() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Save playlist?')),
        content: Text(
          tr('Your playlist will be saved with the selected groups. You can always add or remove groups later in Settings > Group Management.'),
        ),

        actions: [
          ModeButton(
            label: tr('Cancel'),
            selected: false,
            onTap: () => Navigator.of(context).pop(false),
          ),
          ModeButton(
            label: tr('Confirm'),
            selected: false,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _allowPop = true);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  final List<FocusScopeNode> _tabScopes =
      List.generate(4, (i) => FocusScopeNode(debugLabel: 'group-mgmt-tab-$i'));

  PlaylistEditorServer? _phone;
  Future<void>? _phoneStarted;

  bool get _phoneOffered =>
      context.read<AppPreferences>().isTelevision || isDesktopTarget;

  Future<void> _openPhone() async {
    final server = _phone ??= PlaylistEditorScreen.newServer(context)
      ..loadShownGroups = !widget.deferLoading;
    _phoneStarted ??= server.start();
    final kind =
        const ['tv', 'vod', 'series'][_tabController.index.clamp(0, 2)];
    await showDialog<void>(
      context: context,
      builder: (_) => PhoneGroupsDialog(
        server: server,
        started: _phoneStarted!,
        playlistId: widget.playlistId,
        kind: kind,
        adding: widget.deferLoading,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.openPhone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openPhone());
      });
    }
    _tabController = TabController(length: 4, vsync: this);
    for (final node in _searchNodes) {
      node.addListener(_searchFocusChanged);
    }
  }

  void _searchFocusChanged() => setState(() {});

  @override
  void dispose() {
    final phone = _phone;
    if (phone != null) unawaited(phone.stop().whenComplete(phone.dispose));
    _tabController.dispose();
    for (final scope in _tabScopes) {
      scope.dispose();
    }
    _doneButtonFocusNode.dispose();
    for (final node in _searchNodes) {
      node.removeListener(_searchFocusChanged);
      node.dispose();
    }
    for (final controller in _searchControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _goToTab(int index) {
    final clamped = index.clamp(0, 3);
    if (clamped == _tabController.index) return;
    setState(() => _tabController.index = clamped);
    _focusTab(clamped, 0);
  }

  void _focusTab(int index, int frames) {
    if (!mounted || _tabController.index != index) return;
    final scope = _tabScopes[index];
    final rows =
        scope.traversalDescendants.where((n) => n.canRequestFocus).toList();
    if (rows.isEmpty) {
      if (frames < 30) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _focusTab(index, frames + 1));
        WidgetsBinding.instance.scheduleFrame();
      }
      return;
    }
    final last = scope.focusedChild;
    (last != null && last.canRequestFocus && rows.contains(last)
            ? last
            : rows.first)
        .requestFocus();
  }

  void _handleTabArrow(TraversalDirection direction, int tabDelta) {
    final moved =
        FocusManager.instance.primaryFocus?.focusInDirection(direction) ??
            false;
    if (!moved) _goToTab(_tabController.index + tabDelta);
  }

  final FocusNode _doneButtonFocusNode =
      FocusNode(debugLabel: 'group-mgmt-done');

  void _handleUpArrow() {
    final moved = FocusManager.instance.primaryFocus
            ?.focusInDirection(TraversalDirection.up) ??
        false;
    if (!moved) _doneButtonFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final playlist = context.watch<PlaylistManager>();

    return withTvThemeIfNeeded(
        context,
        (context) => PopScope(
            canPop: _allowPop,
            onPopInvokedWithResult: (didPop, result) async {
              if (didPop) return;
              final leave = await _confirmLeave();
              if (!context.mounted || !leave) return;
              setState(() => _allowPop = true);
              if (!context.mounted) return;

              Navigator.of(context).pop(true);
            },
            child: SettingsScaffold(

              wide: true,
              title: tr('Group Management'),

              actions: [
                if (_phoneOffered)
                  TvAppBarButton.label(
                    label: tr('Use your phone'),
                    tooltip: tr('Sort the groups on your phone'),
                    onTap: _openPhone,
                  ),
                TvAppBarButton.label(
                  label: tr('Done'),
                  focusNode: _doneButtonFocusNode,
                  onTap: () {
                    setState(() => _allowPop = true);
                    Navigator.of(context).pop(true);
                  },
                ),
              ],
              bottom: TabBar(
                controller: _tabController,
                tabs: [
                  Tab(text: tr('TV')),
                  Tab(text: tr('Movies')),
                  Tab(text: tr('TV Shows')),
                  Tab(text: tr('Confirm')),
                ],
              ),
              body: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                      _handleTabArrow(TraversalDirection.left, -1),
                  const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                      _handleTabArrow(TraversalDirection.right, 1),
                  if (!_searchNodes.any((node) => node.hasFocus)) ...{
                    const SingleActivator(LogicalKeyboardKey.digit1): () =>
                        _goToTab(0),
                    const SingleActivator(LogicalKeyboardKey.digit2): () =>
                        _goToTab(1),
                    const SingleActivator(LogicalKeyboardKey.digit3): () =>
                        _goToTab(2),
                    const SingleActivator(LogicalKeyboardKey.digit4): () =>
                        _goToTab(3),
                  },
                  const SingleActivator(LogicalKeyboardKey.arrowUp):
                      _handleUpArrow,
                },
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    FocusScope(
                      node: _tabScopes[0],
                      child: _GroupList(
                        category: 'tv',
                        groups: savedHideState(
                            playlist,
                            playlist.tvGroups.where(
                                (g) => g.playlistId == widget.playlistId)),
                        searchController: _searchControllers[0],
                        searchNode: _searchNodes[0],
                        playlist: playlist,
                        playlistId: widget.playlistId,
                        deferLoading: widget.deferLoading,
                      ),
                    ),
                    FocusScope(
                      node: _tabScopes[1],
                      child: _GroupList(
                        category: 'vod',
                        groups: savedHideState(
                            playlist,
                            playlist.vodGroups.where(
                                (g) => g.playlistId == widget.playlistId)),
                        searchController: _searchControllers[1],
                        searchNode: _searchNodes[1],
                        playlist: playlist,
                        playlistId: widget.playlistId,
                        deferLoading: widget.deferLoading,
                      ),
                    ),
                    FocusScope(
                      node: _tabScopes[2],
                      child: _GroupList(
                        category: 'series',
                        groups: savedHideState(
                            playlist,
                            playlist.seriesGroups.where(
                                (g) => g.playlistId == widget.playlistId)),
                        searchController: _searchControllers[2],
                        searchNode: _searchNodes[2],
                        playlist: playlist,
                        playlistId: widget.playlistId,
                        deferLoading: widget.deferLoading,
                      ),
                    ),
                    FocusScope(
                      node: _tabScopes[3],
                      child: _ConfirmTab(
                          onConfirm: _confirmDone,
                          onPhone: _phoneOffered ? _openPhone : null),
                    ),
                  ],
                ),
              ),
            )));
  }
}

class _ConfirmTab extends StatelessWidget {
  const _ConfirmTab({required this.onConfirm, this.onPhone});

  final VoidCallback onConfirm;

  final VoidCallback? onPhone;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_outline,
                size: 48, color: Colors.white70),
            const SizedBox(height: 16),
            Text(
              tr('If you are done selecting your groups, press Confirm below.\n\nIf you are not done yet, press Left to go back to your categories.'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 24),

            SizedBox(
              width: 240,
              child: ModeButton(
                autofocus: true,
                label: tr('Confirm'),
                selected: false,
                onTap: onConfirm,
              ),
            ),
            if (onPhone != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: 240,
                child: ModeButton(
                  label: tr('Use your phone'),
                  selected: false,
                  onTap: onPhone!,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum GroupView { all, shown, hidden }

@visibleForTesting
List<M3uGroup> savedHideState(
    PlaylistManager playlist, Iterable<M3uGroup> groups) {
  return [
    for (final g in groups)
      g.isHidden && playlist.hasGroupLock(g.playlistId, g.title)
          ? M3uGroup(
              title: g.title,
              playlistId: g.playlistId,
              channels: g.channels,
              isHidden:
                  playlist.savedHiddenGroupsFor(g.playlistId).contains(g.title))
          : g
  ];
}

@visibleForTesting
List<String> shownFirst(List<M3uGroup> groups,
    {required TitleSearch search, required GroupView view}) {
  final matches = [
    for (final g in groups)
      if ((search.isEmpty || (search.rank(g.title) ?? 9) <= 1) &&
          (view != GroupView.shown || !g.isHidden) &&
          (view != GroupView.hidden || g.isHidden))
        g
  ];
  return [
    for (final g in matches)
      if (!g.isHidden) g.title,
    for (final g in matches)
      if (g.isHidden) g.title,
  ];
}

class _GroupList extends StatefulWidget {
  const _GroupList({
    required this.category,
    required this.groups,
    required this.playlist,
    required this.playlistId,
    required this.searchController,
    required this.searchNode,
    this.deferLoading = false,
  });

  final String category;
  final List<M3uGroup> groups;
  final PlaylistManager playlist;
  final String playlistId;
  final bool deferLoading;
  final TextEditingController searchController;
  final FocusNode searchNode;

  @override
  State<_GroupList> createState() => _GroupListState();
}

class _GroupListState extends State<_GroupList> {
  final _scroll = ScrollController();
  final _showNode = FocusNode(debugLabel: 'group-search-show');
  final _clearNode = FocusNode(debugLabel: 'group-search-clear');
  late String _lastSearch;

  @override
  void initState() {
    super.initState();
    _lastSearch = widget.searchController.text;
    widget.searchController.addListener(_searchChanged);
  }

  List<GroupRegion> _regions = const [];
  Object? _regionsOf;

  bool get _hasRegions {
    final groups = widget.groups;
    final of = (
      groups.length,
      groups.isEmpty ? null : groups.first.title,
      groups.isEmpty ? null : groups.last.title,
    );
    if (of != _regionsOf) {
      _regionsOf = of;
      _regions = GroupRegions.detect([for (final g in groups) g.title]);
    }
    return _regions.any((r) => r.key.isNotEmpty);
  }

  List<M3uGroup> _groupsNow() => savedHideState(
      widget.playlist,
      switch (widget.category) {
        'vod' => widget.playlist.vodGroups,
        'series' => widget.playlist.seriesGroups,
        _ => widget.playlist.tvGroups,
      }
          .where((g) => g.playlistId == widget.playlistId));

  Future<void> _openRegions() async {
    await showGroupRegions(
      context,
      listenable: widget.playlist,
      groups: _groupsNow,
      setHidden: (titles, hidden) => widget.playlist.setGroupsHidden(
          widget.playlistId, titles, hidden,
          loadImmediately: !widget.deferLoading),
    );

    if (mounted) setState(() => _order = null);
  }

  GroupView _view = GroupView.all;
  List<String>? _order;
  Object? _orderOf;

  void _setView(GroupView view) {
    if (view == _view) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _view = view);
  }

  Future<void> _bulk(Future<void> change) async {
    await change;
    if (mounted) setState(() => _order = null);
  }

  void _searchChanged() {
    final text = widget.searchController.text;

    if (text == _lastSearch) return;
    _lastSearch = text;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_searchChanged);
    _scroll.dispose();
    _showNode.dispose();
    _clearNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    final playlist = widget.playlist;
    final playlistId = widget.playlistId;
    final deferLoading = widget.deferLoading;
    final kidsProfile = playlist.activeViewerRestricted;
    if (groups.isEmpty) {
      return Center(
          child: Text(tr('No categories yet — load a playlist first.')));
    }

    final search = TitleSearch(widget.searchController.text);

    final orderOf = (
      _view,
      widget.searchController.text,
      groups.length,
      groups.isEmpty ? null : groups.first.title,
      groups.isEmpty ? null : groups.last.title,
    );
    if (orderOf != _orderOf || _order == null) {
      _orderOf = orderOf;
      _order = shownFirst(groups, search: search, view: _view);
    }
    final byTitle = {for (final g in groups) g.title: g};
    final filtered = [
      for (final t in _order!)
        if (byTitle[t] case final g?) g
    ];
    final titles = filtered.map((g) => g.title);
    final hiddenCount = groups.where((g) => g.isHidden).length;
    final bulkLabel = search.isEmpty && _view == GroupView.all;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: TvTextFieldGate(
            focusNode: widget.searchNode,
            builder: (context, readOnly) => TextField(
              controller: widget.searchController,
              focusNode: widget.searchNode,
              readOnly: readOnly,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => filtered.isEmpty
                  ? _clearNode.requestFocus()
                  : _showNode.requestFocus(),
              decoration: InputDecoration(
                labelText: tr('Search groups'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: widget.searchController.text.isEmpty
                    ? null
                    : IconButton(
                        focusNode: _clearNode,
                        tooltip: tr('Clear search'),
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          widget.searchController.clear();
                          widget.searchNode.requestFocus();
                        },
                      ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text([
                tr('{shown} of {total} groups', {
                  'shown': '${filtered.length}',
                  'total': '${groups.length}',
                }),
                if (hiddenCount > 0)
                  tr('{count} hidden', {'count': '$hiddenCount'}),
              ].join(' · ')),
              for (final (view, label) in [
                (GroupView.all, 'All groups'),
                (GroupView.shown, 'Shown groups'),
                (GroupView.hidden, 'Hidden groups'),
              ])
                ChoiceChip(
                  key: ValueKey('group-view:${view.name}'),
                  label: Text(tr(label)),
                  selected: _view == view,
                  onSelected: (_) => _setView(view),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  focusNode: _showNode,
                  onPressed: filtered.isEmpty
                      ? null
                      : () => _bulk(playlist.setGroupsHidden(
                          playlistId, titles.toList(), false,
                          loadImmediately: !deferLoading)),
                  child: Text(tr(bulkLabel ? 'Show All' : 'Show results')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: filtered.isEmpty
                      ? null
                      : () => _bulk(playlist.setGroupsHidden(
                          playlistId, titles.toList(), true)),
                  child: Text(tr(bulkLabel ? 'Hide All' : 'Hide results')),
                ),
              ),
              if (_hasRegions) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.public, size: 18),
                    label: Text(tr('Countries')),
                    onPressed: _openRegions,
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(search.isEmpty
                      ? tr('No groups here.')
                      : tr('No groups start with "{query}".', {
                          'query': widget.searchController.text.trim(),
                        })))
              : ListView.builder(
                  controller: _scroll,
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final group = filtered[index];

                    final locked = kidsProfile && isAdultGroupName(group.title);
                    final pinLocked =
                        playlist.hasGroupLock(playlistId, group.title);
                    return GlassFocusFrame(
                        key: ValueKey(group.title),
                        child: ListTile(

                          title: Text(group.title,
                              style: group.isHidden
                                  ? const TextStyle(color: Colors.white54)
                                  : null),
                          subtitle: locked
                              ? Text(tr('Always hidden on a Kids profile'))
                              : pinLocked
                                  ? Text(tr('Locked with the PIN'))
                                  : null,
                          trailing: RepaintBoundary(
                            key: ValueKey(group.isHidden),
                            child: Icon(
                              locked
                                  ? Icons.lock_outline
                                  : group.isHidden
                                      ? Icons.circle_outlined
                                      : Icons.check_circle,
                              color: group.isHidden
                                  ? Colors.white54
                                  : Theme.of(context).colorScheme.primary,
                            ),
                          ),
                          onTap: locked
                              ? () => ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(SnackBar(
                                    content: Text(tr(
                                        'Groups named XXX, Adult, Porn or 18+ are always hidden on a Kids profile.'))))
                              : () => playlist.setGroupHidden(
                                    playlistId,
                                    group.title,
                                    !group.isHidden,
                                    loadImmediately: !deferLoading,
                                  ),
                        ));
                  },
                ),
        ),
      ],
    );
  }
}
