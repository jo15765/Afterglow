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

/// Lists every group/category (live, movies, TV shows) — including hidden
/// ones, which is the whole point of this screen — with per-group and
/// bulk "Hide All" / "Show All" controls. Anything hidden here disappears
/// from the corresponding tab on the main screen.
class GroupManagementScreen extends StatefulWidget {
  const GroupManagementScreen(
      {super.key,
      required this.playlistId,
      this.deferLoading = false,
      this.openPhone = false});

  /// Opens straight on the phone's QR code ([PhoneGroupsDialog]): Add
  /// Playlist's "Choose on your phone".
  final bool openPhone;

  /// Which playlist this screen manages groups for — selecting a playlist
  /// in `PlaylistManagerScreen`'s own list *is* the "which playlist"
  /// picker; this screen itself only ever shows one playlist's groups at
  /// a time, reusing the exact same Hide All/Show All UI it always has.
  final String playlistId;

  /// True when opened from the initial "choose groups first" add-playlist
  /// step — checking a box there doesn't fetch that category immediately
  /// (which was causing rapid-fire loading/jank while picking groups);
  /// [PlaylistManager.warmAllCategories] does one batched pass over
  /// everything chosen right after this screen closes instead.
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

  /// Blocks every pop attempt (physical back, the Up-to-back shortcut,
  /// system back gesture) until either "Done" is pressed or the user
  /// confirms "yes, leave" in [_confirmLeave] — set true right before
  /// actually popping in both of those cases. This is the real fix for
  /// the reported glitch: an earlier pass only changed what an accidental
  /// exit *did afterward* (skip the auto-download), it didn't stop the
  /// exit itself from happening.
  bool _allowPop = false;

  Future<bool> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Leave group selection?')),
        content: Text(
          tr('Your show/hide choices are saved, and anything still visible will start downloading — same as pressing Done.'),
        ),
        // Plain TextButton/FilledButton left which one has D-pad focus
        // ambiguous — reported directly: FilledButton's permanent solid
        // fill looks the same whether it's actually focused or not, so
        // there's no way to tell the two apart until you guess and press
        // one. ModeButton is this app's established fix elsewhere for
        // exactly this — a solid fill only on real focus — just missed in
        // this one dialog.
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

  /// The AppBar's "Done" button (and the Up-arrow fallback that targets
  /// it) turned out not to be reliably reachable on real remotes — a
  /// Firestick user couldn't find any way to it besides a Bluetooth
  /// mouse. This is the actual fix: a 4th tab, reached by the exact same
  /// Right-arrow tab-switching already used to move between TV/Movies/TV
  /// Shows, with nothing on it but a single always-focused Confirm
  /// button — no hunting for it, no relying on Up-arrow doing the right
  /// thing on unfamiliar hardware.
  Future<void> _confirmDone() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Save playlist?')),
        content: Text(
          tr('Your playlist will be saved with the selected groups. You can always add or remove groups later in Settings > Group Management.'),
        ),
        // Same ModeButton fix as _confirmLeave above — see its comment.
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

  /// One per tab (TV/Movies/TV Shows/Confirm) — lets [_goToTab] jump focus
  /// straight into the newly-selected tab's content instead of leaving
  /// focus wherever it was (which, on the tab that's now hidden behind the
  /// TabBarView animation, would be nowhere useful).
  final List<FocusScopeNode> _tabScopes =
      List.generate(4, (i) => FocusScopeNode(debugLabel: 'group-mgmt-tab-$i'));

  /// "Use your phone": the playlist editor's server, started on the first
  /// press and kept until this page closes, so the phone keeps working
  /// after the QR code is closed and its changes show in these lists.
  PlaylistEditorServer? _phone;
  Future<void>? _phoneStarted;

  /// TV boxes and computers: a phone has its own touch screen here.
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

  // Number shortcuts must not switch categories while entering e.g. "24/7".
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

  /// Switches tabs directly, bound to Left/Right (and 1/2/3) below — a
  /// user checking off groups one at a time otherwise has to scroll all
  /// the way back up to the TabBar just to move from TV to Movies.
  void _goToTab(int index) {
    final clamped = index.clamp(0, 3);
    if (clamped == _tabController.index) return;
    setState(() => _tabController.index = clamped);
    _focusTab(clamped, 0);
  }

  /// TabBarView builds a page only once it slides into view, so asking the
  /// new tab's scope for focus right away found no children: focus sat on
  /// the empty scope (nothing highlighted until Up). Wait for the page, then
  /// focus the row used last there, else its first row.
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

  /// Left/Right switching tabs unconditionally made "Show All"/"Hide All"
  /// unreachable from each other — they sit side by side in the same Row,
  /// and Right from "Show All" was jumping straight to the Movies tab
  /// instead of moving to "Hide All" right next to it. Try the normal
  /// move first; only switch tabs once there's nowhere further to go in
  /// that direction (same pattern as the browse grid's edge handling).
  void _handleTabArrow(TraversalDirection direction, int tabDelta) {
    final moved =
        FocusManager.instance.primaryFocus?.focusInDirection(direction) ??
            false;
    if (!moved) _goToTab(_tabController.index + tabDelta);
  }

  /// The AppBar's "Done" button wasn't reachable by D-pad at all — nothing
  /// handed focus up to it, so it was only reachable by touch/mouse (the
  /// physical device Back button still works to leave, via [PopScope]
  /// above, but that's a different action from a deliberate "Done").
  /// Same fallback pattern as the tab arrows: try moving up normally
  /// first (into the checkbox list), and only jump to Done once there's
  /// genuinely nowhere further up to go.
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
              // A confirmed "Leave" is just as deliberate as pressing "Done" —
              // the whole point of the prompt is to rule out an *accidental*
              // exit, not to treat a confirmed one differently. Popping with
              // `false`/no result here made AddPlaylistScreen._promptDownloadScope
              // think the user bailed without finishing, silently skipping the
              // warm-up download even though they'd explicitly confirmed leaving.
              Navigator.of(context).pop(true);
            },
            child: SettingsScaffold(
              // A multi-pane tool: the glass panel spans the screen.
              wide: true,
              title: tr('Group Management'),
              // Explicit "Done" so the caller can tell a deliberate finish apart
              // from just leaving the screen some other way (physical back, an
              // accidental pop, or confirming "leave" in the prompt above
              // without having pressed Done). See
              // AddPlaylistScreen._promptDownloadScope for why that distinction
              // matters here specifically: it decides whether to start
              // downloading everything not yet hidden.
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

  /// "Use your phone" (TV boxes / computers), under Confirm.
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
            // ModeButton, not FilledButton: the solid pastel fill looked the
            // same focused or not (owner photo, 2026-11-21).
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

/// Which groups Group management lists.
enum GroupView { all, shown, hidden }

/// Group Management works on what the viewer hid: a group locked with the
/// parental PIN (hidden everywhere until opened) shows its own hide state.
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

/// The titles to list: [search] matches (start of a word, see build) in
/// [view], shown groups first, hidden after, each part in playlist order.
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

  /// 'tv', 'vod' or 'series'.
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

  /// Countries / prefixes in this tab's group names, re-read when the
  /// groups change (owner, 2026-11-11: pick countries, not 400 groups).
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

  /// The tab's groups as they are now (the panel stays open while they
  /// change).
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
    // Back on the list: shown first again.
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

  /// After Show / Hide results (focus is on the button, not a row) the list
  /// re-sorts: shown first again.
  Future<void> _bulk(Future<void> change) async {
    await change;
    if (mounted) setState(() => _order = null);
  }

  void _searchChanged() {
    final text = widget.searchController.text;
    // Cursor/selection changes aren't a filter.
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

    // Matches the start of any word in the name, not just the whole name:
    // providers prefix groups ("US| Entertainment") and "ent" must still find
    // it. Never mid-word (rank 2+): Hide / Show results act on every match,
    // and "ent" must not take "Documentaries" with it. Accent and punctuation
    // tolerant, same matcher as global Search.
    final search = TitleSearch(widget.searchController.text);
    // Shown groups first, hidden ones after (Discord, 2026-11-18: scrolling
    // past thousands of hidden groups to reach the few in use). The order
    // and membership are a snapshot taken when the search, the view or the
    // groups change, never on a single toggle: a row moving away (or
    // leaving "Shown") under the remote's focus would make focus jump.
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
                    // Confirmed on a real Formuler box: without any key, toggling
                    // visibility (individually, or via Show/Hide All) updated the
                    // underlying data immediately and correctly — leaving the
                    // screen and coming back always showed the right checkmarks —
                    // but the *already-mounted* checkbox never repainted in place
                    // to reflect it, even though the identical build worked fine
                    // on a Firestick. That's a stale-repaint bug in this device's
                    // GPU/renderer failing to redraw an in-place property change
                    // on the existing render object, not a logic bug.
                    //
                    // First fix attempt keyed the whole CheckboxListTile to its
                    // shown/hidden value, which did force a repaint — but it also
                    // tore down and rebuilt the row's own focus node every single
                    // toggle, so a D-pad user checking one box at a time watched
                    // focus jump to a neighboring row on its own (Flutter's focus
                    // manager losing the just-disposed node and auto-resolving to
                    // the nearest one). The row itself — and the focus/tap target
                    // it owns — must stay the *same* element across a toggle;
                    // only the small checkbox glyph that wasn't repainting needs
                    // to be torn down and recreated. So the key moves onto just
                    // that inner piece, and the row is built by hand (instead of
                    // CheckboxListTile) so that piece can be keyed independently
                    // of the focusable row around it.
                    //
                    // Second fix attempt: kept `Checkbox` itself, just wrapped in
                    // a `KeyedSubtree` keyed to `group.isHidden` — confirmed on
                    // the same Formuler box as STILL not reliably repainting.
                    // Data was verified correct throughout (toggling really did
                    // flip `_hiddenGroups`; a subsequent full sync used the
                    // correct set) — this is a pure paint bug, not a logic one,
                    // and it survives even a full Element recreation, which
                    // means the problem isn't identity/keying at all — it's
                    // something about repainting `Checkbox` specifically on this
                    // device. `Checkbox` is a full Material widget with its own
                    // ink/animation machinery; swapping to a bare `Icon` (no
                    // Material ink response, no internal AnimatedContainer, as
                    // simple a paint primitive as Flutter has) sidesteps
                    // whatever that is rather than trying to force it again.
                    //
                    // Three more fix attempts here, all confirmed on a real
                    // Fire Stick as NOT fixing this: forcing the whole
                    // `_GroupList` to rebuild once via a changing key a frame
                    // after this screen's first paint; forcing a brand new
                    // compositing *layer* via a keyed `RepaintBoundary` (kept
                    // anyway over the `KeyedSubtree` it replaced — a strict
                    // superset); and automatically popping this screen and
                    // silently pushing a fresh copy of itself, which got stuck
                    // exactly the same way on the very first toggle. That last
                    // one also ruled out "just needs elapsed time since the
                    // heavy load" (confirmed separately too: waiting 60+ real
                    // seconds before trying Hide All again changed nothing) —
                    // so nothing in *this* screen's own widget tree, however
                    // rebuilt, was ever going to fix it.
                    //
                    // The actual root cause turned out to live somewhere this
                    // file never touches at all: `PlaylistManager` firing
                    // `notifyListeners()` synchronously *during* `TvHomeScreen`'s
                    // own build (TvHomeScreen stays mounted, just covered, under
                    // the whole Add Playlist → Group Management stack, and
                    // still rebuilds when the provider above it notifies).
                    // Confirmed directly via a debug-mode Flutter assertion
                    // ("setState() or markNeedsBuild() called during build")
                    // that release mode has no equivalent safety net for — see
                    // `PlaylistManager._loadLiveChannelsOnce`'s doc comment for
                    // the actual fix. Real hardware confirmed fixed end-to-end
                    // after that change, so the `RepaintBoundary` above is
                    // likely no longer doing any real work — left in place
                    // anyway since it's strictly safe and costs nothing.
                    // A kids profile never shows an adult-named group,
                    // whatever its allowlist says (LOG-GT8TZG).
                    final locked = kidsProfile && isAdultGroupName(group.title);
                    final pinLocked =
                        playlist.hasGroupLock(playlistId, group.title);
                    return GlassFocusFrame(
                        key: ValueKey(group.title),
                        child: ListTile(
                          // Hidden rows dimmed, so the line between shown
                          // and hidden reads at a glance.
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
