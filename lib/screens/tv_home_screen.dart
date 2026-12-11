import 'package:flutter/rendering.dart' show RenderAbstractViewport, ScrollCacheExtent;

import 'music/music_screen.dart';
import '../services/music/music_catalog.dart';
import '../services/music/music_player.dart';
import '../widgets/channel_link_dialog.dart';
import '../widgets/programme_art_view.dart';
import '../widgets/glass_menu.dart';
import '../widgets/group_multi_pick.dart';
import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollCacheExtent;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/legacy.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/m3u_group.dart';
import '../models/xtream_series.dart';
import '../services/app_preferences.dart';
import '../services/channel_numbers.dart';
import '../services/back_press_swallow.dart';
import '../services/perf_diagnostics.dart';
import '../services/app_exit.dart';
import '../services/apple_tv_menu.dart';
import '../services/desktop_live_recovery.dart';
import '../widgets/desktop_quality_badges.dart';
import '../widgets/desktop_reconnecting_badge.dart';
import '../widgets/desktop_video_status.dart';
import '../services/app_update_service.dart';
import '../services/launch_update.dart';
import '../services/desktop_window.dart';
import '../services/desktop_mini_player.dart';
import '../services/catchup_days.dart';
import '../services/catchup_resume.dart';
import '../widgets/top_notice_overlay.dart';
import '../widgets/pin_pad.dart';
import '../services/parental_pin.dart';
import '../services/epg_service.dart';
import '../services/external_player.dart';
import '../services/recording_service.dart';
import '../widgets/programme_actions.dart';
import 'recordings_screen.dart';
import 'external_player_open.dart';
import '../services/playback_service.dart';
import '../services/guide_key.dart';
import '../services/profile_gate.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playlist_manager.dart';
import '../widgets/play_on_tv_sheet.dart';
import '../services/user_groups.dart';
import '../services/storage_service.dart';
import '../services/tracker_sync.dart';
import '../services/tuliprox.dart';
import '../services/dispatcharr.dart';
import '../widgets/dispatcharr_record.dart';
import '../services/viewer_profile_service.dart';
import '../utils/scroll_safety.dart';
import '../utils/live_group_layout.dart';
import '../utils/live_group_sort.dart';
import '../utils/favorite_live_sort.dart';
import '../utils/group_colors.dart';
import '../services/live_group_styles.dart';
import '../widgets/live_style_picker.dart';
import '../widgets/live_style_view.dart';
import '../utils/time_format.dart';
import '../utils/constants.dart';
import '../utils/display_title.dart';
import '../utils/route_observer.dart';
import '../utils/tv_theme.dart';
import '../utils/image_urls.dart';
import '../widgets/title_hold_menu.dart';
import '../widgets/tv_dialog_option.dart';
import '../widgets/video_tap_layer.dart';
import '../widgets/catalog_warmup_banner.dart';
import '../widgets/detail_header.dart';
import '../widgets/gap_extent_list.dart';
import '../widgets/guide_updating_cue.dart';
import '../widgets/hd_network_image.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/live_resume_hint.dart';
import '../widgets/mode_button.dart';
import '../widgets/move_to_group_dialog.dart';
import '../widgets/phone_pill_bar.dart';
import '../widgets/player_controls.dart';
import '../widgets/poster_card.dart';
import '../services/real_4k_channels.dart';
import '../widgets/real_4k_tag.dart';
import '../widgets/rec_cue.dart';
import '../widgets/roll_down_menu.dart';
import '../widgets/tv_top_pill.dart';
import '../widgets/section_label.dart';
import '../widgets/sports_trak_name.dart';
import '../widgets/watch_list_menu.dart';
import '../widgets/whole_words_text.dart';
import '../widgets/settings_scaffold.dart';
import 'catalog_sync_screen.dart';
import 'group_catalog_screen.dart';
import 'desktop_multiview_screen.dart';
import 'desktop_player_screen.dart';
import 'multiview_screen.dart';
import 'movie_detail_screen.dart';
import 'player_screen.dart';
import 'home_screen.dart';
import 'search_screen.dart';
import 'sports_screen.dart';
import 'archive_screen.dart';
import 'series_detail_screen.dart';
import 'settings/settings_menu_screen.dart';
import '../l10n/l10n.dart';
import '../services/vesper_ai/watch_list.dart';
import '../utils/desktop_platform.dart';
import '../utils/app_store.dart';
import '../widgets/tv_canvas.dart';
import '../widgets/plane_video.dart';
import '../widgets/connection_badge.dart';
import '../utils/alpha_build.dart';

void _ensureVisible(BuildContext context) {
  Scrollable.ensureVisible(context, alignment: 0.5);
}

bool _focusNodeBuilt(FocusNode node) => node.context?.mounted ?? false;

class TvHomeScreen extends StatefulWidget {
  const TvHomeScreen({
    super.key,
    this.initialTab = 'TV',
    this.startupSportsCovered = false,
    this.startupBrowseCovered = false,
  });

  final String initialTab;
  final bool startupSportsCovered;
  final bool startupBrowseCovered;

  @override
  State<TvHomeScreen> createState() => _TvHomeScreenState();
}

class _TvHomeScreenState extends State<TvHomeScreen>
    with RouteAware
    implements GuideTarget, ChannelNumberTarget {
  String _tab = 'TV';

  @override
  ModalRoute<dynamic>? get guideRoute =>
      mounted ? ModalRoute.of(context) : null;

  @override
  void openGuide() {
    if (!mounted) return;
    if (context.read<AppPreferences>().hideLiveTv) return;
    if (_tab != 'TV') {
      _onTabChanged('TV');
      return;
    }
    if (_focusDepth >= 2) return;
    if (context.read<AppPreferences>().guideViewMode == 'timeline') {
      _focusPlayingInGuide();
    } else {
      unawaited(_restoreLiveFocus());
    }
  }

  @override
  void showPlayingGroup() {
    if (!mounted || _tab != 'TV') return;
    final keep = _returnToGroup ?? _selectedGroup;
    if (keep == null || keep == _selectedGroup) return;
    setState(() => _selectedGroup = keep);
  }

  @override
  void guideLayoutBehindPlayer() {

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != 'TV' || _focusDepth >= 2) return;

      setState(() {
        _focusDepth = 2;
        _instantColumns = true;
        _holdGuideLayout = true;
      });
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool _holdGuideLayout = false;
  DateTime? _holdGuideUntil;

  bool _instantColumns = false;

  Duration get _columnSlide => Duration.zero;

  @override
  bool openSection(String section, {String? query}) {
    if (!mounted) return false;
    final prefs = context.read<AppPreferences>();
    switch (section) {
      case 'tv' || 'guide':
        if (prefs.hideLiveTv) return false;
        openGuide();
        return true;
      case 'movies':
        if (prefs.hideMovies) return false;
        _onTabChanged('Movies');
        return true;
      case 'series':
        if (prefs.hideShows) return false;
        _onTabChanged('TV Shows');
        return true;
      case 'home':
        if (prefs.homeHidden) return false;
        _openHome();
        return true;
      case 'hub':
        if (prefs.hideArchive) return false;
        _returnToTv = true;
        _parkLiveChannel(resumeOnReturn: true);
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ArchiveScreen(initialQuery: query)));
        return true;
      case 'sports':
        if (prefs.sportsTabHidden) return false;
        unawaited(_openSports());
        return true;
      case 'music':
        if (prefs.musicTabHidden) return false;
        _openMusic(query: query);
        return true;
      case 'group':
        if (prefs.hideLiveTv || query == null) return false;
        unawaited(_openLiveGroup(query));
        return true;
      case 'favourites':

        if (prefs.hideLiveTv) return false;
        unawaited(_openLiveGroup(_favoritesGroupSentinel));
        return true;
      case 'search':
        unawaited(_pushOverLiveVideo(MaterialPageRoute(
            builder: (_) =>
                SearchScreen(initialScope: _tab, initialQuery: query))));
        return true;
      case 'settings':
        unawaited(_openSettings());
        return true;
    }
    return false;
  }

  Future<void> _openLiveGroup(String title) async {
    if (_tab != 'TV') _onTabChanged('TV', restoreLiveFocus: false);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    _onGroupSelected(title);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (!(_timelineGuideKey.currentState?.focusEntry() ?? false) &&
        !_col2Scope.hasFocus) {
      _col2Scope.requestFocus();
    }
    if (_focusDepth != 2) setState(() => _focusDepth = 2);
  }

  bool _retrying = false;

  bool _fullVideo = false;

  bool _fullArt = false;

  final ValueNotifier<_WhatsNewArt?> _whatsNewArt = ValueNotifier(null);

  bool _compact = false;
  int _phonePage = 2;

  bool _frostedPill = false;

  bool _shortScreen = false;

  String? _selectedGroup;
  String? _returnToGroup;
  String? _focusedTitle;
  String? _focusedImageUrl;

  String? _focusedBackdropUrl;

  bool _focusedArtPending = false;

  String? _focusedId;
  String? _focusedDescription;
  Timer? _descriptionDwellTimer;
  static const _kDescriptionDwell = Duration(milliseconds: 400);

  int _focusDepth = 0;

  final FocusScopeNode _col0Scope = FocusScopeNode(debugLabel: 'tv-tabs');

  FocusScopeNode _col1Scope = FocusScopeNode(debugLabel: 'tv-col1');
  FocusScopeNode _col2Scope = FocusScopeNode(debugLabel: 'tv-col2');

  final Map<String, FocusNode> _tabFocusNodes = {};
  FocusNode _tabFocusNode(String tab) => _tabFocusNodes.putIfAbsent(
      tab, () => FocusNode(debugLabel: 'tv-tab-$tab'));
  bool _returnToTv = false;
  bool _returnHomeToFavorites = false;
  Timer? _returnBackGuard;

  static ({bool returnToTv, bool favorites, bool home})? _remountHandOver;

  @override
  void deactivate() {
    if (_returnToTv || _tab == 'Home') {
      _remountHandOver = (
        returnToTv: _returnToTv,
        favorites: _returnHomeToFavorites,
        home: _tab == 'Home',
      );
    }
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _remountHandOver = null;
  }

  bool _focusRecoveryScheduled = false;
  int _browseFocusRequest = 0;

  void _scheduleFocusRecovery() {
    if (!mounted || _focusRecoveryScheduled) return;
    _focusRecoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRecoveryScheduled = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true || _compact) {
        return;
      }
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null &&
          primary is! FocusScopeNode &&
          _focusNodeBuilt(primary)) {
        return;
      }

      final asked = _focusAsked;
      if (asked != null && _focusNodeBuilt(asked)) {
        asked.requestFocus();
        return;
      }
      debugPrint('GuideFocus: recovery (nothing focused, depth $_focusDepth)');
      if (_focusDepth == 1 && _focusNodeBuilt(_firstGroupRowFocusNode)) {
        _firstGroupRowFocusNode.requestFocus();
      } else {

        _landingNode().requestFocus();
      }
    });
  }

  void _restoreTvTab({bool startOnFavorites = false}) {
    final tab = context.read<AppPreferences>().fallbackTab;
    final resetFavorites = startOnFavorites && tab == 'TV';

    if (_tab != tab || resetFavorites) {
      _onTabChanged(tab, restoreLiveFocus: false);
    }

    if (_tab == 'TV') {
      _resumeParkedDesktop();
      _resumeParkedLive();
    }
    _timelineFilterController.clear();
    setState(() {
      _focusDepth = 0;
      _phonePage = 1;
      _timelineFilterActive = false;
      _timelineFilterQuery = '';
      if (resetFavorites) {
        _selectedGroup = _favoritesGroupSentinel;
        _focusGroupKeyOnBuild = null;
        _guideFocus.value = (null, null);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        if (resetFavorites) {
          if (_groupsScroll.hasClients) {
            _groupsScroll.jumpTo(0);
          }
          if (_liveListController.hasClients) {
            _liveListController.jumpTo(0);
          }
        }
        _landingNode(tab).requestFocus();
      }
    });
  }

  late final String _initialTab;
  bool _startupSportsCovered = false;

  final FocusNode _firstGroupRowFocusNode =
      FocusNode(debugLabel: 'first-group-row');

  final FocusNode _groupSortFocusNode = FocusNode(debugLabel: 'group-sort');

  final FocusNode _playlistsRowFocusNode =
      FocusNode(debugLabel: 'playlists-row');

  final ScrollController _groupsScroll = ScrollController();

  bool _leftEdgeArmed = false;
  Timer? _leftEdgeArmTimer;

  final _guideFocus = ValueNotifier<(Channel?, EpgProgram?)>((null, null));

  final _guideDetailsGrow = _GuideDetailsGrow();
  Channel? get _guideFocusedChannel => _guideFocus.value.$1;
  EpgProgram? get _guideFocusedProgram => _guideFocus.value.$2;

  OverlayEntry? _leftEdgeHintOverlay;

  final Map<String, GlobalKey> _groupRowKeys = {};
  final GlobalKey _continueWatchingRowKey = GlobalKey();
  final ScrollController _browseScrollController = ScrollController();

  List<({String playlistId, String title})?> _browseRowKeys = [];

  int? _focusedBrowseRowIndex;

  bool _showWhatsNew = false;

  bool _showFavorites = false;

  final FocusNode _moviesWhatsNewPlayFocusNode =
      FocusNode(debugLabel: 'whats-new-play-movies');
  final FocusNode _showsWhatsNewPlayFocusNode =
      FocusNode(debugLabel: 'whats-new-play-shows');

  final Set<String> _pendingHideGroups = {};
  final Map<String, Timer> _pendingHideTimers = {};

  static const _pendingHideDuration = Duration(seconds: 30);

  String _groupKey(String playlistId, String title) => '$playlistId::$title';

  void _startPendingHide(String playlistId, String title) {
    final key = _groupKey(playlistId, title);
    _pendingHideTimers[key]?.cancel();
    setState(() => _pendingHideGroups.add(key));
    _pendingHideTimers[key] = Timer(_pendingHideDuration, () {
      _pendingHideTimers.remove(key);
      if (!mounted) return;
      setState(() => _pendingHideGroups.remove(key));
      context.read<PlaylistManager>().setGroupHidden(playlistId, title, true);
    });
  }

  void _cancelPendingHide(String playlistId, String title) {
    final key = _groupKey(playlistId, title);
    _pendingHideTimers.remove(key)?.cancel();
    setState(() => _pendingHideGroups.remove(key));
  }

  Future<void> _showGroupOptions(String playlistId, String title,
      {String? category}) async {
    final playlist = context.read<PlaylistManager>();
    final isFavorited = playlist.isGroupFavorited(playlistId, title);
    final isPending = _pendingHideGroups.contains(_groupKey(playlistId, title));
    final hasLock = playlist.hasGroupLock(playlistId, title);
    final opened = hasLock && !playlist.isGroupLockedNow(playlistId, title);

    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 280,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        children: [
          if (category != null)
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('expand'),
              child: Text(tr('Expand catalog')),
            ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('favorite'),
            child: Text(isFavorited
                ? tr('Remove from Favourites')
                : tr('Add to Favourites')),
          ),

          if (category == null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('color'),
              child: Text(tr('Colour…')),
            ),
          TvDialogOption(
            onPressed: () =>
                Navigator.of(context).pop(isPending ? 'cancel_hide' : 'hide'),
            child: Text(isPending ? tr('Cancel Hide') : tr('Hide Group')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('move'),
            child: Text(tr('Move Up / Down')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('move_top'),
            child: Text(tr('Move to Top')),
          ),

          if (category == null && !playlist.activeViewerRestricted) ...[
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('rename'),
              child: Text(tr('Rename…')),
            ),
            if (playlist.isLiveGroupRenamed(playlistId, title))
              TvDialogOption(
                onPressed: () => Navigator.of(context).pop('rename_reset'),
                child: Text(tr("Use the provider's name")),
              ),
          ],
          if (category == null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('new_group'),
              child: Text(tr('New group…')),
            ),

          if (!hasLock)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('lock'),
              child: Text(tr('Lock with PIN')),
            ),
          if (opened)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('lock_again'),
              child: Text(tr('Lock again now')),
            ),
          if (hasLock)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('unlock'),
              child: Text(tr('Remove the PIN lock')),
            ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('settings'),
            child: Text(tr('Settings')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (!mounted) return;

    if ((choice == 'move' || choice == 'move_top') && _tab == 'TV') {
      context.read<AppPreferences>().setLiveGroupSort(LiveGroupSort.provider);
    }
    switch (choice) {
      case 'move':
        setState(() {
          _movingGroupKey = _groupKey(playlistId, title);
          _movingGroupType = category ?? 'tv';
        });
      case 'move_top':
        await _moveGroupToTop(playlistId, title, category ?? 'tv');
      case 'expand':

        if (playlist.isGroupLockedNow(playlistId, title)) {
          if (!await _askGroupPin() || !mounted) return;
          playlist.openGroupLock(playlistId, title);
        }
        if (!mounted) return;

        Navigator.of(context)
            .push(MaterialPageRoute(
                builder: (_) => GroupCatalogScreen(
                    category: category!, playlistId: playlistId, title: title)))
            .then((_) {
          if (!mounted) return;
          setState(() => _focusDepth = 1);
          _col1Scope.requestFocus();
        });
      case 'favorite':
        playlist.setGroupFavorited(playlistId, title, !isFavorited);
      case 'color':
        await _pickGroupColor(playlistId, title);
      case 'hide':
        _startPendingHide(playlistId, title);
      case 'cancel_hide':
        _cancelPendingHide(playlistId, title);
      case 'rename':
        final name = await askGroupRename(context, title);
        if (name != null && mounted) {
          await _renameLiveGroup(playlistId, title, name);
        }
      case 'rename_reset':
        await _renameLiveGroup(playlistId, title, '');
      case 'new_group':
        await _createMyGroup();
      case 'settings':
        await _openSettings();
      case 'lock':
        await _lockGroup(playlistId, title, category ?? 'tv');
      case 'lock_again':
        playlist.closeGroupLocks();
        await _stopLockedPlayback();
      case 'unlock':
        if (!await _askGroupPin() || !mounted) return;
        await playlist.setGroupLocked(playlistId, title, false,
            tab: category ?? 'tv');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(tr('The PIN lock is off for {group}.', {'group': title})),
          duration: const Duration(seconds: 3),
        ));
    }
  }

  Future<bool> _askGroupPin({bool create = false}) async {
    final pin = context.read<ParentalPin>();
    if (!pin.isSet) {
      if (!create) return true;
      return setupPinFlow(context);
    }
    return promptForPin(context);
  }

  Future<void> _lockGroup(String playlistId, String title, String tab) async {
    if (!await _askGroupPin(create: true) || !mounted) return;
    await context
        .read<PlaylistManager>()
        .setGroupLocked(playlistId, title, true, tab: tab);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr(
          '{group} is locked with the PIN. Its channels show again once the PIN opens it.',
          {'group': title})),
      duration: const Duration(seconds: 4),
    ));
    await _stopLockedPlayback();
  }

  Future<void> _ifGroupOpen(
      PlaylistManager playlist, M3uGroup group, VoidCallback action,
      {String? category}) async {
    if (!playlist.isGroupLockedNow(group.playlistId, group.title)) {
      action();
      return;
    }
    if (!await _askGroupPin() || !mounted) return;
    playlist.openGroupLock(group.playlistId, group.title);
    if (category != null) {
      await playlist.ensureCategoriesLoaded(
          group.playlistId, [group.title], category);
      if (!mounted) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    action();
  }

  IconData? _groupLockIcon(PlaylistManager playlist, M3uGroup group) {
    if (!playlist.hasGroupLock(group.playlistId, group.title)) return null;
    return playlist.isGroupLockedNow(group.playlistId, group.title)
        ? Icons.lock
        : Icons.lock_open;
  }

  Widget? _lockedGroupNotice(PlaylistManager playlist) {
    final group = _effectiveLiveGroup(playlist);
    if (group == null || !playlist.isGroupTitleLockedNow(group)) return null;
    return const _LockedGroupNotice();
  }

  Future<void> _stopLockedPlayback() async {
    final playlist = context.read<PlaylistManager>();
    final playback = context.read<PlaybackService>();
    final playing = _playingLive(playback) ?? playback.currentChannel;
    if (playing == null || !playlist.isChannelLocked(playing)) return;
    if (usesMediaKitTarget) {
      DesktopMiniPlayer.instance.clear();
    } else {
      await playback.stop();
    }
  }

  Future<void> _pickGroupColor(String? playlistId, String title) async {
    final playlist = context.read<PlaylistManager>();
    final picked = await _askGroupColor(
        playlist.groupColorOf(playlistId, title),
        selectMore: true);
    if (picked == null || !mounted) return;
    if (picked == _selectMoreGroups) {
      await _colorManyGroups(playlistId, title);
      return;
    }
    await playlist.setGroupColor(
        playlistId, title, picked.isEmpty ? null : picked);
  }

  static const _selectMoreGroups = '__more__';
  static const _liveStylesChoice = '__live__';

  static const _historyColorKey = '__history__';

  static String? _liveStyleIdOf(String? colorId) =>
      LiveGroupStyles.isStyleId(colorId) ? colorId : null;

  static Color? _swatchOf(String? colorId) =>
      GroupColor.of(colorId) ??
      LiveGroupStyles.instance.styleOf(colorId)?.swatch;

  Future<String?> _askGroupColor(String? currentId,
      {bool selectMore = false, int? count}) async {
    final current = GroupColor.byId(currentId);
    final currentStyle = _liveStyleIdOf(currentId);
    final none = current == null && currentStyle == null;
    Widget choice(Color? color, String name, bool on) => Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: color == null
                    ? Border.all(color: Colors.white54, width: 1.5)
                    : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(name,
                  style: TextStyle(color: color ?? Colors.white),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            if (on) const Icon(Icons.check, size: 18, color: Colors.white),
          ],
        );
    final picked = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 280,
        title: Text(count == null
            ? tr('Group colour')
            : tr('Colour for {count} groups', {'count': '$count'})),
        children: [
          TvDialogOption(
            autofocus: none,
            onPressed: () => Navigator.of(context).pop(''),
            child: choice(null, tr('No colour'), none),
          ),
          for (final c in GroupColor.presets)
            TvDialogOption(
              autofocus: c == current,
              onPressed: () => Navigator.of(context).pop(c.id),
              child: choice(c.color, tr(c.name), c == current),
            ),

          TvDialogOption(
            autofocus: currentStyle != null,
            onPressed: () => Navigator.of(context).pop(_liveStylesChoice),
            child: Row(children: [
              const Icon(Icons.auto_awesome,
                  size: 18, color: Color(0xFFFFD54F)),
              const SizedBox(width: 12),
              Expanded(child: Text(tr('Live styles…'))),
              if (currentStyle != null)
                const Icon(Icons.check, size: 18, color: Colors.white),
            ]),
          ),
          if (selectMore)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop(_selectMoreGroups),
              child: Row(children: [
                const Icon(Icons.checklist, size: 18, color: Colors.white70),
                const SizedBox(width: 12),
                Expanded(child: Text(tr('Select more groups…'))),
              ]),
            ),
        ],
      ),
    );
    if (picked != _liveStylesChoice || !mounted) return picked;
    return showLiveStylePicker(context, currentId: currentStyle, count: count);
  }

  String _specialRowName(String key) => switch (key) {
        _favoritesGroupSentinel => tr('Favorites'),
        _historyColorKey => tr('History'),
        _catchupGroupSentinel => tr('Catch-up'),
        _ => tr('Recently added'),
      };

  Future<void> _specialRowMenu(String key) async {
    final (String? action, Future<void> Function()? run) = switch (key) {
      _favoritesGroupSentinel => (
          tr('Clear favourites…'),
          _confirmClearFavorites
        ),
      _historyColorKey => (
          tr('Delete watched history…'),
          _confirmClearChannelHistory
        ),
      _catchupGroupSentinel => (
          tr('Catch-up playlists'),
          _showCatchupPlaylists
        ),
      _ => (null, null),
    };
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 280,
        title: Text(_specialRowName(key),
            maxLines: 1, overflow: TextOverflow.ellipsis),
        children: [
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop('color'),
            child: Text(tr('Colour…')),
          ),
          if (action != null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('action'),
              child: Text(action),
            ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'color') await _pickGroupColor(null, key);
    if (choice == 'action') await run?.call();
  }

  Future<void> _colorManyGroups(String? playlistId, String title) async {
    final playlist = context.read<PlaylistManager>();
    final sort = context.read<AppPreferences>().liveGroupSort;
    final visible = _withoutHiddenPlaylists(
        playlist.tvGroups
            .where((g) => !g.isHidden || playlist.listsLockedGroup(g))
            .toList(),
        'tv');
    final specials = {
      _favoritesGroupSentinel,
      if (_showHistoryGroup) _historyColorKey,
      if (_showCatchupGroup) _catchupGroupSentinel,
      if (_showRecentGroup) _recentGroupSentinel,
    };
    final groups = <(String?, String)>[
      for (final key in specials) (null, key),
      for (final t in sort.sorted(playlist.userGroups, (t) => t)) (null, t),
      for (final id in visible.map((g) => g.playlistId).toSet())
        for (final g in sort.sorted(
            visible.where((g) => g.playlistId == id), (g) => g.title))
          (g.playlistId, g.title),
    ];
    final manyPlaylists = visible.map((g) => g.playlistId).toSet().length > 1;
    final start = groups.indexOf((playlistId, title));
    final ticked = await showGroupMultiPick(
      context,
      title: tr('Select more groups…'),
      action: (n) => tr('Choose a colour ({count})', {'count': '$n'}),
      start: math.max(0, start),
      entries: [
        for (final (id, t) in groups)
          GroupPickEntry(
            title: id == null && specials.contains(t) ? _specialRowName(t) : t,
            detail: id == null
                ? (specials.contains(t) ? null : tr('My groups'))
                : manyPlaylists
                    ? playlist.playlistNameFor(id)
                    : null,
            color: _swatchOf(playlist.groupColorOf(id, t)),
            checked: id == playlistId && t == title,
          ),
      ],
    );
    if (ticked == null || ticked.isEmpty || !mounted) return;
    final picked = await _askGroupColor(
        playlist.groupColorOf(playlistId, title),
        count: ticked.length);
    if (picked == null || picked == _selectMoreGroups || !mounted) return;
    await playlist.setGroupColorMany(
        [for (final i in ticked) groups[i]], picked.isEmpty ? null : picked);
  }

  Future<void> _renameLiveGroup(
      String playlistId, String title, String name) async {
    final playlist = context.read<PlaylistManager>();
    final wanted = name.trim();
    if (wanted == title) return;
    if (playlist.isUserGroup(wanted)) {
      _groupNameTaken(wanted);
      return;
    }
    final merges = wanted.isNotEmpty &&
        playlist.liveGroupTitles(playlistId).contains(wanted);

    if (_pendingHideGroups.contains(_groupKey(playlistId, title))) {
      _cancelPendingHide(playlistId, title);
    }
    final to = await playlist.renameLiveGroup(playlistId, title, name);
    if (to == null || !mounted) return;
    setState(() {
      if (_selectedGroup == title) _selectedGroup = to;
      _focusGroupKeyOnBuild = _groupKey(playlistId, to);
    });
    if (merges) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
            '{group} now holds both groups. Hold OK on it > Use the provider\'s name to split them.',
            {'group': to})),
        duration: const Duration(seconds: 5),
      ));
    }
  }

  void _groupNameTaken(String name) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:
          Text(tr('You already have a group named {group}.', {'group': name})),
      duration: const Duration(seconds: 4),
    ));
  }

  void _openExpandedCatalog(String category, String playlistId, String title) {
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) => GroupCatalogScreen(
                category: category, playlistId: playlistId, title: title)))
        .then((_) {
      if (!mounted) return;
      setState(() => _focusDepth = 1);
      _col1Scope.requestFocus();
    });
  }

  static const _myGroupsId = '__my_groups__';

  Future<void> _renameChannel(Channel channel, String name) async {
    final session =
        context.read<PlaylistManager>().editorSession(channel.playlistId);
    if (session == null) return;
    final edits = session.edits;
    if (name.isEmpty || name == channel.sourceName) {
      edits.names.remove(channel.rawId);
    } else {
      edits.names[channel.rawId] = name;
    }
    await session.saveEdits(edits);
    if (mounted) setState(() {});
  }

  Future<void> _createMyGroup() async {
    final name = await askGroupName(context);
    if (name == null || !mounted) return;
    final title = await context.read<PlaylistManager>().createUserGroup(name);
    if (!mounted) return;
    setState(() => _focusGroupKeyOnBuild = _groupKey(_myGroupsId, title));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr(
          '{group} created. Hold OK on a channel > Move to group… to add channels.',
          {'group': title})),
      duration: const Duration(seconds: 4),
    ));
  }

  Future<void> _showMyGroupOptions(String title) async {
    final playlist = context.read<PlaylistManager>();
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 280,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        children: [
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop('move'),
            child: Text(tr('Move Up / Down')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('move_top'),
            child: Text(tr('Move to Top')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('rename'),
            child: Text(tr('Rename…')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('color'),
            child: Text(tr('Colour…')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('new_group'),
            child: Text(tr('New group…')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('delete_group'),
            child: Text(tr('Delete this group')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('settings'),
            child: Text(tr('Settings')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if ((choice == 'move' || choice == 'move_top') && _tab == 'TV') {
      context.read<AppPreferences>().setLiveGroupSort(LiveGroupSort.provider);
    }
    switch (choice) {
      case 'move':
        setState(() {
          _movingGroupKey = _groupKey(_myGroupsId, title);
          _movingGroupType = 'tv';
        });
      case 'move_top':
        await playlist.moveUserGroup(title, -playlist.userGroups.length);
        if (!mounted) return;
        setState(() => _focusGroupKeyOnBuild = _groupKey(_myGroupsId, title));
      case 'rename':
        final name = await askGroupRename(context, title);
        if (name == null || name.trim().isEmpty || !mounted) return;
        if (name.trim() == title) return;
        final to = await playlist.renameUserGroup(title, name);
        if (!mounted) return;
        if (to == null) {
          _groupNameTaken(name.trim());
          return;
        }
        setState(() {
          if (_selectedGroup == title) _selectedGroup = to;
          _focusGroupKeyOnBuild = _groupKey(_myGroupsId, to);
        });
      case 'color':
        await _pickGroupColor(null, title);
      case 'new_group':
        await _createMyGroup();
      case 'settings':
        await _openSettings();
      case 'delete_group':
        await playlist.deleteUserGroup(title);
        if (!mounted) return;
        if (_selectedGroup == title) setState(() => _selectedGroup = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              '{group} deleted. Its channels are back in their groups.',
              {'group': title})),
          duration: const Duration(seconds: 3),
        ));
    }
  }

  List<String> _shownGroupTitles(
      PlaylistManager playlist, String playlistId, String type) {
    final groups = type == 'tv'
        ? _withoutHiddenPlaylists(
            playlist.tvGroups
                .where((g) => !g.isHidden || playlist.listsLockedGroup(g)),
            'tv')
        : _browseRailGroups(playlist);
    return groups
        .where((g) => g.playlistId == playlistId)
        .map((g) => g.title)
        .toList();
  }

  String? _movingGroupKey;
  String _movingGroupType = 'tv';

  Future<void> _moveGroupStep(
      String playlistId, String title, int delta) async {
    final playlist = context.read<PlaylistManager>();
    if (playlistId == _myGroupsId) {
      await playlist.moveUserGroup(title, delta);
    } else {
      await playlist.moveGroup(playlistId, _movingGroupType, title, delta,
          shown: _shownGroupTitles(playlist, playlistId, _movingGroupType));
    }
    if (!mounted) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null && focused.mounted) {
        Scrollable.ensureVisible(focused,
            alignmentPolicy: delta < 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
                : ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  Widget _buildTouchMoveBar() {
    Future<void> step(int delta) async {
      if (_movingChannel != null) {
        await _moveChannelStep(delta);
        return;
      }
      final key = _movingGroupKey;
      if (key == null) return;
      final i = key.indexOf('::');
      await _moveGroupStep(key.substring(0, i), key.substring(i + 2), delta);
    }

    void done() => _movingChannel != null ? _endChannelMove() : _endGroupMove();
    Widget button(IconData icon, String label, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 56)),
            onPressed: onTap,
            icon: Icon(icon, size: 28),
            label: Text(label),
          ),
        );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 16,
      child: SafeArea(
        child: Center(
          child: Material(
            color: Colors.black.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                alignment: WrapAlignment.center,
                runSpacing: 8,
                children: [
                  button(Icons.keyboard_arrow_up, tr('Up'), () => step(-1)),
                  button(Icons.keyboard_arrow_down, tr('Down'), () => step(1)),
                  button(Icons.check, tr('Done'), done),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _endGroupMove() {
    if (_movingGroupKey == null) return;
    setState(() => _movingGroupKey = null);
  }

  String? _focusGroupKeyOnBuild;

  Future<void> _moveGroupToTop(
      String playlistId, String title, String type) async {
    final playlist = context.read<PlaylistManager>();
    final shown = _shownGroupTitles(playlist, playlistId, type);
    await playlist.moveGroup(playlistId, type, title, -shown.length,
        shown: shown);
    if (!mounted) return;
    setState(() => _focusGroupKeyOnBuild = _groupKey(playlistId, title));
    final topRow = _firstGroupRowFocusNode.context;
    if (topRow != null && topRow.mounted) Scrollable.ensureVisible(topRow);
  }

  Future<void> _showChannelOptions(Channel channel) async {
    if (_selection.value != null) return _showSelectionOptions();

    if (Tuliprox.instance.refOf(channel) != null &&
        !Tuliprox.instance.canRecordNow(channel)) {
      try {
        await Tuliprox.instance
            .dvrFor(channel)
            .timeout(const Duration(milliseconds: 900));
      } catch (_) {

      }
      if (!mounted) return;
    }

    if (DispatcharrDvr.instance.needsWarm(channel)) {
      try {
        await DispatcharrDvr.instance
            .warm(channel)
            .timeout(const Duration(milliseconds: 900));
      } catch (_) {

      }
      if (!mounted) return;
    }
    final playlist = context.read<PlaylistManager>();
    final menuViewer = context.read<StorageService>().getActiveViewerId();
    final isFavorited = channel.isFavorite;
    final isHidden = playlist.isChannelHidden(channel);

    final group = _effectiveLiveGroup(playlist);

    final copyGroup =
        group != null && playlist.isCopyIn(channel, group) ? group : null;
    final canMove = !isHidden &&
        _timelineFilterQuery.trim().isEmpty &&
        (group == _favoritesGroupSentinel ||
            group == playlist.liveGroupOf(channel) ||
            copyGroup != null);
    final inMyGroup = playlist.isUserGroup(playlist.liveGroupOf(channel));
    final recording = RecordingService.supported
        ? RecordingService.instance.recordingOf(channel)
        : null;

    final playbackNow = context.read<PlaybackService>();

    final held =
        _guideFocusedChannel?.id == channel.id ? _guideFocusedProgram : null;
    final nowTime = DateTime.now();
    final candidate = held ??
        (channel.hasCatchup
            ? context.read<EpgService>().getCurrentProgram(channel.epgId)
            : null);
    final onAir = channel.hasCatchup &&
            candidate != null &&
            candidate.start.isBefore(nowTime) &&
            !candidate.start
                .isBefore(nowTime.subtract(Duration(days: channel.catchupDays)))
        ? candidate
        : null;
    final inCatchup = playbackNow.catchup?.live.id == channel.id;

    final onNow = RecordingService.supported
        ? context.read<EpgService>().getCurrentProgram(channel.epgId)
        : null;

    final recordings = RecordingService.instance;
    final recordable = RecordingService.supported &&
        channel.isLive &&
        !channel.transientPlayback;
    final upcoming =
        recordable && held != null && held.start.isAfter(nowTime) ? held : null;
    final upcomingEntry = upcoming == null
        ? null
        : recordings.entryForProgramme(channel, upcoming);
    final seriesSource = recordable ? held ?? onNow : null;
    final seriesRule = seriesSource == null
        ? null
        : recordings.seriesFor(channel, seriesSource.title);

    final serverRecords =
        channel.isLive && Tuliprox.instance.canRecordNow(channel);

    final dispatcharrRecords = DispatcharrDvr.instance.canRecordNow(channel);
    final serverShow = !serverRecords && !dispatcharrRecords
        ? null
        : held != null && held.stop.isAfter(nowTime)
            ? held
            : context.read<EpgService>().getCurrentProgram(channel.epgId);
    final dispatcharrSeries = dispatcharrRecords &&
        serverShow != null &&
        DispatcharrDvr.instance.canRecordSeriesNow(channel);

    final dispatcharrWeekly = dispatcharrRecords &&
        serverShow != null &&
        DispatcharrDvr.instance.weeklyPlanNow(channel,
                start: serverShow.start, end: serverShow.stop) !=
            null;

    final dispatcharrNeedsAccess =
        DispatcharrDvr.instance.recordNeedsAccess(channel);
    final showEnds = onNow == null
        ? tr('No guide for this channel: stops after 2 hours')
        : tr('{title} · stops at {time}', {
            'title': onNow.title,
            'time': TimeFormat.hm
                .format(onNow.stop.toLocal().add(const Duration(minutes: 5))),
          });
    Widget twoLines(String title, String detail) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            const SizedBox(height: 2),
            Text(detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.normal,
                    color: Colors.white60)),
          ],
        );

    Widget? seriesOption(BuildContext context) => seriesSource == null
        ? null
        : TvDialogOption(
            onPressed: () => Navigator.of(context)
                .pop(seriesRule == null ? 'series' : 'stopSeries'),
            child: seriesRule == null
                ? twoLines(
                    tr('Record series…'),
                    tr('Every showing of {title} on this channel',
                        {'title': seriesSource.title}))
                : twoLines(tr('Stop series recording'), seriesRule.title),
          );

    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 360,
        title: Text(channel.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        children: [

          if (upcoming != null) ...[
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(
                  upcomingEntry == null ? 'recordUpcoming' : 'cancelUpcoming'),
              child: twoLines(
                  upcomingEntry == null
                      ? tr('Record this show')
                      : upcomingEntry.state == RecState.recording
                          ? tr('Stop recording')
                          : tr('Cancel recording'),
                  '${upcoming.title} · ${TimeFormat.dayTime(upcoming.start)}'),
            ),
            if (seriesOption(context) case final option?) option,
          ],
          if (inCatchup)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('live'),
              child: Text(tr('Back to live')),
            ),
          if (onAir != null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('startOver'),
              child: twoLines(tr('Watch from the start'), onAir.title),
            ),

          if (playOnTvOption(
                  context, PlayOnTvItems.channel(playlist, channel), 'tv')
              case final option?)
            option,

          if (externalPlayerOption(context, channel, 'external')
              case final option?)
            option,
          TvDialogOption(
            autofocus: upcoming == null,
            onPressed: () => Navigator.of(context).pop('favorite'),
            child: Text(isFavorited
                ? tr('Remove from Favourites')
                : tr('Add to Favourites')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('select'),
            child: Text(tr('Select…')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('hide'),
            child: Text(
                isHidden ? tr('Unhide this channel') : tr('Hide this channel')),
          ),
          if (canMove)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('move'),
              child: Text(tr('Move Up / Down')),
            ),
          if (group == _favoritesGroupSentinel && _mixFavorites)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('sortFavorites'),
              child: Text(tr('Sort favourites')),
            ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('group'),
            child: Text(tr('Move to group…')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('rename'),
            child: Text(tr('Rename…')),
          ),
          if (channel.nameOverride != null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('resetName'),
              child: Text(tr("Use the provider's name")),
            ),
          if (inMyGroup)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('ungroup'),
              child: Text(tr('Remove from {group}',
                  {'group': playlist.liveGroupOf(channel)})),
            ),
          if (copyGroup != null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('uncopy'),
              child: Text(tr('Remove from {group}', {'group': copyGroup})),
            ),
          if (RecordingService.supported && recording != null)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('record'),
              child: Text(tr('Stop recording')),
            ),
          if (RecordingService.supported && recording == null) ...[
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('record'),
              child: twoLines(tr('Record until the show ends'), showEnds),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('recordChannel'),
              child: twoLines(tr('Record until I stop it'),
                  tr('Keeps going across shows (4 hours at most)')),
            ),
          ],
          if (upcoming == null)
            if (seriesOption(context) case final option?) option,
          if (serverShow != null && dispatcharrRecords) ...[
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('dispatcharrRecord'),
              child: twoLines(tr('Record on the server'),
                  '${serverShow.title} · ${TimeFormat.dayTime(serverShow.start)}'),
            ),
            if (dispatcharrSeries)
              TvDialogOption(
                onPressed: () => Navigator.of(context).pop('dispatcharrSeries'),
                child: twoLines(
                    tr('Record every episode on the server'),
                    tr('Every showing of {title} on this channel',
                        {'title': serverShow.title})),
              ),
            if (dispatcharrWeekly)
              TvDialogOption(
                onPressed: () => Navigator.of(context).pop('dispatcharrWeekly'),
                child: twoLines(
                    tr('Record weekly on the server'),
                    tr('{title} · every {day} at {time}', {
                      'title': serverShow.title,
                      'day':
                          DateFormat('EEEE').format(serverShow.start.toLocal()),
                      'time': TimeFormat.hm.format(serverShow.start.toLocal()),
                    })),
              ),
          ],
          if (dispatcharrNeedsAccess) const DispatcharrNeedsManage(),
          if (serverShow != null && serverRecords) ...[
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('serverRecord'),
              child: twoLines(tr('Record on the server'),
                  '${serverShow.title} · ${TimeFormat.dayTime(serverShow.start)}'),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('serverWeekly'),
              child: twoLines(
                  tr('Record weekly on the server'),
                  tr('{title} · every {day} at {time}', {
                    'title': serverShow.title,
                    'day':
                        DateFormat('EEEE').format(serverShow.start.toLocal()),
                    'time': TimeFormat.hm.format(serverShow.start.toLocal()),
                  })),
            ),
          ],
          if (offersChannelLink)
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('link'),
              child: Text(tr('Channel link')),
            ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('settings'),
            child: Text(tr('Settings')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );

    if (!mounted) return;
    switch (choice) {
      case 'link':
        await showChannelLinkDialog(context, channel);
      case 'external':
        await openInExternalPlayer(context, channel);
      case 'tv':
        if (PlayOnTvItems.channel(playlist, channel) case final item?) {
          await showPlayOnTvSheet(context, item);
        }
      case 'sortFavorites':
        await _sortFavoriteChannels(menuViewer);
      case 'settings':
        await _openSettings();
      case 'live':
        await playbackNow.backToLive();
        if (mounted) _timelineGuideKey.currentState?.backToNow();
      case 'startOver':
        if (onAir != null) await _previewOrOpenCatchup(channel, onAir.start);
      case 'record':
        await _recordChannel(channel, recording);
      case 'recordChannel':
        await _recordChannel(channel, null, untilStopped: true);
      case 'recordUpcoming':
        if (upcoming != null) await _recordUpcoming(channel, upcoming);
      case 'cancelUpcoming':
        if (upcomingEntry != null) await _cancelUpcoming(upcomingEntry);
      case 'series':
        if (seriesSource != null) await _recordSeries(channel, seriesSource);
      case 'serverRecord':
      case 'serverWeekly':
        if (serverShow != null) {
          await _recordOnServer(channel, serverShow,
              weekly: choice == 'serverWeekly');
        }
      case 'dispatcharrRecord':
      case 'dispatcharrSeries':
      case 'dispatcharrWeekly':
        if (serverShow != null) {
          await _recordOnDispatcharr(channel, serverShow, choice!);
        }
      case 'stopSeries':
        if (seriesRule != null) {
          await recordings.stopSeries(seriesRule);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content:
                  Text(tr('Series recording stopped. Recordings made stay.'))));
        }
      case 'group':
        await _moveChannelToGroup(channel);
      case 'rename':
        final name = await askChannelName(context, channel.name);
        if (name != null && mounted) await _renameChannel(channel, name);
      case 'resetName':
        await _renameChannel(channel, '');
      case 'uncopy':
        final from = _effectiveLiveGroup(playlist);
        if (from != null) await playlist.removeCopyFrom(channel, from);
      case 'ungroup':
        await playlist.moveChannelToGroup(channel, null);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('{name} is now in {group}',
              {'name': channel.name, 'group': channel.group})),
          duration: const Duration(seconds: 3),
        ));
      case 'move':
        setState(() => _movingChannel = channel);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              'Up / Down moves {name}. OK when done.', {'name': channel.name})),
          duration: const Duration(seconds: 3),
        ));
      case 'select':
        _selection.value = {channel.id: channel};
      case 'favorite':
        _toggleFavoriteWithFeedback(context, channel);
      case 'hide':

        if (isHidden) {
          final unlocked =
              await context.read<ViewerProfileService>().requireUnlock(context);
          if (!unlocked || !mounted) return;
        }
        _toggleHiddenWithFeedback(context, channel);
    }
  }

  Future<void> _recordOnServer(Channel channel, EpgProgram show,
      {required bool weekly}) async {
    String text;
    try {
      if (weekly) {
        await Tuliprox.instance.recordWeeklyOnServer(channel,
            start: show.start, duration: show.stop.difference(show.start));
        text =
            tr('The server records {title} every week.', {'title': show.title});
      } else {
        await Tuliprox.instance.recordOnServer(channel,
            title: show.title, start: show.start, end: show.stop);
        text = tr('The server records {title}.', {'title': show.title});
      }
    } catch (e) {
      text = tuliproxRecordingErrorText(e);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
  }

  Future<void> _recordOnDispatcharr(
      Channel channel, EpgProgram show, String how) async {
    final Future<String?> asked;
    if (how == 'dispatcharrSeries') {
      asked = recordSeriesOnDispatcharr(context, channel, show);
    } else if (how == 'dispatcharrWeekly') {
      asked = recordWeeklyOnDispatcharr(context, channel, show);
    } else {
      asked = recordOnDispatcharr(channel, show);
    }
    final text = await asked;
    if (text == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
  }

  Future<void> _sortFavoriteChannels(String viewer) async {
    final storage = context.read<StorageService>();
    final playlist = context.read<PlaylistManager>();
    bool stillHere() =>
        mounted &&
        storage.getActiveViewerId() == viewer &&
        _mixFavorites &&
        _effectiveLiveGroup(playlist) == _favoritesGroupSentinel;
    if (!stillHere()) return;
    final choice = await showGlassMenu<FavoriteLiveSort>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(tr('Sort favourites')),
        children: [
          for (final (sort, label) in const [
            (FavoriteLiveSort.aToZ, 'Name A–Z'),
            (FavoriteLiveSort.zToA, 'Name Z–A'),
            (FavoriteLiveSort.original, 'Revert to original order'),
          ])
            TvDialogOption(
              autofocus: playlist.favoriteLiveSort == sort,
              onPressed: () => Navigator.of(context).pop(sort),
              child: Text(tr(label)),
            ),
        ],
      ),
    );
    if (choice == null || !stillHere()) return;
    _endChannelMove();
    await playlist.setFavoriteLiveSort(choice);
    if (!stillHere()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!stillHere()) return;
      if (context.read<AppPreferences>().guideViewMode == 'timeline') {
        final channels = _filteredLiveChannelsForGuide(playlist);
        if (channels.isNotEmpty) {
          _timelineGuideKey.currentState
              ?.restoreFocusToChannel(channels.first.id);
        }
      } else {
        _resetLiveListFocus();
      }
    });
  }

  Future<bool> _recordChannel(Channel channel, RecordingEntry? running,
      {bool untilStopped = false, bool announce = true}) async {
    final service = RecordingService.instance;
    final messenger = ScaffoldMessenger.of(context);
    if (running != null) {
      await service.stop(running);
      messenger.showSnackBar(SnackBar(content: Text(tr('Recording stopped'))));
      return false;
    }
    await service.askNotifications();
    if (!await service.hasRoom()) {
      messenger.showSnackBar(
          SnackBar(content: Text(tr('Not enough free space to record'))));
      return false;
    }
    if (!mounted) return false;
    final now = context.read<EpgService>().getCurrentProgram(channel.epgId);
    await service.handOver(
        channel,
        context.read<PlaybackService>(),
        () => service.recordChannel(channel,
            program: now?.title ?? '',
            until: now?.stop.toLocal(),
            untilStopped: untilStopped));
    if (announce) {
      messenger.showSnackBar(SnackBar(
          content: Text(
              tr('Recording {title}', {'title': now?.title ?? channel.name}))));
    }
    return true;
  }

  int _maxConnectionsFor(Channel channel) =>
      context
          .read<PlaylistManager>()
          .profiles
          .where((p) => p.id == channel.playlistId)
          .firstOrNull
          ?.maxConnections ??
      1;

  Future<void> _recordUpcoming(Channel channel, EpgProgram programme) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = await recordUpcomingProgramme(
        RecordingService.instance, channel, programme,
        maxConnections: _maxConnectionsFor(channel));
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _cancelUpcoming(RecordingEntry entry) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await RecordingService.instance.cancelProgramme(entry);
      messenger.showSnackBar(SnackBar(
          content: Text(entry.state == RecState.stopped
              ? tr('Recording stopped')
              : tr('Recording cancelled'))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr(
              'Could not schedule recording. Check recording storage and try again.'))));
    }
  }

  Future<void> _recordSeries(Channel channel, EpgProgram programme) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = RecordingService.instance;
    final epg = context.read<EpgService>();
    var message = await recordSeriesFlow(context,
        recordings: service,
        upcoming: () => epg.upcomingPrograms(channel.epgId),
        channel: channel,
        programme: programme,
        maxConnections: _maxConnectionsFor(channel));
    if (message == null || !mounted) return;
    if (programme.isNowPlaying(DateTime.now()) &&
        service.recordingOf(channel) == null &&
        await _recordChannel(channel, null, announce: false)) {
      message =
          '${tr('Recording {title}', {'title': programme.title})} · $message';
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _moveChannelToGroup(Channel channel) async {
    final playlist = context.read<PlaylistManager>();
    final picked = await showMoveToGroupDialog(
      context,
      channelName: channel.name,
      userGroups: playlist.userGroups,
      currentGroup: playlist.liveGroupOf(channel),
      providerGroup: channel.group,
    );
    if (picked == null || !mounted) return;
    await playlist.moveChannelToGroup(channel, picked.title);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('{name} is now in {group}',
          {'name': channel.name, 'group': picked.title ?? channel.group})),
      duration: const Duration(seconds: 3),
    ));
  }

  Channel? _movingChannel;

  final _selection = ValueNotifier<Map<String, Channel>?>(null);

  void _toggleSelected(Channel channel) {
    final ticked = Map.of(_selection.value ?? const <String, Channel>{});
    if (ticked.remove(channel.id) == null) ticked[channel.id] = channel;
    _selection.value = ticked;
  }

  void _endSelection() => _selection.value = null;

  Future<void> _showSelectionOptions() async {
    final ticked = _selection.value;
    if (ticked == null) return;
    final n = ticked.length;
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 360,
        title: Text(tr('{count} selected', {'count': n})),
        children: [
          if (n > 0) ...[
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('add'),
              child: Text(tr('Add to Favourites')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('remove'),
              child: Text(tr('Remove from Favourites')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('group'),
              child: Text(tr('Add to group…')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('hide'),
              child: Text(tr('Hide these channels')),
            ),
          ],
          TvDialogOption(
            autofocus: n == 0,
            onPressed: () => Navigator.of(context).pop('done'),
            child: Text(tr('Stop selecting')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'done') {
      _endSelection();
      return;
    }
    if (choice == 'group') {
      await _addSelectionToGroup(ticked.values.toList());
      return;
    }
    if (choice == 'hide') {
      await _hideSelection(ticked.values.toList());
      return;
    }
    final add = choice == 'add';
    final count = await context
        .read<PlaylistManager>()
        .setLiveFavorites(ticked.values, add);
    if (!mounted) return;
    _endSelection();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(add
          ? tr('{count} added to Favourites', {'count': count})
          : tr('{count} removed from Favourites', {'count': count})),
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _hideSelection(List<Channel> channels) async {
    final count =
        await context.read<PlaylistManager>().setChannelsHidden(channels, true);
    if (!mounted) return;
    _endSelection();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr(
          '{count} hidden — find them again in Settings > Playlist Manager > Hidden Channels',
          {'count': count})),
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _addSelectionToGroup(List<Channel> channels) async {
    final playlist = context.read<PlaylistManager>();
    final picked = await showMoveToGroupDialog(
      context,
      channelName: '',
      userGroups: playlist.userGroups,
      currentGroup: '',
      providerGroup: '',
      title: tr('Add {count} channels to', {'count': channels.length}),
    );
    final name = picked?.title;
    if (name == null || !mounted) return;
    final title = playlist.userGroups.contains(name)
        ? name
        : await playlist.createUserGroup(name);
    final r =
        await playlist.placeChannels(channels, GroupRef.own(title), copy: true);
    if (!mounted) return;
    _endSelection();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          tr('{count} added to {group}', {'count': r.changed, 'group': title})),
      duration: const Duration(seconds: 3),
    ));
  }

  Widget _buildSelectionBar() => ValueListenableBuilder<Map<String, Channel>?>(
        valueListenable: _selection,
        builder: (context, ticked, _) => ticked == null
            ? const SizedBox.shrink()
            : Positioned(
                top: 8,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                            color: Theme.of(context).colorScheme.primary),
                      ),
                      child: Text(
                          tr('{count} selected · OK: tick · Hold OK: see options · Back: done',
                              {'count': ticked.length}),
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ),
      );

  final FocusNode _movingChannelFocusNode =
      FocusNode(debugLabel: 'moving-channel-row');

  Map<ShortcutActivator, VoidCallback> get _movingChannelBindings => {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _moveChannelStep(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _moveChannelStep(1),

        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {},
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {},
      };

  static const _rowJump = 10;
  int _pendingRowJump = 0;

  Future<void> _jumpRows(int rows, {bool timeline = false}) async {
    if (_focusDepth == 0 || _movingChannel != null || _movingGroupKey != null) {
      return;
    }
    if (timeline) {
      _timelineGuideKey.currentState?.jumpVertical(rows);
      return;
    }
    final running = _pendingRowJump != 0;
    _pendingRowJump += rows;
    if (running) return;
    while (_pendingRowJump != 0 && mounted) {
      final step = _pendingRowJump.sign;
      _pendingRowJump -= step;
      final node = FocusManager.instance.primaryFocus;
      if (node == null ||
          !node.focusInDirection(
              step > 0 ? TraversalDirection.down : TraversalDirection.up)) {
        _pendingRowJump = 0;
        break;
      }
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Map<ShortcutActivator, VoidCallback> _rowJumpBindings(
          {bool timeline = false}) =>
      {
        const SingleActivator(LogicalKeyboardKey.mediaFastForward): () =>
            _jumpRows(_rowJump, timeline: timeline),
        const SingleActivator(LogicalKeyboardKey.mediaRewind): () =>
            _jumpRows(-_rowJump, timeline: timeline),
      };

  Future<void> _moveChannelStep(int delta) async {
    final channel = _movingChannel;
    if (channel == null) return;
    final playlist = context.read<PlaylistManager>();
    if (_effectiveLiveGroup(playlist) == _favoritesGroupSentinel) {
      await playlist.moveFavoriteLiveChannel(channel, delta,
          mixPlaylists: _mixFavorites);
    } else {
      await playlist.moveChannel(channel, delta,
          inGroup: _effectiveLiveGroup(playlist));
    }
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _movingChannel?.id != channel.id) return;
      if (context.read<AppPreferences>().guideViewMode == 'timeline') {
        _timelineGuideKey.currentState?.restoreFocusToChannel(channel.id);
        return;
      }
      _movingChannelFocusNode.requestFocus();
      final row = _movingChannelFocusNode.context;
      if (row != null && row.mounted) {

        Scrollable.ensureVisible(row,
            alignmentPolicy: delta < 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
                : ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  void _endChannelMove() {
    if (_movingChannel == null) return;
    setState(() => _movingChannel = null);
  }

  GlobalKey _keyForGroup(String playlistId, String title) => _groupRowKeys
      .putIfAbsent(_groupKey(playlistId, title), () => GlobalKey());

  final Map<String, FocusNode> _groupFirstPosterFocusNodes = {};

  FocusNode _firstPosterFocusNodeForGroup(String playlistId, String title) =>
      _groupFirstPosterFocusNodes.putIfAbsent(_groupKey(playlistId, title),
          () => FocusNode(debugLabel: 'row-$title-first'));

  final FocusNode _continueWatchingFirstFocusNode =
      FocusNode(debugLabel: 'continue-watching-first');

  final ScrollController _liveListController = ScrollController();

  final _liveListFocused = ValueNotifier<Channel?>(null);

  final FocusNode _currentChannelFocusNode =
      FocusNode(debugLabel: 'current-channel-row');

  final FocusNode _firstLiveChannelFocusNode =
      FocusNode(debugLabel: 'first-live-channel-row');

  GlobalKey<_TimelineGuideState> _timelineGuideKey = GlobalKey();

  DateTime? _guideAnchor;
  int? _guideInitialRow;
  DateTime? _guideInitialCursor;
  double? _guideInitialScrollTop;

  ({DateTime at, DateTime now})? _catchupJump;
  final FocusNode _catchupDayFocusNode = FocusNode(debugLabel: 'catchup-day');

  final FocusNode _guideHoldFocus =
      FocusNode(debugLabel: 'timeline-hold', skipTraversal: true);

  final FocusNode _timelineFilterButtonFocusNode =
      FocusNode(debugLabel: 'timeline-filter-button');
  final FocusNode _timelineFilterFieldFocusNode =
      FocusNode(debugLabel: 'timeline-filter-field');
  final TextEditingController _timelineFilterController =
      TextEditingController();

  bool _timelineFilterActive = false;

  String _timelineFilterQuery = '';

  final FocusScopeNode _timelineKeyboardScope =
      FocusScopeNode(debugLabel: 'timeline-keyboard');

  late final List<List<FocusNode>> _timelineKeyboardNodes = List.generate(
      _TimelineVirtualKeyboard.keyRows.length,
      (r) => List.generate(_TimelineVirtualKeyboard.keyRows[r].length,
          (_) => FocusNode(debugLabel: 'timeline-keyboard-key')));

  static double get _liveRowHeightEstimate =>
      _compactUi ? 52 : (_largeUi ? 96 : 72);

  static double get _liveLogoSize => _compactUi ? 32 : (_largeUi ? 52 : 40);

  void _ensureRowVisible(GlobalKey rowKey) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = rowKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: 0);
      }
    });
  }

  static const double _groupFontSize = 13;

  static const _tabs = ['TV', 'Movies', 'TV Shows', _favouritesTab];
  static const _tabIcons = {
    'TV': Icons.live_tv,
    'Movies': Icons.movie,
    'TV Shows': Icons.video_library,
    _favouritesTab: Icons.star,
  };

  static const _favouritesTab = AppPreferences.favouritesTab;

  static bool _isBrowseTab(String tab) =>
      tab == 'Movies' || tab == 'TV Shows' || tab == _favouritesTab;

  static bool _hasWhatsNew(String tab) => tab == 'Movies' || tab == 'TV Shows';

  static String _tabLabel(String tab) =>
      tab == _favouritesTab ? tr('Favourites') : tr(tab);

  static bool _isOnDemandTab(String tab) =>
      tab == 'Movies' || tab == 'TV Shows' || tab == _favouritesTab;

  List<String> get _onDemandTabs => context.read<AppPreferences>().onDemandTabs;

  FocusNode _onDemandNode(List<String> tabs) => tabs.length == 1
      ? _tabFocusNode(tabs.single)
      : _tabFocusNode(_onDemandNodeKey);

  static const _onDemandNodeKey = '#ondemand';

  static String _onDemandLabel(String tab) => tab == 'TV Shows'
      ? tr('Series{tab}', const {'tab': ''})
      : _tabLabel(tab);

  void _openOnDemand() {
    final prefs = context.read<AppPreferences>();
    final tab = _isOnDemandTab(_tab) && prefs.onDemandTabs.contains(_tab)
        ? _tab
        : prefs.onDemandOpens;
    if (tab == null) return;
    if (_tab != tab) _onTabChanged(tab);
    if (prefs.onDemandTabs.length < 2) {
      final node = _onDemandNode(prefs.onDemandTabs);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focusNodeBuilt(node) && !node.hasFocus) {
          node.requestFocus();
        }
      });
      return;
    }
    if (_topPill) {

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pillController.openSub();
      });
      WidgetsBinding.instance.scheduleFrame();
    } else {
      _unfoldOnDemandRows();
    }
  }

  final _pillController = TvTopPillController();

  final _onDemandRowsOpen = ValueNotifier<bool>(false);

  bool _onDemandRowsEntered = false;

  void _unfoldOnDemandRows() {
    _onDemandRowsEntered = false;
    _onDemandRowsOpen.value = true;
    _focusWhenBuilt(_tabFocusNode(_tab), 3);
  }

  FocusNode? _focusAsked;

  void _focusWhenBuilt(FocusNode node, int frames) {
    _focusAsked = node;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focusNodeBuilt(node)) {
        node.requestFocus();

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (identical(_focusAsked, node)) _focusAsked = null;
        });
      } else if (frames > 0) {
        _focusWhenBuilt(node, frames - 1);
      } else if (identical(_focusAsked, node)) {
        _focusAsked = null;
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _watchOnDemandRows() {
    if (!_onDemandRowsOpen.value) return;
    final primary = FocusManager.instance.primaryFocus;
    if (_onColumnChoice(primary)) {
      _onDemandRowsEntered = true;
      return;
    }
    if (_onDemandRowsEntered ||
        !identical(primary, _onDemandNode(_onDemandTabs))) {
      _onDemandRowsEntered = false;
      _onDemandRowsOpen.value = false;
    }
  }

  bool _onColumnChoice(FocusNode? node) =>
      !_topPill &&
      _onDemandRowsOpen.value &&
      _onDemandTabs.length > 1 &&
      _onDemandTabs.any((t) => identical(_tabFocusNodes[t], node));

  Future<void> _pickOnDemandDefault() async {
    final prefs = context.read<AppPreferences>();
    final tabs = prefs.onDemandTabs;
    if (tabs.length < 2) return;
    final current = prefs.onDemandOpens;
    final picked = await showGlassMenu<String>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: GlassMenuDialog(
          maxWidth: 320,
          title: Text(tr('Open by default')),
          children: [
            for (final tab in tabs)
              TvDialogOption(
                autofocus: tab == current,
                onPressed: () => Navigator.of(dialogContext).pop(tab),
                child: Row(children: [
                  Icon(_tabIcons[tab], size: 18),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_onDemandLabel(tab))),
                  if (tab == current)
                    const Icon(Icons.check, size: 18, color: Colors.white),
                ]),
              ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    prefs.setOnDemandDefault(picked);
  }

  List<TvPillItem> _onDemandSubItems() {
    final tabs = _onDemandTabs;
    if (!_topPill || tabs.length < 2 || !_isOnDemandTab(_tab)) return const [];
    return [
      for (final tab in tabs)
        TvPillItem(
          id: 'ondemand:$tab',
          icon: _tabIcons[tab]!,
          label: _onDemandLabel(tab),
          selected: _tab == tab,
          focusNode: _tabFocusNode(tab),
          onTap: (_) {
            if (_tab != tab) _onTabChanged(tab);
            final node = _tabFocusNode(tab);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _focusNodeBuilt(node) && !node.hasFocus) {
                node.requestFocus();
              }
            });
          },
        ),
    ];
  }

  FocusNode _landingNode([String? tab]) {
    tab ??= _tab;
    final prefs = context.read<AppPreferences>();
    final dest = _isOnDemandTab(tab) ? 'ondemand' : tab;
    if (prefs.moreTabs.contains(dest)) return _tabFocusNode(_moreNodeKey);
    if (dest == 'ondemand') return _onDemandNode(prefs.onDemandTabs);
    return _tabFocusNode(tab);
  }

  bool get _onSubPill {
    if (_onDemandSubItems().isEmpty) return false;
    final primary = FocusManager.instance.primaryFocus;
    return _onDemandTabs.any((t) => identical(_tabFocusNodes[t], primary));
  }

  bool get _hideWhatsNew => context.read<AppPreferences>().hideWhatsNew;

  bool get _touchPreview =>
      Platform.isAndroid && !context.read<AppPreferences>().isTelevision;

  List<String> get _visibleTabs {
    final prefs = context.watch<AppPreferences>();
    return _tabs.where((t) => !prefs.isTabHidden(t)).toList();
  }

  void _onTabChanged(String tab, {bool restoreLiveFocus = true}) {
    final prefs = context.read<AppPreferences>();
    if (prefs.isTabHidden(tab)) tab = prefs.fallbackTab;
    _endTabMove(refocus: false);
    ++_browseFocusRequest;
    _disarmLeftEdge();

    _col1Scope.dispose();
    _col2Scope.dispose();
    _col1Scope = FocusScopeNode(debugLabel: 'tv-col1');
    _col2Scope = FocusScopeNode(debugLabel: 'tv-col2');
    _descriptionDwellTimer?.cancel();
    setState(() {
      _tab = tab;
      _selectedGroup = tab == 'TV' ? _favoritesGroupSentinel : null;
      _focusedTitle = null;
      _focusedImageUrl = null;
      _focusedBackdropUrl = null;
      _focusedId = null;
      _focusedDescription = null;
      _focusDepth = 0;
      _phonePage = _compact ? 1 : 0;

      _showWhatsNew = _hasWhatsNew(tab) && !_hideWhatsNew;
      _showFavorites = false;
    });

    _whatsNewArt.value = null;

    if (tab == 'TV' && restoreLiveFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _restoreLiveFocus();
      });
    }
    if (tab == 'TV') {
      _resumeParkedDesktop();
      _resumeParkedLive();
    }
    if (_isBrowseTab(tab) ||
        (tab == 'Home' && !HomeScreen.showsMiniPlayer(context))) {
      unawaited(_parkLiveChannel(
          keepNativeSurface: _isBrowseTab(tab), resumeOnReturn: true));
    }
  }

  Future<void> _parkLiveChannel(
      {bool keepNativeSurface = false, bool resumeOnReturn = false}) async {

    if (usesMediaKit) {
      final mini = DesktopMiniPlayer.instance;
      final channel = mini.channel.value;
      if (channel != null) {
        _parkedDesktopChannel = channel;
        mini.clear();
      }
    }
    final playback = context.read<PlaybackService>();
    final channel = playback.currentChannel;

    final resumeTo = playback.catchup?.live ?? channel;
    if (channel == null ||
        playback.isFullscreenActive ||
        (!channel.isLive && playback.catchup == null)) {
      return;
    }

    if (keepNativeSurface && playback.usesNativeSurface) return;
    if (resumeOnReturn) _parkedLiveChannel = resumeTo;
    await playback.stop();

    playback.setPendingResumeChannel(resumeTo);
  }

  Channel? _parkedLiveChannel;

  void _resumeParkedLive() {
    final parked = _parkedLiveChannel;
    _parkedLiveChannel = null;

    if (parked == null) return;

    if (!kAppStoreBinary &&
        MusicPlayer.supported &&
        MusicPlayer.instance.playWhenReady) {
      return;
    }
    final playback = context.read<PlaybackService>();
    if (playback.isPlayingSomething) return;
    unawaited(playback.play(parked));
  }

  Channel? _parkedDesktopChannel;

  void _resumeParkedDesktop() {
    final parked = _parkedDesktopChannel;
    if (parked == null) return;
    _parkedDesktopChannel = null;
    if ((MusicPlayer.supported || MusicPlayer.serverOnly) &&
        MusicPlayer.instance.playWhenReady) {
      return;
    }
    if (DesktopMiniPlayer.instance.channel.value == null) {
      DesktopMiniPlayer.instance.play(parked);
    }
  }

  static const _leftEdgeArmWindow = Duration(seconds: 2);

  void _handleBrowseLeft() {
    final moved = FocusManager.instance.primaryFocus
            ?.focusInDirection(TraversalDirection.left) ??
        false;
    if (moved) {
      _disarmLeftEdge();
      return;
    }

    if (_showWhatsNew) {
      _disarmLeftEdge();
      debugPrint("BrowseFocus: Left on What's New -> the groups");
      _moveColumnFocus(-1, 2);
      return;
    }
    if (_leftEdgeArmed) {
      _disarmLeftEdge();
      _moveColumnFocus(-1, 2);
    } else {
      _leftEdgeArmed = true;
      _showLeftEdgeHint();
      _leftEdgeArmTimer?.cancel();
      _leftEdgeArmTimer = Timer(_leftEdgeArmWindow, _disarmLeftEdge);
    }
  }

  void _disarmLeftEdge() {
    _leftEdgeArmTimer?.cancel();
    _leftEdgeArmTimer = null;
    _leftEdgeArmed = false;
    _leftEdgeHintOverlay?.remove();
    _leftEdgeHintOverlay = null;
  }

  void _showLeftEdgeHint() {
    final renderObject =
        FocusManager.instance.primaryFocus?.context?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return;
    final focused = FocusManager.instance.primaryFocus!.context!;
    final topLeft = overlayRectOf(focused, renderObject).topLeft;
    final size = renderObject.size;
    final overlay = Overlay.of(context, rootOverlay: true);
    _leftEdgeHintOverlay = OverlayEntry(builder: (context) {

      final screen = MediaQuery.sizeOf(context).width;
      final width = math.min(math.max(size.width, 240.0), screen - 16);
      final left = (topLeft.dx + size.width / 2 - width / 2)
          .clamp(8.0, math.max(8.0, screen - width - 8))
          .toDouble();
      return Positioned(
        left: left,
        top: topLeft.dy + size.height + 6,
        width: width,
        child: IgnorePointer(
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: Theme.of(context).colorScheme.primary, width: 1.5),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(tr('Double'),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12)),
                    const Icon(Icons.keyboard_arrow_left,
                        color: Colors.white, size: 16),
                    const Icon(Icons.keyboard_arrow_left,
                        color: Colors.white, size: 16),
                    const SizedBox(width: 4),
                    Text(tr('for groups'),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
    overlay.insert(_leftEdgeHintOverlay!);
  }

  static const _favoritesGroupSentinel = '__favorites__';

  static const _catchupGroupSentinel = '__catchup__';
  static const _recentGroupSentinel = '__recent__';

  final _catchupRowFocusNode = FocusNode(debugLabel: 'catchup-row');

  static const _catchupHiddenCategory = 'catchup';

  List<Channel> _catchupChannels(PlaylistManager playlist) {
    final hidden = context
        .read<StorageService>()
        .getHiddenPlaylistGroups(_catchupHiddenCategory);
    final all = playlist.catchupLiveChannels();
    return hidden.isEmpty
        ? all
        : all.where((c) => !hidden.contains(c.playlistId)).toList();
  }

  Future<void> _showCatchupPlaylists() async {
    final playlist = context.read<PlaylistManager>();
    final storage = context.read<StorageService>();
    final hidden = storage.getHiddenPlaylistGroups(_catchupHiddenCategory);
    final counts = <String, int>{};
    for (final c in playlist.catchupLiveChannels()) {
      counts[c.playlistId] = (counts[c.playlistId] ?? 0) + 1;
    }
    if (counts.isEmpty) return;
    String nameOf(String id) {
      final name = playlist.playlistNameFor(id);
      return name.isEmpty ? tr('Playlist') : name;
    }

    final picked = await showRollDownMenu<String>(
      context,
      anchor: rollDownAnchorOf(_catchupRowFocusNode.context),
      centered: false,
      width: 340,
      title: tr('Catch-up playlists'),
      items: [
        for (final id in counts.keys)
          RollDownMenuItem(
            value: id,
            icon: hidden.contains(id)
                ? Icons.visibility_off_outlined
                : Icons.playlist_play,
            label: nameOf(id),
            subtitle: hidden.contains(id)
                ? tr('Hidden here · {n} channels', {'n': counts[id]})
                : tr('{n} channels', {'n': counts[id]}),
            dimmed: hidden.contains(id),
            action: RollDownMenuAction(
                value: id,
                icon: hidden.contains(id)
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                label: hidden.contains(id) ? tr('Show') : tr('Hide')),
          ),
      ],
    );
    if (!mounted) return;
    if (picked != null) {
      final hiding = !hidden.contains(picked);
      await storage.setHiddenPlaylistGroups(_catchupHiddenCategory,
          hiding ? {...hidden, picked} : ({...hidden}..remove(picked)));
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              hiding ? '{name} hidden in {tab}' : '{name} shown in {tab}',
              {'name': nameOf(picked), 'tab': tr('Catch-up')})),
          duration: const Duration(seconds: 2)));
    }
    _catchupRowFocusNode.requestFocus();
  }

  String _catchupDayLabel() {
    final now = DateTime.now();
    return CatchupDays.dayLabel(
        CatchupDays.offsetOf(_guideAnchor ?? now, now), now);
  }

  Future<void> _openCatchupDays() async {
    final channels = _catchupChannels(context.read<PlaylistManager>());
    if (channels.isEmpty) return;
    const backToLive = 1;
    while (mounted) {
      final now = DateTime.now();
      final shown = _guideAnchor;
      final shownOffset = CatchupDays.offsetOf(shown ?? now, now);
      final offset = await showRollDownMenu<int>(
        context,
        anchor: rollDownAnchorOf(_catchupDayFocusNode.context),
        centered: false,
        width: 280,
        title: tr('Go to a day'),
        items: [
          if (shown != null)
            RollDownMenuItem(
                value: backToLive,
                icon: Icons.fast_forward,
                label: tr('Now'),
                subtitle: tr('Back to live')),
          for (final d in CatchupDays.days(channels, now))
            RollDownMenuItem(
              value: d.offset,
              icon: d.offset == 0 ? Icons.today : Icons.event,
              label: CatchupDays.dayLabel(d.offset, now),
              subtitle: tr('{n} channels', {'n': d.channels}),
              selected: d.offset == shownOffset,
            ),
        ],
      );
      if (!mounted) return;
      if (offset == null) break;
      if (offset == backToLive) {
        _timelineGuideKey.currentState?.backToNow();
        return;
      }
      final times = CatchupDays.times(offset, channels, now);
      if (times.isEmpty) continue;

      final onScreen = shown != null &&
              CatchupDays.offsetOf(shown, now) == offset
          ? times.lastWhere((t) => !t.isAfter(shown), orElse: () => times.first)
          : null;
      final at = await showRollDownMenu<DateTime>(
        context,
        anchor: rollDownAnchorOf(_catchupDayFocusNode.context),
        centered: false,
        width: 240,
        title: tr(
            '{day}: pick a time', {'day': CatchupDays.dayLabel(offset, now)}),
        focusValue: CatchupDays.suggested(times, offset, now, shown),
        items: [
          for (final t in times)
            RollDownMenuItem(
              value: t,
              icon: _timeOfDayIcon(t),
              label: TimeFormat.hm.format(t),
              selected: t == onScreen,
            ),
        ],
      );
      if (!mounted) return;
      if (at == null) continue;
      _goToCatchupTime(at, channels, now);
      return;
    }
    if (_catchupDayFocusNode.context?.mounted ?? false) {
      _catchupDayFocusNode.requestFocus();
    }
  }

  static IconData _timeOfDayIcon(DateTime t) => switch (t.hour) {
        >= 5 && < 12 => Icons.wb_twilight,
        >= 12 && < 18 => Icons.wb_sunny_outlined,
        >= 18 && < 22 => Icons.nights_stay_outlined,
        _ => Icons.bedtime_outlined,
      };

  void _goToCatchupTime(DateTime at, List<Channel> channels, DateTime now) {
    final guide = _timelineGuideKey.currentState;
    if (guide == null) return;
    debugPrint('CatchupDays: go to ${at.toIso8601String()} '
        '(${CatchupDays.reaching(channels, at, now).length} of '
        '${channels.length} channels reach it)');
    setState(() => _catchupJump = (at: at, now: now));
    guide.jumpTo(at);
  }

  bool get _showRecentGroup =>
      context.read<AppPreferences>().recentChannelsGroup;

  bool get _showHistoryGroup =>
      !context.read<AppPreferences>().hideHistoryGroup;

  bool get _showCatchupGroup =>
      (!usesMediaKitTarget || isIosTarget || isAppleTv) &&
      !context.read<AppPreferences>().hideCatchupGroup;

  Timer? _groupFollowTimer;
  static const _groupFollowDelay = Duration(milliseconds: 80);

  void _onGroupHighlighted(String group) {
    if (_tab != 'TV' || _movingGroupKey != null) return;
    if (!context.read<AppPreferences>().groupsFollowFocus) return;
    _groupFollowTimer?.cancel();
    _groupFollowTimer = Timer(_groupFollowDelay, () {
      if (!mounted || !_col1Scope.hasFocus || _selectedGroup == group) return;
      setState(() {
        _selectedGroup = group;
        _guideFocus.value = (null, null);
      });
      if (group == _catchupGroupSentinel || group == _recentGroupSentinel) {

        unawaited(context.read<PlaylistManager>().ensureLiveChannelsLoaded());
      }
      if (_liveListController.hasClients) _liveListController.jumpTo(0);
    });
  }

  void _onGroupSelected(String? group, {String? playlistId}) {
    setState(() {
      _selectedGroup = group;
      if (_compact) _phonePage = 2;

      _guideFocus.value = (null, null);
    });
    if (group == null) return;
    if (group == _catchupGroupSentinel || group == _recentGroupSentinel) {

      unawaited(context.read<PlaylistManager>().ensureLiveChannelsLoaded());
      _resetLiveListFocus();
      _enterPickedGroupGuide();
      _collapseAfterTouchPick();
      return;
    }
    if (group == _favoritesGroupSentinel) {

      _resetLiveListFocus();
      _enterPickedGroupGuide();
      _collapseAfterTouchPick();
      return;
    }
    if (_tab == 'TV') {
      _resetLiveListFocus();
      _enterPickedGroupGuide();
      _collapseAfterTouchPick();
      return;
    }
    context
        .read<PlaylistManager>()
        .ensureCategoryLoaded(playlistId!, group, _categoryForTab(_tab));
  }

  void _collapseAfterTouchPick() {
    if (_compact || context.read<AppPreferences>().isTelevision) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!(_timelineGuideKey.currentState?.focusEntry() ?? false) &&
          !_col2Scope.hasFocus) {
        _col2Scope.requestFocus();
      }
      if (_focusDepth != 2) setState(() => _focusDepth = 2);
    });
  }

  void _resetLiveListFocus() {
    if (_liveListController.hasClients) _liveListController.jumpTo(0);
    _focusFirstLiveRow(3);
  }

  void _focusFirstLiveRow(int tries) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != 'TV') return;
      final channels = _currentLiveChannels(context.read<PlaylistManager>());
      if (channels.isEmpty) return;
      final playing = context.read<PlaybackService>().liveChannel;
      final node = playing?.id == channels.first.id
          ? _currentChannelFocusNode
          : _firstLiveChannelFocusNode;
      if (!_focusNodeBuilt(node)) {

        if (_liveListController.hasClients && _liveListController.offset != 0) {
          _liveListController.jumpTo(0);
        }
        if (tries > 0) _focusFirstLiveRow(tries - 1);
        return;
      }
      node.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _enterPickedGroupGuide() {
    if (_compact ||
        !context.read<AppPreferences>().isTelevision ||
        context.read<AppPreferences>().guideViewMode != 'timeline') {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != 'TV' || !_col1Scope.hasFocus) return;
      _timelineGuideKey.currentState?.focusEntry();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool _hasContinueWatchingRow(String idPrefix) {
    final playback = context.read<PlaybackService>();
    final storage = context.read<StorageService>();
    return playback.recentlyPlayed.any((c) =>
        c.rawId.startsWith(idPrefix) && storage.getLastPosition(c.id) > 0);
  }

  Future<void> _scrollToBrowseGroup(String playlistId, String title) async {
    final playlist = context.read<PlaylistManager>();

    if (_tab != _favouritesTab) {
      playlist.ensureCategoryLoaded(playlistId, title, _categoryForTab(_tab));
    }
    if (!_browseScrollController.hasClients) return;

    final index = _browseRowKeys.indexWhere(
        (k) => k != null && k.playlistId == playlistId && k.title == title);
    if (index < 0) return;

    _browseScrollController.jumpTo(index * _categoryRowHeight);

    if (mounted) {
      _focusBrowseWhenBuilt(_firstPosterFocusNodeForGroup(playlistId, title));
    }

    _ensureRowVisible(_keyForGroup(playlistId, title));
  }

  void _enterBrowseColumn() {

    if (_showWhatsNew) {
      final playNode = _tab == 'Movies'
          ? _moviesWhatsNewPlayFocusNode
          : _showsWhatsNewPlayFocusNode;
      if (_focusNodeBuilt(playNode)) {
        playNode.requestFocus();
      } else if (_col1Scope.hasFocus) {

        debugPrint("BrowseFocus: Right while What's New loads: stays");
      } else {
        _focusFirstGroupRow();
      }
      return;
    }

    if (_tab == _favouritesTab) {
      final firstRow = _browseRowKeys.firstOrNull;
      if (firstRow == null) {
        _focusFirstGroupRow();
        return;
      }
      _scrollBrowseToTop();
      _focusBrowseWhenBuilt(
          _firstPosterFocusNodeForGroup(firstRow.playlistId, firstRow.title));
      return;
    }
    final playlist = context.read<PlaylistManager>();
    final isMovies = _tab == 'Movies';
    final groups = isMovies
        ? playlist.vodGroups.where((g) => !g.isHidden && g.channels.isNotEmpty)
        : playlist.seriesGroups.where((g) =>
            !g.isHidden &&
            playlist
                .visibleSeries(playlistId: g.playlistId, categoryName: g.title)
                .isNotEmpty);
    final firstRow = _browseRowKeys.firstOrNull;
    final targetNode = !_showFavorites &&
            _hasContinueWatchingRow(isMovies ? 'xt_vod_' : 'xt_ep_')
        ? _continueWatchingFirstFocusNode

        : _showFavorites
            ? (firstRow == null
                ? null
                : _firstPosterFocusNodeForGroup(
                    firstRow.playlistId, firstRow.title))
            : groups.isNotEmpty
                ? _firstPosterFocusNodeForGroup(
                    groups.first.playlistId, groups.first.title)
                : null;
    if (targetNode == null) {
      _focusFirstGroupRow();
      return;
    }

    if (_browseScrollController.hasClients &&
        _browseScrollController.offset > 0) {
      _browseScrollController.jumpTo(0);
    }
    _focusBrowseWhenBuilt(targetNode);
  }

  void _focusBrowseWhenBuilt(FocusNode node,
      {int? request, int framesLeft = 4, bool fallbackToGroups = true}) {
    final id = request ?? ++_browseFocusRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          id != _browseFocusRequest ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (_focusNodeBuilt(node) && node.canRequestFocus) {
        node.requestFocus();
      } else if (framesLeft > 0) {
        _focusBrowseWhenBuilt(node,
            request: id,
            framesLeft: framesLeft - 1,
            fallbackToGroups: fallbackToGroups);
      } else if (fallbackToGroups) {
        _focusFirstGroupRow();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _scrollBrowseToTop() {
    if (_browseScrollController.hasClients) {
      _browseScrollController.jumpTo(0);
    }
  }

  void _leaveWhatsNewThen(VoidCallback jump) {

    if (_compact && _phonePage != 2) {
      setState(() => _phonePage = 2);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _leaveWhatsNewThen(jump);
      });
      return;
    }
    if (!_showWhatsNew && !_showFavorites) {
      jump();
      return;
    }
    setState(() {
      _showWhatsNew = false;
      _showFavorites = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) jump();
    });
  }

  String _categoryForTab(String tab) => switch (tab) {
        'Movies' => 'vod',
        'TV Shows' => 'series',
        _ => 'tv',
      };

  void _updateBrowseFocus({
    required PlaylistManager playlist,
    required String id,
    required String title,
    String? imageUrl,
    String? backdropUrl,
    String? Function()? backdropOf,
    required Future<String?> Function() fetchDescription,
  }) {
    if (_focusedId == id) return;
    _descriptionDwellTimer?.cancel();
    final cached = playlist.hasCachedDescription(id);
    setState(() {
      _focusedId = id;
      _focusedTitle = title;
      _focusedImageUrl = imageUrl;
      _focusedBackdropUrl = backdropUrl;
      _focusedArtPending =
          backdropOf != null && (backdropUrl == null || backdropUrl.isEmpty);
      _focusedDescription = cached ? playlist.peekCachedDescription(id) : null;
    });

    void refreshBackdrop() {
      final b = backdropOf?.call();
      if (!mounted || _focusedId != id) return;
      setState(() {
        if (b != null && b.isNotEmpty) _focusedBackdropUrl = b;
        _focusedArtPending = false;
      });
    }

    if (cached) {

      if (backdropOf != null) {
        unawaited(
            fetchDescription().then((_) => refreshBackdrop(), onError: (_) {
          if (mounted && _focusedId == id) {
            setState(() => _focusedArtPending = false);
          }
        }));
      }
      return;
    }
    _descriptionDwellTimer = Timer(_kDescriptionDwell, () async {
      String? description;
      try {
        description = await fetchDescription();
      } catch (_) {

        if (mounted && _focusedId == id) {
          setState(() => _focusedArtPending = false);
        }
        return;
      }
      if (!mounted || _focusedId != id) return;
      playlist.cacheDescription(id, description);
      setState(() => _focusedDescription = description);
      refreshBackdrop();
    });
  }

  Future<String?> Function()? _movieBackdropLoader(Channel c) {
    if (!_wideBrowseCards || !c.rawId.startsWith('xt_vod_')) return null;
    final playlist = context.read<PlaylistManager>();
    return () async {
      await playlist.getHeroVodDescription(c);
      return c.anyBackdropUrl;
    };
  }

  Future<String?> Function()? _seriesBackdropLoader(XtreamSeries s) {
    if (!_wideBrowseCards) return null;
    final playlist = context.read<PlaylistManager>();
    return () async {
      await playlist.getHeroSeriesDescription(s);
      return s.anyBackdropUrl;
    };
  }

  T _timed<T>(String label, T Function() make) {
    final sw = Stopwatch()..start();
    final out = make();
    PerfDiagnostics.part(label, sw.elapsedMicroseconds);
    return out;
  }

  void _onColumnFocus(int depth) {
    if (_holdGuideLayout) {
      if (depth < 2) {
        debugPrint('GuideFocus: column $depth focused, layout held');
        return;
      }
      _holdGuideLayout = false;
    }
    if (_focusDepth != depth) setState(() => _focusDepth = depth);
  }

  void _setFocusedBrowseRow(int index) => _focusedBrowseRowIndex = index;

  void _moveBrowseRowFocus(int delta) {

    if (_showWhatsNew) {
      if (delta < 0) {
        final toPill = _topPill;
        debugPrint("BrowseFocus: Up on What's New"
            "${toPill ? ' -> the pill' : ': nothing there'}");
        if (toPill) _focusPill();
        return;
      }
      debugPrint("BrowseFocus: Down on What's New -> the groups");
      _disarmLeftEdge();
      _moveColumnFocus(-1, 2);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final onWhatsNew = FocusManager.instance.primaryFocus;
        if (!mounted || !identical(onWhatsNew, _firstGroupRowFocusNode)) {
          return;
        }
        onWhatsNew!.focusInDirection(TraversalDirection.down);
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    final current = _focusedBrowseRowIndex ?? 0;
    final target = current + delta;
    if (target < 0 && _topPill) {
      _focusPill();
      return;
    }
    if (target < 0 || target >= _browseRowKeys.length) return;
    final key = _browseRowKeys[target];
    final node = key == null
        ? _continueWatchingFirstFocusNode
        : _firstPosterFocusNodeForGroup(key.playlistId, key.title);
    if (_focusNodeBuilt(node)) {
      node.requestFocus();
      return;
    }

    debugPrint('BrowseFocus: row $target not built, scrolling to it');
    if (_browseScrollController.hasClients) {
      _browseScrollController.jumpTo(target * _categoryRowHeight);
    }
    _focusBrowseWhenBuilt(node, fallbackToGroups: false);
  }

  void _backToSportsOrExit() {
    if (context.read<AppPreferences>().sportsMode &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      _confirmExit();
    }
  }

  void _handleBack() {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    ++_browseFocusRequest;

    if (_movingGroupKey != null) {
      _endGroupMove();
      return;
    }
    if (_movingChannel != null) {
      _endChannelMove();
      return;
    }
    if (_selection.value != null) {
      _endSelection();
      return;
    }
    if (_compact) {

      if (_phonePage == 2) {
        if (_timelineFilterActive) _closeTimelineFilter();
        setState(() => _phonePage = 1);
      } else if (_phonePage == 0) {
        setState(() => _phonePage = 1);
      } else {
        _backToSportsOrExit();
      }
      return;
    }
    if (_movingTab != null) {
      _endTabMove();
      return;
    }
    if (_focusDepth == 0) {

      if (_onSubPill ||
          _onColumnChoice(FocusManager.instance.primaryFocus)) {
        _onDemandNode(_onDemandTabs).requestFocus();
        return;
      }
      _backToSportsOrExit();
      return;
    }

    if (_timelineKeyboardScope.hasFocus) {
      _closeTimelineFilter(toGuide: true);
      return;
    }

    if (_focusDepth == 2 &&
        (_timelineGuideKey.currentState?.backToNow() ?? false)) {
      return;
    }
    final previousDepth = (_focusDepth - 1).clamp(0, 2);
    _moveColumnFocus(-1, 2);

    if (!context.read<AppPreferences>().isTelevision &&
        _focusDepth != previousDepth) {
      setState(() => _focusDepth = previousDepth);
    }
  }

  void _moveColumnFocus(int delta, int maxDepth) {
    ++_browseFocusRequest;
    final target = (_focusDepth + delta).clamp(0, maxDepth);
    if (target == _focusDepth) return;
    final scope = switch (target) {
      0 => _col0Scope,
      1 => _col1Scope,
      _ => _col2Scope,
    };
    if (target == 2 &&
        (_timelineGuideKey.currentState?.focusEntry() ?? false)) {
      return;
    }

    if (target == 0) {
      final remembered = _col0Scope.focusedChild;
      final landing = _landingNode();
      if ((remembered == null || !_focusNodeBuilt(remembered)) &&
          _focusNodeBuilt(landing)) {
        landing.requestFocus();
        return;
      }
    }
    if (target == 2 && _enterLiveList()) return;

    if (target == 2 && _isBrowseTab(_tab)) {
      final remembered = _col2Scope.focusedChild;
      if (remembered == null ||
          !_focusNodeBuilt(remembered) ||
          !remembered.canRequestFocus) {
        _enterBrowseColumn();
        return;
      }
    }

    if (target == 1) {
      _refocusGroupsColumn();
      return;
    }
    scope.requestFocus();
  }

  bool _enterLiveList() {
    if (_tab != 'TV') return false;
    if (_currentLiveChannels(context.read<PlaylistManager>()).isEmpty) {

      debugPrint('Guide: Right, but this group has no channels');
      return true;
    }
    final viewport = _liveListViewport();
    if (viewport == null) return false;
    bool onScreen(FocusNode n) {
      if (!_focusNodeBuilt(n)) return false;
      final r = n.rect;
      return r.top >= viewport.top - 1 &&
          r.bottom <= viewport.bottom + 1 &&
          r.left >= viewport.left - 1 &&
          r.right <= viewport.right + 1;
    }

    final remembered = _col2Scope.focusedChild;
    if (remembered != null &&
        remembered is! FocusScopeNode &&
        onScreen(remembered)) {
      remembered.requestFocus();
      return true;
    }
    final why = remembered == null
        ? 'no row left there'
        : !_focusNodeBuilt(remembered)
            ? 'its row is gone'
            : 'its row is off screen';
    final playing = context.read<PlaybackService>().liveChannel;
    if (playing != null &&
        _currentLiveChannels(context.read<PlaylistManager>())
            .any((c) => c.id == playing.id)) {
      debugPrint('Guide: Right -> playing channel ($why)');
      unawaited(_restoreLiveFocus());
      return true;
    }
    FocusNode? first;
    for (final n in _col2Scope.traversalDescendants) {
      if (n is FocusScopeNode || !n.canRequestFocus || !onScreen(n)) continue;
      if (first == null || n.rect.top < first.rect.top) first = n;
    }
    if (first == null) return false;
    debugPrint('Guide: Right -> first channel on screen ($why)');
    first.requestFocus();
    return true;
  }

  Rect? _liveListViewport() {
    if (!_liveListController.hasClients) return null;
    final box = _liveListController.position.context.notificationContext
        ?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void initState() {
    super.initState();
    GuideKey.register(this);

    ChannelNumberKeys.instance.register(this);
    FocusManager.instance.addListener(_scheduleFocusRecovery);
    HardwareKeyboard.instance.addHandler(_noteKey);
    WatchList.instance.changes.addListener(_watchListChanged);

    HomeScreen.rootPill.value = _homePill;

    if (isAppleTv) FocusManager.instance.addListener(_appleTvFocusMoved);

    FocusManager.instance.addListener(_watchOnDemandRows);
    FocusManager.instance.addListener(_watchTabMove);
    if (RecordingService.serverRecordingsOnly) {
      Tuliprox.instance.serverDvr.addListener(_serverDvrChanged);
      DispatcharrDvr.instance.serverDvr.addListener(_serverDvrChanged);
      RecordingService.instance.networkFolderSet.addListener(_serverDvrChanged);
      final manager = context.read<PlaylistManager>();
      unawaited(() async {
        await manager.ensureLiveChannelsLoaded();
        if (!mounted) return;
        await Tuliprox.instance
            .checkServerDvrOnce(manager.visibleChannels(category: 'tv'));
      }());
    }

    if (Dispatcharr.instance.login.value != null) {
      final manager = context.read<PlaylistManager>();
      unawaited(() async {
        await manager.ensureLiveChannelsLoaded();
        if (!mounted) return;
        await DispatcharrDvr.instance
            .checkOnce(manager.visibleChannels(category: 'tv'));
      }());
    }
    final handOver = _remountHandOver;
    _remountHandOver = null;
    _returnToTv = widget.startupBrowseCovered ||
        widget.startupSportsCovered ||
        (handOver?.returnToTv ?? false);
    _returnHomeToFavorites = handOver?.favorites ?? false;
    final prefs = context.read<AppPreferences>();
    final firstTab = (handOver?.home ?? false) &&
            widget.initialTab == 'TV' &&
            !prefs.homeHidden
        ? 'Home'
        : widget.initialTab;
    _initialTab = prefs.isTabHidden(firstTab) ? prefs.fallbackTab : firstTab;
    _tab = _initialTab;
    if (_tab == 'TV') {
      _selectedGroup = _favoritesGroupSentinel;
    }
    _showWhatsNew = _hasWhatsNew(_tab) && !_hideWhatsNew;
    if (_showWhatsNew || _tab == 'Home') {
      _phonePage = 1;
    }
    _startupSportsCovered = widget.startupSportsCovered &&
        !usesMediaKitTarget &&
        context.read<AppPreferences>().hideVideoOnSports;
    _videoHiddenForSports = _startupSportsCovered;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final homeKeepsLive = HomeScreen.showsMiniPlayer(context) &&
          prefs.effectiveStartSection == 'home';
      if (_isBrowseTab(_initialTab) ||
          ((_initialTab == 'Home' || widget.startupBrowseCovered) &&
              !homeKeepsLive)) {
        unawaited(
            _parkLiveChannel(keepNativeSurface: _isBrowseTab(_initialTab)));
      }

      if (ModalRoute.of(context)?.isCurrent == false) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null || primary is FocusScopeNode) {
        _landingNode(_initialTab).requestFocus();
      }
    });
    unawaited(_checkForUpdateOnLaunch());
  }

  UpdateInfo? _pendingUpdate;

  Future<void> _checkForUpdateOnLaunch() async {
    final update = await LaunchUpdate.find(context.read<StorageService>());
    if (update == null || !mounted) return;
    _pendingUpdate = update;
    _maybeShowUpdatePrompt();
  }

  Future<void> _maybeShowUpdatePrompt() async {
    final update = _pendingUpdate;
    if (update == null || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _pendingUpdate = null;
    await LaunchUpdate.offer(context, context.read<StorageService>(), update);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);

    if (_startupSportsCovered && route?.isCurrent == true) {
      _startupSportsCovered = false;
      _videoHiddenForSports = false;
    }
    if (route is PageRoute<void>) appRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    AppleTvMenu.setAtRoot(false);
    _playlistListened?.removeListener(_onPlaylistChanged);
    GuideKey.unregister(this);
    ChannelNumberKeys.instance.unregister(this);
    HardwareKeyboard.instance.removeHandler(_noteKey);
    for (final t in _keyTraceTimers) {
      t.cancel();
    }
    _keyTraceTimers.clear();
    _focusPreviewTimer?.cancel();
    _groupFollowTimer?.cancel();
    _focusPreviewHistory?.cancel();
    WatchList.instance.changes.removeListener(_watchListChanged);
    if (HomeScreen.rootPill.value == _homePill) {
      HomeScreen.rootPill.value = null;
    }
    FocusManager.instance.removeListener(_appleTvFocusMoved);
    FocusManager.instance.removeListener(_watchOnDemandRows);
    FocusManager.instance.removeListener(_watchTabMove);
    _onDemandRowsOpen.dispose();
    Tuliprox.instance.serverDvr.removeListener(_serverDvrChanged);
    DispatcharrDvr.instance.serverDvr.removeListener(_serverDvrChanged);
    RecordingService.instance.networkFolderSet
        .removeListener(_serverDvrChanged);
    _returnBackGuard?.cancel();
    _remountHandOver = null;
    appRouteObserver.unsubscribe(this);
    _releasePreviewHint?.call();
    FocusManager.instance.removeListener(_scheduleFocusRecovery);
    for (final node in _tabFocusNodes.values) {
      node.dispose();
    }
    _leftEdgeArmTimer?.cancel();
    _leftHoldTimer?.cancel();
    final leftRelease = _leftReleaseHandler;
    if (leftRelease != null) {
      HardwareKeyboard.instance.removeHandler(leftRelease);
    }
    _descriptionDwellTimer?.cancel();
    _leftEdgeHintOverlay?.remove();
    _browseScrollController.dispose();
    _liveListController.dispose();
    _liveListFocused.dispose();
    _catchupRowFocusNode.dispose();
    _currentChannelFocusNode.dispose();
    _movingChannelFocusNode.dispose();
    _selection.dispose();
    _firstLiveChannelFocusNode.dispose();
    _col0Scope.dispose();
    _col1Scope.dispose();
    _col2Scope.dispose();
    for (final node in _groupFirstPosterFocusNodes.values) {
      node.dispose();
    }
    _firstGroupRowFocusNode.dispose();
    _groupSortFocusNode.dispose();
    _playlistsRowFocusNode.dispose();
    _groupsScroll.dispose();
    _guideFocus.dispose();
    _guideDetailsGrow.dispose();
    _timelineFilterButtonFocusNode.dispose();
    _catchupDayFocusNode.dispose();
    _guideHoldFocus.dispose();
    _timelineFilterFieldFocusNode.dispose();
    _timelineFilterController.dispose();
    _timelineKeyboardScope.dispose();
    for (final row in _timelineKeyboardNodes) {
      for (final node in row) {
        node.dispose();
      }
    }
    _continueWatchingFirstFocusNode.dispose();
    _whatsNewArt.dispose();
    _moviesWhatsNewPlayFocusNode.dispose();
    _showsWhatsNewPlayFocusNode.dispose();
    for (final timer in _pendingHideTimers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  void didPopNext() {
    if (isAppleTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reportAppleTvRoot());
    }

    final fromFullScreen = context.read<PlaybackService>().isFullscreenActive ||
        (usesMediaKitTarget && DesktopMiniPlayer.instance.takeJustMinimized());
    debugPrint('GuideFocus: back on the TV home (tab $_tab, depth '
        '$_focusDepth, full screen $fromFullScreen, '
        'returnToTv $_returnToTv)');
    if (_instantColumns) {

      WidgetsBinding.instance
          .addPostFrameCallback((_) => _instantColumns = false);
    }
    if (_holdGuideLayout) {

      _holdGuideUntil = DateTime.now().add(const Duration(seconds: 6));
      Future<void>.delayed(const Duration(seconds: 6), () {
        if (!mounted || !_holdGuideLayout) return;
        _holdGuideLayout = false;
        if (!_gridFocusHasPrimary()) {
          debugPrint('GuideFocus: guide never took focus, tabs column');
          _landingNode().requestFocus();
          setState(() => _focusDepth = 0);
        }
      });
    }
    if (_startupSportsCovered) {
      _startupSportsCovered = false;
      setState(() => _videoHiddenForSports = false);
    }
    _previewCovered = false;
    _syncPreviewHint(_previewHintWanted);
    if (_pendingUpdate != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowUpdatePrompt();
      });
    }
    if (_returnToTv) {
      _returnToTv = false;

      BackPressSwallow.restOfPress();
      _returnBackGuard?.cancel();
      _returnBackGuard = Timer(const Duration(milliseconds: 700), () {
        _returnBackGuard = null;
      });
      final startOnFavorites = _returnHomeToFavorites;
      _returnHomeToFavorites = false;
      _restoreTvTab(startOnFavorites: startOnFavorites);
      return;
    }
    _scheduleFocusRecovery();
    final isBrowseTab = _isBrowseTab(_tab);

    final prefs = context.read<AppPreferences>();
    if (prefs.isTabHidden(_tab)) {
      _onTabChanged(prefs.fallbackTab);
      return;
    }
    if (!isBrowseTab) {

      final backTo = _returnToGroup;
      if (backTo != null) {
        _returnToGroup = null;
        if (backTo != _selectedGroup) {
          setState(() => _selectedGroup = backTo);
        }
      }

      if (context.read<AppPreferences>().guideViewMode == 'timeline') {
        _focusPlayingInGuide();
      } else {
        _restoreLiveFocus();
      }
      return;
    }

    final openedFrom = _lastOpenedBrowseGroup;
    _lastOpenedBrowseGroup = null;
    if (openedFrom != null) {
      _scrollToBrowseGroup(openedFrom.playlistId, openedFrom.title);
    } else {
      _col0Scope.requestFocus();
    }
  }

  List<Channel> _currentLiveChannels(PlaylistManager playlist) {
    if (_effectiveLiveGroup(playlist) == _catchupGroupSentinel) {
      return _catchupChannels(playlist);
    }
    if (_effectiveLiveGroup(playlist) == _recentGroupSentinel) {
      return playlist.recentLiveChannels();
    }
    if (_effectiveLiveGroup(playlist) != _favoritesGroupSentinel) {
      return playlist.visibleChannels(
          groupTitle: _effectiveLiveGroup(playlist), category: 'tv');
    }
    return playlist.orderedFavoriteLiveChannels(mixPlaylists: _mixFavorites);
  }

  bool get _mixFavorites => context.read<AppPreferences>().mixFavoritePlaylists;

  static List<T> _sortedByName<T>(
          Iterable<T> items, String Function(T) nameOf) =>
      items.toList()
        ..sort((a, b) =>
            nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase()));

  List<Channel> _filteredLiveChannelsForGuide(PlaylistManager playlist) {
    var channels = _currentLiveChannels(playlist);
    final jump = _catchupJump;
    if (jump != null &&
        _guideAnchor != null &&
        _effectiveLiveGroup(playlist) == _catchupGroupSentinel) {
      channels = CatchupDays.reaching(channels, jump.at, jump.now);
    }
    final q = _timelineFilterQuery.trim().toLowerCase();
    if (q.isEmpty) return channels;
    return channels.where((c) => c.name.toLowerCase().contains(q)).toList();
  }

  void _openTimelineFilter() {

    setState(() => _timelineFilterActive = true);
    if (context.read<AppPreferences>().isTelevision) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _timelineKeyboardNodes.first.first.requestFocus();
      });
    }
  }

  void _closeTimelineFilter({bool toGuide = false, bool clearQuery = true}) {
    if (clearQuery) _timelineFilterController.clear();
    setState(() {
      _timelineFilterActive = false;
      if (clearQuery) _timelineFilterQuery = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (toGuide) {
        _timelineGuideKey.currentState?.focusEntry();
      } else {
        _timelineFilterButtonFocusNode.requestFocus();
      }
    });
  }

  String? _effectiveLiveGroup(PlaylistManager playlist) {

    if (_selectedGroup != null &&
        (_selectedGroup != _catchupGroupSentinel || _showCatchupGroup) &&
        (_selectedGroup != _recentGroupSentinel || _showRecentGroup)) {
      return _selectedGroup;
    }
    final groups = _withoutHiddenPlaylists(
        playlist.tvGroups.where((g) => !g.isHidden), 'tv');
    if (groups.isEmpty) return null;
    final playback = context.read<PlaybackService>();

    final playing = playback.liveChannel ??
        playback.pendingResumeChannel ??
        (usesMediaKitTarget ? DesktopMiniPlayer.instance.channel.value : null);
    if (playing != null) {

      if (playlist.favoriteLiveChannels.any((c) => c.id == playing.id)) {
        return _favoritesGroupSentinel;
      }
      final playingGroup = playlist.liveGroupOf(playing);
      if (playlist.isUserGroup(playingGroup) ||
          groups.any((g) => g.title == playingGroup)) {
        return playingGroup;
      }
    }
    return groups.first.title;
  }

  bool _gridFocusHasPrimary() =>
      _timelineGuideKey.currentState?.hasRowFocus ?? false;

  Channel? _playingLive(PlaybackService playback) =>
      playback.liveChannel ??
      (usesMediaKitTarget ? DesktopMiniPlayer.instance.channel.value : null);

  void _focusPlayingInGuide([int tries = 3]) {
    if (!mounted) return;
    final playback = context.read<PlaybackService>();
    final channel = _playingLive(playback);
    if (channel == null) {
      debugPrint('GuideFocus: restore: nothing playing, tabs column');
      _col0Scope.requestFocus();
      return;
    }
    final session = playback.catchup;
    final controller = playback.controller;
    final guide = _timelineGuideKey.currentState;
    final done = guide?.restoreFocusToChannel(channel.id,
            at: session == null || controller == null
                ? null
                : session.playhead(controller.value.position)) ??
        false;
    debugPrint('GuideFocus: restore ${done ? 'row found' : 'no row'}'
        '${guide == null ? ' (no guide)' : ''}, tries left $tries');
    if (done) {

      Future<void>.delayed(const Duration(milliseconds: 450), () {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        final inGuide = _gridFocusHasPrimary();
        debugPrint('GuideFocus: after the animation, '
            '${inGuide ? 'in the guide' : 'elsewhere: again'} '
            '(primary ${FocusManager.instance.primaryFocus?.debugLabel})');
        if (!inGuide) {
          _timelineGuideKey.currentState
              ?.restoreFocusToChannel(channel.id, at: null);
        }
      });
      return;
    }

    final until = _holdGuideUntil;
    if (_holdGuideLayout && until != null && DateTime.now().isBefore(until)) {
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (mounted && _holdGuideLayout) _focusPlayingInGuide(tries);
      });
      return;
    }
    if (tries <= 0) {
      _col0Scope.requestFocus();
      return;
    }
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _focusPlayingInGuide(tries - 1));
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _restoreLiveFocus() async {
    final playback = context.read<PlaybackService>();
    final channel = _playingLive(playback);

    if (channel == null) {
      _col0Scope.requestFocus();
      return;
    }
    final playlist = context.read<PlaylistManager>();
    final channels = _currentLiveChannels(playlist);
    final index = channels.indexWhere((c) => c.id == channel.id);
    if (index < 0) {
      _col0Scope.requestFocus();
      return;
    }

    if (_liveListController.hasClients) {
      final target = (index * _liveRowHeightEstimate)
          .clamp(0, _liveListController.position.maxScrollExtent)
          .toDouble();

      _liveListController.jumpTo(target);
    }
    if (!mounted) return;

    final targetContext = _currentChannelFocusNode.context;
    if (targetContext != null && targetContext.mounted) {
      await Scrollable.ensureVisible(targetContext,
          duration: const Duration(milliseconds: 150));
    }
    if (mounted) _currentChannelFocusNode.requestFocus();
  }

  @override
  bool get takesNumbers =>
      mounted &&
      _tab == 'TV' &&
      _movingChannel == null &&
      _movingGroupKey == null &&
      context.read<AppPreferences>().providerChannelNumbers &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  List<Channel> get numberedList =>
      _currentLiveChannels(context.read<PlaylistManager>());

  @override
  List<Channel> allNumbered() =>
      context.read<PlaylistManager>().visibleChannels(category: 'tv');

  @override
  String? get numberPlaylistId =>
      context.read<PlaybackService>().currentChannel?.playlistId ??
      DesktopMiniPlayer.instance.channel.value?.playlistId;

  @override
  void playNumbered(Channel channel) {

    final shown = numberedList;
    context.read<PlaybackService>().zapList =
        shown.any((c) => c.id == channel.id) ? shown : null;
    unawaited(_selectChannel(channel));
  }

  void _rememberOpenGroup() {
    _returnToGroup =
        _selectedGroup ?? _effectiveLiveGroup(context.read<PlaylistManager>());
  }

  Future<void> _selectChannel(Channel channel) async {
    _rememberOpenGroup();

    if (usesMediaKit) {

      DesktopMiniPlayer.instance.clear();

      context.read<PlaybackService>().zapList =
          _currentLiveChannels(context.read<PlaylistManager>());
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DesktopPlayerScreen(channel: channel)));
      return;
    }
    final playback = context.read<PlaybackService>();

    if (await ExternalPlayer.instance.handOff(channel)) return;
    if (!mounted) return;

    unawaited(playback.play(channel));
    Navigator.of(context).push(PlayerPageRoute(
        instant: true, builder: (_) => PlayerScreen(channel: channel)));
  }

  String? _previewChannelId;
  Future<void>? _previewFuture;

  ({String id, DateTime at})? _catchupPreview;

  Future<void> _previewOrOpenCatchup(Channel channel, DateTime at,
      {bool resume = false}) async {
    if (!channel.hasCatchup) return _previewOrOpenChannel(channel);

    if (usesMediaKitTarget) {

      final mini = DesktopMiniPlayer.instance;
      context.read<PlaybackService>().zapList =
          _currentLiveChannels(context.read<PlaylistManager>());
      final last = _catchupPreview;
      if (last != null &&
          last.id == channel.id &&
          last.at == at &&
          mini.inCatchup &&
          mini.channel.value?.id == channel.id) {
        final session = mini.take();
        if (session == null) return;
        _catchupPreview = null;
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => DesktopPlayerScreen(
                  channel: channel,
                  existingPlayer: session.$1,
                  existingController: session.$2,
                )));
        return;
      }
      _catchupPreview = (id: channel.id, at: at);
      mini.playCatchup(channel, _catchupFrom(channel, at, resume),
          playlists: context.read<PlaylistManager>(),
          epg: context.read<EpgService>(),
          storage: context.read<StorageService>());
      return;
    }
    final playback = context.read<PlaybackService>();
    playback.zapList = _currentLiveChannels(context.read<PlaylistManager>());
    final last = _catchupPreview;
    if (last != null &&
        last.id == channel.id &&
        last.at == at &&
        playback.catchup?.live.id == channel.id) {
      final playing = playback.currentChannel;
      if (playing == null) return;

      if (await ExternalPlayer.instance.handOff(playing)) return;
      if (!mounted) return;
      Navigator.of(context).push(PlayerGlideRoute.open(
          playback, (_) => PlayerScreen(channel: playing)));
      return;
    }
    _catchupPreview = (id: channel.id, at: at);
    await playback.playCatchup(channel, _catchupFrom(channel, at, resume));
  }

  DateTime _catchupFrom(Channel channel, DateTime at, bool resume) {
    if (!resume) return at;
    final reopened = CatchupResume.reopen(channel, at);
    if (reopened.notice case final notice?) TopNotice.show(notice);
    return reopened.at;
  }

  Future<void> _previewOrOpenChannel(Channel channel) async {
    _rememberOpenGroup();
    _catchupPreview = null;

    if (usesMediaKitTarget) {

      context.read<PlaybackService>().zapList =
          _currentLiveChannels(context.read<PlaylistManager>());
      final mini = DesktopMiniPlayer.instance;

      if (mini.channel.value?.id == channel.id && !mini.inCatchup) {
        final session = mini.take();
        if (session == null) return;
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => DesktopPlayerScreen(
                  channel: channel,
                  existingPlayer: session.$1,
                  existingController: session.$2,
                )));
        return;
      }
      mini.play(channel);

      context.read<StorageService>().setLastChannelId(channel.id);
      context.read<PlaybackService>().recordWatched(channel);
      return;
    }
    final playback = context.read<PlaybackService>();

    playback.zapList = _currentLiveChannels(context.read<PlaylistManager>());
    final pending = _previewChannelId == channel.id ? _previewFuture : null;
    if (pending != null || playback.currentChannel?.id == channel.id) {
      if (!mounted) return;
      if (await ExternalPlayer.instance.handOff(channel)) return;
      if (!mounted) return;
      Navigator.of(context).push(PlayerGlideRoute.open(
          playback, (_) => PlayerScreen(channel: channel)));
      return;
    }
    await _startPreview(channel);
  }

  Future<void> _startPreview(Channel channel,
      {bool recordHistory = true}) async {
    final playback = context.read<PlaybackService>();

    final pressed = FocusManager.instance.primaryFocus;
    void refocus() {
      if (playback.currentChannel?.id != channel.id) return;
      playback.removeListener(refocus);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || pressed == null || pressed.hasPrimaryFocus) return;
        final now = FocusManager.instance.primaryFocus;
        if (now != null && now is! FocusScopeNode) return;
        if (_focusNodeBuilt(_currentChannelFocusNode)) {
          _currentChannelFocusNode.requestFocus();
        }
      });
    }

    playback.addListener(refocus);
    final future = playback.play(channel, recordHistory: recordHistory);
    _previewChannelId = channel.id;
    _previewFuture = future;
    try {
      await future;
    } finally {
      playback.removeListener(refocus);
      if (_previewFuture == future) {
        _previewChannelId = null;
        _previewFuture = null;
      }
    }
  }

  static const _focusPreviewDelay = Duration(milliseconds: 180);

  static const _focusPreviewHistoryAfter = Duration(seconds: 10);

  static final _navKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.channelUp,
    LogicalKeyboardKey.channelDown,

    LogicalKeyboardKey.mediaFastForward,
    LogicalKeyboardKey.mediaRewind,
  };
  DateTime _lastKeyAt = DateTime(0);
  DateTime _lastNavKeyAt = DateTime(0);
  Timer? _focusPreviewTimer;
  Timer? _focusPreviewHistory;

  bool _noteKey(KeyEvent event) {
    _traceKey(event);
    if (event is KeyUpEvent) return false;
    final now = DateTime.now();
    _lastKeyAt = now;
    if (_navKeys.contains(event.logicalKey)) _lastNavKeyAt = now;
    return false;
  }

  int _keyTraces = 0;
  static const _keyTraceCap = 400;

  final _keyTraceTimers = <Timer>{};

  static final _traceKeyNames = {
    LogicalKeyboardKey.arrowUp: 'Up',
    LogicalKeyboardKey.arrowDown: 'Down',
    LogicalKeyboardKey.arrowLeft: 'Left',
    LogicalKeyboardKey.arrowRight: 'Right',
    LogicalKeyboardKey.select: 'OK',
    LogicalKeyboardKey.enter: 'OK',
    LogicalKeyboardKey.numpadEnter: 'OK',
    LogicalKeyboardKey.gameButtonA: 'OK',
    LogicalKeyboardKey.goBack: 'Back',
    LogicalKeyboardKey.escape: 'Back',
    LogicalKeyboardKey.browserBack: 'Back',
  };

  void _traceKey(KeyEvent event) {
    if (event is! KeyDownEvent || _keyTraces >= _keyTraceCap) return;
    if (!mounted || _compact || !_isBrowseTab(_tab)) return;
    final name = _traceKeyNames[event.logicalKey];
    if (name == null) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _keyTraces++;
    final before = _focusTag(FocusManager.instance.primaryFocus);
    final state = '$_tab d$_focusDepth${_showWhatsNew ? ' wn' : ''}'
        '${_topPill ? ' pill' : ''}';
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 300), () {
      _keyTraceTimers.remove(timer);
      if (!mounted) return;
      final after = _focusTag(FocusManager.instance.primaryFocus);
      debugPrint('KeyTrace: $name [$state] $before -> '
          '${after == before ? 'same' : after}');
    });
    _keyTraceTimers.add(timer);
  }

  String _focusTag(FocusNode? n) {
    if (n == null) return 'none';
    String name;
    if (identical(n, _moviesWhatsNewPlayFocusNode) ||
        identical(n, _showsWhatsNewPlayFocusNode)) {
      name = 'wnPlay';
    } else if (identical(n, _firstGroupRowFocusNode)) {
      name = 'group0';
    } else if (identical(n, _groupSortFocusNode)) {
      name = 'sort';
    } else if (identical(n, _playlistsRowFocusNode)) {
      name = 'playlists';
    } else if (identical(n, _continueWatchingFirstFocusNode)) {
      name = 'cw0';
    } else if (identical(n, _col0Scope)) {
      name = 'tabsScope';
    } else if (identical(n, _col1Scope)) {
      name = 'groupsScope';
    } else if (identical(n, _col2Scope)) {
      name = 'contentScope';
    } else {
      final tab = _tabFocusNodes.entries
          .where((e) => identical(e.value, n))
          .map((e) => e.key)
          .firstOrNull;
      if (tab != null) {
        name = 'tab:$tab';
      } else {
        final up = n.ancestors;
        name = up.contains(_col0Scope)
            ? 'tabs'
            : up.contains(_col1Scope)
                ? 'groups'
                : up.contains(_col2Scope)
                    ? 'content'
                    : n is FocusScopeNode
                        ? 'scope'
                        : 'other';
      }
    }
    if (!_focusNodeBuilt(n)) return '$name(unbuilt)';
    try {
      final r = n.rect;
      return '$name@${r.left.round()},${r.top.round()}';
    } catch (_) {
      return name;
    }
  }

  void _scheduleFocusPreview(Channel channel, bool Function() highlighted) {
    _focusPreviewTimer?.cancel();
    _focusPreviewTimer = null;
    if (!mounted || !context.read<AppPreferences>().guideFocusPreview) return;
    final armedAt = DateTime.now();
    if (armedAt.difference(_lastNavKeyAt) > const Duration(milliseconds: 500)) {
      return;
    }
    _focusPreviewTimer = Timer(_focusPreviewDelay, () {
      _focusPreviewTimer = null;

      if (_lastKeyAt.isAfter(armedAt)) return;
      if (!mounted || !highlighted()) return;
      unawaited(_focusPreview(channel));
    });
  }

  Future<void> _focusPreview(Channel channel) async {
    if (_movingChannel != null) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    if (!context.read<AppPreferences>().guideFocusPreview) return;
    final playlist = context.read<PlaylistManager>();

    final inHistory = _effectiveLiveGroup(playlist) == _recentGroupSentinel;
    if (usesMediaKitTarget) {
      final mini = DesktopMiniPlayer.instance;
      if (mini.channel.value?.id == channel.id) return;
      _catchupPreview = null;
      mini.play(channel);
      context.read<StorageService>().setLastChannelId(channel.id);
      if (!inHistory) {
        _recordAfterWatching(channel,
            () => DesktopMiniPlayer.instance.channel.value?.id == channel.id);
      }
      return;
    }
    final playback = context.read<PlaybackService>();
    if (playback.liveChannel?.id == channel.id ||
        _previewChannelId == channel.id) {
      return;
    }

    if (RecordingService.instance.conflictFor(channel, playlist.profiles) !=
        null) {
      return;
    }
    _catchupPreview = null;
    playback.zapList = _currentLiveChannels(playlist);
    if (!inHistory) {
      _recordAfterWatching(
          channel, () => playback.currentChannel?.id == channel.id);
    }
    await _startPreview(channel, recordHistory: false);
  }

  void _recordAfterWatching(Channel channel, bool Function() stillPlaying) {
    _focusPreviewHistory?.cancel();
    _focusPreviewHistory = Timer(_focusPreviewHistoryAfter, () {
      _focusPreviewHistory = null;
      if (mounted && stillPlaying()) {
        context.read<PlaybackService>().recordWatched(channel);
      }
    });
  }

  void _handleTimelineLeft() {

    if (_catchupDayFocusNode.hasFocus) {
      _timelineFilterButtonFocusNode.requestFocus();
      return;
    }

    if (_leftHoldTimer != null) {
      _endLeftPress(hold: true, why: 'repeat');
      return;
    }
    final guide = _timelineGuideKey.currentState;

    if (guide != null &&
        !_timelineFilterButtonFocusNode.hasFocus &&
        guide.focusOnNow) {
      _startLeftPress();
      return;
    }
    final moved = guide?.moveHorizontal(-1) ?? false;
    if (!moved) _handleBrowseLeft();
  }

  static const _leftHoldAfter = Duration(milliseconds: 350);
  Timer? _leftHoldTimer;
  bool Function(KeyEvent)? _leftReleaseHandler;
  DateTime? _leftPressAt;

  void _startLeftPress() {
    _leftPressAt = DateTime.now();
    _leftHoldTimer =
        Timer(_leftHoldAfter, () => _endLeftPress(hold: true, why: 'timer'));
    bool onKey(KeyEvent event) {
      if (event is KeyUpEvent &&
          event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        _endLeftPress(hold: false, why: 'key up');
      }
      return false;
    }

    _leftReleaseHandler = onKey;
    HardwareKeyboard.instance.addHandler(onKey);
  }

  void _endLeftPress({required bool hold, required String why}) {
    final timer = _leftHoldTimer;
    if (timer == null) return;
    timer.cancel();
    _leftHoldTimer = null;
    final at = _leftPressAt;

    debugPrint('TimelineLeft: ${hold ? 'hold' : 'tap'} ($why after '
        '${at == null ? '?' : DateTime.now().difference(at).inMilliseconds} ms)');
    final handler = _leftReleaseHandler;
    _leftReleaseHandler = null;

    if (handler != null) {
      scheduleMicrotask(() => HardwareKeyboard.instance.removeHandler(handler));
    }
    if (!mounted) return;
    if (hold) {
      final moved = _timelineGuideKey.currentState?.moveHorizontal(-1) ?? false;
      if (!moved) _handleBrowseLeft();
    } else {
      _disarmLeftEdge();
      _moveColumnFocus(-1, 2);
    }
  }

  void _handleTimelineRight() {
    if (_catchupDayFocusNode.hasFocus) return;
    if (_timelineFilterButtonFocusNode.hasFocus &&
        (_catchupDayFocusNode.context?.mounted ?? false)) {
      _catchupDayFocusNode.requestFocus();
      return;
    }
    _timelineGuideKey.currentState?.moveHorizontal(1);
  }

  Future<void> _goFullscreenIfPlaying() async {
    final channel = context.read<PlaybackService>().currentChannel;
    if (channel == null) return;
    await _openPreviewFullScreen(channel);
  }

  Future<void> _openPreviewFullScreen(Channel channel) async {
    if (await ExternalPlayer.instance.handOff(channel)) return;
    if (!mounted) return;
    unawaited(Navigator.of(context).push(PlayerGlideRoute.open(
        context.read<PlaybackService>(),
        (_) => PlayerScreen(channel: channel))));
  }

  ({String playlistId, String title})? _lastOpenedBrowseGroup;

  void _openMovie(Channel channel,
      {String? groupPlaylistId, String? groupTitle}) {
    _lastOpenedBrowseGroup = (groupPlaylistId != null && groupTitle != null)
        ? (playlistId: groupPlaylistId, title: groupTitle)
        : null;
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => MovieDetailScreen(channel: channel)));
  }

  void _openSeries(XtreamSeries series,
      {String? groupPlaylistId, String? groupTitle}) {
    _lastOpenedBrowseGroup = (groupPlaylistId != null && groupTitle != null)
        ? (playlistId: groupPlaylistId, title: groupTitle)
        : null;
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => SeriesDetailScreen(series: series)));
  }

  Future<void> _openSettings() async {
    final unlocked =
        await context.read<ViewerProfileService>().requireUnlock(context);
    if (!unlocked || !mounted) return;
    await _pushOverLiveVideo(
        MaterialPageRoute(builder: (_) => const SettingsMenuScreen()));
  }

  Future<void> _openSports() {
    if (context.read<AppPreferences>().sportsTabHidden) return Future.value();
    if (context.read<AppPreferences>().sportsMode) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      return Future.value();
    }
    _returnToTv = true;
    return _pushOverLiveVideo(
        MaterialPageRoute(builder: (_) => const SportsScreen()));
  }

  Future<void> _pushOverLiveVideo(Route<void> route) async {
    final hideVideo =
        !usesMediaKit && context.read<AppPreferences>().hideVideoOnSports;
    if (hideVideo) setState(() => _videoHiddenForSports = true);

    await Navigator.of(context).push(route);
    if (mounted && hideVideo) setState(() => _videoHiddenForSports = false);
  }

  bool _videoHiddenForSports = false;

  bool get _topPill => !_compact && context.read<AppPreferences>().topPill;

  int _pillReturnDepth = 1;

  void _focusPill() {
    if (_focusDepth > 0) _pillReturnDepth = _focusDepth;

    final node = _landingNode();
    if (_focusNodeBuilt(node)) {
      node.requestFocus();
      return;
    }
    _col0Scope.requestFocus();
  }

  void _leavePillDown() => _moveColumnFocus(_pillReturnDepth.clamp(1, 2), 2);

  void _serverDvrChanged() {
    debugPrint('TuliproxRec: pill Recordings '
        '${_serverRecordingsShown ? 'shown' : 'hidden'}');
    if (mounted && _topPill) setState(() {});
  }

  static bool get _serverRecordingsShown =>
      Tuliprox.instance.serverDvr.value ||
      DispatcharrDvr.instance.serverDvr.value ||
      RecordingService.instance.networkFolderSet.value;

  void _upOrPill() {
    final node = FocusManager.instance.primaryFocus;
    if (node != null && node.focusInDirection(TraversalDirection.up)) return;
    _focusPill();
  }

  void _leaveHomeThen(BuildContext home, VoidCallback action) {
    final route = ModalRoute.of(home);
    if (route == null) {
      action();
      return;
    }
    unawaited(route.popped.then((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) action();
      });
    }));
    unawaited(Navigator.of(home).maybePop());
  }

  List<TvPillItem> _pillItems({BuildContext? home}) {
    final onHome = home != null;
    return [
      for (final (id, spec) in _shownTabs())
        TvPillItem(
          id: id,
          icon: spec.icon,
          label: spec.label,
          selected: !onHome && _destOnScreen(id),
          focusNode: onHome ? null : _destNode(id),
          onTap: (_) => _movingTab != null
              ? _endTabMove()
              : _openDest(id, home: home),
          onHold: onHome ? null : (_) => unawaited(_mainTabMenu(id)),
          onMoveStep: !onHome && _movingTab == id ? _moveTab : null,
        ),
      TvPillItem(
          id: 'more',
          icon: Icons.more_horiz,
          label: tr('More'),
          focusNode: onHome ? null : _tabFocusNode(_moreNodeKey),
          onTap: (slot) => _movingTab != null
              ? _endTabMove()
              : _openPillMore(slot, home: home)),
    ];
  }

  ({IconData icon, String label})? _destSpec(String id) {
    final prefs = context.read<AppPreferences>();
    return switch (id) {
      'Home' => prefs.homeHidden
          ? null
          : (icon: Icons.home_outlined, label: tr('Home')),
      'search' => (icon: Icons.search, label: tr('Search')),
      'multiview' => prefs.hideMultiview
          ? null
          : (icon: Icons.grid_view, label: tr('Multiview')),
      'sports' => prefs.sportsTabHidden
          ? null
          : (icon: Icons.sports_hockey, label: AppConstants.sportsTabName),
      'TV' => prefs.isTabHidden('TV')
          ? null
          : (icon: _tabIcons['TV']!, label: _tabLabel('TV')),
      'ondemand' => prefs.onDemandTabs.isEmpty
          ? null
          : (icon: Icons.video_library_outlined, label: tr('On Demand')),
      'hub' => prefs.hideArchive
          ? null
          : (icon: Icons.local_movies_outlined, label: tr('Media Hub')),
      'music' => prefs.musicTabHidden
          ? null
          : (icon: Icons.graphic_eq, label: 'V-Musik'),
      'recordings' => prefs.hideRecordings
          ? null
          : RecordingService.downloadsSupported
              ? (
                  icon: RecordingService.supported
                      ? Icons.fiber_smart_record_outlined
                      : Icons.download_outlined,
                  label: RecordingService.supported
                      ? tr('Recordings')
                      : tr('Downloads')
                )

              : RecordingService.serverRecordingsOnly &&
                      _serverRecordingsShown
                  ? (
                      icon: Icons.fiber_smart_record_outlined,
                      label: tr('Recordings')
                    )
                  : null,
      _ => null,
    };
  }

  List<(String, ({IconData icon, String label}))> _shownTabs() => [
        for (final id in _movingOrder ?? context.read<AppPreferences>().tabOrder)
          if (_destSpec(id) case final spec?) (id, spec)
      ];

  List<(String, ({IconData icon, String label}))> _shownMoreTabs() => [
        for (final id in context.read<AppPreferences>().moreTabs)
          if (_destSpec(id) case final spec?) (id, spec)
      ];

  FocusNode _destNode(String id) => switch (id) {
        'Home' || 'TV' => _tabFocusNode(id),
        'ondemand' => _onDemandNode(_onDemandTabs),
        _ => _tabFocusNode('#$id'),
      };

  bool _destOnScreen(String id) => switch (id) {
        'TV' => _tab == 'TV',
        'ondemand' => _isOnDemandTab(_tab),
        _ => false,
      };

  void _openDest(String id, {BuildContext? home}) {
    void go(VoidCallback action) => _pillGo(home, action);
    void openTab(String tab) {
      _onTabChanged(tab);
      _focusWhenBuilt(_landingNode(tab), 2);
    }

    switch (id) {
      case 'Home':
        if (home == null) _openHome();
      case 'search':
        go(_openSearch);
      case 'multiview':
        go(_openMultiview);
      case 'sports':
        go(_openSports);
      case 'TV':
        go(() => openTab('TV'));
      case 'ondemand':

        go(_openOnDemand);
      case 'hub':
        go(_openMediaHub);
      case 'music':
        go(_openMusic);
      case 'recordings':
        go(() => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const RecordingsScreen())));
    }
  }

  String? _movingTab;
  List<String>? _movingOrder;

  Future<void> _mainTabMenu(String id) async {
    final prefs = context.read<AppPreferences>();
    final shown = _shownTabs().length;
    final options = <(String, IconData, String)>[
      if (shown >= 2) ('move', Icons.swap_horiz, tr('Move')),

      if (shown > 2) ('more', Icons.more_horiz, tr('Move to More')),
      if (id == 'ondemand' && prefs.onDemandTabs.length > 1)
        ('default', Icons.star_outline, tr('Open by default…')),
      if (!prefs.tabLayoutIsDefault)
        ('reset', Icons.restart_alt, tr('Reset tab order')),
    ];
    if (options.isEmpty) return;
    final picked = await _tabMenu(_destSpec(id)?.label ?? '', options);
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'move':
        _startTabMove(id);
      case 'more':
        _moveToMore(id);
      case 'default':
        await _pickOnDemandDefault();
      case 'reset':
        _resetTabs();
    }
  }

  Future<void> _moreTabMenu(String id, BuildContext? home) async {
    final prefs = context.read<AppPreferences>();
    final options = <(String, IconData, String)>[
      ('tabs', Icons.view_week_outlined, tr('Move to tabs')),
      if (id == 'ondemand' && prefs.onDemandTabs.length > 1)
        ('default', Icons.star_outline, tr('Open by default…')),
      if (!prefs.tabLayoutIsDefault)
        ('reset', Icons.restart_alt, tr('Reset tab order')),
    ];
    final picked = await _tabMenu(_destSpec(id)?.label ?? '', options);
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'tabs':

        prefs.setTabLayout([...prefs.tabOrder, id],
            [for (final m in prefs.moreTabs) if (m != id) m]);
        if (home == null) _focusWhenBuilt(_destNode(id), 3);
      case 'default':
        await _pickOnDemandDefault();
      case 'reset':
        _resetTabs();
    }
  }

  Future<String?> _tabMenu(
          String title, List<(String, IconData, String)> options) =>
      showGlassMenu<String>(
        context: context,
        builder: (dialogContext) => SwallowHeldActivate(
          child: GlassMenuDialog(
            maxWidth: 320,
            title: Text(title),
            children: [
              for (final (i, (value, icon, label)) in options.indexed)
                TvDialogOption(
                  autofocus: i == 0,
                  onPressed: () => Navigator.of(dialogContext).pop(value),
                  child: Row(children: [
                    Icon(icon, size: 18),
                    const SizedBox(width: 12),
                    Expanded(child: Text(label)),
                  ]),
                ),
            ],
          ),
        ),
      );

  void _startTabMove(String id) {
    setState(() {
      _movingTab = id;
      _movingOrder = [...context.read<AppPreferences>().tabOrder];
    });
    _focusWhenBuilt(_destNode(id), 2);
  }

  void _moveTab(int delta) {
    final id = _movingTab;
    final order = _movingOrder;
    if (id == null || order == null) return;
    final shown = [for (final (t, _) in _shownTabs()) t];
    final at = shown.indexOf(id) + delta;
    if (at < 0 || at >= shown.length) return;
    final next = [...order];
    final a = next.indexOf(id), b = next.indexOf(shown[at]);
    next[a] = shown[at];
    next[b] = id;
    setState(() => _movingOrder = next);

    _focusWhenBuilt(_destNode(id), 2);
  }

  void _watchTabMove() {
    if (_movingTab == null || !mounted) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null ||
        primary is FocusScopeNode ||
        primary.ancestors.contains(_col0Scope) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _endTabMove(refocus: false);
  }

  void _endTabMove({bool refocus = true}) {
    final id = _movingTab;
    final order = _movingOrder;
    if (id == null || order == null) return;
    final prefs = context.read<AppPreferences>();
    setState(() {
      _movingTab = null;
      _movingOrder = null;
    });
    prefs.setTabLayout(order, prefs.moreTabs);
    if (refocus) _focusWhenBuilt(_destNode(id), 2);
  }

  void _moveToMore(String id) {
    final prefs = context.read<AppPreferences>();
    final shown = [for (final (t, _) in _shownTabs()) t];
    final at = shown.indexOf(id);
    final neighbour = at + 1 < shown.length
        ? shown[at + 1]
        : (at > 0 ? shown[at - 1] : null);
    prefs.setTabLayout([for (final t in prefs.tabOrder) if (t != id) t],
        [...prefs.moreTabs, id]);
    if (neighbour != null) _focusWhenBuilt(_destNode(neighbour), 3);
  }

  void _resetTabs() {
    context.read<AppPreferences>().resetTabLayout();
    _focusWhenBuilt(_landingNode(), 3);
  }

  void _pillGo(BuildContext? home, VoidCallback action) {
    if (home == null) {
      action();
    } else {
      _leaveHomeThen(home, action);
    }
  }

  List<RollDownMenuItem<String>> _pillMoreItems({required bool onHome}) {
    return [
      RollDownMenuItem(
          value: 'settings', icon: Icons.settings, label: tr('Settings')),

      for (final (id, spec) in _shownMoreTabs())
        RollDownMenuItem(
            value: 'tab:$id',
            icon: spec.icon,
            label: spec.label,
            holdValue: onHome ? null : 'hold:$id'),
      RollDownMenuItem(
          value: 'update',
          icon: Icons.playlist_add_check,
          label: tr('Update Content')),
      if (!onHome && _tab == 'TV')
        RollDownMenuItem(
            value: 'sort', icon: Icons.filter_list, label: tr('Sort groups')),
      if (isDesktop) ...[
        RollDownMenuItem(
            value: 'minimize', icon: Icons.remove, label: tr('Minimize')),
        RollDownMenuItem(
            value: 'windowed',
            icon: DesktopWindow.windowed.value
                ? Icons.fullscreen
                : Icons.fullscreen_exit,
            label: DesktopWindow.windowed.value
                ? tr('Full screen')
                : tr('Windowed')),
      ],
      if (!Platform.isIOS)
        RollDownMenuItem(
            value: 'exit',
            icon: Icons.power_settings_new,
            label: tr('Exit {appName}', {'appName': AppConstants.appName})),
    ];
  }

  Future<void> _openPillMore(BuildContext slot, {BuildContext? home}) async {

    final anchor = rollDownAnchorOf(slot);
    final pick = await showRollDownMenu<String>(slot,
        anchor: anchor,
        title: tr('More'),
        items: _pillMoreItems(onHome: home != null));
    if (!mounted || pick == null) return;

    if (home != null && !home.mounted) return;
    if (pick.startsWith('tab:')) {
      _openDest(pick.substring(4), home: home);
      return;
    }
    if (pick.startsWith('hold:')) {
      unawaited(_moreTabMenu(pick.substring(5), home));
      return;
    }
    switch (pick) {
      case 'settings':
        _pillGo(home, _openSettings);
      case 'update':
        _pillGo(home, () => _refreshPlaylist(context));
      case 'sort':
        unawaited(_showLiveGroupSort());
      case 'minimize':
        unawaited(_minimizeWindow());
      case 'windowed':
        unawaited(DesktopWindow.setWindowed(!DesktopWindow.windowed.value));
      case 'exit':
        _fullExit();
    }
  }

  Widget _pillBar(AppPreferences prefs) {
    final folded = prefs.topPillSlides && _focusDepth > 0;
    return ClipRect(
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        heightFactor: folded ? 0 : 1,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              _fullVideo ? 16 : 0, 0, _fullVideo ? 16 : 0, 8),
          child: Center(
            child: TimedSubtree('tabs',
                child: TvTopPill(
                  items: _pillItems(),
                  scope: _col0Scope,
                  subItems: _onDemandSubItems(),
                  subAnchorId: 'ondemand',
                  controller: _pillController,
                  slotWidth: _compactUi ? 64 : (_largeUi ? 84 : 72),
                  trailing: PillBarStatus(showClock: prefs.showClock),
                  onDown: _leavePillDown,
                  onFocusChange: (has) {
                    if (has) _onColumnFocus(0);
                  },
                )),
          ),
        ),
      ),
    );
  }

  void _openHome() {
    if (_tab == 'Home') {
      setState(() => _phonePage = 1);
      _col1Scope.requestFocus();
      return;
    }

    if (_compact) {
      _onTabChanged('Home');
      return;
    }
    _returnToTv = true;
    _returnHomeToFavorites = true;

    final route = MaterialPageRoute<void>(builder: (_) => const HomeScreen());
    if (HomeScreen.showsMiniPlayer(context)) {
      unawaited(_pushOverLiveVideo(route));
      return;
    }
    _parkLiveChannel(resumeOnReturn: true);
    Navigator.of(context).push(route);
  }

  TopPillSpec? _homePill() => mounted && _topPill
      ? TopPillSpec(
          items: (home) => mounted ? _pillItems(home: home) : const [],
          slides: context.read<AppPreferences>().topPillSlides,
          trailing: PillBarStatus(
              showClock: context.read<AppPreferences>().showClock))
      : null;

  Future<void> _openSearch() => _pushOverLiveVideo(
      MaterialPageRoute(builder: (_) => SearchScreen(initialScope: _tab)));

  Future<void> _refreshPlaylist(BuildContext context) async {
    final playlist = context.read<PlaylistManager>();
    if (playlist.profiles.isEmpty) return;

    if (playlist.profiles.any((p) => p.enabled && p.isXtream)) {

      final didSync = await confirmAndRunFullCatalogSync(context, playlist,
          beforeRun: _parkLiveChannel);
      if (didSync && mounted) _showUpdateToast();
    }

    final m3uProfiles =
        playlist.profiles.where((p) => p.enabled && !p.isXtream).toList();
    if (m3uProfiles.isEmpty || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Update content now?')),
        content:
            Text(tr('Re-checks your M3U playlist URL(s) for new content.')),
        actions: [
          ModeButton(
              label: tr('Cancel'),
              selected: false,
              onTap: () => Navigator.of(context).pop(false)),
          ModeButton(
              label: tr('Update'),
              selected: false,
              onTap: () => Navigator.of(context).pop(true)),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final epg = guideServiceOf(context);

    await _parkLiveChannel();
    if (!context.mounted) return;

    await runBehindProgressPage(
      Navigator.of(context),
      () async {
        for (final profile in m3uProfiles) {
          await playlist.loadPlaylist(profile.id);
        }
      }(),
      (_) => PopScope(
        canPop: false,
        child: Scaffold(
            backgroundColor: Colors.black,
            body: CatalogSyncBody(playlist: playlist)),
      ),
    );
    refreshGuideAfterContentUpdate(epg);
  }

  void _fullExit() => unawaited(AppExit.full());

  bool _exitPromptOpen = false;

  Future<void> _confirmExit() async {
    if (_exitPromptOpen || (_returnBackGuard?.isActive ?? false)) return;
    if (ProfileGate.backToSelector()) return;
    _exitPromptOpen = true;
    try {
      await AppExit.back(() async {
        final exit = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title:
                Text(tr('Exit {appName}?', {'appName': AppConstants.appName})),
            content: Text(tr('Are you sure you want to exit {appName}?',
                {'appName': AppConstants.appName})),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(tr('Exit')),
              ),
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(tr('Stay')),
              ),
            ],
          ),
        );
        return exit == true && mounted;
      });
    } finally {
      _exitPromptOpen = false;
    }
  }

  Future<void> _showHistoryPopup() async {
    final channels =
        context.read<PlaybackService>().recentLiveChannels(limit: 10);
    final picked = await showGlassMenu<Channel>(
      context: context,
      builder: (dialogContext) => GlassMenuDialog(
        title: Text(tr('History')),
        children: [
          if (channels.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Text(tr('No channels watched yet.'),
                  style: const TextStyle(color: Colors.white70)),
            ),
          for (final c in channels)
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(dialogContext).pop(c),
              child: Row(
                children: [
                  const Icon(Icons.tv, size: 18, color: Colors.white54),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(c.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await _selectChannel(picked);
  }

  Future<void> _confirmClearChannelHistory() async {
    final ok = await showGlassMenu<bool>(
      context: context,

      builder: (dialogContext) => SwallowHeldActivate(
          child: GlassMenuDialog(
        title: Text(tr('Delete watched history?')),
        content: Text(tr('Removes the History list of live channels.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Delete')),
          ),
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel')),
          ),
        ],
      )),
    );
    if (ok != true || !mounted) return;
    await context.read<PlaybackService>().clearRecentlyPlayed(live: true);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Watched history deleted.'))));
  }

  Future<void> _confirmClearFavorites() async {
    final tab = _tab;
    final ok = await showGlassMenu<bool>(
      context: context,

      builder: (dialogContext) => SwallowHeldActivate(
          child: GlassMenuDialog(
        title: Text(tr('Clear favourites?')),
        content: Text(tr(
            'Removes every starred item and favourite group from this tab\'s Favourites.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Clear')),
          ),
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel')),
          ),
        ],
      )),
    );
    if (ok != true || !mounted) return;
    final playlist = context.read<PlaylistManager>();
    final groups = switch (tab) {
      'Movies' => playlist.vodGroups,
      'TV Shows' => playlist.seriesGroups,
      _ => playlist.tvGroups,
    }
        .where((g) => playlist.isGroupFavorited(g.playlistId, g.title))
        .map((g) => (playlistId: g.playlistId, title: g.title))
        .toList();
    await playlist.clearFavorites(tab, groups);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Favourites cleared.'))));
  }

  Future<void> _minimizeWindow() async {
    await windowManager.setFullScreen(false);
    await windowManager.minimize();
  }

  void _showUpdateToast() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(tr('Content updated')),
          duration: const Duration(seconds: 2)),
    );
  }

  Widget? _lastBuilt;

  PlaylistManager? _playlistListened;
  int? _liveViewSeen;

  void _listenPlaylist() {
    final p = context.read<PlaylistManager>();
    if (identical(p, _playlistListened)) return;
    _playlistListened?.removeListener(_onPlaylistChanged);
    _playlistListened = p..addListener(_onPlaylistChanged);
    _liveViewSeen = null;
  }

  void _onPlaylistChanged() {
    if (!mounted) return;
    final p = _playlistListened;
    if (p != null && _tab == 'TV') {
      final seen = p.liveViewSignature();
      if (seen == _liveViewSeen) return;
      _liveViewSeen = seen;
    } else {
      _liveViewSeen = null;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _listenPlaylist();
    final hidden = !TickerMode.valuesOf(context).enabled;
    final last = _lastBuilt;
    if (hidden && last != null) return last;
    final sw = Stopwatch()..start();
    final built = TimedSubtree('home',
        child: PerfDiagnostics.timedSync('homeBuild', () => _build(context)));
    PerfDiagnostics.part('homeMake', sw.elapsedMicroseconds);
    _lastBuilt = built;
    if (isAppleTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reportAppleTvRoot());
    }
    return built;
  }

  bool _lastOnSubPill = false;

  void _appleTvFocusMoved() {
    if (!mounted) return;
    final onSub = _onSubPill;
    if (onSub == _lastOnSubPill) return;
    _lastOnSubPill = onSub;
    _reportAppleTvRoot();
  }

  void _reportAppleTvRoot() {
    if (!mounted) return;
    AppleTvMenu.setAtRoot(ModalRoute.of(context)?.isCurrent == true &&
        TickerMode.valuesOf(context).enabled &&
        !_compact &&
        _focusDepth == 0 &&

        !_onSubPill &&
        _movingChannel == null &&
        _movingGroupKey == null &&

        _movingTab == null &&
        !(context.read<AppPreferences>().sportsMode &&
            Navigator.of(context).canPop()) &&
        !ProfileGate.wouldReturnToSelector &&

        !AppExit.askFirst());
  }

  Widget _build(BuildContext context) {
    PerfDiagnostics.homeBuilds++;

    final playlist = context.read<PlaylistManager>();
    final epg = context.watch<EpgService>();
    final prefs = context.watch<AppPreferences>();
    final screen = MediaQuery.sizeOf(context);
    _compact = screen.width < 600 && screen.height > screen.width;
    _frostedPill = _compact && FrostedTabBar.on(prefs);
    _shortScreen = _isShortPhoneScreen(context);

    _wideBrowseCards = prefs.wideCards && !_compact;
    _compactUi = prefs.compactUi;
    _largeUi = prefs.largeUi;
    _logosOnly = prefs.guideLogosOnly;
    _columnLineColor =
        columnLineColorOf(prefs.columnLines, Theme.of(context).colorScheme);

    if (!_compact) _phonePage = 2;
    if (_tab == 'Home' && _phonePage == 2) _phonePage = 1;

    final darkScheme = buildPaletteColorScheme(prefs.palette, Brightness.dark);

    final isBrowseTab = _isBrowseTab(_tab);

    final showTimelineGuide = _tab == 'TV' && prefs.guideViewMode == 'timeline';
    final groupsHeld = _groupsHeldOpen;
    final playbackState = context.watch<PlaybackService>();
    final playing = playbackState.currentChannel;

    final liveChannel =
        playing != null && (playing.isLive || playbackState.catchup != null)
            ? playing
            : null;

    if (!_compact) _syncPreviewHint(false);
    _fullVideo = _tab == 'TV' &&
        showTimelineGuide &&
        prefs.guideFullVideo &&
        !_compact &&

        !isDesktopTarget;
    if (_showWhatsNew && prefs.hideWhatsNew) _showWhatsNew = false;
    _fullArt = isBrowseTab && _showWhatsNew && !_compact;

    return Theme(
      data: RefinedFinish.apply(
          ThemeData(colorScheme: darkScheme, useMaterial3: true),
          prefs.refinedFinish,
          quiet: prefs.quietFocus),

      child: PopScope(

        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBack();
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [

              const Positioned.fill(
                  child: RepaintBoundary(child: SettingsGradientBackground())),
              if (_fullVideo)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black,

                    child: _buildTimelinePreviewBox(liveChannel, badges: false),
                  ),
                ),
              if (_fullArt)
                Positioned.fill(
                  child: ValueListenableBuilder<_WhatsNewArt?>(
                    valueListenable: _whatsNewArt,
                    builder: (context, art, _) => _WhatsNewBackdrop(art: art),
                  ),
                ),
              SafeArea(

                bottom: !_frostedPill,
                minimum: _frostedPill
                    ? _safeMinimum.copyWith(bottom: 0)
                    : _safeMinimum,
                child: Column(
                  children: [
                    _withGroupSort(
                      showSort: !_compact &&
                          !_topPill &&
                          !isBrowseTab &&
                          _tab != 'Home' &&
                          _focusDepth <= 1 &&
                          !(playlist.error != null &&
                              playlist.channels.isEmpty),

                      topBar: _topPill
                          ? _pillBar(prefs)
                          : Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: _fullVideo ? 16 : 0),
                              child: _TvTopBar(
                                  dense: _shortScreen || _compactUi,

                                  onBack: !_compact &&
                                          !prefs.isTelevision &&
                                          _focusDepth > 0
                                      ? _handleBack
                                      : null,
                                  showClock: prefs.showClock),
                            ),
                    ),
                    const CatalogWarmupBanner(),
                    Expanded(
                      child: (playlist.error != null &&
                              playlist.channels.isEmpty)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (playlist.error != null)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 16),
                                        child: Text(playlist.error!,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .error)),
                                      ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        OutlinedButton(
                                          onPressed: _retrying
                                              ? null
                                              : () async {
                                                  setState(
                                                      () => _retrying = true);
                                                  await playlist
                                                      .retryFailedConnections();
                                                  if (mounted) {
                                                    setState(() =>
                                                        _retrying = false);
                                                  }
                                                },
                                          child: _retrying
                                              ? const SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2))
                                              : Text(tr('Retry')),
                                        ),
                                        const SizedBox(width: 12),
                                        FilledButton(
                                            onPressed: _openSettings,
                                            child: Text(tr('Open Settings'))),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : CallbackShortcuts(

                              bindings: !isBrowseTab &&
                                      _focusDepth == 2 &&
                                      _movingChannel != null
                                  ? _movingChannelBindings
                                  : isBrowseTab
                                      ? switch (_focusDepth) {
                                          0 =>
                                            <ShortcutActivator, VoidCallback>{
                                              const SingleActivator(
                                                  LogicalKeyboardKey
                                                      .arrowRight): () =>
                                                  _moveColumnFocus(1, 2),
                                            },
                                          1 =>
                                            <ShortcutActivator, VoidCallback>{

                                              const SingleActivator(
                                                  LogicalKeyboardKey
                                                      .arrowLeft): () {
                                                if (!_topPill) {
                                                  _moveColumnFocus(-1, 2);
                                                }
                                              },
                                              const SingleActivator(
                                                      LogicalKeyboardKey
                                                          .arrowRight):
                                                  _enterBrowseColumn,
                                              if (_topPill)
                                                const SingleActivator(
                                                    LogicalKeyboardKey
                                                        .arrowUp): _upOrPill,
                                              ..._rowJumpBindings(),
                                            },
                                          _ =>
                                            <ShortcutActivator, VoidCallback>{
                                              const SingleActivator(
                                                      LogicalKeyboardKey
                                                          .arrowLeft):
                                                  _handleBrowseLeft,

                                              const SingleActivator(
                                                  LogicalKeyboardKey
                                                      .arrowDown): () =>
                                                  _moveBrowseRowFocus(1),
                                              const SingleActivator(
                                                  LogicalKeyboardKey
                                                      .arrowUp): () =>
                                                  _moveBrowseRowFocus(-1),
                                            },
                                        }
                                      : <ShortcutActivator, VoidCallback>{

                                          const SingleActivator(
                                                  LogicalKeyboardKey.arrowLeft):
                                              (_focusDepth == 2 &&
                                                      showTimelineGuide)
                                                  ? _handleTimelineLeft
                                                  : () {

                                                      if (!_topPill ||
                                                          _focusDepth > 1) {
                                                        _moveColumnFocus(-1, 2);
                                                      }
                                                    },

                                          const SingleActivator(
                                              LogicalKeyboardKey
                                                  .arrowRight): (_focusDepth ==
                                                      2 &&
                                                  showTimelineGuide)
                                              ? _handleTimelineRight
                                              : _focusDepth == 2
                                                  ? _goFullscreenIfPlaying
                                                  : () =>
                                                      _moveColumnFocus(1, 2),

                                          if (_focusDepth == 2 &&
                                              showTimelineGuide) ...{

                                            const SingleActivator(
                                                LogicalKeyboardKey
                                                    .arrowDown): () =>
                                                (_timelineFilterButtonFocusNode
                                                            .hasFocus ||
                                                        _catchupDayFocusNode
                                                            .hasFocus ||
                                                        _timelineFilterFieldFocusNode
                                                            .hasFocus ||
                                                        _timelineKeyboardScope
                                                            .hasFocus)
                                                    ? _timelineGuideKey
                                                        .currentState
                                                        ?.focusEntry()
                                                    : _timelineGuideKey
                                                        .currentState
                                                        ?.moveVertical(1),
                                            const SingleActivator(
                                                    LogicalKeyboardKey.arrowUp):
                                                () {

                                              if (_topPill &&
                                                  (_timelineFilterButtonFocusNode
                                                          .hasFocus ||
                                                      _catchupDayFocusNode
                                                          .hasFocus)) {
                                                _focusPill();
                                                return;
                                              }
                                              _timelineGuideKey.currentState
                                                  ?.moveVertical(-1);
                                            },
                                          },

                                          if (_topPill &&
                                              (_focusDepth == 1 ||
                                                  (_focusDepth == 2 &&
                                                      !showTimelineGuide)))
                                            const SingleActivator(
                                                    LogicalKeyboardKey.arrowUp):
                                                _upOrPill,

                                          if (_focusDepth > 0)
                                            ..._rowJumpBindings(
                                                timeline: _focusDepth == 2 &&
                                                    showTimelineGuide),
                                        },
                              child: _compact
                                  ? _buildPhoneColumns(
                                      playlist, epg, isBrowseTab, liveChannel)
                                  : Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (!_topPill) ...[
                                          _collapsible(
                                            depth: 0,
                                            expandedWidth: _tabsWidth,
                                            child: _fullVideoScrim(_tabsScope(
                                                collapsed: _focusDepth > 0)),
                                          ),

                                          VerticalDivider(
                                              width: _hidesPassedColumns &&
                                                      _focusDepth > 0
                                                  ? 0
                                                  : 1,
                                              color: (_hidesPassedColumns ||
                                                          _fullArt) &&
                                                      _focusDepth > 0
                                                  ? Colors.transparent
                                                  : _columnLineColor),
                                        ],
                                        if (_tab == 'Home')
                                          Expanded(child: _homeScope())
                                        else ...[
                                          _collapsible(
                                            depth: 1,
                                            expandedWidth: _groupsWidth,
                                            held: groupsHeld,
                                            child: _fullVideoScrim(_groupsScope(
                                                playlist, isBrowseTab,
                                                collapsed: _focusDepth > 1 &&
                                                    !groupsHeld)),
                                          ),
                                          VerticalDivider(
                                              width: _hidesPassedColumns &&
                                                      _focusDepth > 1 &&
                                                      !groupsHeld
                                                  ? 0
                                                  : 1,
                                              color: (_hidesPassedColumns ||
                                                          _fullArt) &&
                                                      _focusDepth > 1 &&
                                                      !groupsHeld
                                                  ? Colors.transparent
                                                  : _columnLineColor),
                                          Expanded(
                                              child: _SlideSteadyWidth(
                                                  enabled: prefs.isTelevision,

                                                  columnsWidth: (_topPill
                                                          ? 0
                                                          : _columnWidth(0,
                                                                  _tabsWidth) +
                                                              (_hidesPassedColumns &&
                                                                      _focusDepth >
                                                                          0
                                                                  ? 0
                                                                  : 1)) +
                                                      _columnWidth(
                                                          1, _groupsWidth,
                                                          held: groupsHeld) +
                                                      (_hidesPassedColumns &&
                                                              _focusDepth > 1 &&
                                                              !groupsHeld
                                                          ? 0
                                                          : 1),
                                                  child: _contentScope(playlist,
                                                      epg, isBrowseTab))),
                                        ],
                                      ],
                                    ),
                            ),
                    ),
                  ],
                ),
              ),

              if (_fullVideo && !prefs.guideExpanded && !_timelineFilterActive)
                Positioned(
                  top: 12,
                  right: 12,
                  child: SafeArea(
                    child: IgnorePointer(

                        child: _uiText(_buildFullVideoNowCard(
                            liveChannel ?? playbackState.pendingResumeChannel,
                            epg))),
                  ),
                ),
              if (!prefs.isTelevision &&
                  (_movingChannel != null || _movingGroupKey != null))
                _buildTouchMoveBar(),
              _buildSelectionBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFullVideoNowCard(Channel? channel, EpgService epg) => Container(
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: Colors.black.withValues(
              alpha: context.read<AppPreferences>().guideOverlayOpacity),
          borderRadius: BorderRadius.circular(12),
        ),
        child: ValueListenableBuilder<(Channel?, EpgProgram?)>(
          valueListenable: _guideFocus,
          builder: (context, focus, _) => _GuideNowPanel(
            focusedChannel: focus.$1,
            focusedProgram: focus.$2,
            playingChannel: channel,
            epg: epg,
            compact: true,
          ),
        ),
      );

  Widget _fullVideoScrim(Widget child) => DecoratedBox(
        decoration: BoxDecoration(
            color: (_fullVideo || _fullArt)
                ? Colors.black.withValues(
                    alpha: _fullVideo
                        ? context.read<AppPreferences>().guideOverlayOpacity
                        : 0.55)
                : Colors.transparent),
        child: RefinedFinishBackdrop(
          translucent: _fullVideo,
          child: child,
        ),
      );

  Widget _tabsScope({required bool collapsed}) => FocusTraversalGroup(
        child: FocusScope(
          node: _col0Scope,
          onFocusChange: (has) {
            if (has) _onColumnFocus(0);
          },
          child: TimedSubtree('tabs',
              child: _uiText(_buildTabsColumn(collapsed: collapsed))),
        ),
      );

  Widget _groupsScope(PlaylistManager playlist, bool isBrowseTab,
          {required bool collapsed}) =>
      FocusTraversalGroup(
        child: FocusScope(
          node: _col1Scope,
          onFocusChange: (has) {
            if (has) _onColumnFocus(1);
          },

          child: RepaintBoundary(

            child: ValueListenableBuilder<int>(
              valueListenable: playlist.liveCountsShown,
              builder: (_, __, ___) => TimedSubtree('groups',
                  child: _timed(
                      'groupsMake',
                      () => _uiText(isBrowseTab
                          ? _buildBrowseGroupsColumn(playlist,
                              collapsed: collapsed)
                          : _buildGroupsColumn(playlist,
                              collapsed: collapsed)))),
            ),
          ),
        ),
      );

  Widget _homeScope() => FocusScope(
        node: _col1Scope,
        onFocusChange: (has) {
          if (has) _onColumnFocus(1);
        },
        child: HomeScreen(
            embedded: true,
            phoneHeader: _compact ? _phoneHeaderActions() : null),
      );

  Widget _phoneHeaderActions() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [

          IconButton(
            icon: const Icon(Icons.search, color: Colors.white),
            tooltip: tr('Search'),
            visualDensity: VisualDensity.compact,
            onPressed: _openSearch,
          ),
          const SizedBox(width: 4),
          _phoneGear(),
        ],
      );

  Widget _contentScope(
          PlaylistManager playlist, EpgService epg, bool isBrowseTab) =>
      FocusTraversalGroup(
        child: FocusScope(
          node: _col2Scope,
          onFocusChange: (has) {
            if (has) _onColumnFocus(2);
          },

          child: RepaintBoundary(
            child: isBrowseTab
                ? _buildMainArea(playlist, epg)
                : TimedSubtree('live',
                    child: _timed('liveMake',
                        () => _uiText(_buildLiveRegion(playlist, epg)))),
          ),
        ),
      );

  Widget _uiText(Widget child) {
    final mq = MediaQuery.of(context);
    final large = _largeUi;
    return Builder(builder: (context) {
      final pill = PhonePillInset.of(context);
      var data = large
          ? mq.copyWith(
              textScaler:
                  TextScaler.linear(mq.textScaler.scale(1) * _largeUiTextScale))
          : mq;
      if (pill > 0) {
        data = data.copyWith(padding: data.padding.copyWith(bottom: pill));
      }
      return MediaQuery(data: data, child: child);
    });
  }

  bool _syncPreviewHint(bool shown) {
    _previewHintWanted = shown;
    if ((shown && !_previewCovered) != (_releasePreviewHint != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final want = mounted && _previewHintWanted && !_previewCovered;
        if (want && _releasePreviewHint == null) {
          _releasePreviewHint = LiveResumeHint.hideWhileMounted();
        } else if (!want && _releasePreviewHint != null) {
          _releasePreviewHint!();
          _releasePreviewHint = null;
        }
      });
    }
    return shown;
  }

  bool _previewHintWanted = false;
  VoidCallback? _releasePreviewHint;

  bool _previewCovered = false;

  @override
  void didPushNext() {

    _endTabMove(refocus: false);
    AppleTvMenu.setAtRoot(false);
    ++_browseFocusRequest;
    _previewCovered = true;
    _releasePreviewHint?.call();
    _releasePreviewHint = null;
  }

  EdgeInsets get _safeMinimum => _shortScreen
      ? EdgeInsets.fromLTRB(_fullVideo ? 0 : 16, 4, _fullVideo ? 0 : 16, 4)
      : _fullVideo
          ? const EdgeInsets.fromLTRB(0, 16, 0, 4)
          : const EdgeInsets.all(16);

  Widget _buildPhoneColumns(PlaylistManager playlist, EpgService epg,
      bool isBrowseTab, Channel? liveChannel) {
    final String? title = switch (_phonePage) {
      0 => null,
      1 => _tabLabel(_tab),
      _ => isBrowseTab
          ? _tabLabel(_tab)
          : switch (
              _tab == 'TV' ? _effectiveLiveGroup(playlist) : _selectedGroup) {
              null => tr(_tab == 'TV' ? 'TV' : 'All'),
              _favoritesGroupSentinel => tr('Favorites'),
              _catchupGroupSentinel => tr('Catch-up'),
              _recentGroupSentinel => tr('Recently added'),
              final group => group,
            },
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [

        if (title != null && _tab != 'Home')
          InkWell(
            canRequestFocus: false,

            onTap:
                _phonePage == 2 ? () => setState(() => _phonePage = 1) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  if (_phonePage == 2)
                    const Icon(Icons.arrow_back, color: Colors.white)
                  else
                    const SizedBox(width: 4),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w600)),
                  ),
                  _phoneHeaderActions(),
                ],
              ),
            ),
          ),

        if (_syncPreviewHint(_tab == 'TV' &&
            !_timelineFilterActive &&
            (_phonePage == 2 || (_phonePage == 1 && liveChannel != null)))) ...[
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18), width: 1.5),
              ),
              child: _buildTimelinePreviewBox(liveChannel),
            ),
          ),
          const SizedBox(height: 8),
        ],

        Expanded(
          child: PhonePillLayout(
            frosted: _frostedPill,
            pill: _buildPhoneTabBar(),
            body: IndexedStack(
              index: _phonePage,
              sizing: StackFit.expand,
              children: [
                _tabsScope(collapsed: false),
                if (_tab == 'Home')
                  _homeScope()
                else
                  _groupsScope(playlist, isBrowseTab, collapsed: false),
                if (_tab == 'Home')
                  const SizedBox.shrink()
                else
                  _contentScope(playlist, epg, isBrowseTab),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _phoneGear() => Builder(
        builder: (gearContext) => Tooltip(
          message: tr('More'),
          child: GestureDetector(
            onTap: () => _openPhoneGearMenu(gearContext),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.12),
                border: Border.all(color: Colors.white24),
                boxShadow: GlassBlur.shadows(const [
                  BoxShadow(color: Colors.black45, blurRadius: 10),
                ]),
              ),
              child: const Icon(Icons.menu, color: Colors.white, size: 22),
            ),
          ),
        ),
      );

  Future<void> _openPhoneGearMenu(BuildContext gearContext) async {
    final prefs = context.read<AppPreferences>();
    final picked = await showRollDownMenu<String>(
      gearContext,
      anchor: rollDownAnchorOf(gearContext),
      title: tr('More'),
      centered: false,
      width: 240,
      items: [
        RollDownMenuItem(
            value: 'settings', icon: Icons.settings, label: tr('Settings')),
        if (!prefs.hideMultiview)
          RollDownMenuItem(
              value: 'multiview',
              icon: Icons.grid_view,
              label: tr('Multiview')),

        if (RecordingService.serverRecordingsOnly &&
            !prefs.hideRecordings &&
            _serverRecordingsShown)
          RollDownMenuItem(
              value: 'recordings',
              icon: Icons.fiber_smart_record_outlined,
              label: tr('Recordings')),
        RollDownMenuItem(
            value: 'update',
            icon: Icons.playlist_add_check,
            label: tr('Update Content')),

        if (!Platform.isIOS)
          RollDownMenuItem(
              value: 'exit',
              icon: Icons.power_settings_new,
              label: tr('Exit {appName}', {'appName': AppConstants.appName})),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'settings':
        unawaited(_openSettings());
      case 'multiview':
        _openMultiview();
      case 'recordings':
        unawaited(Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const RecordingsScreen())));
      case 'update':
        unawaited(_refreshPlaylist(context));
      case 'exit':
        _fullExit();
    }
  }

  Widget _buildPhoneTabBar() {
    final prefs = context.watch<AppPreferences>();
    final onTabs = _phonePage != 0;
    return PhonePillBar(
        frosted: _frostedPill,

        bottomMinimum: _frostedPill ? _safeMinimum.bottom : 0,
        items: [
          if (!prefs.homeHidden)
            PhonePillItem(
                icon: Icons.home_outlined,
                label: tr('Home'),
                selected: _tab == 'Home',
                onTap: _openHome),
          for (final tab in _visibleTabs)
            PhonePillItem(
                icon: _tabIcons[tab]!,
                label: _tabLabel(tab),
                selected: onTabs && _tab == tab,
                onTap: () {
                  if (_tab == tab) {
                    setState(() => _phonePage = 1);
                  } else {
                    _onTabChanged(tab);
                  }
                }),

          if (!prefs.hideArchive)
            PhonePillItem(
                icon: Icons.local_movies_outlined,
                label: tr('Media Hub'),
                onTap: () {
                  _returnToTv = true;
                  _parkLiveChannel(resumeOnReturn: true);
                  Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ArchiveScreen()));
                }),
          if (!prefs.musicTabHidden)
            PhonePillItem(
                icon: Icons.graphic_eq, label: 'V-Musik', onTap: _openMusic),
          if (!prefs.sportsTabHidden)
            PhonePillItem(
                icon: Icons.sports_hockey,
                label: AppConstants.sportsTabName,
                onTap: _openSports),
        ]);
  }

  bool get _hidesPassedColumns =>
      _fullVideo || context.read<AppPreferences>().isTelevision;

  bool get _groupsHeldOpen =>
      _tab == 'TV' &&
      !_compact &&
      _focusDepth == 2 &&
      context.read<AppPreferences>().keepGroupsOpen;

  double get _tabsWidth => _compactUi ? 136 : (_largeUi ? 200 : 160);
  double get _groupsWidth => _compactUi ? 220 : (_largeUi ? 320 : 260);

  double _columnWidth(int depth, double expandedWidth, {bool held = false}) =>
      _focusDepth > depth && !held
          ? (_hidesPassedColumns ? 0 : 56)
          : expandedWidth;

  Widget _collapsible({
    required int depth,
    required double expandedWidth,
    required Widget child,
    double collapsedWidth = 56,
    bool held = false,
  }) {
    final collapsed = _focusDepth > depth && !held;
    if (_hidesPassedColumns) collapsedWidth = 0;

    final tapToExpand =
        collapsed && !context.read<AppPreferences>().isTelevision;
    return AnimatedContainer(
      duration: _columnSlide,
      width: collapsed ? collapsedWidth : expandedWidth,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: tapToExpand ? () => setState(() => _focusDepth = depth) : null,
        child: AbsorbPointer(
          absorbing: tapToExpand,

          child: ClipRect(
            child: LayoutBuilder(builder: (context, constraints) {
              final minimum = collapsed ? 56.0 : expandedWidth;
              final width = math.max(minimum, constraints.maxWidth);
              return OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: width,
                maxWidth: width,
                child: child,
              );
            }),
          ),
        ),
      ),
    );
  }

  void _openMediaHub() {
    _returnToTv = true;
    _parkLiveChannel(resumeOnReturn: true);
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ArchiveScreen()));
  }

  void _openMusic({String? query}) {

    if (!MusicCatalog.available) return;
    _returnToTv = true;
    _parkLiveChannel(resumeOnReturn: true);
    unawaited(openMusic(context, query: query));
  }

  void _openMultiview() {
    if (usesMediaKit) {

      final mini = DesktopMiniPlayer.instance;
      final before = mini.channel.value;
      mini.clear();
      unawaited(Navigator.of(context)
          .push<Object?>(
              MaterialPageRoute(builder: (_) => const DesktopMultiviewScreen()))
          .then((back) {
        if (!mounted) return;
        final channel = back is Channel && back.isLive
            ? back
            : (before != null && before.isLive ? before : null);
        debugPrint(
            'MultiviewBack: heard ${back is Channel ? back.name : 'none'}'
            ', before ${before?.name ?? 'none'} -> '
            '${channel?.name ?? 'nothing'} (tab $_tab)');
        if (channel == null) return;
        _parkedDesktopChannel = channel;

        if (_tab == 'TV') _resumeParkedDesktop();
      }));
      return;
    }

    final playback = context.read<PlaybackService>();
    final before = playback.liveChannel;
    unawaited(playback.stop());

    unawaited(Navigator.of(context)
        .push<MultiviewReturn>(
            MaterialPageRoute(builder: (_) => const MultiviewScreen()))
        .then((back) {
      if (!mounted) return;
      final heard = back?.channel;
      final channel = heard != null && heard.isLive
          ? heard
          : (before != null && before.isLive ? before : null);
      if (channel == null) return;
      if (_tab == 'TV') {
        _parkedLiveChannel = channel;
        _resumeParkedLive();
      } else {
        playback.setPendingResumeChannel(channel);
      }
    }));
  }

  static const _moreNodeKey = '#more';

  Widget _destRow(String id, ({IconData icon, String label}) spec,
      bool collapsed) {
    final moving = _movingTab == id;
    void tap() => _movingTab != null ? _endTabMove() : _openDest(id);
    void hold() => unawaited(_mainTabMenu(id));
    return KeyedSubtree(
      key: ValueKey('tab-row-$id'),
      child: HoldToActivate(
        onTap: tap,
        onHold: _movingTab != null ? null : hold,
        child: _SelectableRow(
          icon: spec.icon,
          label: spec.label,
          labelBuilder: id == 'sports'
              ? (style) => SportsTrakName(style: style)
              : null,
          selected: moving || _destOnScreen(id) || (id == 'Home' && _tab == 'Home'),
          collapsed: collapsed,
          focusNode: _destNode(id),
          onTap: tap,
          onLongPress: _movingTab != null ? null : hold,

          subtitle: id == 'ondemand' &&
                  _isOnDemandTab(_tab) &&
                  _onDemandTabs.length > 1 &&
                  !collapsed
              ? Text(_onDemandLabel(_tab), style: const TextStyle(fontSize: 11))
              : null,
          trailing: moving
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final (icon, step) in const [
                    (Icons.keyboard_arrow_up, -1),
                    (Icons.keyboard_arrow_down, 1),
                  ])
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _moveTab(step),
                      child: Icon(icon, size: 20),
                    ),
                ])
              : null,
        ),
      ),
    );
  }

  Widget _onDemandChoiceRows(bool collapsed) {
    final tabs = _onDemandTabs;
    if (tabs.length < 2) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: _onDemandRowsOpen,
      builder: (context, open, _) => !open
          ? const SizedBox.shrink()
          : Column(mainAxisSize: MainAxisSize.min, children: [
              for (final tab in tabs)
                Padding(
                  padding: EdgeInsets.only(left: collapsed ? 0 : 18),
                  child: _SelectableRow(
                    icon: _tabIcons[tab]!,
                    label: _onDemandLabel(tab),
                    selected: _tab == tab,
                    collapsed: collapsed,
                    focusNode: _tabFocusNode(tab),
                    fontSize: 13,
                    onTap: () => _onTabChanged(tab),
                  ),
                ),
            ]),
    );
  }

  Widget _buildTabsColumn({required bool collapsed}) {

    context.watch<AppPreferences>();
    return Focus(

      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (_movingTab == null || event is KeyUpEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown) {
          _moveTab(key == LogicalKeyboardKey.arrowUp ? -1 : 1);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ListView(
        children: [

          for (final (id, spec) in _shownTabs()) ...[
            _destRow(id, spec, collapsed),
            if (id == 'ondemand') _onDemandChoiceRows(collapsed),
          ],

          Divider(height: 9, color: _columnLineColor ?? Colors.white24),

          Builder(
            builder: (rowContext) => _SelectableRow(
              icon: Icons.more_horiz,
              label: tr('More'),
              selected: false,
              collapsed: collapsed,
              focusNode: _tabFocusNode(_moreNodeKey),
              onTap: () => _movingTab != null
                  ? _endTabMove()
                  : _openPillMore(rowContext),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _groupRowsWithPlaylistDividers(
    List<M3uGroup> groups,
    PlaylistManager playlist, {
    required bool collapsed,
    required Widget Function(M3uGroup group) rowBuilder,
  }) {
    final distinctPlaylistIds = groups.map((g) => g.playlistId).toSet();
    final widgets = <Widget>[];
    String? lastPlaylistId;
    for (final group in groups) {
      if (distinctPlaylistIds.length > 1 &&
          lastPlaylistId != null &&
          group.playlistId != lastPlaylistId) {
        widgets.add(_PlaylistDividerRow(
          name: playlist.playlistNameFor(group.playlistId),
          collapsed: collapsed,
        ));
      }
      lastPlaylistId = group.playlistId;
      widgets.add(rowBuilder(group));
    }
    return widgets;
  }

  String get _tabCategory => switch (_tab) {
        'Movies' => 'vod',
        'TV Shows' => 'series',
        _ => 'tv',
      };

  List<M3uGroup> _withoutHiddenPlaylists(
      Iterable<M3uGroup> groups, String category) {
    final hidden =
        context.read<StorageService>().getHiddenPlaylistGroups(category);
    return hidden.isEmpty
        ? groups.toList()
        : groups.where((g) => !hidden.contains(g.playlistId)).toList();
  }

  Widget? _playlistsRow(
      List<M3uGroup> allGroups, List<M3uGroup> groups, PlaylistManager playlist,
      {required bool collapsed,
      required int rowsAbove,
      String? currentPlaylistId}) {
    _jumpColumn = groups;
    _jumpRowsAbove = rowsAbove;
    if (allGroups.map((g) => g.playlistId).toSet().length < 2) return null;
    return _SelectableRow(
      icon: Icons.playlist_play,
      label: tr('Playlists'),
      selected: false,
      collapsed: collapsed,
      fontSize: _groupFontSize,
      focusNode: _playlistsRowFocusNode,
      trailing: const Icon(Icons.expand_more, color: Colors.white54, size: 18),
      onTap: () => _showPlaylistJump(allGroups, playlist,
          rowsAbove: rowsAbove, currentPlaylistId: currentPlaylistId),
    );
  }

  Future<void> _showPlaylistJump(
      List<M3uGroup> allGroups, PlaylistManager playlist,
      {required int rowsAbove, String? currentPlaylistId}) async {
    final category = _tabCategory;
    final storage = context.read<StorageService>();
    final hidden = storage.getHiddenPlaylistGroups(category);
    final ids = <String>[];
    final counts = <String, int>{};
    for (final g in allGroups) {
      if (!counts.containsKey(g.playlistId)) ids.add(g.playlistId);
      counts[g.playlistId] = (counts[g.playlistId] ?? 0) + 1;
    }
    String nameOf(String id) {
      final name = playlist.playlistNameFor(id);
      return name.isEmpty ? tr('Playlist') : name;
    }

    final picked = await showRollDownMenu<String>(
      context,
      anchor: rollDownAnchorOf(_playlistsRowFocusNode.context),
      centered: false,
      width: 340,
      title: tr('Jump to playlist'),
      items: [
        for (final id in ids)
          RollDownMenuItem(
            value: 'jump:$id',
            icon: hidden.contains(id)
                ? Icons.visibility_off_outlined
                : Icons.playlist_play,
            label: nameOf(id),
            subtitle: hidden.contains(id)
                ? tr('Hidden here · {n} groups', {'n': counts[id]})
                : tr('{n} groups', {'n': counts[id]}),
            selected: id == currentPlaylistId && !hidden.contains(id),
            dimmed: hidden.contains(id),

            trailing: ConnectionBadge(playlistId: id),
            action: hidden.contains(id)
                ? RollDownMenuAction(
                    value: 'show:$id',
                    icon: Icons.visibility_outlined,
                    label: tr('Show'))
                : RollDownMenuAction(
                    value: 'hide:$id',
                    icon: Icons.visibility_off_outlined,
                    label: tr('Hide')),
          ),
      ],
    );
    if (!mounted) return;
    if (picked == null) {
      _playlistsRowFocusNode.requestFocus();
      return;
    }
    final colon = picked.indexOf(':');
    final verb = picked.substring(0, colon);
    final id = picked.substring(colon + 1);
    final messenger = ScaffoldMessenger.of(context);
    void toast(String text) => messenger.showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)));

    if (verb == 'hide') {
      if (ids.where((i) => !hidden.contains(i)).length <= 1) {
        toast(tr('At least one playlist stays shown.'));
        _playlistsRowFocusNode.requestFocus();
        return;
      }
      await storage.setHiddenPlaylistGroups(category, {...hidden, id});
      if (!mounted) return;
      setState(() {

        if (category == 'tv' && id == currentPlaylistId) _selectedGroup = null;
      });
      toast(
          tr('{name} hidden in {tab}', {'name': nameOf(id), 'tab': tr(_tab)}));
      _playlistsRowFocusNode.requestFocus();
      return;
    }
    if (verb == 'show' || hidden.contains(id)) {
      await storage.setHiddenPlaylistGroups(category, {...hidden}..remove(id));
      if (!mounted) return;
      setState(() {});
      if (verb == 'show') {
        toast(
            tr('{name} shown in {tab}', {'name': nameOf(id), 'tab': tr(_tab)}));
        _playlistsRowFocusNode.requestFocus();
        return;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final first = _jumpColumn.where((g) => g.playlistId == id).firstOrNull;
      if (first == null) {
        _focusFirstGroupRow();
        return;
      }
      _jumpToGroupRow(first);
    });
  }

  List<M3uGroup> _jumpColumn = const [];
  int _jumpRowsAbove = 0;

  double get _groupDividerHeight =>
      _compactUi ? 40.0 : (_largeUi ? 62.0 : 50.0);

  double _groupRowOffset(int index) {
    final column = _jumpColumn;
    final dividers = List<int>.filled(column.length, 0);
    for (var i = 1; i < column.length; i++) {
      dividers[i] = dividers[i - 1] +
          (column[i].playlistId != column[i - 1].playlistId ? 1 : 0);
    }
    final indexOf = <String, int>{
      for (var i = 0; i < column.length; i++)
        _groupKey(column[i].playlistId, column[i].title): i,
    };
    var rowHeight = 44.0;
    final playlistsBox = _playlistsRowFocusNode.context?.findRenderObject();
    if (playlistsBox is RenderBox && playlistsBox.hasSize) {
      rowHeight = playlistsBox.size.height;
    }
    for (final entry in _GroupRowState.built.entries) {
      final i = indexOf[entry.key];
      if (i == null || !entry.value.mounted) continue;
      final box = entry.value.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) continue;
      rowHeight = box.size.height;
      final at = viewport.getOffsetToReveal(box, 0).offset;
      return at +
          (index - i) * rowHeight +
          (dividers[index] - dividers[i]) * _groupDividerHeight -
          rowHeight;
    }
    return (_jumpRowsAbove + index) * rowHeight +
        dividers[index] * _groupDividerHeight -
        rowHeight;
  }

  void _jumpToGroupRow(M3uGroup group) {
    final key = _groupKey(group.playlistId, group.title);
    final index =
        _jumpColumn.indexWhere((g) => _groupKey(g.playlistId, g.title) == key);
    if (index < 0) {
      _focusFirstGroupRow();
      return;
    }
    _scrollGroupsTo(_groupRowOffset(index));
    setState(() => _focusGroupKeyOnBuild = key);
    _settleGroupJump(key, index, 6);
  }

  void _scrollGroupsTo(double offset) {
    if (!_groupsScroll.hasClients) return;
    final pos = _groupsScroll.position;
    _groupsScroll.jumpTo(offset.clamp(0.0, pos.maxScrollExtent));
  }

  void _settleGroupJump(String key, int index, int triesLeft) {
    void check() {
      if (!mounted) return;
      if (_focusGroupKeyOnBuild != key) {

        final row = FocusManager.instance.primaryFocus?.context;
        if (row != null && row.mounted) {
          Scrollable.ensureVisible(row, alignment: 0.15);
        }
        return;
      }
      if (triesLeft <= 0 || index >= _jumpColumn.length) {

        setState(() => _focusGroupKeyOnBuild = null);
        _focusFirstGroupRow();
        return;
      }
      _scrollGroupsTo(_groupRowOffset(index));
      _settleGroupJump(key, index, triesLeft - 1);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) => check());
      WidgetsBinding.instance.scheduleFrame();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _focusFirstGroupRow() {
    if (_focusNodeBuilt(_firstGroupRowFocusNode)) {
      _firstGroupRowFocusNode.requestFocus();
      return;
    }
    _scrollGroupsTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _firstGroupRowFocusNode.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _refocusGroupsColumn() {
    final selected = _selectedGroup;
    if (_tab == 'TV' && selected != null) {
      final group = _jumpColumn.where((g) => g.title == selected).firstOrNull;
      if (group != null) {
        _jumpToGroupRow(group);
        return;
      }
    }
    _focusFirstGroupRow();
  }

  Future<void> _showLiveGroupSort() async {
    final prefs = context.read<AppPreferences>();
    final choice = await showGlassMenu<LiveGroupSort>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(tr('Sort groups')),
        children: [
          for (final (sort, label) in const [
            (LiveGroupSort.provider, 'Provider order'),
            (LiveGroupSort.aToZ, 'Name A–Z'),
            (LiveGroupSort.zToA, 'Name Z–A'),
          ])
            TvDialogOption(
              autofocus: prefs.liveGroupSort == sort,
              onPressed: () => Navigator.of(context).pop(sort),
              child: Text(tr(label)),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    _endGroupMove();
    prefs.setLiveGroupSort(choice);
    if (_groupsScroll.hasClients) _groupsScroll.jumpTo(0);
  }

  Widget _liveGroupColumnRow(
    PlaylistManager playlist,
    M3uGroup group, {
    required bool collapsed,
    required bool showCounts,
    required String? effectiveGroup,
  }) {
    return _GroupRow(

      key: ValueKey(_groupKey(group.playlistId, group.title)),
      icon: _groupLockIcon(playlist, group) ?? Icons.grid_view_rounded,
      label: group.title,
      count: showCounts &&
              !playlist.isGroupLockedNow(group.playlistId, group.title)
          ? playlist.liveGroupCountShown(group.playlistId, group.title)
          : null,
      selected: effectiveGroup == group.title,
      collapsed: collapsed,
      fontSize: _groupFontSize,
      isFavorited: playlist.isGroupFavorited(group.playlistId, group.title),
      isPendingHide:
          _pendingHideGroups.contains(_groupKey(group.playlistId, group.title)),
      tint: GroupColor.of(playlist.groupColorOf(group.playlistId, group.title)),
      liveStyleId:
          _liveStyleIdOf(playlist.groupColorOf(group.playlistId, group.title)),
      onTap: () => _ifGroupOpen(
          playlist,
          group,
          () => _onGroupSelected(group.title, playlistId: group.playlistId)),
      onHighlight: () => _onGroupHighlighted(group.title),
      onLongPress: () => _showGroupOptions(group.playlistId, group.title),
      moving: _movingGroupKey == _groupKey(group.playlistId, group.title),
      onMove: (delta) => _moveGroupStep(group.playlistId, group.title, delta),
      onMoveDone: _endGroupMove,
      focusOnBuild:
          _focusGroupKeyOnBuild == _groupKey(group.playlistId, group.title),
      onFocusedOnBuild: () => _focusGroupKeyOnBuild = null,
    );
  }

  Widget _buildGroupsColumn(PlaylistManager playlist,
      {required bool collapsed}) {

    final allGroups = playlist.tvGroups
        .where((g) => !g.isHidden || playlist.listsLockedGroup(g))
        .toList();
    final sort = context.watch<AppPreferences>().liveGroupSort;
    final showCounts = context.watch<AppPreferences>().showGroupCounts;
    final visible = _withoutHiddenPlaylists(allGroups, 'tv');
    final groups = [
      for (final id in visible.map((g) => g.playlistId).toSet())
        ...sort.sorted(
            visible.where((g) => g.playlistId == id), (g) => g.title),
    ];
    final placed = splitPinnedLiveGroups(groups, (g) => g.title);

    final effectiveGroup = _effectiveLiveGroup(playlist);

    String? currentPlaylistId;
    for (final g in groups) {
      if (g.title == effectiveGroup) {
        currentPlaylistId = g.playlistId;
        break;
      }
    }
    final playlistsRow = _playlistsRow(allGroups, groups, playlist,
        collapsed: collapsed,

        rowsAbove: 2 +
            (_showHistoryGroup ? 1 : 0) +
            (_showCatchupGroup ? 1 : 0) +
            placed.lead.length +
            (_showRecentGroup ? 1 : 0) +
            playlist.userGroups.length,
        currentPlaylistId: currentPlaylistId);

    return Column(
      children: [
        Expanded(
            child: Focus(

                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) {
                  if (event is KeyUpEvent ||
                      event.logicalKey != LogicalKeyboardKey.arrowUp ||
                      !_firstGroupRowFocusNode.hasFocus ||
                      !_focusNodeBuilt(_groupSortFocusNode)) {
                    return KeyEventResult.ignored;
                  }
                  _groupSortFocusNode.requestFocus();
                  return KeyEventResult.handled;
                },
                child: ListView(
                  key: const ValueKey('TV'),
                  controller: _groupsScroll,
                  children: [

                    HoldToActivate(
                      onTap: () => _onGroupSelected(_favoritesGroupSentinel),
                      onHold: () => _specialRowMenu(_favoritesGroupSentinel),
                      child: _SelectableRow(
                        icon: Icons.star,
                        label: tr('Favorites'),
                        selected: effectiveGroup == _favoritesGroupSentinel,
                        collapsed: collapsed,
                        fontSize: _groupFontSize,
                        focusNode: _firstGroupRowFocusNode,
                        tint: GroupColor.of(playlist.groupColorOf(
                            null, _favoritesGroupSentinel)),
                        liveStyleId: _liveStyleIdOf(playlist.groupColorOf(
                            null, _favoritesGroupSentinel)),
                        onTap: () => _onGroupSelected(_favoritesGroupSentinel),
                        onLongPress: () =>
                            _specialRowMenu(_favoritesGroupSentinel),
                        onHighlight: () =>
                            _onGroupHighlighted(_favoritesGroupSentinel),
                      ),
                    ),

                    if (_showHistoryGroup)
                      HoldToActivate(
                        onTap: _showHistoryPopup,
                        onHold: () => _specialRowMenu(_historyColorKey),
                        child: _SelectableRow(
                          icon: Icons.history,
                          label: tr('History'),
                          selected: false,
                          collapsed: collapsed,
                          fontSize: _groupFontSize,
                          tint: GroupColor.of(
                              playlist.groupColorOf(null, _historyColorKey)),
                          liveStyleId: _liveStyleIdOf(
                              playlist.groupColorOf(null, _historyColorKey)),
                          onTap: _showHistoryPopup,
                          onLongPress: () => _specialRowMenu(_historyColorKey),
                        ),
                      ),

                    if (_showCatchupGroup)
                      HoldToActivate(
                        onTap: () => _onGroupSelected(_catchupGroupSentinel),
                        onHold: () => _specialRowMenu(_catchupGroupSentinel),
                        child: _SelectableRow(
                          icon: Icons.replay,
                          label: tr('Catch-up'),
                          selected: effectiveGroup == _catchupGroupSentinel,
                          collapsed: collapsed,
                          fontSize: _groupFontSize,
                          focusNode: _catchupRowFocusNode,
                          tint: GroupColor.of(playlist.groupColorOf(
                              null, _catchupGroupSentinel)),
                          liveStyleId: _liveStyleIdOf(playlist.groupColorOf(
                              null, _catchupGroupSentinel)),
                          onTap: () => _onGroupSelected(_catchupGroupSentinel),
                          onLongPress: () =>
                              _specialRowMenu(_catchupGroupSentinel),
                          onHighlight: () =>
                              _onGroupHighlighted(_catchupGroupSentinel),
                        ),
                      ),
                    ..._groupRowsWithPlaylistDividers(
                      placed.lead,
                      playlist,
                      collapsed: collapsed,
                      rowBuilder: (group) => _liveGroupColumnRow(
                        playlist,
                        group,
                        collapsed: collapsed,
                        showCounts: showCounts,
                        effectiveGroup: effectiveGroup,
                      ),
                    ),

                    if (_showRecentGroup)
                      HoldToActivate(
                        onTap: () => _onGroupSelected(_recentGroupSentinel),
                        onHold: () => _specialRowMenu(_recentGroupSentinel),
                        child: _SelectableRow(
                          icon: Icons.fiber_new_outlined,
                          label: tr('Recently added'),
                          selected: effectiveGroup == _recentGroupSentinel,
                          collapsed: collapsed,
                          fontSize: _groupFontSize,
                          tint: GroupColor.of(playlist.groupColorOf(
                              null, _recentGroupSentinel)),
                          liveStyleId: _liveStyleIdOf(playlist.groupColorOf(
                              null, _recentGroupSentinel)),
                          onTap: () => _onGroupSelected(_recentGroupSentinel),
                          onLongPress: () =>
                              _specialRowMenu(_recentGroupSentinel),
                          onHighlight: () =>
                              _onGroupHighlighted(_recentGroupSentinel),
                        ),
                      ),

                    for (final title
                        in sort.sorted(playlist.userGroups, (title) => title))
                      _GroupRow(
                        key: ValueKey(_groupKey(_myGroupsId, title)),
                        icon: Icons.folder_special_outlined,
                        label: title,
                        count: showCounts
                            ? playlist.liveGroupCountShown(null, title)
                            : null,
                        selected: effectiveGroup == title,
                        collapsed: collapsed,
                        fontSize: _groupFontSize,
                        isFavorited: false,
                        isPendingHide: false,
                        tint: GroupColor.of(playlist.groupColorOf(null, title)),
                        liveStyleId:
                            _liveStyleIdOf(playlist.groupColorOf(null, title)),
                        onTap: () => _onGroupSelected(title),
                        onHighlight: () => _onGroupHighlighted(title),
                        onLongPress: () => _showMyGroupOptions(title),
                        moving:
                            _movingGroupKey == _groupKey(_myGroupsId, title),
                        onMove: (delta) =>
                            _moveGroupStep(_myGroupsId, title, delta),
                        onMoveDone: _endGroupMove,
                        focusOnBuild: _focusGroupKeyOnBuild ==
                            _groupKey(_myGroupsId, title),
                        onFocusedOnBuild: () => _focusGroupKeyOnBuild = null,
                      ),
                    if (playlistsRow != null) playlistsRow,
                    ..._groupRowsWithPlaylistDividers(
                      placed.rest,
                      playlist,
                      collapsed: collapsed,
                      rowBuilder: (group) => _liveGroupColumnRow(
                        playlist,
                        group,
                        collapsed: collapsed,
                        showCounts: showCounts,
                        effectiveGroup: effectiveGroup,
                      ),
                    ),
                  ],
                ))),
      ],
    );
  }

  Widget _withGroupSort({required bool showSort, required Widget topBar}) {
    final tabsWidth = _focusDepth > 0
        ? (_hidesPassedColumns ? 0.0 : 56.0)
        : (_compactUi ? 136.0 : (_largeUi ? 200.0 : 160.0));
    final groupsWidth = _compactUi ? 220.0 : (_largeUi ? 320.0 : 260.0);
    return Stack(
      children: [
        topBar,
        if (showSort)
          AnimatedPositioned(
            duration: _columnSlide,
            left: tabsWidth + 1,
            width: groupsWidth,
            top: 0,
            bottom: 0,
            child: Align(
              alignment: Alignment.centerRight,
              child: Focus(

                parentNode: _col1Scope,
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) {
                  if (event is KeyUpEvent) return KeyEventResult.ignored;
                  final key = event.logicalKey;
                  if (key == LogicalKeyboardKey.arrowDown) {
                    _firstGroupRowFocusNode.requestFocus();
                  } else if (key == LogicalKeyboardKey.arrowLeft) {
                    _moveColumnFocus(-1, 2);
                  } else if (key == LogicalKeyboardKey.arrowRight) {
                    _moveColumnFocus(1, 2);
                  } else if (key != LogicalKeyboardKey.arrowUp) {
                    return KeyEventResult.ignored;
                  }
                  return KeyEventResult.handled;
                },
                child: IconButton(
                  focusNode: _groupSortFocusNode,
                  iconSize: _largeUi ? 26 : 20,
                  visualDensity: VisualDensity.compact,
                  tooltip: tr('Sort groups'),
                  icon: const Icon(Icons.filter_list),
                  onPressed: _showLiveGroupSort,
                ),
              ),
            ),
          ),
      ],
    );
  }

  List<M3uGroup> _browseRailGroups(PlaylistManager playlist,
      {bool includeHiddenPlaylists = false}) {

    final groups = _tab == 'Movies'
        ? playlist.vodGroups.where((g) =>
            (!g.isHidden && g.channels.isNotEmpty) ||
            playlist.listsLockedGroup(g))
        : playlist.seriesGroups.where((g) =>
            (!g.isHidden &&
                playlist
                    .visibleSeries(
                        playlistId: g.playlistId, categoryName: g.title)
                    .isNotEmpty) ||
            playlist.listsLockedGroup(g));
    return includeHiddenPlaylists
        ? groups.toList()
        : _withoutHiddenPlaylists(groups, _tabCategory);
  }

  Widget _buildBrowseGroupsColumn(PlaylistManager playlist,
      {required bool collapsed}) {
    if (_tab == _favouritesTab) {
      return _buildFavouritesRail(collapsed: collapsed);
    }
    final groups = _browseRailGroups(playlist);
    final allGroups = _browseRailGroups(playlist, includeHiddenPlaylists: true);
    final showCounts = context.watch<AppPreferences>().showGroupCounts;
    final whatsNew = !context.watch<AppPreferences>().hideWhatsNew;

    void showFavorites() {
      setState(() {
        _showFavorites = true;
        _showWhatsNew = false;
        if (_compact) _phonePage = 2;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollBrowseToTop();
      });
    }

    final playlistsRow = _playlistsRow(allGroups, groups, playlist,
        collapsed: collapsed,
        rowsAbove:
            (whatsNew ? 4 : 3) + (_watchListFor(_tab).isNotEmpty ? 1 : 0));

    return ListView(
      key: ValueKey(_tab),
      controller: _groupsScroll,
      children: [

        if (whatsNew)
          _SelectableRow(
            icon: Icons.new_releases,
            label: tr("What's New"),
            selected: _showWhatsNew,
            collapsed: collapsed,
            fontSize: _groupFontSize,
            focusNode: _firstGroupRowFocusNode,
            onTap: () => setState(() {
              if (!_showWhatsNew) _whatsNewArt.value = null;
              _showWhatsNew = true;
              _showFavorites = false;
              if (_compact) _phonePage = 2;
            }),
          ),

        HoldToActivate(
          onTap: showFavorites,
          onHold: _confirmClearFavorites,
          child: _SelectableRow(
            icon: Icons.star,
            label: tr('Favourites'),
            selected: _showFavorites,
            collapsed: collapsed,
            fontSize: _groupFontSize,

            focusNode: whatsNew ? null : _firstGroupRowFocusNode,
            onTap: showFavorites,
            onLongPress: _confirmClearFavorites,
          ),
        ),

        if (_watchListFor(_tab).isNotEmpty)
          _SelectableRow(
            icon: Icons.bookmark_rounded,
            label: tr('Watch list'),
            selected: false,
            collapsed: collapsed,
            fontSize: _groupFontSize,
            onTap: () => _leaveWhatsNewThen(
                () => _scrollToBrowseGroup('', _watchListRowTitle)),
          ),
        _SelectableRow(
          icon: Icons.apps,
          label: tr('All'),
          selected: false,
          collapsed: collapsed,
          fontSize: _groupFontSize,
          onTap: () => _leaveWhatsNewThen(_scrollBrowseToTop),
        ),
        if (playlistsRow != null) playlistsRow,
        ..._groupRowsWithPlaylistDividers(
          groups,
          playlist,
          collapsed: collapsed,
          rowBuilder: (group) => _GroupRow(
            key: ValueKey(_groupKey(group.playlistId, group.title)),
            icon: _groupLockIcon(playlist, group) ?? Icons.grid_view_rounded,
            label: group.title,
            count: showCounts &&
                    !playlist.isGroupLockedNow(group.playlistId, group.title)
                ? playlist.browseGroupCount(_tab == 'Movies' ? 'vod' : 'series',
                    group.playlistId, group.title)
                : null,
            selected: false,
            collapsed: collapsed,
            fontSize: _groupFontSize,
            isFavorited:
                playlist.isGroupFavorited(group.playlistId, group.title),
            isPendingHide: _pendingHideGroups
                .contains(_groupKey(group.playlistId, group.title)),
            onTap: () => _ifGroupOpen(playlist, group, () {
              if (context.read<AppPreferences>().expandedBrowse) {
                _openExpandedCatalog(_tab == 'Movies' ? 'vod' : 'series',
                    group.playlistId, group.title);
              } else {
                _leaveWhatsNewThen(
                    () => _scrollToBrowseGroup(group.playlistId, group.title));
              }
            }, category: _tab == 'Movies' ? 'vod' : 'series'),
            onLongPress: () => _showGroupOptions(group.playlistId, group.title,
                category: _tab == 'Movies' ? 'vod' : 'series'),
            moving: _movingGroupKey == _groupKey(group.playlistId, group.title),
            onMove: (delta) =>
                _moveGroupStep(group.playlistId, group.title, delta),
            onMoveDone: _endGroupMove,
            focusOnBuild: _focusGroupKeyOnBuild ==
                _groupKey(group.playlistId, group.title),
            onFocusedOnBuild: () => _focusGroupKeyOnBuild = null,
          ),
        ),
      ],
    );
  }

  Widget _buildMainArea(PlaylistManager playlist, EpgService epg) {
    if (_tab == 'Movies') return _buildMoviesBrowse(playlist);
    if (_tab == _favouritesTab) return _buildFavouritesBrowse(playlist);
    return _buildShowsBrowse(playlist);
  }

  Widget _buildFavouritesRail({required bool collapsed}) {
    final prefs = context.watch<AppPreferences>();
    void jump(String rowTitle) {
      final row = _browseRowKeys.where((k) => k?.title == rowTitle).firstOrNull;
      if (row == null) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
              content: Text(tr('No favourites yet.')),
              duration: const Duration(seconds: 2)));
        return;
      }
      _leaveWhatsNewThen(() => _scrollToBrowseGroup(row.playlistId, row.title));
    }

    return ListView(

      key: ValueKey(_tab),
      controller: _groupsScroll,
      children: [
        if (!prefs.hideMovies)
          _SelectableRow(
            icon: Icons.movie,
            label: tr('Movies'),
            selected: false,
            collapsed: collapsed,
            fontSize: _groupFontSize,
            focusNode: _firstGroupRowFocusNode,
            onTap: () => jump(_favouriteMoviesRowTitle),
          ),
        if (!prefs.hideShows)
          _SelectableRow(
            icon: Icons.video_library,
            label: tr('TV Shows'),
            selected: false,
            collapsed: collapsed,
            fontSize: _groupFontSize,
            focusNode: prefs.hideMovies ? _firstGroupRowFocusNode : null,
            onTap: () => jump(_favouriteShowsRowTitle),
          ),
      ],
    );
  }

  void _onGuideFocusChanged(Channel channel, EpgProgram? program) {
    _guideFocus.value = (channel, program);
    _scheduleFocusPreview(
        channel, () => _guideFocusedChannel?.id == channel.id);
  }

  Widget _idlePreview() {
    final nothing = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.tv_off, color: Colors.white54),
          const SizedBox(height: 6),
          Text(tr('Nothing playing'),
              style: const TextStyle(color: Colors.white70)),
        ],
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([_guideFocus, _liveListFocused]),
      builder: (context, _) {
        final listed = _liveListFocused.value;
        final channel = listed ?? _guideFocus.value.$1;
        final logo = channel?.logoUrl?.trim();
        final logoBox = logo == null || logo.isEmpty
            ? nothing
            : Padding(
                padding: const EdgeInsets.all(14),
                child: CachedNetworkImage(
                  key: ValueKey(logo),
                  imageUrl: logo,
                  fit: BoxFit.contain,

                  memCacheWidth: 320,
                  fadeInDuration: const Duration(milliseconds: 150),
                  placeholder: (_, __) => const SizedBox.shrink(),
                  errorWidget: (_, __, ___) => nothing,
                ),
              );
        if (channel == null) return logoBox;

        final program = (listed == null ? _guideFocus.value.$2 : null) ??
            context.read<EpgService>().getCurrentProgram(channel.epgId);
        final title = program?.title;
        if (title == null) return logoBox;
        return ProgrammeArtBuilder(
          title: title,
          logo: true,
          builder: (context, art) => art == null
              ? logoBox
              : ProgrammeArtPreview(art: art, title: title, fallback: logoBox),
        );
      },
    );
  }

  Widget _buildTimelinePreviewBox(Channel? channel, {bool badges = true}) {

    final showBadges = badges && context.watch<AppPreferences>().previewBadges;
    if (usesMediaKit) {

      return ValueListenableBuilder<Channel?>(
        valueListenable: DesktopMiniPlayer.instance.channel,
        builder: (context, minimized, _) {
          if (minimized == null) {
            return _idlePreview();
          }
          final controller = DesktopMiniPlayer.instance.controller;
          final remote = context.read<AppPreferences>().isTelevision;
          return ExcludeFocus(
            child: InkWell(
              onTap: () {
                final session = DesktopMiniPlayer.instance.take();
                if (session == null) return;
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => DesktopPlayerScreen(
                          channel: minimized,
                          existingPlayer: session.$1,
                          existingController: session.$2,
                        )));
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (controller != null)
                    PlaneVideo(
                        player: controller.player,
                        why: 'the guide',
                        child: Video(
                            controller: controller,
                            controls: NoVideoControls,
                            pauseUponEnteringBackgroundMode:
                                mediaKitPausesInBackground))
                  else
                    const ColoredBox(color: Colors.black),
                  if (controller != null)
                    DesktopReconnectingBadge(
                        recovery: DesktopLiveRecovery.of(controller.player)),

                  if (controller != null && remote)
                    DesktopBufferingSpinner(player: controller.player),

                  if (!remote)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Material(
                        color: Colors.black54,
                        shape: const CircleBorder(),
                        child: IconButton(
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          tooltip: tr('Stop playback'),
                          icon: const Icon(Icons.stop, color: Colors.white),
                          onPressed: DesktopMiniPlayer.instance.clear,
                        ),
                      ),
                    ),
                  if (controller != null && showBadges)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IgnorePointer(
                        child: DesktopQualityBadges(
                            key: ObjectKey(controller.player),
                            player: controller.player),
                      ),
                    ),
                  if (!remote)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(10, 20, 10, 8),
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
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(minimized.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13)),
                            Text(tr('Click to resume'),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    if (_videoHiddenForSports) return const ColoredBox(color: Colors.black);
    if (channel == null) return _idlePreview();
    return ExcludeFocus(

      child: VideoTapLayer(

        onTap: context.watch<PlaybackService>().error != null
            ? null
            : () => unawaited(_openPreviewFullScreen(channel)),

        child: VideoPlayerPane(
            key: ValueKey(channel.id),
            showEpgBar: false,
            showControls: false,
            showBadges: showBadges),
      ),
    );
  }

  Widget _buildTimelineFilterBar(Channel? channel) {
    final isTv = context.watch<AppPreferences>().isTelevision;
    if (!isTv) {
      return Container(
        clipBehavior: Clip.antiAlias,

        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: Colors.white.withValues(alpha: 0.18), width: 1.5),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.search, color: Colors.white70, size: 20),
            const SizedBox(width: 8),
            Expanded(

              child: TextField(
                controller: _timelineFilterController,

                focusNode: _timelineFilterFieldFocusNode,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: tr('Filter channels in this group...'),
                  hintStyle: const TextStyle(color: Colors.white54),
                  border: InputBorder.none,
                ),
                onChanged: (value) =>
                    setState(() => _timelineFilterQuery = value),
              ),
            ),
            IconButton(
              tooltip: tr('Close filter'),
              icon: const Icon(Icons.close, color: Colors.white70, size: 18),
              onPressed: _closeTimelineFilter,
            ),
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(

          child: _fullVideo
              ? const SizedBox.shrink()
              : Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                        width: 1.5),
                  ),
                  child: _buildTimelinePreviewBox(channel),
                ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18), width: 1.5),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),

            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.search, color: Colors.white70, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _timelineFilterQuery.isEmpty
                            ? tr('Filter channels in this group...')
                            : _timelineFilterQuery,
                        style: TextStyle(
                            color: _timelineFilterQuery.isEmpty
                                ? Colors.white54
                                : Colors.white),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('Close filter'),
                      icon: const Icon(Icons.close,
                          color: Colors.white70, size: 18),
                      onPressed: _closeTimelineFilter,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: _TimelineVirtualKeyboard(
                    scope: _timelineKeyboardScope,
                    nodes: _timelineKeyboardNodes,
                    onChar: (c) => setState(() => _timelineFilterQuery += c),
                    onSpace: () => setState(() => _timelineFilterQuery += ' '),
                    onBackspace: () => setState(() {
                      if (_timelineFilterQuery.isNotEmpty) {
                        _timelineFilterQuery = _timelineFilterQuery.substring(
                            0, _timelineFilterQuery.length - 1);
                      }
                    }),
                    onClose: _closeTimelineFilter,
                    onExitDown: () =>
                        _timelineGuideKey.currentState?.focusEntry(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveRegion(PlaylistManager playlist, EpgService epg) {

    unawaited(playlist.ensureLiveChannelsLoaded());

    final playback = context.watch<PlaybackService>();

    final rawChannel = playback.currentChannel;

    final channel =
        rawChannel != null && (rawChannel.isLive || playback.catchup != null)
            ? rawChannel
            : null;

    if (context.watch<AppPreferences>().guideViewMode == 'timeline') {

      final previewRow = _timelineFilterActive
          ? _buildTimelineFilterBar(channel)
          : _compact

              ? Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                        width: 1.5),
                  ),
                  child: _buildTimelinePreviewBox(channel),
                )
              : LayoutBuilder(builder: (context, constraints) {

                  final fixedPreviewWidth = constraints.maxWidth.isFinite
                      ? (constraints.maxWidth / 2)
                          .clamp(0.0, _shortScreen ? 100 * 16 / 9 : 284.0)
                      : 284.0;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [

                      isDesktopTarget
                          ? Expanded(

                              flex: 2,
                              child: Container(
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.18),
                                      width: 1.5),
                                ),
                                child: _buildTimelinePreviewBox(channel),
                              ),
                            )

                          : _fullVideo
                              ? SizedBox(width: fixedPreviewWidth)
                              : Container(
                                  width: fixedPreviewWidth,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                        color: Colors.white
                                            .withValues(alpha: 0.18),
                                        width: 1.5),
                                  ),
                                  child: _buildTimelinePreviewBox(channel),
                                ),
                      Expanded(
                        flex: 1,

                        child: _fullVideo
                            ? const SizedBox.shrink()
                            : ValueListenableBuilder<(Channel?, EpgProgram?)>(
                                valueListenable: _guideFocus,
                                builder: (context, focus, _) => _GuideNowPanel(
                                  focusedChannel: focus.$1,
                                  focusedProgram: focus.$2,
                                  playingChannel: channel,
                                  epg: epg,
                                ),
                              ),
                      ),
                    ],
                  );
                });

      final prefs = context.watch<AppPreferences>();

      final threeRowFullVideo = _fullVideo &&
          !(prefs.guideExpanded && !_timelineFilterActive) &&
          !(_timelineFilterActive && prefs.isTelevision);
      final inCatchup = _effectiveLiveGroup(playlist) == _catchupGroupSentinel;
      final guide = Focus(
        focusNode: _guideHoldFocus,
        child: _TimelineGuide(
          key: _timelineGuideKey,
          holdFocus: _guideHoldFocus,
          rowDetails: _fullVideo && prefs.guideRowDetails,
          detailsGrow: threeRowFullVideo ? _guideDetailsGrow : null,
          channels: _filteredLiveChannelsForGuide(playlist),
          empty: _lockedGroupNotice(playlist),
          epg: epg,
          anchor: _guideAnchor,
          initialRow: _guideInitialRow,
          initialCursor: _guideInitialCursor,
          initialScrollTop: _guideInitialScrollTop,

          onShiftWindow: (anchor, row, cursor, {scrollTop}) {
            setState(() {

              if (anchor == null) _catchupJump = null;
              _guideAnchor = anchor;
              _guideInitialRow = row;
              _guideInitialCursor = cursor;
              _guideInitialScrollTop = scrollTop;
              _timelineGuideKey = GlobalKey();
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _guideInitialRow = null;
              _guideInitialCursor = null;
              _guideInitialScrollTop = null;
            });
          },
          onOpenCatchup: (channel, at) {
            if (_movingChannel != null) {
              _endChannelMove();
              return;
            }
            if (_selection.value != null) {
              _toggleSelected(channel);
              return;
            }
            if (_timelineFilterActive) _closeTimelineFilter();
            _previewOrOpenCatchup(channel, at, resume: true);
          },

          onOpen: (channel) {
            if (_movingChannel != null) {
              _endChannelMove();
              return;
            }
            if (_selection.value != null) {
              _toggleSelected(channel);
              return;
            }
            if (_timelineFilterActive) _closeTimelineFilter();
            _previewOrOpenChannel(channel);
          },
          movingChannelId: _movingChannel?.id,
          selection: _selection,
          playlistTags: !_mixFavorites,
          onFocusChanged: _onGuideFocusChanged,
          onShowOptions: _showChannelOptions,
          onWindowStale: () => setState(() => _timelineGuideKey = GlobalKey()),
          translucent: _fullVideo,
          filterFocusNode: _timelineFilterButtonFocusNode,
          onFilterToggle: _openTimelineFilter,

          dayFocusNode: inCatchup ? _catchupDayFocusNode : null,
          dayLabel: inCatchup ? _catchupDayLabel() : null,
          onPickDay: inCatchup ? _openCatchupDays : null,

          onReachedTop: () {
            if (!_timelineFilterActive) {
              _timelineFilterButtonFocusNode.requestFocus();
            } else if (context.read<AppPreferences>().isTelevision) {
              _timelineKeyboardNodes.first.first.requestFocus();
            } else {
              _timelineFilterFieldFocusNode.requestFocus();
            }
          },
        ),
      );

      if (_fullVideo && prefs.guideExpanded && !_timelineFilterActive) {
        return _fullVideoScrim(guide);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,

        children: _compact
            ? [
                if (_timelineFilterActive) ...[
                  SizedBox(height: 64, child: previewRow),
                  Divider(height: 12, color: _columnLineColor),
                ],
                Expanded(child: guide),
              ]
            : _timelineFilterActive &&
                    context.read<AppPreferences>().isTelevision
                ? [
                    SizedBox(height: 200, child: previewRow),
                    Divider(height: 12, color: _columnLineColor),
                    Expanded(child: _fullVideoScrim(guide)),
                  ]

                : isDesktopTarget
                    ? [

                        Expanded(flex: 1, child: previewRow),
                        Divider(height: 12, color: _columnLineColor),
                        Expanded(flex: 1, child: guide),
                      ]
                    : _fullVideo

                        ? [
                            Expanded(
                              child: LayoutBuilder(builder: (context, box) {
                                final height =
                                    _TimelineGuideState._rulerHeight +
                                        1 +

                                        (_compactUi
                                            ? 5 *
                                                _TimelineGuideState
                                                    ._compactUiRowHeight
                                            : 3 *
                                                (_largeUi
                                                    ? _TimelineGuideState
                                                        ._largeUiRowHeight
                                                    : _TimelineGuideState
                                                        ._normalRowHeight));

                                _guideDetailsGrow.limit = math.max(
                                    0.0, box.maxHeight - 12 - height - 24);
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: previewRow),
                                    const SizedBox(height: 12),
                                    ValueListenableBuilder<double>(
                                      valueListenable: _guideDetailsGrow,
                                      builder: (context, grow, child) =>
                                          SizedBox(
                                              height: height + grow,
                                              child: child),
                                      child: _fullVideoScrim(guide),
                                    ),
                                  ],
                                );
                              }),
                            ),
                          ]
                        : [
                            SizedBox(
                                height: _shortScreen ? 100 : 160,
                                child: previewRow),
                            Divider(height: 12, color: _columnLineColor),
                            Expanded(child: _fullVideoScrim(guide)),
                          ],
      );
    }

    if (_compact) return _buildLiveList(playlist);

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.18), width: 1.5),
      ),
      child: LayoutBuilder(builder: (context, box) {

        final cardWidth = math.min(440.0, box.maxWidth - 380 - 24);
        return TimedSubtree('region',
            child: Stack(
              children: [
                Positioned.fill(

                  child: _buildTimelinePreviewBox(channel),
                ),
                if (channel != null)
                  Positioned(

                    top: 12,
                    right: 12,
                    child: IconButton.filledTonal(
                      tooltip: tr('Full screen'),
                      icon: const Icon(Icons.fullscreen),
                      onPressed: () =>
                          unawaited(_openPreviewFullScreen(channel)),
                    ),
                  ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  width: 380,
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.62),

                    child: RefinedFinishBackdrop(
                      translucent: true,
                      child: TimedSubtree('list',
                          child: _timed(
                              'listMake', () => _buildLiveList(playlist))),
                    ),
                  ),
                ),

                Positioned(
                  top: 12,
                  left: 380 + 12,
                  child: GuideUpdatingCue(progress: epg.updating),
                ),

                if (cardWidth >= 220)
                  Positioned(
                    right: 12,
                    bottom: 12,
                    width: cardWidth,
                    height: 190,
                    child: IgnorePointer(
                      child: ValueListenableBuilder<Channel?>(
                        valueListenable: _liveListFocused,
                        builder: (context, focused, _) {
                          final shown = focused ?? channel;
                          if (shown == null) return const SizedBox.shrink();
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: _ProgramDetails(channel: shown, epg: epg),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ));
      }),
    );
  }

  void _toggleFavoriteWithFeedback(BuildContext context, Channel channel) {
    context.read<PlaylistManager>().toggleFavorite(channel);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(channel.isFavorite
          ? tr('Added to Favorites')
          : tr('Removed from Favorites')),
      duration: const Duration(seconds: 2),
    ));
  }

  void _toggleHiddenWithFeedback(BuildContext context, Channel channel) {
    final playlist = context.read<PlaylistManager>();
    playlist.toggleChannelHidden(channel);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(playlist.isChannelHidden(channel)
          ? tr(
              'Hidden — find it again in Settings > Playlist Manager > Hidden Channels')
          : tr('Unhidden')),
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _holdMovie(Channel movie) async {
    final watched = context.read<StorageService>().isFullyWatched(movie.id);
    final action = await showTitleHoldMenu(context,
        title: movie.name,
        isFavorite: movie.isFavorite,
        watched: watched,
        external: ExternalPlayer.instance.canOpen(movie),
        playOnTv:
            PlayOnTvItems.channel(context.read<PlaylistManager>(), movie));
    if (!mounted || action == null) return;
    if (action == TitleHoldAction.external) {
      await openInExternalPlayer(context, movie);
      if (mounted) setState(() {});
      return;
    }
    if (action == TitleHoldAction.favorite) {
      _toggleFavoriteWithFeedback(context, movie);
      return;
    }
    await setMovieWatched(context, movie,
        watched: action == TitleHoldAction.watched);
    if (mounted) setState(() {});
  }

  Future<void> _holdSeries(XtreamSeries series, {Channel? resume}) async {
    if (resume != null) {

      series.isFavorite =
          context.read<PlaylistManager>().isSeriesFavorited(series.id);
    }
    final playlist = context.read<PlaylistManager>();
    final action = await showTitleHoldMenu(context,
        title: series.name,
        isFavorite: series.isFavorite,
        external: resume != null && ExternalPlayer.instance.canOpen(resume),

        playOnTv:
            (resume == null ? null : PlayOnTvItems.channel(playlist, resume)) ??
                PlayOnTvItems.show(playlist, series));
    if (!mounted || action == null) return;
    if (action == TitleHoldAction.external && resume != null) {
      await openInExternalPlayer(context, resume);
      if (mounted) setState(() {});
      return;
    }
    if (action == TitleHoldAction.favorite) {
      _toggleSeriesFavoriteWithFeedback(context, series);
      return;
    }
    await setSeriesWatched(context, series,
        watched: action == TitleHoldAction.watched);
    if (mounted) setState(() {});
  }

  void _toggleSeriesFavoriteWithFeedback(
      BuildContext context, XtreamSeries series) {
    context.read<PlaylistManager>().toggleSeriesFavorite(series);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(series.isFavorite
          ? tr('Added to Favorites')
          : tr('Removed from Favorites')),
      duration: const Duration(seconds: 2),
    ));
  }

  Widget _buildLiveList(PlaylistManager playlist) {
    final channels = _currentLiveChannels(playlist);

    final labelPlaylists = !_mixFavorites &&
        (_selectedGroup ?? _effectiveLiveGroup(playlist)) ==
            _favoritesGroupSentinel &&
        channels.map((c) => c.playlistId).toSet().length > 1;

    if (channels.isEmpty) {
      final locked = _lockedGroupNotice(playlist);
      if (locked != null) return locked;
      return Center(
        child: Text(
          _selectedGroup == _favoritesGroupSentinel
              ? tr(
                  'No favorite channels yet — press Down while watching one to add it.')
              : _selectedGroup == _catchupGroupSentinel
                  ? tr('No channels with catch-up.')
                  : _selectedGroup == _recentGroupSentinel
                      ? tr('No channels added in the last 14 days.')
                      : tr('No channels found.'),
          textAlign: TextAlign.center,
        ),
      );
    }

    return Consumer<PlaybackService>(
      builder: (context, playback, _) => ListView.builder(

        key: ValueKey(
            '$_tab::${_selectedGroup ?? _effectiveLiveGroup(playlist)}'),
        controller: _liveListController,
        itemCount: channels.length,
        itemBuilder: (context, i) {
          final channel = channels[i];
          final row = TimedSubtree('row',
              child:
                  _timed('rowMake', () => _buildLiveRow(playback, channel, i)));
          if (!labelPlaylists ||
              (i > 0 && channels[i - 1].playlistId == channel.playlistId)) {
            return row;
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PlaylistDividerRow(
                name: playlist.playlistNameFor(channel.playlistId),
                collapsed: false,
              ),
              row,
            ],
          );
        },
      ),
    );
  }

  Widget _buildLiveRow(PlaybackService playback, Channel channel, int i) {
    final isSelected = playback.liveChannel?.id == channel.id;
    final isMoving = _movingChannel?.id == channel.id;

    final logoOnly = _logosOnly && (channel.logoUrl?.isNotEmpty ?? false);
    final logoWidth = logoOnly ? _liveLogoSize * 2 : _liveLogoSize;
    final row = HoldToActivate(
      onTap: () => isMoving
          ? _endChannelMove()
          : _selection.value != null
              ? _toggleSelected(channel)
              : _previewOrOpenChannel(channel),
      onHold: () => isMoving ? _endChannelMove() : _showChannelOptions(channel),
      child: _SelectableRow(
        selected: isSelected || isMoving,
        focusNode: isMoving
            ? _movingChannelFocusNode
            : isSelected
                ? _currentChannelFocusNode
                : (i == 0 ? _firstLiveChannelFocusNode : null),
        onTap: () => isMoving
            ? _endChannelMove()
            : _selection.value != null
                ? _toggleSelected(channel)
                : _previewOrOpenChannel(channel),
        onLongPress: () =>
            isMoving ? _endChannelMove() : _showChannelOptions(channel),
        leading: SizedBox(
          width: logoWidth,
          height: _liveLogoSize,
          child: (channel.logoUrl != null && channel.logoUrl!.isNotEmpty)
              ? CachedNetworkImage(
                  imageUrl: channel.logoUrl!,
                  fit: BoxFit.contain,

                  memCacheWidth:
                      (logoWidth * MediaQuery.of(context).devicePixelRatio)
                          .round(),

                  errorWidget: (_, __, ___) => logoOnly
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: Text(channel.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11)))
                      : const Icon(Icons.tv))
              : const Icon(Icons.tv),
        ),
        label: channel.name,

        labelBuilder: logoOnly
            ? (style) =>                 _CurrentProgramLine(
                channelId: channel.epgId,
                channelName: channel.name,
                channelGroup: channel.group,
                style: style)
            : null,

        subtitle: logoOnly
            ? null
            : _CurrentProgramLine(
                channelId: channel.epgId,
                channelName: channel.name,
                channelGroup: channel.group),
        trailing: ExcludeFocus(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RecDot(channel: channel),
              Real4kTag(channelId: channel.id),
              _SelectionCheck(_selection, channel.id),
              if (isMoving)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.swap_vert, color: Colors.amber),
                ),

            ],
          ),
        ),
      ),
    );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (has) {
        if (has) {
          _liveListFocused.value = channel;
          _scheduleFocusPreview(
              channel, () => _liveListFocused.value?.id == channel.id);
        } else if (_liveListFocused.value?.id == channel.id) {
          _liveListFocused.value = null;
        }
      },
      child: row,
    );
  }

  Widget? _buildContinueWatchingRow(
      {required String idPrefix, required void Function(Channel) onTap}) {
    final playback = context.watch<PlaybackService>();
    final storage = context.read<StorageService>();
    final playlist = context.read<PlaylistManager>();
    var items = playback.recentlyPlayed
        .where((c) =>
            c.rawId.startsWith(idPrefix) && storage.getLastPosition(c.id) > 0)
        .toList();

    final isEpisodes = idPrefix == 'xt_ep_';
    if (isEpisodes) {
      final seenSeries = <int>{};
      items = [
        for (final c in items)
          if (c.seriesId == null || seenSeries.add(c.seriesId!)) c
      ];
    } else {
      items = TrackerSync.instance.withPausedMovies(items, storage);
    }

    if (items.isEmpty) return null;
    return KeyedSubtree(
      key: _continueWatchingRowKey,
      child: _CategoryRow<Channel>(
        title: tr('Continue Watching'),
        items: items,
        itemBuilder: (c, index) {

          final asSeries = isEpisodes && c.seriesId != null;
          final title = asSeries ? (c.seriesName ?? c.name) : c.name;
          final imageUrl =
              asSeries ? (c.seriesCoverUrl ?? c.logoUrl) : c.logoUrl;
          XtreamSeries show() => XtreamSeries(
                seriesId: c.seriesId!,
                playlistId: c.playlistId,
                name: c.seriesName ?? c.name,
                categoryId: '',
                coverUrl: c.seriesCoverUrl,
              );
          return PosterCard(
            title: title,
            imageUrl: imageUrl,
            rating: c.rating,
            watched: storage.isFullyWatched(c.id),
            progressFraction: storage.getWatchedFraction(c.id),
            cardWidth: _browsePosterWidth,
            cardPosterHeight: _browsePosterHeight,
            wideStyle: _wideBrowseCards,
            backdropUrl: asSeries ? null : c.anyBackdropUrl,
            artKey: c.id,
            loadBackdrop: asSeries ? null : _movieBackdropLoader(c),
            tapToPreview: _touchPreview,
            focusNode: index == 0 ? _continueWatchingFirstFocusNode : null,

            onToggleFavorite: () =>
                asSeries ? _holdSeries(show(), resume: c) : _holdMovie(c),
            onTap: () => asSeries ? _openSeries(show()) : onTap(c),
            onFocusGained: () {

              if (asSeries) {
                final series = XtreamSeries(
                  seriesId: c.seriesId!,
                  playlistId: c.playlistId,
                  name: c.seriesName ?? c.name,
                  categoryId: '',
                  coverUrl: c.seriesCoverUrl,
                );
                _updateBrowseFocus(
                  playlist: playlist,
                  id: series.id,
                  title: title,
                  imageUrl: imageUrl,
                  backdropUrl: c.backdropUrl ?? series.anyBackdropUrl,
                  backdropOf: () => series.anyBackdropUrl,
                  fetchDescription: () =>
                      playlist.getHeroSeriesDescription(series),
                );
              } else if (idPrefix == 'xt_vod_') {
                _updateBrowseFocus(
                  playlist: playlist,
                  id: c.id,
                  title: title,
                  imageUrl: imageUrl,
                  backdropUrl: c.anyBackdropUrl,
                  backdropOf: () => c.anyBackdropUrl,
                  fetchDescription: () => playlist.getHeroVodDescription(c),
                );
              } else {

                _updateBrowseFocus(
                  playlist: playlist,
                  id: c.id,
                  title: title,
                  imageUrl: imageUrl,
                  backdropUrl: c.backdropUrl,
                  fetchDescription: () => Future.value(null),
                );
              }
              _ensureRowVisible(_continueWatchingRowKey);

              _setFocusedBrowseRow(0);
            },
          );
        },
      ),
    );
  }

  static const _watchListRowTitle = '__watch_list__';

  void _watchListChanged() {
    if (mounted) setState(() {});
  }

  List<WatchListItem> _watchListFor(String tab) => [
        for (final i in WatchList.instance.load(context.read<StorageService>()))
          if (tab == 'Movies'
              ? i.channel != null && !i.channel!.isLive
              : i.series != null)
            i
      ];

  Future<void> _watchListMenu(WatchListItem item) =>
      showWatchListItemMenu(context, item);

  Widget? _buildWatchListRow<T>({
    required List<T> items,
    required int rowIndex,
    required Widget Function(T item, _FavoriteCardExtras extras) card,
  }) {
    if (items.isEmpty) return null;
    final rowKey = _keyForGroup('', _watchListRowTitle);
    return KeyedSubtree(
      key: rowKey,
      child: _CategoryRow<T>(
        title: tr('Watch list'),
        items: items,
        itemBuilder: (item, index) => card(
          item,
          (
            focusNode: index == 0
                ? _firstPosterFocusNodeForGroup('', _watchListRowTitle)
                : null,
            onFocused: () {
              _ensureRowVisible(rowKey);
              _setFocusedBrowseRow(rowIndex);
            },
            row: (playlistId: '', title: _watchListRowTitle),
          ),
        ),
      ),
    );
  }

  static const _favoritesRowTitle = '__favorites__';

  ({List<Widget> rows, List<({String playlistId, String title})> keys})
      _buildFavoritesBrowseRows<T>({
    required List<T> items,
    required int firstRowIndex,
    required String Function(T) playlistIdOf,
    required String Function(T) nameOf,
    required Widget Function(T item, _FavoriteCardExtras extras) card,
    String rowTitle = _favoritesRowTitle,
    String? label,
  }) {
    final title = label ?? tr('Favourites');
    final chunks = <List<T>>[];
    if (_mixFavorites) {

      if (items.isNotEmpty) chunks.add(_sortedByName(items, nameOf));
    } else {
      for (final item in items) {
        if (chunks.isEmpty ||
            playlistIdOf(chunks.last.first) != playlistIdOf(item)) {
          chunks.add([item]);
        } else {
          chunks.last.add(item);
        }
      }
    }
    final playlist = context.read<PlaylistManager>();
    final rows = <Widget>[];
    final keys = <({String playlistId, String title})>[];
    for (final (i, chunk) in chunks.indexed) {
      final playlistId = playlistIdOf(chunk.first);
      final rowKey = _keyForGroup(playlistId, rowTitle);
      final rowIndex = firstRowIndex + i;
      final name = playlist.playlistNameFor(playlistId);
      keys.add((playlistId: playlistId, title: rowTitle));
      rows.add(KeyedSubtree(
        key: rowKey,
        child: _CategoryRow<T>(
          title:
              chunks.length > 1 && name.isNotEmpty ? '$title · $name' : title,
          items: chunk,
          itemBuilder: (item, index) => card(
            item,
            (
              focusNode: index == 0
                  ? _firstPosterFocusNodeForGroup(playlistId, rowTitle)
                  : null,
              onFocused: () {
                _ensureRowVisible(rowKey);
                _setFocusedBrowseRow(rowIndex);
              },
              row: (playlistId: playlistId, title: rowTitle),
            ),
          ),
        ),
      ));
    }
    return (rows: rows, keys: keys);
  }

  static const _favouriteMoviesRowTitle = '__favourite_movies__';
  static const _favouriteShowsRowTitle = '__favourite_shows__';

  Widget _buildFavouritesBrowse(PlaylistManager playlist) {
    unawaited(playlist.ensureFavoriteCatalogLoaded());
    final prefs = context.read<AppPreferences>();
    final storage = context.read<StorageService>();
    PosterCard movieCard(Channel c, _FavoriteCardExtras x,
            {bool plot = true}) =>
        PosterCard(
          title: c.name,
          imageUrl: c.logoUrl,
          rating: c.rating,
          watched: storage.isFullyWatched(c.id),
          progressFraction: storage.getWatchedFraction(c.id),
          cardWidth: _browsePosterWidth,
          cardPosterHeight: _browsePosterHeight,
          wideStyle: _wideBrowseCards,
          backdropUrl: c.anyBackdropUrl,
          artKey: c.id,
          loadBackdrop: _movieBackdropLoader(c),
          tapToPreview: _touchPreview,
          focusNode: x.focusNode,
          isFavorite: true,
          onToggleFavorite: () => _holdMovie(c),
          onTap: () => _openMovie(c,
              groupPlaylistId: x.row.playlistId, groupTitle: x.row.title),
          onFocusGained: () {
            _updateBrowseFocus(
              playlist: playlist,
              id: c.id,
              title: c.name,
              imageUrl: c.logoUrl,
              backdropUrl: plot ? c.anyBackdropUrl : c.backdropUrl,
              backdropOf: plot ? () => c.anyBackdropUrl : null,

              fetchDescription: plot
                  ? () => playlist.getHeroVodDescription(c)
                  : () => Future.value(null),
            );
            x.onFocused();
          },
        );
    final movies = _buildFavoritesBrowseRows<Channel>(
      items: prefs.hideMovies ? const [] : playlist.favoriteMovies,
      firstRowIndex: 0,
      rowTitle: _favouriteMoviesRowTitle,
      label: tr('Movies'),
      playlistIdOf: (c) => c.playlistId,
      nameOf: (c) => c.name,
      card: movieCard,
    );

    final shows = playlist.hasCatalogDb
        ? _buildFavoritesBrowseRows<XtreamSeries>(
            items: prefs.hideShows ? const [] : playlist.favoriteSeries,
            firstRowIndex: movies.rows.length,
            rowTitle: _favouriteShowsRowTitle,
            label: tr('TV Shows'),
            playlistIdOf: (s) => s.playlistId,
            nameOf: (s) => s.name,
            card: (s, x) => PosterCard(
              title: s.name,
              imageUrl: s.coverUrl,
              rating: s.rating,
              cardWidth: _browsePosterWidth,
              cardPosterHeight: _browsePosterHeight,
              wideStyle: _wideBrowseCards,
              backdropUrl: s.anyBackdropUrl,
              artKey: s.id,
              loadBackdrop: _seriesBackdropLoader(s),
              tapToPreview: _touchPreview,
              focusNode: x.focusNode,
              isFavorite: true,
              onToggleFavorite: () => _holdSeries(s),
              onTap: () => _openSeries(s,
                  groupPlaylistId: x.row.playlistId, groupTitle: x.row.title),
              onFocusGained: () {
                _updateBrowseFocus(
                  playlist: playlist,
                  id: s.id,
                  title: s.name,
                  imageUrl: s.coverUrl,
                  backdropUrl: s.anyBackdropUrl,
                  backdropOf: () => s.anyBackdropUrl,
                  fetchDescription: () => playlist.getHeroSeriesDescription(s),
                );
                x.onFocused();
              },
            ),
          )
        : _buildFavoritesBrowseRows<Channel>(
            items: prefs.hideShows ? const [] : playlist.favoriteShowChannels,
            firstRowIndex: movies.rows.length,
            rowTitle: _favouriteShowsRowTitle,
            label: tr('TV Shows'),
            playlistIdOf: (c) => c.playlistId,
            nameOf: (c) => c.name,
            card: (c, x) => movieCard(c, x, plot: false),
          );
    final rows = [...movies.rows, ...shows.rows];

    _browseRowKeys = [...movies.keys, ...shows.keys];
    return _buildBrowseScaffold(
      rows: rows,
      emptyText: rows.isEmpty ? tr('No favourites yet.') : null,
    );
  }

  Widget _buildMoviesBrowse(PlaylistManager playlist) {
    if (_showFavorites) unawaited(playlist.ensureFavoriteCatalogLoaded());

    final storage = context.read<StorageService>();
    final visibleGroups = _withoutHiddenPlaylists(
        playlist.vodGroups.where((g) => !g.isHidden), 'vod');

    for (final entry
        in _groupByPlaylist(visibleGroups.where((g) => g.channels.isEmpty))) {
      unawaited(playlist.ensureCategoriesLoaded(
          entry.playlistId, entry.groups.map((g) => g.title), 'vod'));
    }
    if (_showWhatsNew) {
      return _WhatsNewCarousel<Channel>(

        loadItems: () => playlist.whatsNewVod(limit: 10),
        titleOf: (c) => c.name,
        imageUrlOf: (c) => c.posterUrl ?? c.logoUrl,
        backdropUrlOf: (c) => c.anyBackdropUrl,
        ratingOf: (c) => c.rating,
        yearOf: (c) => c.knownYear,
        art: _whatsNewArt,
        ownBackdrop: _compact,

        prefetch: playlist.getHeroVodDescription,
        onOpen: _openMovie,
        playFocusNode: _moviesWhatsNewPlayFocusNode,
        emptyText: tr('No recently added movies yet'),
      );
    }

    final groupsWithItems = visibleGroups
        .where((g) =>
            g.channels.isNotEmpty &&
            (!_showFavorites ||
                playlist.isGroupFavorited(g.playlistId, g.title)))
        .toList();
    final continueRow = _showFavorites
        ? null
        : _buildContinueWatchingRow(idPrefix: 'xt_vod_', onTap: _openMovie);
    final watchItems =
        _showFavorites ? const <WatchListItem>[] : _watchListFor('Movies');
    final watchRow = _buildWatchListRow<WatchListItem>(
      items: watchItems,
      rowIndex: continueRow != null ? 1 : 0,
      card: (i, x) {
        final c = i.channel!;
        return PosterCard(
          title: c.name,
          imageUrl: c.logoUrl,
          rating: c.rating,
          watched: i.isDone || storage.isFullyWatched(c.id),
          progressFraction: storage.getWatchedFraction(c.id),
          cardWidth: _browsePosterWidth,
          cardPosterHeight: _browsePosterHeight,
          wideStyle: _wideBrowseCards,
          backdropUrl: c.anyBackdropUrl,
          artKey: c.id,
          loadBackdrop: _movieBackdropLoader(c),
          tapToPreview: _touchPreview,
          focusNode: x.focusNode,
          onToggleFavorite: () => _watchListMenu(i),
          onTap: () => _openMovie(c),
          onFocusGained: () {
            _updateBrowseFocus(
              playlist: playlist,
              id: c.id,
              title: c.name,
              imageUrl: c.logoUrl,
              backdropUrl: c.anyBackdropUrl,
              backdropOf: () => c.anyBackdropUrl,
              fetchDescription: () => playlist.getHeroVodDescription(c),
            );
            x.onFocused();
          },
        );
      },
    );
    final aboveFavorites =
        (continueRow != null ? 1 : 0) + (watchRow != null ? 1 : 0);
    final groupSuffix = _favoriteGroupSuffix(groupsWithItems);
    final favorites = _buildFavoritesBrowseRows<Channel>(
      items: _showFavorites ? playlist.favoriteMovies : const [],
      firstRowIndex: aboveFavorites,
      playlistIdOf: (c) => c.playlistId,
      nameOf: (c) => c.name,
      card: (c, x) => PosterCard(
        title: c.name,
        imageUrl: c.logoUrl,
        rating: c.rating,
        watched: storage.isFullyWatched(c.id),
        progressFraction: storage.getWatchedFraction(c.id),
        cardWidth: _browsePosterWidth,
        cardPosterHeight: _browsePosterHeight,
        wideStyle: _wideBrowseCards,
        backdropUrl: c.anyBackdropUrl,
        artKey: c.id,
        loadBackdrop: _movieBackdropLoader(c),
        tapToPreview: _touchPreview,
        focusNode: x.focusNode,
        isFavorite: true,
        onToggleFavorite: () => _holdMovie(c),
        onTap: () => _openMovie(c),
        onFocusGained: () {
          _updateBrowseFocus(
            playlist: playlist,
            id: c.id,
            title: c.name,
            imageUrl: c.logoUrl,
            backdropUrl: c.anyBackdropUrl,
            backdropOf: () => c.anyBackdropUrl,
            fetchDescription: () => playlist.getHeroVodDescription(c),
          );
          x.onFocused();
        },
      ),
    );
    final topRows = aboveFavorites + favorites.rows.length;

    _browseRowKeys = [
      if (continueRow != null) null,
      if (watchRow != null) (playlistId: '', title: _watchListRowTitle),
      ...favorites.keys,
      for (final group in groupsWithItems)
        (playlistId: group.playlistId, title: group.title),
    ];
    return _buildBrowseScaffold(
      rows: [
        if (continueRow != null) continueRow,
        if (watchRow != null) watchRow,
        ...favorites.rows,
        for (final (groupIndex, group) in groupsWithItems.indexed)
          KeyedSubtree(
            key: _keyForGroup(group.playlistId, group.title),
            child: _CategoryRow<Channel>(

              title:
                  '${group.title} (${playlist.vodCategoryTotalCount(group.playlistId, group.title) ?? group.channels.length})${groupSuffix(group)}',
              items: group.channels,
              itemBuilder: (c, index) => PosterCard(
                title: c.name,
                imageUrl: c.logoUrl,
                rating: c.rating,
                watched: storage.isFullyWatched(c.id),
                progressFraction: storage.getWatchedFraction(c.id),
                cardWidth: _browsePosterWidth,
                cardPosterHeight: _browsePosterHeight,
                wideStyle: _wideBrowseCards,
                backdropUrl: c.anyBackdropUrl,
                artKey: c.id,
                loadBackdrop: _movieBackdropLoader(c),
                tapToPreview: _touchPreview,
                focusNode: index == 0
                    ? _firstPosterFocusNodeForGroup(
                        group.playlistId, group.title)
                    : null,
                isFavorite: c.isFavorite,
                onToggleFavorite: () => _holdMovie(c),
                onTap: () => _openMovie(c,
                    groupPlaylistId: group.playlistId, groupTitle: group.title),
                onFocusGained: () {
                  _updateBrowseFocus(
                    playlist: playlist,
                    id: c.id,
                    title: c.name,
                    imageUrl: c.logoUrl,
                    backdropUrl: c.anyBackdropUrl,
                    backdropOf: () => c.anyBackdropUrl,
                    fetchDescription: () => playlist.getHeroVodDescription(c),
                  );
                  _ensureRowVisible(
                      _keyForGroup(group.playlistId, group.title));
                  _setFocusedBrowseRow(topRows + groupIndex);
                },
              ),
            ),
          ),
      ],
      emptyText: _showFavorites
          ? (groupsWithItems.isEmpty && favorites.rows.isEmpty
              ? tr(
                  'No favourites yet. Hold Select on a poster or a group to add one.')
              : null)
          : groupsWithItems.isEmpty
              ? tr('Loading movie categories...')
              : null,
    );
  }

  String Function(M3uGroup) _favoriteGroupSuffix(List<M3uGroup> groups) {
    if (!_showFavorites || groups.map((g) => g.playlistId).toSet().length < 2) {
      return (_) => '';
    }
    final playlist = context.read<PlaylistManager>();
    return (g) {
      final name = playlist.playlistNameFor(g.playlistId);
      return name.isEmpty ? '' : ' · $name';
    };
  }

  Iterable<({String playlistId, List<M3uGroup> groups})> _groupByPlaylist(
      Iterable<M3uGroup> groups) {
    final byId = <String, List<M3uGroup>>{};
    for (final g in groups) {
      byId.putIfAbsent(g.playlistId, () => []).add(g);
    }
    return byId.entries.map((e) => (playlistId: e.key, groups: e.value));
  }

  Widget _buildShowsBrowse(PlaylistManager playlist) {
    if (_showFavorites) unawaited(playlist.ensureFavoriteCatalogLoaded());

    debugPrint('BuildShows at ${DateTime.now().toIso8601String()}');
    final groups = _withoutHiddenPlaylists(
        playlist.seriesGroups.where((g) => !g.isHidden), 'series');
    final rows = <Widget>[];

    final continueRow = _showFavorites
        ? null
        : _buildContinueWatchingRow(idPrefix: 'xt_ep_', onTap: _selectChannel);
    if (continueRow != null) rows.add(continueRow);

    final rowKeys = <({String playlistId, String title})?>[
      if (continueRow != null) null,
    ];
    final watchRow = _buildWatchListRow<WatchListItem>(
      items:
          _showFavorites ? const <WatchListItem>[] : _watchListFor('TV Shows'),
      rowIndex: rows.length,
      card: (i, x) {
        final s = i.series!;
        return PosterCard(
          title: s.name,
          imageUrl: s.coverUrl,
          rating: s.rating,
          watched: i.isDone,
          cardWidth: _browsePosterWidth,
          cardPosterHeight: _browsePosterHeight,
          wideStyle: _wideBrowseCards,
          backdropUrl: s.anyBackdropUrl,
          artKey: s.id,
          loadBackdrop: _seriesBackdropLoader(s),
          tapToPreview: _touchPreview,
          focusNode: x.focusNode,
          onToggleFavorite: () => _watchListMenu(i),
          onTap: () => _openSeries(s),
          onFocusGained: () {
            _updateBrowseFocus(
              playlist: playlist,
              id: s.id,
              title: s.name,
              imageUrl: s.coverUrl,
              backdropUrl: s.anyBackdropUrl,
              backdropOf: () => s.anyBackdropUrl,
              fetchDescription: () => playlist.getHeroSeriesDescription(s),
            );
            x.onFocused();
          },
        );
      },
    );
    if (watchRow != null) {
      rows.add(watchRow);
      rowKeys.add((playlistId: '', title: _watchListRowTitle));
    }
    final favorites = playlist.hasCatalogDb
        ? _buildFavoritesBrowseRows<XtreamSeries>(
            items: _showFavorites ? playlist.favoriteSeries : const [],
            firstRowIndex: rows.length,
            playlistIdOf: (s) => s.playlistId,
            nameOf: (s) => s.name,
            card: (s, x) => PosterCard(
              title: s.name,
              imageUrl: s.coverUrl,
              rating: s.rating,
              cardWidth: _browsePosterWidth,
              cardPosterHeight: _browsePosterHeight,
              wideStyle: _wideBrowseCards,
              backdropUrl: s.anyBackdropUrl,
              artKey: s.id,
              loadBackdrop: _seriesBackdropLoader(s),
              tapToPreview: _touchPreview,
              focusNode: x.focusNode,
              isFavorite: true,
              onToggleFavorite: () => _holdSeries(s),
              onTap: () => _openSeries(s),
              onFocusGained: () {
                _updateBrowseFocus(
                  playlist: playlist,
                  id: s.id,
                  title: s.name,
                  imageUrl: s.coverUrl,
                  backdropUrl: s.anyBackdropUrl,
                  backdropOf: () => s.anyBackdropUrl,
                  fetchDescription: () => playlist.getHeroSeriesDescription(s),
                );
                x.onFocused();
              },
            ),
          )
        : _buildFavoritesBrowseRows<Channel>(
            items: _showFavorites ? playlist.favoriteShowChannels : const [],
            firstRowIndex: rows.length,
            playlistIdOf: (c) => c.playlistId,
            nameOf: (c) => c.name,
            card: (c, x) => PosterCard(
              title: c.name,
              imageUrl: c.logoUrl,
              cardWidth: _browsePosterWidth,
              cardPosterHeight: _browsePosterHeight,
              wideStyle: _wideBrowseCards,
              backdropUrl: c.anyBackdropUrl,
              artKey: c.id,
              loadBackdrop: _movieBackdropLoader(c),
              tapToPreview: _touchPreview,
              focusNode: x.focusNode,
              isFavorite: true,
              onToggleFavorite: () => _holdMovie(c),
              onTap: () => _openMovie(c),
              onFocusGained: () {
                _updateBrowseFocus(
                  playlist: playlist,
                  id: c.id,
                  title: c.name,
                  imageUrl: c.logoUrl,
                  backdropUrl: c.backdropUrl,
                  fetchDescription: () => Future.value(null),
                );
                x.onFocused();
              },
            ),
          );
    rows.addAll(favorites.rows);
    rowKeys.addAll(favorites.keys);

    final emptyGroups = groups.where((g) => playlist
        .visibleSeries(playlistId: g.playlistId, categoryName: g.title)
        .isEmpty);
    for (final entry in _groupByPlaylist(emptyGroups)) {
      unawaited(playlist.ensureCategoriesLoaded(
          entry.playlistId, entry.groups.map((g) => g.title), 'series'));
    }
    if (_showWhatsNew) {
      return _WhatsNewCarousel<XtreamSeries>(
        loadItems: () => playlist.whatsNewSeries(limit: 10),
        titleOf: (s) => s.name,
        imageUrlOf: (s) => s.posterUrl ?? s.coverUrl,
        backdropUrlOf: (s) => s.anyBackdropUrl,
        ratingOf: (s) => s.rating,
        yearOf: (s) => s.knownYear,
        art: _whatsNewArt,
        ownBackdrop: _compact,
        prefetch: playlist.getHeroSeriesDescription,
        onOpen: _openSeries,
        playFocusNode: _showsWhatsNewPlayFocusNode,
        emptyText: tr('No recently added shows yet'),
      );
    }

    final shownGroups = _showFavorites
        ? groups
            .where((g) => playlist.isGroupFavorited(g.playlistId, g.title))
            .toList()
        : groups;
    final groupSuffix = _favoriteGroupSuffix(shownGroups);
    for (final group in shownGroups) {
      final items = playlist.visibleSeries(
          playlistId: group.playlistId, categoryName: group.title);
      if (items.isEmpty) continue;
      final rowIndex = rowKeys.length;
      rowKeys.add((playlistId: group.playlistId, title: group.title));
      rows.add(KeyedSubtree(
        key: _keyForGroup(group.playlistId, group.title),
        child: _CategoryRow<XtreamSeries>(

          title:
              '${group.title} (${playlist.seriesCategoryTotalCount(group.playlistId, group.title) ?? items.length})${groupSuffix(group)}',
          items: items,
          itemBuilder: (s, index) => PosterCard(
            title: s.name,
            imageUrl: s.coverUrl,
            rating: s.rating,
            cardWidth: _browsePosterWidth,
            cardPosterHeight: _browsePosterHeight,
            wideStyle: _wideBrowseCards,
            backdropUrl: s.anyBackdropUrl,
            artKey: s.id,
            loadBackdrop: _seriesBackdropLoader(s),
            tapToPreview: _touchPreview,
            focusNode: index == 0
                ? _firstPosterFocusNodeForGroup(group.playlistId, group.title)
                : null,
            isFavorite: s.isFavorite,
            onToggleFavorite: () => _holdSeries(s),
            onTap: () => _openSeries(s,
                groupPlaylistId: group.playlistId, groupTitle: group.title),
            onFocusGained: () {
              _updateBrowseFocus(
                playlist: playlist,
                id: s.id,
                title: s.name,
                imageUrl: s.coverUrl,
                backdropUrl: s.anyBackdropUrl,
                backdropOf: () => s.anyBackdropUrl,
                fetchDescription: () => playlist.getHeroSeriesDescription(s),
              );
              _ensureRowVisible(_keyForGroup(group.playlistId, group.title));
              _setFocusedBrowseRow(rowIndex);
            },
          ),
        ),
      ));
    }
    _browseRowKeys = rowKeys;
    return _buildBrowseScaffold(
      rows: rows,
      emptyText: rows.isEmpty
          ? (_showFavorites
              ? tr(
                  'No favourites yet. Hold Select on a poster or a group to add one.')
              : tr('Loading TV show categories...'))
          : null,
    );
  }

  Widget _buildBrowseScaffold({required List<Widget> rows, String? emptyText}) {
    return Column(
      children: [
        _BrowseHero(
            title: _focusedTitle == null
                ? null
                : cleanDisplayTitle(_focusedTitle!),
            imageUrl: _focusedArtPending ? null : _focusedImageUrl,
            backdropUrl: _focusedBackdropUrl,
            description: _focusedDescription),
        Expanded(
          child: emptyText != null
              ? Center(child: Text(emptyText))
              : ListView.builder(
                  controller: _browseScrollController,
                  itemCount: rows.length,

                  itemExtent: _categoryRowHeight,
                  itemBuilder: (context, i) => rows[i],
                ),
        ),
      ],
    );
  }
}

typedef _FavoriteCardExtras = ({
  FocusNode? focusNode,
  VoidCallback onFocused,
  ({String playlistId, String title}) row,
});

class _SlideSteadyWidth extends StatefulWidget {
  const _SlideSteadyWidth(
      {required this.enabled, required this.columnsWidth, required this.child});

  final bool enabled;

  final double columnsWidth;
  final Widget child;

  @override
  State<_SlideSteadyWidth> createState() => _SlideSteadyWidthState();
}

class _SlideSteadyWidthState extends State<_SlideSteadyWidth> {

  double? _rowWidth;
  double? _slot;

  double? _held;

  Timer? _giveUp;

  @override
  void didUpdateWidget(_SlideSteadyWidth old) {
    super.didUpdateWidget(old);
    final row = _rowWidth, slot = _slot;
    if (!widget.enabled) {
      _held = null;
      return;
    }
    if (widget.columnsWidth == old.columnsWidth ||
        row == null ||
        slot == null) {
      return;
    }
    _held = math.max(_held ?? slot, row - widget.columnsWidth);
    _giveUp?.cancel();
    _giveUp = Timer(const Duration(milliseconds: 400), () {
      if (mounted && _held != null) setState(() => _held = null);
    });
  }

  @override
  void dispose() {
    _giveUp?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
        child: LayoutBuilder(builder: (context, constraints) {
          final slot = constraints.maxWidth;
          _slot = slot;
          final row = _rowWidth;
          if (_held != null &&
              row != null &&
              (slot - (row - widget.columnsWidth)).abs() < 0.5) {
            _held = null;
          }
          if (_held == null) _rowWidth = slot + widget.columnsWidth;
          final width = _held ?? slot;
          return OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: width,
            maxWidth: width,
            child: widget.child,
          );
        }),
      );
}

class _SelectableRow extends StatefulWidget {
  const _SelectableRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.collapsed = false,
    this.icon,
    this.leading,
    this.subtitle,
    this.trailing,
    this.fontSize,
    this.focusNode,
    this.onHighlight,
    this.labelBuilder,
    this.tint,
    this.liveStyleId,
  });

  final String label;

  final Color? tint;
  final String? liveStyleId;

  final Widget Function(TextStyle style)? labelBuilder;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  final VoidCallback? onHighlight;
  final VoidCallback? onLongPress;
  final IconData? icon;
  final Widget? leading;
  final Widget? subtitle;
  final Widget? trailing;

  final FocusNode? focusNode;

  final double? fontSize;

  @override
  State<_SelectableRow> createState() => _SelectableRowState();
}

class _SelectableRowState extends State<_SelectableRow> {
  bool _focused = false;

  Widget _label(TextStyle style) =>
      widget.labelBuilder?.call(style) ??
      WholeWordsText(widget.label,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: style);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final isPlaying = widget.selected && !_focused;
    final unfocusedColor =
        isPlaying ? Colors.transparent : Colors.white.withValues(alpha: 0.04);

    final quiet = FocusLook.of(context);
    final focusedForeground = FocusLook.focusedText(context, scheme.primary);
    final foregroundColor = _focused
        ? focusedForeground
        : (isPlaying && !quiet ? scheme.primary : Colors.white);

    final iconColor = quiet
        ? (_focused || isPlaying ? Colors.white : Colors.white70)
        : (_focused || isPlaying)
            ? scheme.tertiary
            : Colors.white70;
    final leadingWidget = widget.leading ??
        Icon(widget.icon, color: iconColor, size: _rowIconSize);

    final fontSize = _compactUi ? (widget.fontSize ?? 14) - 1 : widget.fontSize;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: _rowOuterPadding),
      child: Container(

        decoration: quiet
            ? (_focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: FocusLook.tint)
                : widget.selected
                    ? FocusLook.selectedBar(scheme.primary,
                        base: BoxDecoration(
                            borderRadius: BorderRadius.circular(8)))
                    : BoxDecoration(borderRadius: BorderRadius.circular(8)))
            : RefinedFinish.decorate(
            context,
            BoxDecoration(
              borderRadius: BorderRadius.circular(8),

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
                          color: scheme.primary.withValues(alpha: 0.35),
                          blurRadius: 10)
                    ]
                  : const []),
            ),
            focused: _focused),

        child: MinimalGlassFocus(
          active: RefinedFinish.of(context) && _focused,
          borderRadius: 8,
          child: Material(
            color: _focused ? Colors.transparent : unfocusedColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),

              side: _focused
                  ? (quiet
                      ? const BorderSide(
                          color: FocusLook.outline,
                          width: FocusLook.outlineWidth)
                      : BorderSide(color: scheme.primary, width: 2.5))
                  : widget.selected && !quiet
                      ? BorderSide(color: scheme.primary, width: 1.5)
                      : BorderSide.none,
            ),
            child: InkWell(
              focusNode: widget.focusNode,
              borderRadius: BorderRadius.circular(8),
              focusColor: quiet ? Colors.transparent : null,
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              onFocusChange: (f) {
                setState(() => _focused = f);
                if (f) _ensureVisible(context);
                if (f) widget.onHighlight?.call();
              },
              child: _StyledRowBox(
                  liveStyleId: widget.liveStyleId,

                  animate: _focused && !quiet,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    gradient: widget.tint == null || _focused
                        ? null
                        : groupColorFade(widget.tint!),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: 12, vertical: _rowInnerPadding),
                    child: widget.collapsed
                        ? Center(
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                leadingWidget,
                                if (isPlaying)
                                  Positioned(
                                    right: -3,
                                    top: -3,
                                    child: Icon(Icons.circle,
                                        size: 8, color: scheme.tertiary),
                                  ),
                              ],
                            ),
                          )
                        : Row(
                            children: [
                              leadingWidget,
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        if (isPlaying) ...[
                                          Icon(Icons.play_arrow,
                                              size: 14, color: scheme.tertiary),
                                          const SizedBox(width: 4),
                                        ],
                                        Expanded(
                                          child: _label(
                                            TextStyle(
                                              color: foregroundColor,
                                              fontSize: fontSize,
                                              fontWeight:
                                                  (_focused || isPlaying)
                                                      ? FontWeight.bold
                                                      : FontWeight.normal,

                                              shadows: GlassBlur.shadows(const [
                                                Shadow(
                                                    color: Colors.black,
                                                    blurRadius: 4)
                                              ]),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (widget.subtitle != null)
                                      DefaultTextStyle.merge(
                                        style: TextStyle(
                                          color: _focused
                                              ? focusedForeground.withValues(
                                                  alpha: 0.85)
                                              : Colors.white54,
                                        ),
                                        child: widget.subtitle!,
                                      ),
                                  ],
                                ),
                              ),
                              if (widget.trailing != null) widget.trailing!,
                            ],
                          ),
                  )),
            ),
          ),
        ),
      ),
    );
  }
}

class _StyledRowBox extends StatelessWidget {
  const _StyledRowBox({
    required this.decoration,
    required this.liveStyleId,
    required this.animate,
    required this.child,
  });

  final Decoration decoration;
  final String? liveStyleId;
  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final style = liveStyleId;
    return DecoratedBox(
      decoration: decoration,
      child: style == null
          ? child
          : Stack(
              children: [
                Positioned.fill(
                  child: LiveStyleBackground(colorId: style, animate: animate),
                ),
                child,
              ],
            ),
    );
  }
}

class _PlaylistDividerRow extends StatelessWidget {
  const _PlaylistDividerRow({required this.name, required this.collapsed});

  final String name;
  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    if (collapsed) {
      return Divider(height: 16, color: _columnLineColor ?? Colors.white24);
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(8, _compactUi ? 10 : (_largeUi ? 20 : 16), 8,
          _compactUi ? 4 : (_largeUi ? 8 : 6)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          name.isEmpty ? tr('Playlist') : name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: scheme.primary,
            fontWeight: FontWeight.bold,
            fontSize: 12,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}

class _GroupRow extends StatefulWidget {
  const _GroupRow({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.collapsed,
    required this.onTap,
    required this.onLongPress,
    this.count,
    this.isFavorited = false,
    this.isPendingHide = false,
    this.fontSize,
    this.moving = false,
    this.onMove,
    this.onMoveDone,
    this.focusOnBuild = false,
    this.onFocusedOnBuild,
    this.onHighlight,
    this.tint,
    this.liveStyleId,
  });

  final IconData icon;
  final String label;

  final String? liveStyleId;

  final Color? tint;

  final VoidCallback? onHighlight;

  final int? count;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool isFavorited;
  final bool isPendingHide;
  final double? fontSize;

  final bool moving;
  final ValueChanged<int>? onMove;
  final VoidCallback? onMoveDone;

  final bool focusOnBuild;
  final VoidCallback? onFocusedOnBuild;

  @override
  State<_GroupRow> createState() => _GroupRowState();
}

class _GroupRowState extends State<_GroupRow> {
  bool _focused = false;
  Timer? _longPressTimer;
  bool _longPressFired = false;

  static const _longPressDuration = Duration(milliseconds: 550);

  static final Map<String, _GroupRowState> built = {};

  String? get _rowKey => switch (widget.key) {
        final ValueKey<String> k => k.value,
        _ => null,
      };

  @override
  void dispose() {
    final key = _rowKey;
    if (key != null && built[key] == this) built.remove(key);
    _longPressTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  bool _activateDownWhileMoving = false;

  final FocusNode _focusNode = FocusNode(debugLabel: 'group-row');

  @override
  void initState() {
    super.initState();
    final key = _rowKey;
    if (key != null) built[key] = this;
    _maybeFocusOnBuild();
  }

  @override
  void didUpdateWidget(_GroupRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.moving) _activateDownWhileMoving = false;
    if (widget.focusOnBuild && !oldWidget.focusOnBuild) _maybeFocusOnBuild();
  }

  void _maybeFocusOnBuild() {
    if (!widget.focusOnBuild) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      widget.onFocusedOnBuild?.call();
    });
  }

  KeyEventResult _handleMovingKey(KeyEvent event, bool isActivateKey) {
    final key = event.logicalKey;
    final isPress = event is KeyDownEvent || event is KeyRepeatEvent;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      if (isPress) {
        widget.onMove?.call(key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    if (isActivateKey) {
      if (event is KeyDownEvent) _activateDownWhileMoving = true;
      if (event is KeyUpEvent && _activateDownWhileMoving) {
        _activateDownWhileMoving = false;
        widget.onMoveDone?.call();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack) {
      if (event is KeyUpEvent) widget.onMoveDone?.call();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final isActivateKey = event.logicalKey == LogicalKeyboardKey.select ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.gameButtonA;
    if (widget.moving) return _handleMovingKey(event, isActivateKey);
    if (!isActivateKey) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      _longPressFired = false;
      _longPressTimer?.cancel();
      _longPressTimer = Timer(_longPressDuration, () {
        _longPressFired = true;
        widget.onLongPress();
      });
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      _longPressTimer?.cancel();
      if (!_longPressFired) widget.onTap();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final highlighted = widget.selected || _focused;

    final quiet = FocusLook.of(context);
    final focusedForeground = FocusLook.focusedText(context, scheme.primary);

    final backgroundColor = (_focused || widget.selected)
        ? Colors.transparent
        : Colors.white.withValues(alpha: GlassBlur.cheapShadows ? 0.02 : 0.04);

    final tint = _focused || widget.moving ? null : widget.tint;
    final foregroundColor = highlighted ? focusedForeground : Colors.white;

    final iconColor = highlighted
        ? (quiet ? Colors.white : scheme.tertiary)
        : Colors.white70;

    final fontSize = _compactUi ? (widget.fontSize ?? 14) - 1 : widget.fontSize;
    final iconWidget = Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(widget.moving ? Icons.swap_vert : widget.icon,
            color: iconColor, size: _rowIconSize),
        if (widget.isFavorited)
          Positioned(
            right: -4,
            top: -4,
            child: Icon(Icons.star,
                size: 12, color: highlighted ? scheme.tertiary : Colors.amber),
          ),
      ],
    );

    return Opacity(
      opacity: widget.isPendingHide ? 0.4 : 1.0,
      child: Padding(
        padding:
            EdgeInsets.symmetric(horizontal: 8, vertical: _rowOuterPadding),
        child: Focus(
          focusNode: _focusNode,
          onKeyEvent: _handleKeyEvent,
          onFocusChange: (f) {
            setState(() => _focused = f);
            if (f) _ensureVisible(context);
            if (f && !widget.moving) widget.onHighlight?.call();

            if (!f && widget.moving) widget.onMoveDone?.call();
          },
          child: GestureDetector(
            onTap: widget.moving ? widget.onMoveDone : widget.onTap,
            onLongPress: widget.moving ? null : widget.onLongPress,
            child: Container(

              decoration: quiet && !widget.moving
                  ? (_focused
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: FocusLook.tint)
                      : widget.selected
                          ? FocusLook.selectedBar(scheme.primary,
                              base: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8)))
                          : BoxDecoration(
                              borderRadius: BorderRadius.circular(8)))
                  : RefinedFinish.decorate(
                  context,
                  BoxDecoration(
                    borderRadius: BorderRadius.circular(8),

                    gradient: _focused
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.black,
                              Color.lerp(
                                  Colors.black, scheme.primaryContainer, 0.4)!,
                              Colors.black,
                            ],
                            stops: const [0.0, 0.5, 1.0],
                          )
                        : null,
                    boxShadow: GlassBlur.shadows(_focused
                        ? [
                            BoxShadow(
                                color: scheme.primary.withValues(alpha: 0.35),
                                blurRadius: 10)
                          ]
                        : const []),
                  ),
                  focused: _focused),

              child: MinimalGlassFocus(
                active: RefinedFinish.of(context) && _focused,
                borderRadius: 8,
                child: Material(
                  color: backgroundColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),

                    side: widget.moving
                        ? BorderSide(color: scheme.tertiary, width: 3)
                        : _focused
                            ? (quiet
                                ? const BorderSide(
                                    color: FocusLook.outline,
                                    width: FocusLook.outlineWidth)
                                : BorderSide(color: scheme.primary, width: 2.5))
                            : widget.selected && !quiet
                                ? BorderSide(color: scheme.primary, width: 1.5)
                                : BorderSide.none,
                  ),

                  child: _StyledRowBox(
                    liveStyleId: widget.moving ? null : widget.liveStyleId,

                    animate: _focused && !quiet,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: tint == null ? null : groupColorFade(tint),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: 12, vertical: _rowInnerPadding),
                      child: widget.collapsed
                          ? Center(child: iconWidget)
                          : Row(
                              children: [
                                iconWidget,
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    widget.label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: foregroundColor,
                                      fontSize: fontSize,
                                      fontWeight: highlighted
                                          ? FontWeight.bold
                                          : FontWeight.normal,

                                      shadows: GlassBlur.shadows(
                                          widget.liveStyleId == null
                                              ? null
                                              : const [
                                                  Shadow(
                                                      color: Colors.black,
                                                      blurRadius: 4)
                                                ]),
                                    ),
                                  ),
                                ),
                                if (widget.count case final n?
                                    when !widget.moving) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    NumberFormat.decimalPattern().format(n),
                                    style: TextStyle(
                                      color: highlighted
                                          ? foregroundColor
                                          : Colors.white54,
                                      fontSize: (fontSize ?? 14) * 0.85,
                                    ),
                                  ),
                                ],

                                if (widget.moving) ...[
                                  _moveTapIcon(Icons.keyboard_arrow_up,
                                      () => widget.onMove?.call(-1), iconColor),
                                  _moveTapIcon(Icons.keyboard_arrow_down,
                                      () => widget.onMove?.call(1), iconColor),
                                  _moveTapIcon(
                                      Icons.check,
                                      () => widget.onMoveDone?.call(),
                                      iconColor),
                                ],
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
    );
  }

  Widget _moveTapIcon(IconData icon, VoidCallback onTap, Color color) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,

        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: 24, color: color),
        ),
      );
}

const double _windowsPosterScale = 1.26;

bool _wideBrowseCards = false;
const double _wideCardScale = PosterCard.wideStyleScale;

bool _compactUi = false;

bool _largeUi = false;
const double _largeUiTextScale = 1.2;

@visibleForTesting
double guideColumnWidth(double base, String nameWidth, double screen) {
  final factor = switch (nameWidth) {
    'wide' => 1.3,
    'wider' => 1.6,
    _ => 1.0,
  };
  if (factor == 1.0) return base;
  return math.max(base, math.min(base * factor, screen * 0.45)).roundToDouble();
}

bool _logosOnly = false;

Color? _columnLineColor;

double get _rowIconSize => _compactUi ? 18 : (_largeUi ? 26 : 20);
double get _rowOuterPadding => _compactUi ? 1.5 : (_largeUi ? 4 : 3);
double get _rowInnerPadding => _compactUi ? 6 : (_largeUi ? 13 : 10);

double get _browseScale =>
    (isDesktop ? _windowsPosterScale : 1.0) *
    (_wideBrowseCards ? _wideCardScale : 1.0);
double get _browsePosterWidth => _wideBrowseCards
    ? _browsePosterHeight * 16 / 9
    : PosterCard.width * _browseScale;
double get _browsePosterHeight => PosterCard.posterHeight * _browseScale;

double get _browseCardHeight =>
    _browsePosterHeight + PosterCard.titleHeight * _browseScale;

const double _categoryRowHeaderHeight = 40;
const double _categoryRowBottomPadding = 10;

const double _posterFocusPad = 9;

double get _categoryRowHeight =>
    _categoryRowBottomPadding +
    _categoryRowHeaderHeight +
    _browseCardHeight +
    2 * _posterFocusPad;

class _CategoryRow<T> extends StatelessWidget {
  const _CategoryRow(
      {required this.title, required this.items, required this.itemBuilder});

  final String title;
  final List<T> items;

  final Widget Function(T item, int index) itemBuilder;

  @override
  Widget build(BuildContext context) {

    return SizedBox(
      height: _categoryRowHeight,
      child: Padding(
        padding: const EdgeInsets.only(bottom: _categoryRowBottomPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: _categoryRowHeaderHeight,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SectionLabel(
                    title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16),
                  ),
                ),
              ),
            ),
            SizedBox(

              height: _browseCardHeight + 2 * _posterFocusPad,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                    horizontal: 6, vertical: _posterFocusPad),
                itemCount: items.length,

                scrollCacheExtent:
                    ScrollCacheExtent.pixels(_browsePosterWidth * 5),
                itemBuilder: (context, i) => itemBuilder(items[i], i),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrowseHero extends StatelessWidget {
  const _BrowseHero(
      {required this.title,
      required this.imageUrl,
      this.backdropUrl,
      this.description});

  final String? title;

  final String? imageUrl;

  final String? backdropUrl;

  final String? description;

  static double get _bleed => _categoryRowHeight * 0.75;

  static const double _bottomGap = 18;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = isDesktop
        ? (MediaQuery.of(context).size.height * 0.32).clamp(220.0, 480.0)
        : 210.0;
    final big = isDesktop;
    if (!big || (backdropUrl != null && backdropUrl!.isNotEmpty)) {

      return SizedBox(
        height: height + _bottomGap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: height + _bottomGap + _bleed,
              child: _buildFadingBackdrop(scheme, height),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: height,
              child: _buildHeroText(scheme, big: big),
            ),
          ],
        ),
      );
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),

      height: isDesktop
          ? (MediaQuery.of(context).size.height * 0.32).clamp(220.0, 480.0)
          : 210,
      margin: const EdgeInsets.only(bottom: 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),

        border: Border.all(
            color: Color.lerp(scheme.primary, scheme.secondary, 0.5)!,
            width: 2),
      ),
      clipBehavior: Clip.antiAlias,

      child: _buildWindowsHeroContent(scheme),
    );
  }

  Widget _buildWindowsHeroContent(ColorScheme scheme) {
    return ColoredBox(
      color: Colors.grey.shade900,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(

            aspectRatio: 2 / 3,
            child: imageUrl != null && imageUrl!.isNotEmpty
                ? Builder(
                    builder: (context) => HdNetworkImage(
                      url: imageUrl!,
                      key: ValueKey(imageUrl),
                      kind: ImageKind.poster,

                      decodeWidth: HdNetworkImage.cardDecodeWidth(context, 320,
                          oversample: 1),
                      errorWidget: (_) =>
                          Container(color: Colors.grey.shade900),
                    ),
                  )
                : Container(color: Colors.grey.shade900),
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Color.alphaBlend(scheme.primary.withValues(alpha: 0.35),
                        Colors.black.withValues(alpha: 0.92)),
                    Color.alphaBlend(scheme.secondary.withValues(alpha: 0.2),
                        Colors.black.withValues(alpha: 0.8)),
                  ],
                ),
              ),

              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                            width: 5, height: 36, color: scheme.secondary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            title ?? tr('Browse'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 44,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: description == null
                          ? const SizedBox.shrink()
                          : Padding(
                              key: ValueKey(description),
                              padding: const EdgeInsets.only(left: 17),
                              child: Text(
                                description!,
                                maxLines: 6,
                                overflow: TextOverflow.ellipsis,

                                style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 34,
                                    height: 1.35),
                              ),
                            ),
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

  Widget _buildFadingBackdrop(ColorScheme scheme, double bannerHeight) {
    final effectiveImageUrl = (backdropUrl != null && backdropUrl!.isNotEmpty)
        ? backdropUrl
        : imageUrl;
    final total = bannerHeight + _bottomGap + _bleed;
    final textBottom = bannerHeight / total;
    final tint =
        Color.alphaBlend(scheme.primary.withValues(alpha: 0.35), Colors.black);

    return RepaintBoundary(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Colors.white, Colors.white, Colors.transparent],
          stops: [0, textBottom * 0.8, 1],
        ).createShader(rect),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.grey.shade900,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: Color.lerp(scheme.primary, scheme.secondary, 0.5)!,
                width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (effectiveImageUrl != null && effectiveImageUrl.isNotEmpty)

                Builder(
                  builder: (context) => HdSwapImage(
                    url: effectiveImageUrl,
                    kind: (backdropUrl != null && backdropUrl!.isNotEmpty)
                        ? ImageKind.backdrop
                        : ImageKind.poster,
                    decodeWidth: HdNetworkImage.screenDecodeWidth(
                        context, MediaQuery.of(context).size.width),

                    alignment: Alignment.topCenter,
                    fadeInDuration: const Duration(milliseconds: 250),
                  ),
                ),

              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      tint.withValues(alpha: 0.85),
                      tint.withValues(alpha: 0.6),
                    ],
                    stops: [0, textBottom, 1],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroText(ColorScheme scheme, {required bool big}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: big ? 28 : 20,
          bottom: big ? 24 : 16,
          right: big ? 28 : 20,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                      width: big ? 5 : 4,
                      height: big ? 36 : 22,
                      color: scheme.secondary),
                  SizedBox(width: big ? 12 : 10),
                  Expanded(
                    child: Text(
                      title ?? tr('Browse'),
                      maxLines: big ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: big ? 44 : 22,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              SizedBox(height: big ? 12 : 8),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: description == null
                    ? const SizedBox.shrink()
                    : Padding(
                        key: ValueKey(description),
                        padding: EdgeInsets.only(left: big ? 17 : 14),
                        child: Text(
                          description!,

                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: Colors.white70,
                              fontSize: big ? 34 : 14,
                              height: big ? 1.35 : 1.3),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef _WhatsNewArt = ({String url, bool poster});

class _WhatsNewBackdrop extends StatelessWidget {
  const _WhatsNewBackdrop({required this.art});

  final _WhatsNewArt? art;

  @override
  Widget build(BuildContext context) {
    final art = this.art;
    if (art == null || !art.poster) {
      return DetailBackdrop(url: art?.url, fadeLeft: true);
    }
    return LayoutBuilder(builder: (context, c) {

      final w = math.max(c.maxHeight * 2 / 3, c.maxWidth * 0.5);
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: w,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  HdNetworkImage(
                    url: art.url,
                    kind: ImageKind.poster,
                    decodeWidth: HdNetworkImage.cardDecodeWidth(context, w,
                        oversample: 1),
                    alignment: Alignment.topCenter,
                    errorWidget: (_) => const SizedBox.shrink(),
                  ),

                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          Colors.black,
                          Color(0x99000000),
                          Color(0x00000000)
                        ],
                        stops: [0.0, 0.3, 0.65],
                      ),
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0xCC000000)],
                        stops: [0.6, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _WhatsNewCarousel<T> extends StatefulWidget {
  const _WhatsNewCarousel({
    required this.loadItems,
    required this.titleOf,
    required this.imageUrlOf,
    this.backdropUrlOf,
    this.ratingOf,
    this.yearOf,
    required this.art,
    this.ownBackdrop = false,
    this.prefetch,
    required this.onOpen,
    required this.playFocusNode,
    required this.emptyText,
  });

  final Future<List<T>> Function() loadItems;

  final String Function(T item) titleOf;
  final String? Function(T item) imageUrlOf;

  final String? Function(T item)? backdropUrlOf;

  final String? Function(T item)? ratingOf;
  final int? Function(T item)? yearOf;

  final ValueNotifier<_WhatsNewArt?> art;

  final bool ownBackdrop;

  final Future<Object?> Function(T item)? prefetch;
  final void Function(T item) onOpen;

  final FocusNode playFocusNode;

  final String emptyText;

  @override
  State<_WhatsNewCarousel<T>> createState() => _WhatsNewCarouselState<T>();
}

class _WhatsNewCarouselState<T> extends State<_WhatsNewCarousel<T>>
    with RouteAware {

  static const _advanceInterval = Duration(seconds: 7);

  final FocusNode _prevFocusNode = FocusNode(debugLabel: 'whats-new-prev');
  final FocusNode _nextFocusNode = FocusNode(debugLabel: 'whats-new-next');
  late final Future<List<T>> _itemsFuture;
  Timer? _timer;
  int _index = 0;
  int _itemCount = 0;

  static const _shown = 6;

  @override
  void initState() {
    super.initState();
    _itemsFuture = widget.loadItems().then(_preferArt).then((items) {
      if (mounted) {
        _itemCount = items.length;
        _items = items;
        _startTimer();
        _publishArt();
      }
      return items;
    });
  }

  List<T> _items = const [];

  final Map<Object?, String> _plots = {};

  Future<List<T>> _preferArt(List<T> pool) async {
    final prefetch = widget.prefetch;
    if (prefetch != null && pool.isNotEmpty) {
      await Future.wait([
        for (final item in pool)
          prefetch(item).then((plot) {
            if (plot is String && plot.trim().isNotEmpty) {
              _plots[item] = plot.trim();
            }
          }, onError: (_) {}),
      ]).timeout(const Duration(seconds: 5), onTimeout: () => const []);
    }
    final withArt = [
      for (final i in pool)
        if (_backdropOf(i) != null) i
    ];
    final rest = [
      for (final i in pool)
        if (_backdropOf(i) == null) i
    ];
    return [...withArt, ...rest].take(_shown).toList();
  }

  String? _backdropOf(T item) {
    final b = widget.backdropUrlOf?.call(item);
    return (b != null && b.isNotEmpty) ? b : null;
  }

  void _publishArt() {
    if (_items.isEmpty) return;
    widget.art.value = _artOf(_items[_index.clamp(0, _items.length - 1)]);
  }

  _WhatsNewArt? _artOf(T item) {
    final backdrop = _backdropOf(item);
    if (backdrop != null) return (url: backdrop, poster: false);
    final poster = widget.imageUrlOf(item);
    return (poster != null && poster.isNotEmpty)
        ? (url: poster, poster: true)
        : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) appRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _timer?.cancel();
    _prevFocusNode.dispose();
    _nextFocusNode.dispose();
    super.dispose();
  }

  @override
  void didPushNext() => _timer?.cancel();

  @override
  void didPopNext() => _startTimer();

  void _startTimer() {
    _timer?.cancel();
    if (_itemCount < 2) return;
    _timer = Timer.periodic(_advanceInterval, (_) => _goTo(_index + 1));
  }

  void _goTo(int target) {
    if (_itemCount == 0 || !mounted) return;
    setState(() => _index = target % _itemCount);
    _publishArt();
  }

  void _step(int delta) {
    _goTo(_index + delta);

    _startTimer();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<T>>(
      future: _itemsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(child: Text(tr('Loading...')));
        }
        final items = snapshot.data ?? <T>[];
        if (items.isEmpty) return Center(child: Text(widget.emptyText));
        final item = items[_index.clamp(0, items.length - 1)];

        final size = MediaQuery.sizeOf(context);
        final s = math
            .min(size.width / 960, size.height / 540)
            .clamp(1.0, 2.2)
            .toDouble();
        return GestureDetector(

          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 200) _step(v < 0 ? 1 : -1);
          },
          child: LayoutBuilder(builder: (context, c) {
            final content = Padding(

              padding: EdgeInsets.fromLTRB(16 * s, 0, 16 * s, 56),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Spacer(),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.bottomLeft,
                      children: [...previous, if (current != null) current],
                    ),
                    child: KeyedSubtree(
                      key: ValueKey<Object?>(item),
                      child: _buildInfo(context, item, s, c.maxWidth),
                    ),
                  ),
                  SizedBox(height: 16 * s),
                  _buildNavRow(context, item, s),
                  SizedBox(height: 12 * s),
                  _buildDots(context, items.length, s),
                ],
              ),
            );
            if (!widget.ownBackdrop) return content;
            return Stack(
              fit: StackFit.expand,
              children: [
                _WhatsNewBackdrop(art: _artOf(item)),
                content,
              ],
            );
          }),
        );
      },
    );
  }

  Widget _buildInfo(BuildContext context, T item, double s, double maxW) {
    final scheme = Theme.of(context).colorScheme;
    final rawRating = widget.ratingOf?.call(item);
    final ratingValue = rawRating == null ? null : double.tryParse(rawRating);
    final rating = (ratingValue != null && ratingValue > 0) ? rawRating : null;
    final year = widget.yearOf?.call(item);
    final plot = _plots[item];

    final poster = _backdropOf(item) == null ? widget.imageUrlOf(item) : null;
    final showPoster = poster != null && poster.isNotEmpty;
    final posterW = 130 * s;
    final textW =
        math.min(560 * s, maxW * 0.55 - (showPoster ? posterW + 20 * s : 0));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (showPoster) ...[
          DetailPoster(url: poster, width: posterW),
          SizedBox(width: 20 * s),
        ],
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.max(textW, 120)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cleanDisplayTitle(widget.titleOf(item)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 34 * s,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                  shadows: GlassBlur.shadows(
                      const [Shadow(color: Colors.black87, blurRadius: 12)]),
                ),
              ),
              if (rating != null || year != null) ...[
                SizedBox(height: 10 * s),
                Wrap(
                  spacing: 6 * s,
                  runSpacing: 6 * s,
                  children: [
                    if (rating != null)
                      DetailMetaChip(
                        scale: s,
                        leading: Icon(Icons.star_rounded,
                            size: 14 * s, color: scheme.primary),
                        label: rating,
                        strong: true,
                      ),
                    if (year != null) DetailMetaChip(scale: s, label: '$year'),
                  ],
                ),
              ],
              if (plot != null) ...[
                SizedBox(height: 10 * s),
                Text(
                  plot,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.82),
                    fontSize: 13.5 * s,
                    height: 1.4,
                    shadows: GlassBlur.shadows(
                        const [Shadow(color: Colors.black, blurRadius: 8)]),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDots(BuildContext context, int count, double s) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: (i == _index ? 18 : 7) * s,
            height: 7 * s,
            margin: EdgeInsets.only(right: 6 * s),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4 * s),
              color: i == _index ? scheme.primary : Colors.white30,
            ),
          ),
      ],
    );
  }

  Widget _buildNavRow(BuildContext context, T current, double s) {
    return Row(
      children: [
        DetailPillButton(
          focusNode: widget.playFocusNode,
          scale: s,
          icon: Icons.play_arrow_rounded,
          label: tr('Play'),
          emphasized: true,
          onPressed: () => widget.onOpen(current),
        ),
        SizedBox(width: 10 * s),
        DetailPillButton(
          focusNode: _prevFocusNode,
          scale: s,
          icon: Icons.chevron_left,
          label: tr('Previous'),
          onPressed: () => _step(-1),
        ),
        SizedBox(width: 10 * s),
        DetailPillButton(
          focusNode: _nextFocusNode,
          scale: s,
          icon: Icons.chevron_right,
          label: tr('Next'),
          onPressed: () => _step(1),
        ),
      ],
    );
  }
}

class PillBarStatus extends StatelessWidget {
  const PillBarStatus({super.key, required this.showClock});

  final bool showClock;

  @override
  Widget build(BuildContext context) {
    final isLoading = context.select<PlaylistManager, bool>((p) => p.isLoading);
    if (!showClock && !isLoading) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 1, height: 26, color: Colors.white24),
      const SizedBox(width: 14),
      if (isLoading)
        const SizedBox(
          width: 14,
          height: 14,
          child:
              CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
        ),
      if (isLoading && showClock) const SizedBox(width: 10),
      if (showClock)
        const _TvClockText(
            style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600)),
      const SizedBox(width: 18),
    ]);
  }
}

class _TvTopBar extends StatelessWidget {
  const _TvTopBar({required this.showClock, this.onBack, this.dense = false});

  final bool dense;
  final bool showClock;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {

    final isLoading = context.select<PlaylistManager, bool>((p) => p.isLoading);

    final palette = context.watch<AppPreferences>().palette;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 0 : 8),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              tooltip: tr('Back'),
              onPressed: onBack,
              visualDensity: dense ? VisualDensity.compact : null,
              icon: const Icon(Icons.arrow_back, color: Colors.white),
            ),

          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (bounds) => LinearGradient(colors: [
                  palette.primary,
                  if (palette.highlight != null) palette.highlight!,
                  palette.secondary,
                ]).createShader(bounds),
                child: Text(
                  kAppDisplayName,

                  style: TextStyle(
                      color: Colors.white,
                      fontSize: dense ? 18 : 22,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
          if (showClock) ...[
            const SizedBox(width: 16),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: _TvClockText(
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(color: Colors.white70)),
              ),
            ),
          ],
          const Spacer(),
          if (isLoading) ...[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white70),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(tr('Updating…'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }
}

class _TvClockText extends StatefulWidget {
  const _TvClockText({this.style});
  final TextStyle? style;

  @override
  State<_TvClockText> createState() => _TvClockTextState();
}

class _TvClockTextState extends State<_TvClockText> {
  @override
  void initState() {
    super.initState();
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 30));
      if (!mounted) return false;
      setState(() {});
      return true;
    });
  }

  @override
  Widget build(BuildContext context) =>
      Text(TimeFormat.hm.format(DateTime.now()), style: widget.style);
}

class _CurrentProgramLine extends StatelessWidget {
  const _CurrentProgramLine({
    required this.channelId,
    this.channelName,
    this.channelGroup,
    this.style,
  });
  final String channelId;
  final String? channelName;
  final String? channelGroup;

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final current = (channelName ?? '').isEmpty
        ? epg.getCurrentProgram(channelId)
        : epg.displayCurrent(channelId, channelName!);
    final style = this.style ?? const TextStyle(fontSize: 12);
    final title = current?.title;
    final name = channelName ?? '';
    if (title != null &&
        guideTitleFitsChannel(name, title, group: channelGroup)) {
      return Text(title,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    final show = bingeGuideLabel(name, group: channelGroup);
    if (show != null) {
      return Text(show,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    if (title != null || (name.isNotEmpty && !epg.guideLoading)) {
      final label = name.trim();
      return Text(
          label.isNotEmpty ? label : tr('No program data'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style);
    }
    return Text(
        epg.guideLoading ? tr('Loading guide…') : tr('No program data'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style);
  }
}

class _ProgramDetails extends StatelessWidget {
  const _ProgramDetails({required this.channel, required this.epg});

  final Channel channel;
  final EpgService epg;

  @override
  Widget build(BuildContext context) {

    final listed = epg.displayCurrent(channel.epgId, channel.name);
    final current =
        listed != null &&
            guideTitleFitsChannel(channel.name, listed.title,
                group: channel.group)
            ? listed
            : null;
    final listedNext = epg.getNextProgram(channel.epgId);
    final next = listedNext != null &&
            guideTitleFitsChannel(channel.name, listedNext.title,
                group: channel.group)
        ? listedNext
        : null;
    final timeFormat = TimeFormat.hm;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(channel.name,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          if (current != null) ...[
            Text(current.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(height: 4),
            Builder(builder: (context) {
              final now = DateTime.now();
              final totalMs =
                  current.stop.difference(current.start).inMilliseconds;
              final elapsedMs = now.difference(current.start).inMilliseconds;
              final ratio =
                  totalMs == 0 ? 0.0 : (elapsedMs / totalMs).clamp(0.0, 1.0);
              return Row(
                children: [
                  Text(
                      '${timeFormat.format(current.start)} - ${timeFormat.format(current.stop)}',
                      style: const TextStyle(color: Colors.white70)),
                  const SizedBox(width: 12),
                  Expanded(child: LinearProgressIndicator(value: ratio)),
                ],
              );
            }),
            if (current.description != null) ...[
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  child: Text(current.description!,
                      style: const TextStyle(color: Colors.white70)),
                ),
              ),
            ],
          ] else
            Text(
                bingeGuideLabel(channel.name, group: channel.group) ??
                    (epg.guideLoading
                        ? noGuideDataLabel(true)
                        : channel.name),
                style: const TextStyle(color: Colors.white70)),
          if (next != null) ...[
            const SizedBox(height: 8),
            Text(
                tr('Next: {title} ({p})',
                    {'title': next.title, 'p': timeFormat.format(next.start)}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

class _GuideNowPanel extends StatelessWidget {
  const _GuideNowPanel({
    required this.focusedChannel,
    required this.focusedProgram,
    required this.playingChannel,
    required this.epg,
    this.compact = false,
  });

  final bool compact;

  final Channel? focusedChannel;
  final EpgProgram? focusedProgram;
  final Channel? playingChannel;
  final EpgService epg;

  @override
  Widget build(BuildContext context) {
    final timeFormat = TimeFormat.hm;

    final channel = focusedChannel ?? playingChannel;

    final onNow = channel == null
        ? null
        : epg.displayCurrent(channel.epgId, channel.name);
    final rawProgram = (onNow != null && guideTitleIsEpisode(onNow.title)
            ? onNow
            : null) ??
        focusedProgram ??
        onNow ??
        (channel == null ? null : epg.getNextProgram(channel.epgId));
    final program = channel != null &&
            rawProgram != null &&
            !guideTitleFitsChannel(channel.name, rawProgram.title,
                group: channel.group)
        ? null
        : rawProgram;

    if (channel == null && program == null) {
      return Center(
        child: Text(tr('Focus a program to see details'),
            style: const TextStyle(color: Colors.white70)),
      );
    }

    final now = DateTime.now();
    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(12, 6, 12, 8)
          : const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              program?.title ??
                  bingeGuideLabel(channel!.name, group: channel.group) ??
                  channel!.name,
              style: (compact
                      ? Theme.of(context).textTheme.titleSmall
                      : Theme.of(context).textTheme.titleLarge)
                  ?.copyWith(color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          if (program != null && channel != null)
            Text(channel.name,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          if (program != null) ...[
            Row(
              children: [
                Text(
                    '${timeFormat.format(program.start)} - ${timeFormat.format(program.stop)}',
                    style: TextStyle(
                        color: Colors.white70, fontSize: compact ? 12 : null)),
                if (program.isNowPlaying(now)) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Builder(builder: (context) {
                      final totalMs =
                          program.stop.difference(program.start).inMilliseconds;
                      final elapsedMs =
                          now.difference(program.start).inMilliseconds;
                      final ratio = totalMs == 0
                          ? 0.0
                          : (elapsedMs / totalMs).clamp(0.0, 1.0);
                      return LinearProgressIndicator(value: ratio);
                    }),
                  ),
                ],
              ],
            ),
            if (program.description != null && compact) ...[
              const SizedBox(height: 4),
              Text(program.description!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ] else if (program.description != null) ...[
              const SizedBox(height: 6),
              Expanded(
                child: SingleChildScrollView(
                  child: Text(program.description!,
                      style: const TextStyle(color: Colors.white70)),
                ),
              ),
            ],
          ] else
            Text(
                () {
                  final current = channel;
                  if (current == null) return noGuideDataLabel(epg.guideLoading);
                  return bingeGuideLabel(current.name, group: current.group) ??
                      (epg.guideLoading
                          ? noGuideDataLabel(true)
                          : current.name);
                }(),
                style: const TextStyle(color: Colors.white70)),
        ],
      ),
    );
  }
}

class _LockedGroupNotice extends StatelessWidget {
  const _LockedGroupNotice();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock, size: 40, color: Colors.white70),
              const SizedBox(height: 12),
              Text(tr('This group is locked with the PIN.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(tr('Select the group to enter the PIN.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70)),
            ],
          ),
        ),
      );
}

class _TimelineGuide extends StatefulWidget {
  const _TimelineGuide(
      {super.key,
      required this.channels,
      required this.epg,
      required this.onOpen,
      required this.onFocusChanged,
      required this.onShowOptions,
      this.movingChannelId,
      this.selection,
      this.playlistTags = true,
      required this.filterFocusNode,
      required this.onFilterToggle,
      this.dayFocusNode,
      this.dayLabel,
      this.onPickDay,
      this.onReachedTop,
      this.onWindowStale,
      this.anchor,
      this.initialRow,
      this.initialCursor,
      this.onShiftWindow,
      this.initialScrollTop,
      this.onOpenCatchup,
      this.holdFocus,
      this.translucent = false,
      this.rowDetails = false,
      this.detailsGrow,
      this.empty});

  final FocusNode? holdFocus;

  final Widget? empty;

  final bool rowDetails;

  final _GuideDetailsGrow? detailsGrow;

  final bool translucent;

  final DateTime? anchor;

  final int? initialRow;
  final DateTime? initialCursor;

  final void Function(DateTime? anchor, int row, DateTime? cursor,
      {double? scrollTop})? onShiftWindow;

  final double? initialScrollTop;

  final void Function(Channel channel, DateTime at)? onOpenCatchup;

  final List<Channel> channels;
  final EpgService epg;
  final void Function(Channel channel) onOpen;
  final void Function(Channel channel, EpgProgram? program) onFocusChanged;

  final void Function(Channel channel) onShowOptions;

  final String? movingChannelId;

  final ValueListenable<Map<String, Channel>?>? selection;

  final bool playlistTags;

  final FocusNode filterFocusNode;

  final VoidCallback onFilterToggle;

  final FocusNode? dayFocusNode;
  final String? dayLabel;
  final VoidCallback? onPickDay;

  final VoidCallback? onReachedTop;

  final VoidCallback? onWindowStale;

  @override
  State<_TimelineGuide> createState() => _TimelineGuideState();
}

class _TimelineGuideState extends State<_TimelineGuide> with RouteAware {

  final Map<int, (_RowInputs, Widget)> _rowCache = {};

  Widget _cachedRow(int i, bool epgLoading, _TimelineRow Function() build) {
    final channel = widget.channels[i];
    final inputs = _RowInputs(
      channel: channel,
      programs: widget.epg.displayPrograms(channel.epgId, channel.name),
      windowStart: _windowStart,
      windowEnd: _windowEnd,
      pixelsPerMinute: _pixelsPerMinute,

      rowHeight: _rowHeight,
      epgLoading: epgLoading,
      translucent: widget.translucent,
      catchup: widget.onOpenCatchup != null,
      onFocusChanged: widget.onFocusChanged,

      minute: DateTime.now().millisecondsSinceEpoch ~/ 60000,
      language: L10n.code,
    );
    final kept = _rowCache[i];
    if (kept != null && kept.$1 == inputs) return kept.$2;
    if (_rowCache.length > 200) _rowCache.clear();
    final row = build();
    _rowCache[i] = (inputs, row);
    return row;
  }

  List<Channel>? _tagsFor;
  bool _mixedPlaylists = false;

  String? _playlistTagFor(int i) {
    final channels = widget.channels;
    if (!identical(_tagsFor, channels)) {
      _tagsFor = channels;
      _mixedPlaylists = channels.map((c) => c.playlistId).toSet().length > 1;
    }
    if (!_mixedPlaylists || !widget.playlistTags) return null;
    if (i > 0 && channels[i - 1].playlistId == channels[i].playlistId) {
      return null;
    }
    final name =
        context.read<PlaylistManager>().playlistNameFor(channels[i].playlistId);
    return name.isEmpty ? tr('Playlist') : name;
  }

  static const double _pixelsPerMinute = 6;
  static const Duration _windowBefore = Duration(hours: 1);
  static const Duration _windowAfter = Duration(hours: 5);

  static double _rowHeight = _normalRowHeight;
  static const double _normalRowHeight = 64;
  static const double _compactUiRowHeight = 40;
  static const double _largeUiRowHeight = 84;

  static double _channelColumnWidth = 160;

  static bool _phoneColumn = false;

  static bool _twoLineNames = false;
  static const double _rulerHeight = 32;

  static const Duration _nowTickInterval = Duration(seconds: 30);

  late final DateTime _windowStart;
  late final DateTime _windowEnd;
  late final double _totalWidth;

  static const Duration _pastHalfWindow = Duration(hours: 3);

  static const Duration _furthestAhead = Duration(days: 7);

  DateTime? _anchorFor(DateTime time) {
    final now = DateTime.now();
    final usual = !time.isBefore(_floorToSlot(now.subtract(_windowBefore))) &&
        time.isBefore(now.add(_windowAfter));
    return usual ? null : time;
  }

  bool _shiftTo(DateTime time, int row) {
    final shift = widget.onShiftWindow;
    final now = DateTime.now();
    if (shift == null || !time.isBefore(now.add(_furthestAhead))) {
      return false;
    }
    widget.holdFocus?.requestFocus();
    shift(_anchorFor(time), row, time == _floorToSlot(now) ? null : time,
        scrollTop: _gridVScroll.hasClients ? _gridVScroll.offset : null);
    return true;
  }

  bool _staleReported = false;

  final ScrollController _gridHScroll = ScrollController();
  final ScrollController _rulerHScroll = ScrollController();
  final ScrollController _gridVScroll = ScrollController();
  final ScrollController _labelVScroll = ScrollController();

  final FocusScopeNode _gridFocusScope =
      FocusScopeNode(debugLabel: 'timeline-grid');
  Timer? _nowTimer;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_noteDownRelease);
    final now = DateTime.now();
    final anchor = widget.anchor;
    if (anchor == null) {
      final slot = _floorToSlot(now);
      _windowStart = slot;
      _windowEnd = slot.add(_windowBefore + _windowAfter);
    } else {

      final centre = _floorToSlot(anchor);
      _windowStart = centre.subtract(_pastHalfWindow);
      final end = centre.add(_pastHalfWindow);
      final latest = now.add(_furthestAhead);
      _windowEnd = end.isAfter(latest) ? latest : end;
    }
    final cursor = widget.initialCursor;
    _cursorSlot = cursor == null ? null : _floorToSlot(cursor);
    _tickSlot = _floorToSlot(now);
    final initialRow = widget.initialRow;
    _focusedRowIndex =
        initialRow != null && initialRow >= 0 ? initialRow : null;
    _totalWidth =
        _windowEnd.difference(_windowStart).inMinutes * _pixelsPerMinute;
    _gridHScroll.addListener(_mirrorRuler);
    _gridVScroll.addListener(_mirrorLabels);
    _gridFocusScope.addListener(_onGridFocus);

    widget.epg.guideRowsLoaded.addListener(_onGuideRowsLoaded);
    _startNowTimer();

    void jumpToNow(int triesLeft) {
      if (!mounted) return;
      final covered = ModalRoute.of(context)?.isCurrent == false;
      if (!_gridHScroll.hasClients ||
          !_gridHScroll.position.hasContentDimensions) {
        if (triesLeft > 0 || covered) {
          WidgetsBinding.instance.addPostFrameCallback(
              (_) => jumpToNow(covered ? triesLeft : triesLeft - 1));
        }
        return;
      }
      final swiped = widget.initialRow == -1 && widget.initialCursor != null;
      _gridHScroll.jumpTo(_xFor(swiped
              ? widget.initialCursor!
              : _cursorSlot ?? _floorToSlot(DateTime.now()))
          .clamp(0.0, _gridHScroll.position.maxScrollExtent));
      final top = widget.initialScrollTop;
      if (top != null && _gridVScroll.hasClients) {
        _gridVScroll
            .jumpTo(top.clamp(0.0, _gridVScroll.position.maxScrollExtent));
      }
      if (swiped) _cursorSlot = null;

      final row = widget.initialRow;
      if (row != null && row >= 0 && row < widget.channels.length) {
        _focusedRowIndex = row;
        _ensureRowVisible(row);

        _focusRowAt(row, widget.initialCursor ?? _timeForSlot(_cursorSlot), 5);
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => jumpToNow(5));
  }

  void _onFocusedBlockGone(int row) {
    widget.holdFocus?.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || row >= widget.channels.length) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && primary != widget.holdFocus) return;
      _focusRowAt(row, _timeForSlot(_cursorSlot), 4);
    });
  }

  void _focusRowAt(int row, DateTime time, int triesLeft) {
    if (!mounted) return;
    final blocks = _rowBlocks[row];
    final best = blocks == null ? null : _bestBlockFor(blocks, time);
    if (best != null) {
      _focusBlock(best.node);
    } else if (triesLeft > 0) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _focusRowAt(row, time, triesLeft - 1));
    }
  }

  DateTime? _catchupFloor(Channel channel) => channel.hasCatchup
      ? _floorToSlot(
              DateTime.now().subtract(Duration(days: channel.catchupDays)))
          .add(_slot)
      : null;

  bool _swipeShifted = false;

  bool _onGridOverscroll(OverscrollNotification n) {
    if (n.dragDetails == null ||
        n.metrics.axis != Axis.horizontal ||
        n.overscroll == 0) {
      return false;
    }
    return _shiftPastEdge(n.overscroll > 0);
  }

  void _wheelPastEdge(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_gridHScroll.hasClients) return;
    final pos = _gridHScroll.position;
    if (!pos.hasContentDimensions) return;
    var dx = event.scrollDelta.dx;
    if (dx == 0 &&
        event.kind == PointerDeviceKind.mouse &&
        HardwareKeyboard.instance.isShiftPressed) {
      dx = event.scrollDelta.dy;
    }
    if (dx > 0 && pos.pixels >= pos.maxScrollExtent - 1) {
      _shiftPastEdge(true);
    } else if (dx < 0 && pos.pixels <= pos.minScrollExtent + 1) {
      _shiftPastEdge(false);
    }
  }

  bool _shiftPastEdge(bool forward) {
    final shift = widget.onShiftWindow;
    if (_swipeShifted || shift == null || !_gridHScroll.hasClients) {
      return false;
    }
    final left = _windowStart.add(Duration(
        seconds: (_gridHScroll.offset / _pixelsPerMinute * 60).round()));
    final top = _gridVScroll.hasClients ? _gridVScroll.offset : null;
    if (!forward && (widget.anchor?.isAfter(DateTime.now()) ?? false)) {

      _swipeShifted = true;
      shift(
          _anchorFor(_windowStart.subtract(_slot)) == null
              ? null
              : _windowStart,
          -1,
          left,
          scrollTop: top);
      return true;
    }
    if (!forward) {
      DateTime? oldest;
      for (final c in widget.channels) {
        final floor = _catchupFloor(c);
        if (floor != null && (oldest == null || floor.isBefore(oldest))) {
          oldest = floor;
        }
      }
      if (oldest == null || !_windowStart.isAfter(oldest)) return false;
      _swipeShifted = true;
      shift(_windowStart, -1, left, scrollTop: top);
      return true;
    }
    if (forward && _windowEnd.isBefore(DateTime.now().add(_furthestAhead))) {

      final past = widget.anchor?.isBefore(DateTime.now()) ?? false;
      final usual = past && _anchorFor(left) == null;
      _swipeShifted = true;
      shift(usual ? null : _windowEnd, -1, left, scrollTop: top);
      return true;
    }
    return false;
  }

  bool jumpTo(DateTime time) {
    final shift = widget.onShiftWindow;
    if (shift == null) return false;
    widget.holdFocus?.requestFocus();
    shift(_anchorFor(time), 0, time, scrollTop: 0);
    return true;
  }

  bool backToNow() {
    final row = _focusedRowIndex ?? 0;
    if (widget.anchor != null) {
      if (_gridFocusScope.hasFocus) widget.holdFocus?.requestFocus();
      widget.onShiftWindow?.call(null, row, null);
      return widget.onShiftWindow != null;
    }
    final now = DateTime.now();
    final slot = _cursorSlot;

    final atLiveView = !_gridHScroll.hasClients ||
        !_gridHScroll.position.hasContentDimensions ||
        (_gridHScroll.offset -
                    _xFor(_floorToSlot(now))
                        .clamp(0.0, _gridHScroll.position.maxScrollExtent))
                .abs() <
            1;
    if ((slot == null || slot == _floorToSlot(now)) && atLiveView) {
      return false;
    }
    _cursorSlot = null;
    if (_gridHScroll.hasClients) {
      _gridHScroll.jumpTo(_xFor(_floorToSlot(now))
          .clamp(0.0, _gridHScroll.position.maxScrollExtent));
    }
    if (_gridFocusScope.hasFocus) _focusRowAt(row, now, 3);
    setState(() {});
    return true;
  }

  @override
  void didUpdateWidget(_TimelineGuide old) {
    super.didUpdateWidget(old);

    if (_detailsRow != null &&
        (!widget.rowDetails ||
            old.detailsGrow != widget.detailsGrow ||
            _detailsRow! >= widget.channels.length)) {
      _detailsTimer?.cancel();
      _detailsTimer = null;
      _detailsRow = null;
      _detailsProgram = null;
      _detailsExtent = 0;
      final grow = old.detailsGrow;
      final now = widget.detailsGrow;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        grow?.set(0);
        now?.set(0);
      });
    }
    final oldGroup = old.channels.isEmpty ? null : old.channels.first.group;
    final newGroup =
        widget.channels.isEmpty ? null : widget.channels.first.group;

    if (oldGroup == newGroup && old.channels.length == widget.channels.length) {
      return;
    }

    final hadRowFocus = _gridFocusScope.hasFocus;

    if (!jumpToIfLaidOut(_gridVScroll, 0)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) jumpToIfLaidOut(_gridVScroll, 0);
      });
    }
    _focusedRowIndex = null;
    _focusedProgram = null;

    final anchor = widget.anchor;
    _cursorSlot = anchor == null ? null : _floorToSlot(anchor);
    if (anchor == null) {

      if (!_jumpToLive()) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _cursorSlot == null) _jumpToLive();
        });
      }
    } else if (oldGroup != newGroup) {

      if (hadRowFocus) widget.holdFocus?.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.anchor != null) {
          widget.onShiftWindow?.call(null, hadRowFocus ? 0 : -1, null);
        }
      });
      return;
    }
    if (!hadRowFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focusEntry();
    });
  }

  void _mirrorRuler() {
    jumpToIfLaidOut(_rulerHScroll, _gridHScroll.offset);
  }

  void _mirrorLabels() {
    jumpToIfLaidOut(_labelVScroll, _gridVScroll.offset);
  }

  void _scrollFromLabels(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(
        event, (e) => _scrollGridBy((e as PointerScrollEvent).scrollDelta.dy));
  }

  void _scrollGridBy(double dy) {
    if (dy == 0 || !_gridVScroll.hasClients) return;
    final pos = _gridVScroll.position;
    final to =
        (pos.pixels + dy).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (to != pos.pixels) _gridVScroll.jumpTo(to);
  }

  void _onGuideRowsLoaded() {
    if (mounted) setState(() {});
  }

  void _startNowTimer() {
    _nowTimer?.cancel();
    _nowTimer = Timer.periodic(_nowTickInterval, (_) {
      if (!mounted) return;
      _checkWindowStale();
      _followLive();
      setState(() {});
    });
  }

  bool _jumpToLive() {
    final slot = _floorToSlot(DateTime.now());
    _tickSlot = slot;
    if (!_gridHScroll.hasClients ||
        !_gridHScroll.position.hasContentDimensions) {
      return false;
    }
    _gridHScroll
        .jumpTo(_xFor(slot).clamp(0.0, _gridHScroll.position.maxScrollExtent));
    return true;
  }

  DateTime? _tickSlot;

  void _followLive() {
    if (widget.anchor != null) return;
    final now = DateTime.now();
    final slot = _floorToSlot(now);
    final last = _tickSlot;
    _tickSlot = slot;
    final cursor = _cursorSlot;

    if (cursor != null && cursor == slot) _cursorSlot = null;
    if (last != null &&
        slot != last &&
        (cursor == null || cursor == last) &&
        _gridHScroll.hasClients &&
        _gridHScroll.position.hasContentDimensions) {
      final pos = _gridHScroll.position;
      final lastX = _xFor(last).clamp(0.0, pos.maxScrollExtent);

      if ((pos.pixels - lastX).abs() <= _pixelsPerMinute * 5) {
        _cursorSlot = null;
        _gridHScroll.jumpTo(_xFor(slot).clamp(0.0, pos.maxScrollExtent));
      }
    }
    final row = _focusedRowIndex;
    final program = _focusedProgram;
    if (_cursorSlot == null &&
        row != null &&
        row < widget.channels.length &&
        program != null &&
        !program.stop.isAfter(now) &&
        _gridFocusScope.hasFocus) {
      _focusRowAt(row, now, 2);
    }
  }

  void _checkWindowStale() {

    if (_staleReported || widget.anchor != null) return;
    final now = DateTime.now();
    final slot = _floorToSlot(now);
    if (slot.isAfter(_windowStart) ||
        !now.isBefore(_windowEnd.subtract(const Duration(hours: 1)))) {
      _staleReported = true;
      widget.onWindowStale?.call();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) appRouteObserver.subscribe(this, route);
  }

  @override
  void didPushNext() {
    _nowTimer?.cancel();

    _detailsTimer?.cancel();
    _detailsTimer = null;
    _closeDetails();
  }

  @override
  void didPopNext() {

    _checkWindowStale();
    _followLive();
    _startNowTimer();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_noteDownRelease);
    appRouteObserver.unsubscribe(this);
    _nowTimer?.cancel();
    _detailsTimer?.cancel();
    _gridFocusScope.removeListener(_onGridFocus);
    if (_detailsRow != null) {

      final grow = widget.detailsGrow;
      WidgetsBinding.instance.addPostFrameCallback((_) => grow?.set(0));
    }
    widget.epg.guideRowsLoaded.removeListener(_onGuideRowsLoaded);
    _gridHScroll.removeListener(_mirrorRuler);
    _gridVScroll.removeListener(_mirrorLabels);
    _gridHScroll.dispose();
    _rulerHScroll.dispose();
    _gridVScroll.dispose();
    _labelVScroll.dispose();
    _gridFocusScope.dispose();
    super.dispose();
  }

  double _xFor(DateTime t) =>
      t.difference(_windowStart).inMinutes * _pixelsPerMinute;

  void _ensureRowVisible(int rowIndex) {

    final grown = _builtGrow;
    _closeDetails();
    if (!_gridVScroll.hasClients) return;
    final pos = _gridVScroll.position;

    if (!pos.hasViewportDimension) return;
    final viewport = pos.viewportDimension - grown;
    final top = rowIndex * _rowHeight;
    final bottom = top + _rowHeight;
    final viewTop = pos.pixels;
    final viewBottom = viewTop + viewport;
    if (top < viewTop) {
      _gridVScroll.jumpTo(top.clamp(0.0, pos.maxScrollExtent));
    } else if (bottom > viewBottom) {
      _gridVScroll.jumpTo((bottom - viewport).clamp(0.0, pos.maxScrollExtent));
    }
  }

  static const Duration _detailsDelay = Duration(seconds: 1);
  Timer? _detailsTimer;

  int? _detailsRow;
  EpgProgram? _detailsProgram;
  double _detailsExtent = 0;

  double _builtGrow = 0;

  static bool _sameProgram(EpgProgram? a, EpgProgram? b) =>
      a != null &&
      b != null &&
      a.start == b.start &&
      a.stop == b.stop &&
      a.title == b.title;

  void _scheduleDetails(int row, EpgProgram? program) {
    _detailsTimer?.cancel();
    _detailsTimer = null;
    if (!widget.rowDetails || program == null) return;
    _detailsTimer = Timer(_detailsDelay, () => _openDetails(row, program));
  }

  void _onGridFocus() {
    if (_gridFocusScope.hasFocus) return;

    _detailsTimer?.cancel();
    _detailsTimer = null;
    _closeDetails();
  }

  void _openDetails(int row, EpgProgram program) {
    _detailsTimer = null;
    if (!mounted ||
        !widget.rowDetails ||
        !_gridFocusScope.hasFocus ||
        _focusedRowIndex != row ||
        !_sameProgram(_focusedProgram, program) ||
        row >= widget.channels.length ||
        widget.movingChannelId != null ||
        widget.selection?.value != null ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final extent = _detailsHeightFor(program);

    if (extent < 40) return;
    setState(() {
      _detailsRow = row;
      _detailsProgram = program;
      _detailsExtent = extent;
    });
    widget.detailsGrow?.set(extent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _detailsRow == row) _revealDetails(row);
    });
  }

  void _closeDetails() {
    if (_detailsRow == null || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {

      WidgetsBinding.instance.addPostFrameCallback((_) => _closeDetails());
      return;
    }
    setState(() {
      _detailsRow = null;
      _detailsProgram = null;
      _detailsExtent = 0;
    });
    widget.detailsGrow?.set(0);
  }

  double _detailsHeightFor(EpgProgram program) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final hasText = (program.description ?? '').trim().isNotEmpty;

    final fixed = _compactUi ? 22.0 : 29.0;
    final text = _compactUi ? (hasText ? 66.0 : 32.0) : (hasText ? 87.0 : 36.0);
    var extent = (fixed + text * scale).ceilToDouble();
    final grow = widget.detailsGrow;
    if (grow != null && extent > grow.limit) extent = grow.limit;
    return extent;
  }

  void _revealDetails(int row) {
    if (!_gridVScroll.hasClients) return;
    final pos = _gridVScroll.position;
    if (!pos.hasViewportDimension) return;
    final top = row * _rowHeight;
    final bottom = top + _rowHeight + _detailsExtent;
    if (bottom <= pos.pixels + pos.viewportDimension) return;
    _gridVScroll.jumpTo(math
        .min(bottom - pos.viewportDimension, top)
        .clamp(0.0, pos.maxScrollExtent));
  }

  final Map<int, List<({DateTime start, DateTime end, FocusNode node})>>
      _rowBlocks = {};

  void _registerBlock(
      int rowIndex, DateTime start, DateTime end, FocusNode node) {
    (_rowBlocks[rowIndex] ??= []).add((start: start, end: end, node: node));
  }

  void _unregisterBlock(int rowIndex, FocusNode node) {
    _rowBlocks[rowIndex]?.removeWhere((b) => b.node == node);
  }

  int? _focusedRowIndex;
  EpgProgram? _focusedProgram;

  bool get focusOnNow {
    if (_focusedRowIndex == null || widget.anchor != null) return false;
    final program = _focusedProgram;
    if (program != null) return program.isNowPlaying(DateTime.now());
    return _cursorSlot == null;
  }

  void _trackFocus(int rowIndex, EpgProgram? program) {
    if (rowIndex != _wrapArmedRow) _wrapArmedRow = null;
    _focusedRowIndex = rowIndex;
    _focusedProgram = program;
    _scheduleDetails(rowIndex, program);
    if (_guideDrivenFocus) {
      _guideDrivenFocus = false;
      return;
    }

    final now = DateTime.now();
    if (program == null || program.isNowPlaying(now)) {
      _cursorSlot = null;
    } else {
      final start =
          program.start.isBefore(_windowStart) ? _windowStart : program.start;
      _cursorSlot = _floorToSlot(start);
    }
  }

  DateTime? _cursorSlot;

  static const Duration _slot = Duration(minutes: 30);

  DateTime _floorToSlot(DateTime time) {
    final t = time.toLocal();
    return DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 30);
  }

  DateTime _timeForSlot(DateTime? slot) {
    final now = DateTime.now();
    return (slot == null || slot == _floorToSlot(now)) ? now : slot;
  }

  bool moveHorizontal(int dir) {
    final rowIndex = _focusedRowIndex;
    if (rowIndex == null) return false;
    final blocks = _rowBlocks[rowIndex];
    final focused = blocks?.where((b) => b.node.hasFocus).firstOrNull;
    if (blocks == null || focused == null) return _moveBySlot(dir);
    ({DateTime start, DateTime end, FocusNode node})? next;
    for (final b in blocks) {
      if (b.node == focused.node) continue;
      if (dir > 0
          ? b.start.isAfter(focused.start) &&
              (next == null || b.start.isBefore(next.start))
          : b.start.isBefore(focused.start) &&
              (next == null || b.start.isAfter(next.start))) {
        next = b;
      }
    }
    if (next == null) {

      if (dir > 0 &&
          !focused.end.isBefore(_windowEnd) &&
          _shiftTo(focused.end, rowIndex)) {
        return true;
      }
      final later = widget.anchor?.isAfter(DateTime.now()) ?? false;
      if (dir < 0 && later && focused.start.isBefore(_windowStart)) {
        final before = focused.start.subtract(const Duration(minutes: 1));
        final soonest = _floorToSlot(DateTime.now().subtract(_windowBefore));
        if (!before.isBefore(soonest) && _shiftTo(before, rowIndex)) {
          return true;
        }
      }
      return _moveBySlot(dir);
    }
    final now = DateTime.now();
    final start = next.start.isBefore(_windowStart) ? _windowStart : next.start;
    final end = next.end.isAfter(_windowEnd) ? _windowEnd : next.end;
    final live = !next.start.isAfter(now) && next.end.isAfter(now);
    _cursorSlot = live ? null : start;
    if (_gridHScroll.hasClients && _gridHScroll.position.hasContentDimensions) {
      final pos = _gridHScroll.position;
      final viewLeft = pos.pixels;
      final viewRight = viewLeft + pos.viewportDimension;
      final left = _xFor(start);
      final right = _xFor(end);
      final shown = (right < viewRight ? right : viewRight) -
          (left > viewLeft ? left : viewLeft);
      final wanted = right - left < _slot.inMinutes * _pixelsPerMinute
          ? right - left
          : _slot.inMinutes * _pixelsPerMinute;
      if (live && widget.anchor == null) {

        pos.jumpTo(_xFor(_floorToSlot(now)).clamp(0.0, pos.maxScrollExtent));
      } else if (shown < wanted - 1) {
        _gridHScroll
            .jumpTo(_xFor(_floorToSlot(start)).clamp(0.0, pos.maxScrollExtent));
      }
    }
    _focusBlock(next.node);
    return true;
  }

  bool _moveBySlot(int dir) {
    final rowIndex = _focusedRowIndex;
    if (rowIndex == null) return false;
    final now = DateTime.now();
    final program = _focusedProgram;

    final current = _cursorSlot != null
        ? _floorToSlot(_cursorSlot!)
        : _floorToSlot((program == null || program.isNowPlaying(now))
            ? now
            : (program.start.isBefore(_windowStart)
                ? _windowStart
                : program.start));
    final target = current.add(_slot * dir);
    final shift = widget.onShiftWindow;
    if (target.isBefore(_floorToSlot(_windowStart))) {

      final later = widget.anchor?.isAfter(now) ?? false;
      if (later &&
          !target.isBefore(_floorToSlot(now.subtract(_windowBefore)))) {
        return _shiftTo(target, rowIndex);
      }

      final floor = _catchupFloor(widget.channels[rowIndex]);
      if (shift != null && floor != null && !target.isBefore(floor)) {
        widget.holdFocus?.requestFocus();
        shift(target, rowIndex, target);
        return true;
      }
      return false;
    }
    if (!target.isBefore(_windowEnd)) {

      return _shiftTo(target, rowIndex);
    }
    final live = target == _floorToSlot(now);
    _cursorSlot = live ? null : target;
    if (_gridHScroll.hasClients) {

      _gridHScroll.jumpTo(
          _xFor(target).clamp(0.0, _gridHScroll.position.maxScrollExtent));
    }
    final blocks = _rowBlocks[rowIndex];
    final best = blocks == null
        ? null
        : _bestBlockFor(blocks, _timeForSlot(_cursorSlot));
    if (best != null) {
      _focusBlock(best.node);
    }
    return true;
  }

  DateTime _referenceTime(EpgProgram? program) => _timeForSlot(_cursorSlot);

  bool _guideDrivenFocus = false;

  void _focusBlock(FocusNode node) {
    _guideDrivenFocus = true;
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _guideDrivenFocus = false;
    });
  }

  ({DateTime start, DateTime end, FocusNode node})? _bestBlockFor(
      List<({DateTime start, DateTime end, FocusNode node})> blocks,
      DateTime time) {
    if (blocks.isEmpty) return null;
    for (final b in blocks) {
      if (!b.start.isAfter(time) && b.end.isAfter(time)) return b;
    }

    Duration gap(({DateTime start, DateTime end, FocusNode node}) b) =>
        time.isBefore(b.start)
            ? b.start.difference(time)
            : time.difference(b.end);
    return blocks.reduce((a, c) => gap(c) < gap(a) ? c : a);
  }

  void jumpVertical(int delta) {
    final rowIndex = _focusedRowIndex;
    if (rowIndex == null || widget.channels.isEmpty) return;
    final target = (rowIndex + delta).clamp(0, widget.channels.length - 1);
    if (target != rowIndex) moveVertical(target - rowIndex);
  }

  int? _wrapArmedRow;
  DateTime? _wrapArmedAt;
  bool _downReleasedSinceArmed = false;
  static const _wrapWindow = Duration(seconds: 2);

  bool _noteDownRelease(KeyEvent event) {
    if (_wrapArmedRow != null &&
        event is KeyUpEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _downReleasedSinceArmed = true;
    }
    return false;
  }

  void moveVertical(int delta) {
    final rowIndex = _focusedRowIndex;
    if (rowIndex == null) return;
    var targetRow = rowIndex + delta;
    if (targetRow < 0) {
      widget.onReachedTop?.call();
      return;
    }
    if (targetRow >= widget.channels.length) {

      if (delta != 1 || widget.channels.length < 2) return;

      final armedAt = _wrapArmedAt;
      final now = DateTime.now();
      if (_wrapArmedRow != rowIndex ||
          !_downReleasedSinceArmed ||
          armedAt == null ||
          now.difference(armedAt) > _wrapWindow) {
        _wrapArmedRow = rowIndex;
        _wrapArmedAt = now;
        _downReleasedSinceArmed = false;
        return;
      }
      _wrapArmedRow = null;
      targetRow = 0;
    }
    final time = _referenceTime(_focusedProgram);
    _ensureRowVisible(targetRow);
    final blocks = _rowBlocks[targetRow];
    final best = blocks == null ? null : _bestBlockFor(blocks, time);
    if (best != null) {
      _focusBlock(best.node);
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final retry = _rowBlocks[targetRow];
      final retryBest = retry == null ? null : _bestBlockFor(retry, time);
      if (retryBest != null) _focusBlock(retryBest.node);
    });
  }

  bool focusEntry() {
    if (widget.channels.isEmpty) return false;
    var rowIndex = _focusedRowIndex;
    if (rowIndex == null || rowIndex >= widget.channels.length) {
      rowIndex = _gridVScroll.hasClients
          ? (_gridVScroll.offset / _rowHeight)
              .ceil()
              .clamp(0, widget.channels.length - 1)
          : 0;
    }
    final row = rowIndex;
    final time = _referenceTime(_focusedProgram);
    _ensureRowVisible(row);
    final blocks = _rowBlocks[row];
    final best = blocks == null ? null : _bestBlockFor(blocks, time);
    if (best != null) {
      _focusBlock(best.node);
      return true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final retry = _rowBlocks[row];
      final r = retry == null ? null : _bestBlockFor(retry, time);
      if (r != null) _focusBlock(r.node);
    });
    return true;
  }

  bool get hasRowFocus => _gridFocusScope.hasFocus;

  bool restoreFocusToChannel(String channelId, {DateTime? at}) {
    final rowIndex = widget.channels.indexWhere((c) => c.id == channelId);
    if (rowIndex < 0) return false;
    final live = at == null ||
        DateTime.now().difference(at) <= const Duration(minutes: 2);

    if (live && widget.anchor != null) {
      widget.holdFocus?.requestFocus();
      widget.onShiftWindow?.call(null, rowIndex, null);
      return true;
    }

    if (at != null &&
        DateTime.now().difference(at) > const Duration(minutes: 2)) {
      if (at.isBefore(_windowStart) || !at.isBefore(_windowEnd)) {
        widget.onShiftWindow?.call(at, rowIndex, at);
        return true;
      }
      _ensureRowVisible(rowIndex);
      _cursorSlot = _floorToSlot(at);
      if (_gridHScroll.hasClients) {
        _gridHScroll.jumpTo(_xFor(_cursorSlot!)
            .clamp(0.0, _gridHScroll.position.maxScrollExtent));
      }
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _focusRowAt(rowIndex, at, 3));
      return true;
    }
    _ensureRowVisible(rowIndex);

    void focusRow(int tries) {
      if (!mounted) return;
      final blocks = _rowBlocks[rowIndex];
      final best =
          blocks == null ? null : _bestBlockFor(blocks, DateTime.now());
      debugPrint('GuideFocus: row $rowIndex '
          '${best == null ? 'not built (${blocks?.length ?? 0} blocks)' : 'focused'}');
      if (best == null) {
        if (tries > 0) {
          _ensureRowVisible(rowIndex);
          WidgetsBinding.instance
              .addPostFrameCallback((_) => focusRow(tries - 1));
          WidgetsBinding.instance.scheduleFrame();
        }
        return;
      }
      _cursorSlot = null;

      if (_gridHScroll.hasClients) {
        _gridHScroll.jumpTo(_xFor(_floorToSlot(DateTime.now()))
            .clamp(0.0, _gridHScroll.position.maxScrollExtent));
      }
      _focusBlock(best.node);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => focusRow(4));
    return true;
  }

  @override
  Widget build(BuildContext context) {

    final prefs = context.watch<AppPreferences>();

    _rowHeight = prefs.compactUi
        ? _compactUiRowHeight
        : prefs.largeUi
            ? _largeUiRowHeight
            : prefs.guideCompact || _isShortPhoneScreen(context)
                ? 48
                : _normalRowHeight;

    _twoLineNames = prefs.guideTwoLineNames;
    _logosOnly = prefs.guideLogosOnly;
    _phoneColumn = !prefs.isTelevision &&
        !isDesktopTarget &&
        MediaQuery.sizeOf(context).shortestSide < 600;

    final providerNumbers = prefs.providerChannelNumbers;
    final numberDigits = providerNumbers
        ? ChannelNumbers.widestDigits(widget.channels, provider: true)
        : null;
    _channelColumnWidth = _phoneColumn
        ? (prefs.compactUi ? 136 : (prefs.largeUi ? 210 : 160))

        : (prefs.compactUi ? 210 : (prefs.largeUi ? 332 : 264));

    _channelColumnWidth = guideColumnWidth(_channelColumnWidth,
        prefs.guideNameWidth, MediaQuery.sizeOf(context).width);

    if (_logosOnly) {
      _channelColumnWidth = _ChannelLabel.logosOnlyColumnWidth(
          numbered:
              !_phoneColumn && (providerNumbers || prefs.guideChannelNumbers),
          numberDigits: numberDigits);
    }
    if (widget.channels.isEmpty) {
      return widget.empty ?? Center(child: Text(tr('No channels found.')));
    }
    final nowX = _xFor(DateTime.now()).clamp(0.0, _totalWidth);

    final epgLoading = widget.epg.guideLoading;

    final detailsRow = _detailsRow;
    final gapRow = detailsRow != null &&
            detailsRow < widget.channels.length &&
            _detailsExtent > 0
        ? detailsRow
        : null;
    final gap = gapRow == null ? 0.0 : _detailsExtent;
    _builtGrow = widget.detailsGrow == null ? 0 : gap;

    final pillGap = PhonePillInset.of(context);
    return Column(
      children: [
        SizedBox(
          height: _rulerHeight,
          child: Row(
            children: [
              if (widget.onPickDay case final onPickDay?)
                SizedBox(
                  width: _channelColumnWidth,
                  child: Row(
                    children: [
                      _TimelineFilterButton(
                        focusNode: widget.filterFocusNode,
                        onPressed: widget.onFilterToggle,
                        width: _rulerHeight + 12,
                      ),
                      Expanded(
                        child: _CatchupDayButton(
                          focusNode: widget.dayFocusNode!,
                          label: widget.dayLabel ?? '',
                          onPressed: onPickDay,
                        ),
                      ),
                    ],
                  ),
                )
              else
                _TimelineFilterButton(
                  focusNode: widget.filterFocusNode,
                  onPressed: widget.onFilterToggle,
                ),
              VerticalDivider(width: 1, color: _columnLineColor),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRect(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          controller: _rulerHScroll,
                          physics: const NeverScrollableScrollPhysics(),
                          child: SizedBox(
                            width: _totalWidth,
                            child: _TimeRuler(
                                windowStart: _windowStart,
                                windowEnd: _windowEnd,
                                pixelsPerMinute: _pixelsPerMinute),
                          ),
                        ),
                      ),
                    ),

                    Positioned(
                      right: 4,
                      top: 2,
                      bottom: 2,
                      child: ExcludeFocus(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Center(
                              child: GuideUpdatingCue(
                                  progress: widget.epg.updating),
                            ),
                            if (widget.anchor != null) ...[
                              const SizedBox(width: 6),
                              _GuideNowChip(onPressed: () => backToNow()),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: _columnLineColor),
        Expanded(

          child: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _channelColumnWidth,

                    child: Listener(
                      onPointerSignal: _scrollFromLabels,
                      onPointerPanZoomUpdate: (e) =>
                          _scrollGridBy(-e.panDelta.dy),
                      child: ClipRect(
                        child: ScrollConfiguration(
                          behavior: ScrollConfiguration.of(context)
                              .copyWith(scrollbars: false),

                          child: CustomScrollView(
                            controller: _labelVScroll,
                            physics: const NeverScrollableScrollPhysics(),
                            slivers: [
                              GapExtentList(
                                rowExtent: _rowHeight,
                                gapAfter: gapRow,
                                gapExtent: gap,
                                delegate: SliverChildBuilderDelegate(

                                  (context, i) => Align(
                                    alignment: Alignment.topCenter,
                                    child: _ChannelLabel(
                                        channel: widget.channels[i],

                                        number: _phoneColumn
                                            ? null
                                            : ChannelNumbers.shown(
                                                widget.channels, i,
                                                provider: providerNumbers,
                                                positions:
                                                    prefs.guideChannelNumbers),
                                        numberDigits: numberDigits,
                                        playlistTag: _playlistTagFor(i),
                                        moving: widget.channels[i].id ==
                                            widget.movingChannelId,
                                        selection: widget.selection),
                                  ),
                                  childCount: widget.channels.length,
                                ),
                              ),
                              if (pillGap > 0)
                                SliverToBoxAdapter(
                                    child: SizedBox(height: pillGap)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  VerticalDivider(width: 1, color: _columnLineColor),
                  Expanded(
                    child: FocusScope(
                      node: _gridFocusScope,
                      child: NotificationListener<OverscrollNotification>(
                        onNotification: _onGridOverscroll,
                        child: Listener(
                          onPointerSignal: _wheelPastEdge,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            controller: _gridHScroll,

                            physics: const ClampingScrollPhysics(),
                            child: SizedBox(
                              width: _totalWidth,
                              height: widget.channels.length * _rowHeight +
                                  gap +
                                  pillGap,
                              child: Stack(
                                children: [
                                  CustomScrollView(
                                    controller: _gridVScroll,

                                    physics: const ClampingScrollPhysics(),
                                    slivers: [
                                      GapExtentList(
                                        rowExtent: _rowHeight,
                                        gapAfter: gapRow,
                                        gapExtent: gap,
                                        delegate: SliverChildBuilderDelegate(
                                          childCount: widget.channels.length,
                                          (context, i) => Align(
                                            alignment: Alignment.topLeft,
                                            child: _cachedRow(
                                                i,
                                                epgLoading,
                                                () => _TimelineRow(
                                                      rowIndex: i,
                                                      channel:
                                                          widget.channels[i],
                                                      programs: widget.epg
                                                          .displayPrograms(
                                                              widget.channels[i]
                                                                  .epgId,
                                                              widget.channels[i]
                                                                  .name),
                                                      windowStart: _windowStart,
                                                      windowEnd: _windowEnd,
                                                      pixelsPerMinute:
                                                          _pixelsPerMinute,
                                                      onOpen: () =>
                                                          widget.onOpen(widget
                                                              .channels[i]),
                                                      onOpenCatchup: widget
                                                                  .onOpenCatchup ==
                                                              null
                                                          ? null
                                                          : (at) => widget
                                                                  .onOpenCatchup!(
                                                              widget
                                                                  .channels[i],
                                                              at),
                                                      onShowOptions: () =>
                                                          widget.onShowOptions(
                                                              widget
                                                                  .channels[i]),
                                                      ensureRowVisible:
                                                          _ensureRowVisible,
                                                      onFocusChanged:
                                                          widget.onFocusChanged,
                                                      onFocusTracked:
                                                          _trackFocus,
                                                      onFocusedBlockGone:
                                                          _onFocusedBlockGone,
                                                      onRegisterBlock:
                                                          _registerBlock,
                                                      onUnregisterBlock:
                                                          _unregisterBlock,
                                                      hScroll: _gridHScroll,
                                                      epgLoading: epgLoading,
                                                      translucent:
                                                          widget.translucent,
                                                    )),
                                          ),
                                        ),
                                      ),
                                      if (pillGap > 0)
                                        SliverToBoxAdapter(
                                            child: SizedBox(height: pillGap)),
                                    ],
                                  ),
                                  Positioned(
                                    left: nowX,
                                    top: 0,
                                    bottom: 0,
                                    child: const IgnorePointer(
                                      child: SizedBox(
                                        width: 2,
                                        child:
                                            ColoredBox(color: Colors.redAccent),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (gapRow != null && _detailsProgram != null)

                ListenableBuilder(
                  listenable: _gridVScroll,
                  builder: (context, child) => Positioned(
                    left: _channelColumnWidth + 1 + 4,
                    right: 4,
                    top: (gapRow + 1) * _rowHeight -
                        (_gridVScroll.hasClients ? _gridVScroll.offset : 0.0),
                    height: gap,
                    child: child!,
                  ),
                  child: IgnorePointer(
                    child: _GuideRowDetails(
                      key: ValueKey(gapRow),
                      program: _detailsProgram!,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TimeRuler extends StatelessWidget {
  const _TimeRuler(
      {required this.windowStart,
      required this.windowEnd,
      required this.pixelsPerMinute});

  final DateTime windowStart;
  final DateTime windowEnd;
  final double pixelsPerMinute;

  @override
  Widget build(BuildContext context) {
    final timeFormat = TimeFormat.hm;
    final firstTick = DateTime(
            windowStart.year,
            windowStart.month,
            windowStart.day,
            windowStart.hour,
            windowStart.minute - windowStart.minute % 30)
        .add(const Duration(minutes: 30));
    final ticks = <DateTime>[
      for (var t = firstTick;
          t.isBefore(windowEnd);
          t = t.add(const Duration(minutes: 30)))
        t,
    ];
    return Stack(
      children: [
        for (final tick in ticks)
          Positioned(
            left: tick.difference(windowStart).inMinutes * pixelsPerMinute,
            top: 0,
            bottom: 0,
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(timeFormat.format(tick),
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 12)),
              ),
            ),
          ),
      ],
    );
  }
}

class _TimelineFilterButton extends StatefulWidget {
  const _TimelineFilterButton(
      {required this.focusNode,
      required this.onPressed,
      this.width,
      this.icon = Icons.search,
      this.label,
      this.semanticLabel});

  final FocusNode focusNode;
  final VoidCallback onPressed;

  final double? width;
  final IconData icon;
  final String? label;
  final String? semanticLabel;

  @override
  State<_TimelineFilterButton> createState() => _TimelineFilterButtonState();
}

class _TimelineFilterButtonState extends State<_TimelineFilterButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final iconColor = _focused ? scheme.tertiary : Colors.white70;
    final label = widget.label;
    return SizedBox(
      width: widget.width ?? _TimelineGuideState._channelColumnWidth,
      height: _TimelineGuideState._rulerHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),

        child: HoldToActivate(
          onTap: () {
            widget.focusNode.requestFocus();
            widget.onPressed();
          },
          child: Focus(
            focusNode: widget.focusNode,
            onFocusChange: (f) => setState(() => _focused = f),

            child: Semantics(
              button: true,
              label: widget.semanticLabel ?? tr('Search channels'),
              child: InkWell(

                onTap: () {
                  widget.focusNode.requestFocus();
                  widget.onPressed();
                },
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  decoration: RefinedFinish.decorate(
                      context,
                      BoxDecoration(
                        color: _focused
                            ? null
                            : Colors.white.withValues(alpha: 0.06),
                        gradient: _focused
                            ? LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.black,
                                  Color.lerp(Colors.black,
                                      scheme.primaryContainer, 0.4)!,
                                  Colors.black,
                                ],
                                stops: const [0.0, 0.5, 1.0],
                              )
                            : null,
                        border: Border.all(
                            color: _focused ? scheme.primary : Colors.white24),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      focused: _focused,
                      focusOnly: true),
                  alignment: Alignment.center,

                  child: label == null
                      ? Icon(widget.icon, size: 16, color: iconColor)

                      : LayoutBuilder(
                          builder: (context, c) => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Row(
                              children: [
                                Icon(widget.icon, size: 16, color: iconColor),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _focused
                                              ? Colors.white
                                              : Colors.white70)),
                                ),
                                if (c.maxWidth >= 120)
                                  Icon(Icons.arrow_drop_down,
                                      size: 18, color: iconColor),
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
    );
  }
}

class _CatchupDayButton extends StatelessWidget {
  const _CatchupDayButton(
      {required this.focusNode, required this.label, required this.onPressed});

  final FocusNode focusNode;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _TimelineFilterButton(
        focusNode: focusNode,
        onPressed: onPressed,
        width: double.infinity,
        icon: Icons.calendar_month,
        label: label,
        semanticLabel: tr('Go to a day'),
      );
}

class _TimelineVirtualKeyboard extends StatelessWidget {
  const _TimelineVirtualKeyboard({
    required this.scope,
    required this.nodes,
    required this.onChar,
    required this.onSpace,
    required this.onBackspace,
    required this.onClose,
    required this.onExitDown,
  });

  static const keyRows = [
    ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M'],
    ['N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'],
    [
      '0', '1', '2', '3', '4', '5', '6', '7', '8', '9',
      'space', 'back', 'close',
    ],
  ];

  final FocusScopeNode scope;

  final List<List<FocusNode>> nodes;

  final void Function(String char) onChar;
  final VoidCallback onSpace;
  final VoidCallback onBackspace;
  final VoidCallback onClose;

  final VoidCallback onExitDown;

  void _moveFocus(int rowDelta, int colDelta) {
    final current = FocusManager.instance.primaryFocus;
    for (var r = 0; r < nodes.length; r++) {
      for (var c = 0; c < nodes[r].length; c++) {
        if (nodes[r][c] != current) continue;
        final nr = r + rowDelta;
        if (nr >= nodes.length) {
          onExitDown();
          return;
        }
        final clampedR = nr.clamp(0, nodes.length - 1);
        final clampedC = (c + colDelta).clamp(0, nodes[clampedR].length - 1);
        nodes[clampedR][clampedC].requestFocus();
        return;
      }
    }
  }

  void _handleKey(String value) {
    switch (value) {
      case 'space':
        onSpace();
      case 'back':
        onBackspace();
      case 'close':
        onClose();
      default:
        onChar(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _moveFocus(-1, 0),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _moveFocus(1, 0),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _moveFocus(0, -1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _moveFocus(0, 1),
      },
      child: FocusScope(
        node: scope,
        child: Column(
          children: [
            for (var r = 0; r < keyRows.length; r++)
              Expanded(
                child: Row(
                  children: [
                    for (var c = 0; c < keyRows[r].length; c++)
                      Expanded(
                        child: _TimelineKeyboardKey(
                          focusNode: nodes[r][c],
                          label: keyRows[r][c],
                          onPressed: () => _handleKey(keyRows[r][c]),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TimelineKeyboardKey extends StatefulWidget {
  const _TimelineKeyboardKey(
      {required this.focusNode, required this.label, required this.onPressed});

  final FocusNode focusNode;
  final String label;
  final VoidCallback onPressed;

  @override
  State<_TimelineKeyboardKey> createState() => _TimelineKeyboardKeyState();
}

class _TimelineKeyboardKeyState extends State<_TimelineKeyboardKey> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final display = switch (widget.label) {
      'space' => tr('Space'),
      'back' => '⌫',
      'close' => '✕',
      final c => c,
    };
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: _focused ? scheme.primary : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),

        child: HoldToActivate(
          onTap: () {
            widget.focusNode.requestFocus();
            widget.onPressed();
          },
          child: InkWell(

            focusNode: widget.focusNode,
            onFocusChange: (f) => setState(() => _focused = f),
            onTap: () {
              widget.focusNode.requestFocus();
              widget.onPressed();
            },
            borderRadius: BorderRadius.circular(6),
            child: Center(
              child: Text(
                display,
                style: TextStyle(
                  fontSize: widget.label == 'space' ? 10 : 13,
                  fontWeight: FontWeight.w600,
                  color: _focused ? scheme.onPrimary : Colors.white70,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectionCheck extends StatelessWidget {
  const _SelectionCheck(this.selection, this.id);
  final ValueListenable<Map<String, Channel>?> selection;
  final String id;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, Channel>?>(
        valueListenable: selection,
        builder: (context, ticked, _) => ticked == null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                    ticked.containsKey(id)
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: ticked.containsKey(id)
                        ? Theme.of(context).colorScheme.primary
                        : Colors.white38),
              ),
      );
}

class _GuideDetailsGrow extends ValueNotifier<double> {
  _GuideDetailsGrow() : super(0);

  double limit = double.infinity;
  bool _disposed = false;

  void set(double extent) {
    if (!_disposed) value = extent;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _GuideRowDetails extends StatefulWidget {
  const _GuideRowDetails({super.key, required this.program});

  final EpgProgram program;

  @override
  State<_GuideRowDetails> createState() => _GuideRowDetailsState();
}

class _GuideRowDetailsState extends State<_GuideRowDetails> {

  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final program = widget.program;
    final scheme = Theme.of(context).colorScheme;
    final small = _compactUi;
    const shadows = [Shadow(color: Colors.black, blurRadius: 4)];
    final now = DateTime.now();
    final live = program.isNowPlaying(now);
    final total = program.stop.difference(program.start).inSeconds;
    final ratio = total <= 0
        ? 0.0
        : (now.difference(program.start).inSeconds / total).clamp(0.0, 1.0);
    final left = (program.stop.difference(now).inSeconds / 60).ceil();
    final description = (program.description ?? '').trim();

    final lineStyle = TextStyle(
        color: Colors.white70,
        fontSize: small ? 11 : 12,
        height: 1.25,
        shadows: GlassBlur.shadows(shadows));
    final descStyle = lineStyle.copyWith(height: 1.3);
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: const Duration(milliseconds: 160),
      child: Container(
        margin: const EdgeInsets.fromLTRB(1, 2, 1, 6),
        padding: EdgeInsets.fromLTRB(10, small ? 5 : 7, 10, small ? 5 : 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.55)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              program.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: small ? 13 : 15,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  shadows: GlassBlur.shadows(shadows)),
            ),
            SizedBox(height: small ? 1 : 2),
            Row(
              children: [
                Text(
                    '${TimeFormat.hm.format(program.start.toLocal())} – '
                    '${TimeFormat.hm.format(program.stop.toLocal())}',
                    style: lineStyle),
                if (live) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 72,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: ratio,
                        minHeight: 3,
                        color: scheme.primary,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      tr('{minutes} min left', {'minutes': '$left'}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: lineStyle,
                    ),
                  ),
                ],
              ],
            ),
            if (description.isNotEmpty) ...[
              SizedBox(height: small ? 3 : 4),
              Expanded(
                child: LayoutBuilder(builder: (context, box) {
                  final line = descStyle.fontSize! *
                      descStyle.height! *
                      MediaQuery.textScalerOf(context).scale(1);
                  final lines = (box.maxHeight / line).floor();
                  if (lines < 1) return const SizedBox.shrink();
                  return Text(
                    description,
                    maxLines: lines,
                    overflow: TextOverflow.ellipsis,
                    style: descStyle,
                  );
                }),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

@visibleForTesting
class GuideChannelName extends StatelessWidget {
  const GuideChannelName(
      {required this.channel, required this.twoLines, required this.style});

  final Channel channel;
  final bool twoLines;
  final TextStyle style;

  static const double tagRoom = 30;

  @override
  Widget build(BuildContext context) {
    Text name() => Text(
          channel.name,
          maxLines: twoLines ? 2 : 1,
          softWrap: twoLines,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
    if (!twoLines) return name();
    return ValueListenableBuilder<Set<String>>(
      valueListenable: Real4kChannels.ids,
      builder: (context, ids, _) {
        if (!ids.contains(channel.id)) return name();
        return LayoutBuilder(builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(text: channel.name, style: style),
            maxLines: 1,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final wraps = painter.didExceedMaxLines;
          painter.dispose();
          if (!wraps) return name();
          return Padding(
              padding: const EdgeInsets.only(right: tagRoom), child: name());
        });
      },
    );
  }
}

class _ChannelLabel extends StatelessWidget {
  const _ChannelLabel(
      {required this.channel,
      this.number,
      this.numberDigits,
      this.playlistTag,
      this.moving = false,
      this.selection});

  final Channel channel;

  final int? number;

  final int? numberDigits;

  final ValueListenable<Map<String, Channel>?>? selection;

  final bool moving;

  final String? playlistTag;

  static double get _fontSize => _compactUi ? 11.0 : (_largeUi ? 14.0 : 12.0);

  static double _numberWidth(int? numberDigits) =>
      _fontSize * math.max(2.2, 0.62 * (numberDigits ?? 0) + 0.2);
  static double get _numberGap => _compactUi ? 6 : 10;

  static Size get logoOnlyBox {
    final h = (_TimelineGuideState._rowHeight * 0.66).roundToDouble();
    return Size(h * 2, h);
  }

  static double logosOnlyColumnWidth(
      {required bool numbered, int? numberDigits}) {
    final width = 8 +
        (numbered ? _numberWidth(numberDigits) + _numberGap : 0) +
        logoOnlyBox.width +
        8;
    return math.max(width, _TimelineGuideState._rulerHeight + 12 + 64);
  }

  Widget _logoOnly(BuildContext context, double fontSize) {
    Widget name() => Align(
          alignment: Alignment.centerLeft,
          child: GuideChannelName(
              channel: channel,
              twoLines: true,
              style: TextStyle(color: Colors.white, fontSize: fontSize)),
        );
    final url = channel.logoUrl;
    if (url == null || url.isEmpty) return name();
    final box = logoOnlyBox;
    return Center(
      child: SizedBox(
        width: box.width,
        height: box.height,
        child: CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.contain,

            memCacheWidth:
                (box.width * MediaQuery.of(context).devicePixelRatio).round(),
            errorWidget: (_, __, ___) => name()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tag = playlistTag;

    final logo = _compactUi ? 24.0 : (_largeUi ? 42.0 : 32.0);

    final logoWidth = _TimelineGuideState._phoneColumn ? logo : logo * 1.75;
    final fontSize = _fontSize;

    final phone = _TimelineGuideState._phoneColumn;

    final wrap = phone || _TimelineGuideState._twoLineNames;
    final row = SizedBox(
      height: _TimelineGuideState._rowHeight,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            8, tag == null ? 0 : (_compactUi ? 11 : 12), 8, 0),
        child: Row(
          children: [
            if (number case final n?)
              SizedBox(
                width: _numberWidth(numberDigits),
                child: Text(
                  '$n',
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  style: TextStyle(color: Colors.white60, fontSize: fontSize),
                ),
              ),
            if (number != null) SizedBox(width: _numberGap),
            if (_logosOnly)
              Expanded(child: _logoOnly(context, fontSize))
            else ...[
              SizedBox(
                width: logoWidth,
                height: logo,
                child: (channel.logoUrl != null && channel.logoUrl!.isNotEmpty)
                    ? CachedNetworkImage(
                        imageUrl: channel.logoUrl!,
                        fit: BoxFit.contain,

                        memCacheWidth: (logoWidth *
                                MediaQuery.of(context).devicePixelRatio)
                            .round(),
                        errorWidget: (_, __, ___) => const Icon(Icons.tv))
                    : const Icon(Icons.tv),
              ),
              SizedBox(width: _compactUi || phone ? 6 : 10),
              Expanded(
                child: GuideChannelName(
                  channel: channel,
                  twoLines: wrap && !(_compactUi && tag != null),
                  style: TextStyle(color: Colors.white, fontSize: fontSize),
                ),
              ),
            ],
            if (moving) const Icon(Icons.swap_vert, color: Colors.amber),
            if (selection case final sel?) _SelectionCheck(sel, channel.id),
          ],
        ),
      ),
    );
    final marked = moving
        ? DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: Colors.amber, width: 2),
              borderRadius: BorderRadius.circular(6),
            ),
            child: row,
          )
        : row;

    final corner = Positioned(
      top: 2,
      right: 4,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RecDot(channel: channel, size: 7),
          Real4kTag(channelId: channel.id, compact: true),
        ],
      ),
    );
    if (tag == null) return Stack(children: [marked, corner]);
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        marked,
        corner,
        Positioned(
          top: 2,
          left: 6,
          right: 6,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.primary,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RowInputs {
  const _RowInputs({
    required this.channel,
    required this.programs,
    required this.windowStart,
    required this.windowEnd,
    required this.pixelsPerMinute,
    required this.rowHeight,
    required this.epgLoading,
    required this.translucent,
    required this.catchup,
    required this.onFocusChanged,
    required this.minute,
    required this.language,
  });

  final Channel channel;
  final List<EpgProgram> programs;
  final DateTime windowStart;
  final DateTime windowEnd;
  final double pixelsPerMinute;
  final double rowHeight;
  final bool epgLoading;
  final bool translucent;
  final bool catchup;
  final Object? onFocusChanged;
  final int minute;
  final String language;

  @override
  bool operator ==(Object other) =>
      other is _RowInputs &&
      identical(channel, other.channel) &&
      identical(programs, other.programs) &&
      windowStart == other.windowStart &&
      windowEnd == other.windowEnd &&
      pixelsPerMinute == other.pixelsPerMinute &&
      rowHeight == other.rowHeight &&
      epgLoading == other.epgLoading &&
      translucent == other.translucent &&
      catchup == other.catchup &&
      onFocusChanged == other.onFocusChanged &&
      minute == other.minute &&
      language == other.language;

  @override
  int get hashCode => Object.hash(identityHashCode(channel),
      identityHashCode(programs), windowStart, minute);
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.rowIndex,
    required this.channel,
    required this.programs,
    required this.windowStart,
    required this.windowEnd,
    required this.pixelsPerMinute,
    required this.onOpen,
    required this.onShowOptions,
    required this.ensureRowVisible,
    required this.onFocusChanged,
    required this.onFocusTracked,
    required this.onRegisterBlock,
    required this.onUnregisterBlock,
    required this.hScroll,
    required this.epgLoading,
    this.onOpenCatchup,
    this.onFocusedBlockGone,
    this.translucent = false,
  });

  final bool translucent;

  final void Function(int rowIndex)? onFocusedBlockGone;

  final void Function(DateTime at)? onOpenCatchup;
  final int rowIndex;
  final Channel channel;
  final List<EpgProgram> programs;
  final DateTime windowStart;
  final DateTime windowEnd;
  final double pixelsPerMinute;
  final VoidCallback onOpen;
  final VoidCallback onShowOptions;
  final void Function(int rowIndex)? ensureRowVisible;
  final void Function(Channel channel, EpgProgram? program)? onFocusChanged;

  final void Function(int rowIndex, EpgProgram? program)? onFocusTracked;
  final void Function(
          int rowIndex, DateTime start, DateTime end, FocusNode node)
      onRegisterBlock;
  final void Function(int rowIndex, FocusNode node) onUnregisterBlock;

  final ScrollController hScroll;

  final bool epgLoading;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final fitting = [
      for (final program in programs)
        if (guideTitleFitsChannel(channel.name, program.title,
            group: channel.group))
          program,
    ];
    final episodes = [
      for (final program in fitting)
        if (guideTitleIsEpisode(program.title)) program,
    ];
    final listed = episodes.isNotEmpty ? episodes : fitting;
    final withoutEcho = [
      for (final program in listed)
        if (!guideTitleEchoesChannel(channel.name, program.title)) program,
    ];
    final shown = withoutEcho.isNotEmpty ? withoutEcho : listed;

    final seenSlots = <String>{};
    final visible = shown
        .where(
            (p) => p.stop.isAfter(windowStart) && p.start.isBefore(windowEnd))
        .where((p) => seenSlots.add(
            '${p.start.millisecondsSinceEpoch}-${p.stop.millisecondsSinceEpoch}'))
        .toList();

    final catchupFrom = onOpenCatchup != null && channel.hasCatchup
        ? now.subtract(Duration(days: channel.catchupDays))
        : null;
    bool replayable(EpgProgram p) =>
        catchupFrom != null &&
        !p.stop.isAfter(now) &&
        !p.start.isBefore(catchupFrom);
    final gaps = catchupFrom == null
        ? const <({DateTime start, DateTime end})>[]
        : _catchupGaps(visible, catchupFrom, now);
    if (visible.isEmpty && gaps.isNotEmpty) {
      return SizedBox(
        height: _TimelineGuideState._rowHeight,
        child: Stack(children: [
          for (final g in gaps) _gapBlock(g),
          _liveRestBlock(gaps.last.end),
        ]),
      );
    }
    if (visible.isEmpty) {

      final totalWidth =
          windowEnd.difference(windowStart).inMinutes * pixelsPerMinute;
      return SizedBox(
        height: _TimelineGuideState._rowHeight,
        child: Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: _ProgramBlock(
            program: null,
            placeholderLabel:
                bingeGuideLabel(channel.name, group: channel.group) ??
                    (epgLoading ? noGuideDataLabel(true) : channel.name),
            isNow: false,
            translucent: translucent,
            onOpen: onOpen,
            onShowOptions: onShowOptions,
            blockLeft: 0,
            blockWidth: totalWidth,
            hScroll: hScroll,
            onRegister: (node) =>
                onRegisterBlock(rowIndex, windowStart, windowEnd, node),
            onUnregister: (node) => onUnregisterBlock(rowIndex, node),
            onFocusedDispose: () => onFocusedBlockGone?.call(rowIndex),
            onFocusGained: () {
              ensureRowVisible?.call(rowIndex);
              onFocusChanged?.call(channel, null);
              onFocusTracked?.call(rowIndex, null);
            },
          ),
        ),
      );
    }
    double leftFor(EpgProgram p) => p.start.isBefore(windowStart)
        ? 0.0
        : p.start.difference(windowStart).inMinutes * pixelsPerMinute;
    double widthFor(EpgProgram p) =>
        (p.stop.isAfter(windowEnd) ? windowEnd : p.stop)
            .difference(p.start.isBefore(windowStart) ? windowStart : p.start)
            .inMinutes *
        pixelsPerMinute;
    return SizedBox(
      height: _TimelineGuideState._rowHeight,
      child: Stack(
        children: [
          for (final program in visible)
            Positioned(

              key: ValueKey(
                  '${program.start.millisecondsSinceEpoch}-${program.stop.millisecondsSinceEpoch}'),
              left: leftFor(program),
              width: widthFor(program),
              top: 4,
              bottom: 4,
              child: _ProgramBlock(
                program: program,
                channel: channel,
                isNow: program.isNowPlaying(now),
                ended: !program.stop.isAfter(now),
                replayable: replayable(program),
                translucent: translucent,
                onOpen: replayable(program)
                    ? () => onOpenCatchup!(program.start)
                    : onOpen,
                onShowOptions: onShowOptions,
                blockLeft: leftFor(program),
                blockWidth: widthFor(program),
                hScroll: hScroll,
                onRegister: (node) => onRegisterBlock(
                    rowIndex, program.start, program.stop, node),
                onUnregister: (node) => onUnregisterBlock(rowIndex, node),
                onFocusedDispose: () => onFocusedBlockGone?.call(rowIndex),
                onFocusGained: () {
                  ensureRowVisible?.call(rowIndex);
                  onFocusChanged?.call(channel, program);
                  onFocusTracked?.call(rowIndex, program);
                },
              ),
            ),
          for (final g in gaps) _gapBlock(g),

          for (final h in _holes(visible, gaps))
            if (catchupFrom != null &&
                !h.end.isAfter(now) &&
                !h.start.isBefore(catchupFrom))
              _gapBlock(h)
            else
              _holeBlock(h),
        ],
      ),
    );
  }

  static const _minHole = Duration(minutes: 5);

  List<({DateTime start, DateTime end})> _holes(
      List<EpgProgram> listed, List<({DateTime start, DateTime end})> gaps) {
    final spans = <({DateTime start, DateTime end})>[
      for (final p in listed) (start: p.start, end: p.stop),
      ...gaps,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final found = <({DateTime start, DateTime end})>[];
    var at = windowStart;
    for (final s in spans) {
      if (s.start.difference(at) >= _minHole) {
        found.add((start: at, end: s.start));
      }
      if (s.end.isAfter(at)) at = s.end;
    }
    if (windowEnd.difference(at) >= _minHole) {
      found.add((start: at, end: windowEnd));
    }
    if (onOpenCatchup == null || !channel.hasCatchup) return found;
    final now = DateTime.now();
    return [
      for (final h in found)
        if (h.start.isBefore(now) && h.end.isAfter(now)) ...[
          if (now.difference(h.start) >= _minHole) (start: h.start, end: now),
          if (h.end.difference(now) >= _minHole) (start: now, end: h.end),
        ] else
          h,
    ];
  }

  Widget _holeBlock(({DateTime start, DateTime end}) h) {
    final left = _leftOf(h.start);
    final width = h.end.difference(h.start).inMinutes * pixelsPerMinute;
    return Positioned(
      key: ValueKey('hole-${h.start.millisecondsSinceEpoch}'),
      left: left,
      width: width,
      top: 4,
      bottom: 4,
      child: _ProgramBlock(
        program: null,
        placeholderLabel:
            bingeGuideLabel(channel.name, group: channel.group) ??
                (epgLoading ? noGuideDataLabel(true) : channel.name),
        isNow: false,
        ended: !h.end.isAfter(DateTime.now()),
        translucent: translucent,
        onOpen: onOpen,
        onShowOptions: onShowOptions,
        blockLeft: left,
        blockWidth: width,
        hScroll: hScroll,
        onRegister: (node) => onRegisterBlock(rowIndex, h.start, h.end, node),
        onUnregister: (node) => onUnregisterBlock(rowIndex, node),
        onFocusedDispose: () => onFocusedBlockGone?.call(rowIndex),
        onFocusGained: () {
          ensureRowVisible?.call(rowIndex);
          onFocusChanged?.call(channel, null);
          onFocusTracked?.call(rowIndex, null);
        },
      ),
    );
  }

  double _leftOf(DateTime t) => t.isBefore(windowStart)
      ? 0.0
      : t.difference(windowStart).inMinutes * pixelsPerMinute;

  List<({DateTime start, DateTime end})> _catchupGaps(
      List<EpgProgram> listed, DateTime from, DateTime now) {
    final out = <({DateTime start, DateTime end})>[];
    final first = from.isAfter(windowStart) ? from : windowStart;
    final firstLocal = first.toLocal();
    var h = DateTime(
        firstLocal.year, firstLocal.month, firstLocal.day, firstLocal.hour);
    final last = now.isBefore(windowEnd) ? now : windowEnd;
    while (h.isBefore(last)) {
      var start = h.isBefore(first) ? first : h;
      var end = h.add(const Duration(hours: 1));
      if (end.isAfter(last)) end = last;
      final covered =
          listed.any((p) => p.start.isBefore(end) && p.stop.isAfter(start));
      if (!covered && end.difference(start) >= const Duration(minutes: 5)) {
        out.add((start: start, end: end));
      }
      h = h.add(const Duration(hours: 1));
    }
    return out;
  }

  Widget _gapBlock(({DateTime start, DateTime end}) g) {
    final left = _leftOf(g.start);
    final width = g.end.difference(g.start).inMinutes * pixelsPerMinute;
    return Positioned(
      key: ValueKey('gap-${g.start.millisecondsSinceEpoch}'),
      left: left,
      width: width,
      top: 4,
      bottom: 4,
      child: _ProgramBlock(
        program: null,
        placeholderLabel: tr('Catch-up {time}',
            {'time': TimeFormat.hm.format(g.start.toLocal())}),
        isNow: false,
        ended: true,
        replayable: true,
        translucent: translucent,
        onOpen: () => onOpenCatchup!(g.start),
        onShowOptions: onShowOptions,
        blockLeft: left,
        blockWidth: width,
        hScroll: hScroll,
        onRegister: (node) => onRegisterBlock(rowIndex, g.start, g.end, node),
        onUnregister: (node) => onUnregisterBlock(rowIndex, node),
        onFocusedDispose: () => onFocusedBlockGone?.call(rowIndex),
        onFocusGained: () {
          ensureRowVisible?.call(rowIndex);
          onFocusChanged?.call(channel, null);
          onFocusTracked?.call(rowIndex, null);
        },
      ),
    );
  }

  Widget _liveRestBlock(DateTime from) {
    final left = _leftOf(from);
    final width = windowEnd.difference(from).inMinutes * pixelsPerMinute;
    return Positioned(
      key: const ValueKey('live-rest'),
      left: left,
      width: width,
      top: 4,
      bottom: 4,
      child: _ProgramBlock(
        program: null,
        placeholderLabel:
            bingeGuideLabel(channel.name, group: channel.group) ??
                (epgLoading ? noGuideDataLabel(true) : channel.name),
        isNow: false,
        translucent: translucent,
        onOpen: onOpen,
        onShowOptions: onShowOptions,
        blockLeft: left,
        blockWidth: width,
        hScroll: hScroll,
        onRegister: (node) => onRegisterBlock(rowIndex, from, windowEnd, node),
        onUnregister: (node) => onUnregisterBlock(rowIndex, node),
        onFocusedDispose: () => onFocusedBlockGone?.call(rowIndex),
        onFocusGained: () {
          ensureRowVisible?.call(rowIndex);
          onFocusChanged?.call(channel, null);
          onFocusTracked?.call(rowIndex, null);
        },
      ),
    );
  }
}

class _GuideNowChip extends StatelessWidget {
  const _GuideNowChip({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.amber,
          backgroundColor: Colors.black87,
          side: const BorderSide(color: Colors.amber),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          visualDensity: VisualDensity.compact,
        ),
        icon: const Icon(Icons.fast_forward, size: 16),
        label: Text(tr('Now')),
        onPressed: onPressed,
      );
}

class _ProgramBlock extends StatefulWidget {
  const _ProgramBlock(
      {required this.program,
      required this.isNow,
      required this.onOpen,
      required this.onShowOptions,
      required this.blockLeft,
      required this.blockWidth,
      required this.hScroll,
      this.onFocusGained,
      this.placeholderLabel,
      this.onRegister,
      this.onUnregister,
      this.ended = false,
      this.replayable = false,
      this.onFocusedDispose,
      this.channel,
      this.translucent = false});

  final VoidCallback? onFocusedDispose;

  final Channel? channel;

  final bool translucent;

  final bool ended;
  final bool replayable;

  final EpgProgram? program;
  final String? placeholderLabel;
  final bool isNow;
  final VoidCallback onOpen;

  final VoidCallback onShowOptions;
  final VoidCallback? onFocusGained;

  final double blockLeft;
  final double blockWidth;
  final ScrollController hScroll;

  final void Function(FocusNode node)? onRegister;
  final void Function(FocusNode node)? onUnregister;

  @override
  State<_ProgramBlock> createState() => _ProgramBlockState();
}

class _ProgramBlockState extends State<_ProgramBlock> {
  String _spokenLabel() {
    final p = widget.program;
    if (p == null) {
      return widget.placeholderLabel ?? tr('No guide information');
    }
    return '${p.title}, ${TimeFormat.hm.format(p.start.toLocal())} – '
        '${TimeFormat.hm.format(p.stop.toLocal())}';
  }

  bool _focused = false;
  final FocusNode _node = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.onRegister?.call(_node);
  }

  @override
  void didUpdateWidget(_ProgramBlock old) {
    super.didUpdateWidget(old);
    if (old.program?.start != widget.program?.start ||
        old.program?.stop != widget.program?.stop) {
      old.onUnregister?.call(_node);
      widget.onRegister?.call(_node);
    }
  }

  @override
  void dispose() {
    widget.onUnregister?.call(_node);

    if (_focused) widget.onFocusedDispose?.call();
    _node.dispose();
    super.dispose();
  }

  void _revealHorizontally() {
    if (!widget.hScroll.hasClients) return;
    final pos = widget.hScroll.position;
    if (!pos.hasContentDimensions) return;
    final viewLeft = pos.pixels;
    final viewRight = viewLeft + pos.viewportDimension;
    final overlaps = widget.blockLeft < viewRight &&
        widget.blockLeft + widget.blockWidth > viewLeft;
    if (overlaps) return;
    pos.jumpTo(widget.blockLeft.clamp(0.0, pos.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final accent = scheme.primary;

    final gradientAccent = scheme.primaryContainer;

    final quiet = FocusLook.of(context);
    final focusText = FocusLook.focusedText(context, accent);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),

      child: HoldToActivate(
        onTap: widget.onOpen,
        onHold: widget.onShowOptions,
        child: Focus(
          focusNode: _node,
          onFocusChange: (f) {
            setState(() => _focused = f);

            if (f) {
              widget.onFocusGained?.call();
              _revealHorizontally();
            }
          },

          child: Semantics(
            button: true,
            label: _spokenLabel(),
            child: InkWell(

              onTap: () {
                _node.requestFocus();
                widget.onOpen();
              },

              child: ListenableBuilder(
                listenable: widget.hScroll,
                builder: (context, _) {
                  final scrollX =
                      widget.hScroll.hasClients ? widget.hScroll.offset : 0.0;
                  final maxInset =
                      (widget.blockWidth - 40.0).clamp(0.0, double.infinity);
                  final inset =
                      (scrollX - widget.blockLeft).clamp(0.0, maxInset);
                  final title = Text(
                    widget.program?.title ?? widget.placeholderLabel ?? '',

                    maxLines: _compactUi ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: _focused
                            ? focusText
                            : widget.program == null
                                ? Colors.white54
                                : widget.ended
                                    ? Colors.white60
                                    : Colors.white,
                        fontSize: 12,
                        fontStyle: widget.program == null
                            ? FontStyle.italic
                            : FontStyle.normal,

                        shadows: GlassBlur.shadows(widget.translucent
                            ? const [Shadow(color: Colors.black, blurRadius: 4)]
                            : null)),
                  );

                  final fits = widget.blockWidth - inset >= 56;
                  final replay = widget.replayable && fits;
                  final rec = fits &&
                      RecordingService.supported &&
                      !widget.ended &&
                      widget.channel != null &&
                      widget.program != null;
                  return Padding(
                    padding: EdgeInsets.only(left: inset),
                    child: _withPlaceLine(Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: RefinedFinish.decorate(
                          context,
                          BoxDecoration(
                            color: _focused
                                ? (quiet ? FocusLook.tint : null)
                                : widget.isNow
                                    ? (widget.translucent

                                        ? Colors.black.withValues(
                                            alpha: context
                                                    .read<AppPreferences>()
                                                    .guideOverlayOpacity *
                                                (0.45 / 0.55))
                                        : Colors.black87)
                                    : Colors.white.withValues(alpha: 0.06),

                            gradient: _focused && !quiet
                                ? LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Colors.black,
                                      Color.lerp(
                                          Colors.black, gradientAccent, 0.4)!,
                                      Colors.black,
                                    ],
                                    stops: const [0.0, 0.5, 1.0],
                                  )
                                : null,

                            border: Border.all(
                              color: _focused
                                  ? (quiet ? FocusLook.outline : accent)
                                  : _columnLineColor?.a == 0
                                      ? Colors.transparent
                                      : widget.isNow
                                          ? (_columnLineColor ?? accent)
                                              .withValues(alpha: 0.85)
                                          : _columnLineColor?.withValues(
                                                  alpha: 0.45) ??
                                              Colors.white24,
                              width: _focused ? 2 : (widget.isNow ? 1.5 : 1),
                            ),
                            borderRadius: BorderRadius.circular(6),
                            boxShadow: GlassBlur.shadows(_focused && !quiet
                                ? [
                                    BoxShadow(
                                        color: accent.withValues(alpha: 0.5),
                                        blurRadius: 10)
                                  ]
                                : const []),
                          ),
                          focused: _focused,
                          focusOnly: true),
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
                      child: replay || rec
                          ? Row(children: [
                              if (rec)
                                _ProgrammeRecMark(
                                    channel: widget.channel!,
                                    program: widget.program!),
                              if (replay)
                                const Padding(
                                  padding: EdgeInsets.only(right: 4),
                                  child: Icon(Icons.history,
                                      size: 13, color: Colors.amber),
                                ),
                              Expanded(child: title),
                            ])
                          : title,
                    )),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _withPlaceLine(Widget box) {
    final p = widget.program;
    final ch = widget.channel;
    if (!widget.replayable || p == null || ch == null) return box;
    return ValueListenableBuilder<int>(
      valueListenable: CatchupResume.changes,
      child: box,
      builder: (context, _, box) {
        final watched = CatchupResume.watchedFraction(ch.id, p.start, p.stop);
        if (watched == null) return box!;
        return Stack(fit: StackFit.expand, children: [
          box!,
          Positioned(
            left: 6,
            right: 6,
            bottom: 2,
            height: 3,
            child: CatchupPlaceLine(watched: watched),
          ),
        ]);
      },
    );
  }
}

class CatchupPlaceLine extends StatelessWidget {
  const CatchupPlaceLine({super.key, required this.watched});

  final double watched;

  static const color = Color(0xFF4FC3F7);

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(1.5),
        child: Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Color(0x26FFFFFF)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: watched.clamp(0.0, 1.0),
            child: const ColoredBox(color: color),
          ),
        ]),
      );
}

class _ProgrammeRecMark extends StatelessWidget {
  const _ProgrammeRecMark({required this.channel, required this.program});
  final Channel channel;
  final EpgProgram program;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: RecordingService.instance,
        builder: (context, _) =>
            RecordingService.instance.entryForProgramme(channel, program) ==
                    null
                ? const SizedBox.shrink()
                : Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(right: 5),
                    decoration: const BoxDecoration(
                        shape: BoxShape.circle, color: Colors.redAccent),
                  ),
      );
}

bool _isShortPhoneScreen(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.height < 500 &&
      size.width > size.height &&
      !context.read<AppPreferences>().isTelevision &&
      !isDesktopTarget;
}
