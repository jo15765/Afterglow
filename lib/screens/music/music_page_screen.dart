// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/music/music_library.dart';
import '../../services/music/music_models.dart';
import '../../services/music/music_player.dart';
import '../../services/music/music_catalog.dart';
import '../../services/play_on_tv/play_on_tv_music.dart';
import '../../utils/refined_finish.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/play_on_tv_sheet.dart';
import '../../widgets/top_notice_overlay.dart';
import '../../widgets/tv_dialog_option.dart';
import 'music_menus.dart';
import 'music_screen.dart' show MusicHoldKeys, MusicMiniPlayer, MusicTvMiniBar;
import 'music_widgets.dart';

/// The viewer's own lists, shown like any page.
enum MusicLocalKind { liked, history, playlist }

/// Opens an album, playlist, artist or mood page.
Future<void> openMusicPage(BuildContext context, MusicCollection item) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MusicPageScreen(item: item),
        settings: const RouteSettings(name: 'music-page')));

/// Liked songs, History or one of the viewer's playlists.
Future<void> openMusicLocal(BuildContext context, MusicLocalKind kind,
        {String? playlistId}) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MusicPageScreen(local: kind, playlistId: playlistId),
        settings: const RouteSettings(name: 'music-page')));

class MusicPageScreen extends StatefulWidget {
  const MusicPageScreen({super.key, this.item, this.local, this.playlistId})
      : assert(item != null || local != null);

  final MusicCollection? item;
  final MusicLocalKind? local;
  final String? playlistId;

  @override
  State<MusicPageScreen> createState() => _MusicPageScreenState();
}

class _MusicPageScreenState extends State<MusicPageScreen> {
  final _rows = MusicRows();

  /// A TV's mini player pill ([MusicTvMiniBar]) and its own stop.
  final _mini = FocusScopeNode(debugLabel: 'music-page-mini');
  final _miniTile = FocusNode(debugLabel: 'music-page-mini-tile');
  FocusNode? _beforeMini;

  /// TV: Down held = the mini player, Up held = the page's top.
  late final _holds = MusicHoldKeys(
    onDown: _focusMini,
    onUp: () {
      final first = _rows.first;
      if (first == null || first.hasFocus) return false;
      first.focus();
      return true;
    },
    active: () =>
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? false) &&
        (context.read<AppPreferences?>()?.isTelevision ?? false),
  );

  bool _focusMini() {
    if (_mini.hasFocus) return false;
    final from = FocusManager.instance.primaryFocus;
    if (!MusicTvMiniBar.focus(_mini, _miniTile)) return false;
    _beforeMini = from;
    return true;
  }

  void _leaveMini() {
    final back = _beforeMini;
    _beforeMini = null;
    if (back != null && (back.context?.mounted ?? false)) {
      back.requestFocus();
    } else {
      (_rows.lastRow ?? _rows.first)?.focus();
    }
  }

  MusicPage? _page;
  List<MusicTrack> _tracks = [];
  String? _continuation;
  bool _loading = true;
  bool _loadingMore = false;

  /// An artist page's About, opened (MORE).
  bool _aboutOpen = false;

  /// An artist with a wide photo: Square's artist page (the photo across
  /// the top, the name on it, Mix / Play / Follow).
  bool get _hero => _isArtist && _page?.banner != null;
  bool _failed = false;

  MusicCollection? get _item => widget.item;
  bool get _remote => _item != null;

  @override
  void initState() {
    super.initState();
    _holds.attach();
    if (_remote) {
      unawaited(_load());
    } else {
      _loading = false;
      MusicLibrary.instance?.addListener(_libraryChanged);
    }
  }

  @override
  void dispose() {
    MusicLibrary.instance?.removeListener(_libraryChanged);
    _holds.detach();
    _rows.dispose();
    _mini.dispose();
    _miniTile.dispose();
    super.dispose();
  }

  void _libraryChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final item = _item!;
      final page =
          await MusicCatalog.current.page(item.id, params: item.params);
      if (!mounted) return;
      setState(() {
        _page = page;
        _tracks = page.tracks;
        _continuation = page.continuation;
        _loading = false;
      });
      // An artist's page: the remote starts on the big Play, not on Mix.
      if (_hero) _rows.row('buttons').last = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusFirst());
    } on MusicUnavailable {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  /// A long playlist's next songs, when the remote / list gets near the end.
  Future<void> _more() async {
    final token = _continuation;
    if (token == null || _loadingMore) return;
    _loadingMore = true;
    try {
      final more = await MusicCatalog.current.more(token, page: _page);
      if (!mounted) return;
      final have = {for (final t in _tracks) t.videoId};
      setState(() {
        _tracks = [
          ..._tracks,
          for (final t in more.tracks)
            if (have.add(t.videoId)) t
        ];
        _continuation = more.continuation;
      });
    } on MusicUnavailable {
      // Tried again near the end.
    } finally {
      _loadingMore = false;
    }
  }

  void _focusFirst() {
    if (!mounted) return;
    final tv = context.read<AppPreferences?>()?.isTelevision ?? false;
    if (tv) _rows.first?.focus();
  }

  // --- What the page shows ---------------------------------------------------

  String get _title => switch (widget.local) {
        MusicLocalKind.liked => tr('Liked songs'),
        MusicLocalKind.history => tr('History'),
        MusicLocalKind.playlist =>
          MusicLibrary.instance?.playlist(widget.playlistId!)?.name ?? '',
        null => _page?.title.isNotEmpty == true ? _page!.title : _item!.title,
      };

  List<MusicTrack> get _songs => switch (widget.local) {
        MusicLocalKind.liked => MusicLibrary.instance?.liked ?? const [],
        MusicLocalKind.history => [
            for (final p in MusicLibrary.instance?.plays ?? const <MusicPlay>[])
              p.track
          ],
        MusicLocalKind.playlist =>
          MusicLibrary.instance?.tracksOf(widget.playlistId!) ?? const [],
        null => _tracks,
      };

  String? get _art => switch (widget.local) {
        MusicLocalKind.playlist => _songs.firstOrNull?.thumbnailAt(544),
        null => _page?.thumbnail ?? _item?.thumbnail,
        _ => null,
      };

  bool get _isArtist =>
      (_page?.kind ?? _item?.kind) == MusicCollectionKind.artist;

  bool get _numbered =>
      (_page?.kind ?? _item?.kind) == MusicCollectionKind.album;

  /// A mood / genre page: its playlists only (no picture, nothing to save).
  bool get _mood => _item?.kind == MusicCollectionKind.mood;

  void _play({int start = 0, bool shuffled = false}) {
    final songs = _songs;
    if (songs.isEmpty) return;
    unawaited(MusicPlayer.instance
        .playList(songs, start: start, from: _title, shuffled: shuffled));
  }

  Future<void> _mix() async {
    final watch = _page?.radio;
    if (watch != null) {
      await MusicPlayer.instance
          .playRadio(watch, from: tr('{name} mix', {'name': _title}));
    } else if (_songs.isNotEmpty) {
      await MusicPlayer.instance
          .playSong(_songs.first, from: tr('{name} mix', {'name': _title}));
    }
  }

  /// A phone: this page on a TV (an artist's Mix, an album, a playlist).
  Future<void> _playOnTv() async {
    final item = _item;
    await showPlayOnTvSheet(
        context,
        item == null
            ? PlayOnTvMusicItems.list(_title, _songs)
            : _isArtist
                ? PlayOnTvMusicItems.mix(item.id, _title)
                : PlayOnTvMusicItems.page(
                    album: _numbered,
                    id: item.id,
                    params: item.params,
                    title: _title,
                    songs: _songs));
  }

  Future<void> _toggleSaved() async {
    final item = _item;
    final library = MusicLibrary.instance;
    if (item == null || library == null) return;
    final saved = library.isSaved(item.id);
    await library.setSaved(
        MusicCollection(
            id: item.id,
            kind: _page?.kind ?? item.kind,
            title: _title,
            subtitle: _page?.subtitle ?? item.subtitle,
            thumbnail: _art,
            params: item.params),
        !saved);
    TopNotice.show(
        saved ? tr('Removed from your library') : tr('Saved to your library'),
        duration: const Duration(seconds: 3));
    setState(() {});
  }

  Future<void> _playlistMenu() async {
    final library = MusicLibrary.instance;
    final id = widget.playlistId;
    if (library == null || id == null) return;
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(_title),
        children: [
          TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('rename'),
              child: Text(tr('Rename…'))),
          TvDialogOption(
              onPressed: () => Navigator.of(context).pop('delete'),
              child: Text(tr('Delete playlist'))),
          TvDialogOption(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Cancel'))),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'rename') {
      final name = await askMusicName(context,
          title: tr('Rename playlist'),
          label: tr('Playlist name'),
          initial: _title);
      if (name != null && name.isNotEmpty) {
        await library.renamePlaylist(id, name);
      }
    } else if (choice == 'delete') {
      await library.deletePlaylist(id);
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _clearHistory() async {
    final yes = await showGlassMenu<bool>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(tr('Clear history?')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(tr('Quick picks start over from what you play next.'),
                style: const TextStyle(color: Colors.white70)),
          ),
          TvDialogOption(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('Clear history'))),
          TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('Cancel'))),
        ],
      ),
    );
    if (yes == true) await MusicLibrary.instance?.clearHistory();
  }

  // --- Layout ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final songs = _songs;
    final shelves = _page?.shelves ?? const <MusicShelf>[];
    final keys = <String>[
      'buttons',
      if (_hero && _page?.allSongs != null && songs.isNotEmpty) 'all',
      for (var i = 0; i < songs.length; i++) 'song-$i',
      for (final (i, s) in shelves.indexed) 'shelf-$i-${s.title}',
    ];
    _rows.order(keys);

    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_failed) {
      body = Center(
        child: MusicEmpty(
            icon: Icons.cloud_off,
            text: musicUnavailableText(),
            action: tr('Retry'),
            onAction: _load),
      );
    } else {
      body = MusicRowsKeys(
        rows: _rows,
        onDownEnd: tv ? () => _focusMini() : null,
        child: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          slivers: [
            if (_hero) ...[
              SliverToBoxAdapter(child: _artistHero(tv: tv)),
              if (_songs.isNotEmpty)
                SliverToBoxAdapter(child: _topSongsTitle(tv: tv)),
            ] else ...[
              SliverToBoxAdapter(child: _header(tv: tv, wide: wide)),
              SliverToBoxAdapter(child: _buttons(tv: tv)),
            ],
            if (songs.isEmpty && !_remote)
              SliverToBoxAdapter(
                child: MusicEmpty(
                  icon: widget.local == MusicLocalKind.liked
                      ? Icons.favorite_border
                      : Icons.queue_music,
                  text: switch (widget.local) {
                    MusicLocalKind.liked => tr(
                        'Songs you like show here. Hold OK on a song (or press and hold it) and pick Like.'),
                    MusicLocalKind.history => tr('Songs you play show here.'),
                    _ => tr(
                        'Add songs with Add to playlist… in a song\'s menu (hold OK on it, or press and hold it).'),
                  },
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: tv ? 18 : 6),
              sliver: SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, i) {
                  final handle = _rows.row('song-$i');
                  if (i >= songs.length - 10) unawaited(_more());
                  return SongRow(
                    key: ValueKey('music-song-${songs[i].videoId}-$i'),
                    song: songs[i],
                    number: _numbered ? i + 1 : null,
                    focusNode: handle.node(0),
                    onTap: () => _play(start: i),
                    onHold: () => showSongMenu(context, songs[i],
                        playlistId: widget.local == MusicLocalKind.playlist
                            ? widget.playlistId
                            : null,
                        inHistory: widget.local == MusicLocalKind.history),
                  );
                },
              ),
            ),
            for (final (i, shelf) in shelves.indexed)
              SliverToBoxAdapter(child: _shelf(shelf, i, tv: tv)),
            const SliverToBoxAdapter(child: SizedBox(height: 140)),
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: MusicStyle.background,
      body: SafeArea(
        // What's playing stays at hand on every page (Square): a TV's as a
        // small pill over the page's bottom (the list ends with room for it).
        child: tv
            ? Stack(children: [
                Positioned.fill(child: body),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: Center(
                    child: MusicTvMiniBar(
                        scope: _mini, tile: _miniTile, onUp: _leaveMini),
                  ),
                ),
              ])
            : Column(children: [
                Expanded(child: body),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: MusicMiniPlayer(bar: true),
                ),
              ]),
      ),
    );
  }

  /// The artist's photo across the top, faded into the page, the name on
  /// it; under it Mix · Play (big) · Follow, the audience chips, About.
  Widget _artistHero({required bool tv}) {
    final page = _page!;
    final size = MediaQuery.sizeOf(context);
    final height = tv
        ? size.height * 0.46
        : (size.width * 0.95).clamp(220.0, size.height * 0.55);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final library = MusicLibrary.instance;
    final saved = library?.isSaved(_item!.id) ?? false;
    final handle = _rows.row('buttons');
    Widget round(int i, IconData icon, String label, VoidCallback onTap,
            {bool big = false, bool lit = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Tooltip(
            message: label,
            child: Semantics(
              button: true,
              label: label,
              child: MusicTile(
                focusNode: handle.node(i),
                onFocus: () => handle.last = i,
                onTap: onTap,
                radius: 60,
                builder: (context, focused) => Container(
                  width: big ? 84 : 56,
                  height: big ? 84 : 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: big
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.16),
                  ),
                  child: Icon(icon,
                      size: big ? 46 : 28,
                      color: big
                          ? Colors.black
                          : lit
                              ? Theme.of(context).colorScheme.primary
                              : Colors.white),
                ),
              ),
            ),
          ),
        );
    Widget chip(IconData icon, String text) => Container(
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: Colors.white70),
            const SizedBox(width: 8),
            Text(text,
                style: const TextStyle(fontSize: 14.5, color: Colors.white)),
          ]),
        );
    final about = page.description;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: height,
        child: Stack(fit: StackFit.expand, children: [
          CachedNetworkImage(
            imageUrl: page.banner!,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.35),
            memCacheWidth: (size.width * dpr).round(),
            fadeInDuration: const Duration(milliseconds: 200),
            errorWidget: (_, __, ___) => const SizedBox.shrink(),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.35, 1],
                colors: [Colors.transparent, MusicStyle.background],
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 12,
            child: Text(_title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: tv ? 58 : 46,
                    height: 1.05,
                    color: Colors.white,
                    shadows: GlassBlur.shadows(const [
                      Shadow(blurRadius: 12, color: Colors.black54)
                    ]))),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          round(0, Icons.radio, tr('Mix'), () => unawaited(_mix())),
          round(1, Icons.play_arrow, tr('Top songs'), () => _play(), big: true),
          if (library != null)
            round(
                2,
                saved ? Icons.star : Icons.star_border,
                saved ? tr('Saved') : tr('Follow'),
                () => unawaited(_toggleSaved()),
                lit: saved),
          if (musicCanPlayOnTv)
            round(library == null ? 2 : 3, Icons.cast, tr('Play on TV'),
                () => unawaited(_playOnTv())),
        ],
      ),
      const SizedBox(height: 10),
      Wrap(alignment: WrapAlignment.center, children: [
        if (page.subscribers case final s?) chip(Icons.people_outline, s),
        if (page.audience case final a?) chip(Icons.graphic_eq, a),
      ]),
      if (about != null)
        Padding(
          padding: EdgeInsets.fromLTRB(tv ? 32 : 20, 18, 20, 0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('About'),
                style: const TextStyle(fontSize: 20, color: Colors.white)),
            const SizedBox(height: 6),
            Text(about,
                maxLines: _aboutOpen ? 30 : 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 15, height: 1.35, color: MusicStyle.muted)),
            ExcludeFocus(
              excluding: tv,
              child: TextButton(
                onPressed: () => setState(() => _aboutOpen = !_aboutOpen),
                child: Text(_aboutOpen ? tr('LESS') : tr('MORE')),
              ),
            ),
          ]),
        ),
    ]);
  }

  /// "Top songs ›": the artist's whole song list.
  Widget _topSongsTitle({required bool tv}) {
    final all = _page?.allSongs;
    return Padding(
      padding: EdgeInsets.fromLTRB(tv ? 28 : 16, 12, 16, 4),
      child: Row(children: [
        if (all != null)
          MusicTile(
            focusNode: _rows.row('all').node(0),
            onTap: () => unawaited(openMusicPage(context, all)),
            radius: 12,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            builder: (context, focused) =>
                Row(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('Top songs'),
                  style: MusicStyle.shelfTitle(context, tv: tv)),
              const Icon(Icons.chevron_right, color: Colors.white70, size: 30),
            ]),
          )
        else
          Text(tr('Top songs'), style: MusicStyle.shelfTitle(context, tv: tv)),
      ]),
    );
  }

  Widget _header({required bool tv, required bool wide}) {
    final page = _page;
    final artSize = tv ? 230.0 : (wide ? 220.0 : 200.0);
    final art = switch (widget.local) {
      MusicLocalKind.liked => _iconArt(Icons.favorite, artSize),
      MusicLocalKind.history => _iconArt(Icons.history, artSize),
      _ => MusicArt(
          url: _art,
          size: artSize,
          round: _isArtist,
          radius: MusicStyle.corner),
    };
    final lines = <Widget>[
      Text(_title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: TextStyle(
              fontSize: tv ? 34 : 28,
              fontWeight: FontWeight.w700,
              color: Colors.white)),
      if (page?.artists.isNotEmpty == true)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(page!.artists.map((a) => a.name).join(', '),
              style: const TextStyle(fontSize: 17, color: Colors.white)),
        ),
      if (page?.subtitle ?? _item?.subtitle case final s? when s.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(s,
              style: const TextStyle(fontSize: 15, color: MusicStyle.muted)),
        ),
      if (page?.details case final d?)
        Text(d, style: const TextStyle(fontSize: 14, color: MusicStyle.muted)),
      if (!_remote)
        Text(trPlural(_songs.length, '{n} song', '{n} songs'),
            style: const TextStyle(fontSize: 14, color: MusicStyle.muted)),
      if (page?.description case final d?)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(d,
              maxLines: tv ? 3 : 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: Colors.white70)),
        ),
    ];
    if (_mood) {
      return Padding(
        padding: EdgeInsets.fromLTRB(tv ? 32 : 20, 24, 20, 4),
        child: lines.first,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(tv ? 32 : 20, 20, 20, 8),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              art,
              const SizedBox(width: 28),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: lines),
              ),
            ])
          : Column(children: [art, const SizedBox(height: 16), ...lines]),
    );
  }

  Widget _iconArt(IconData icon, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(MusicStyle.corner),
          gradient: LinearGradient(colors: [
            Theme.of(context).colorScheme.primary.withValues(alpha: 0.6),
            const Color(0xFF202020),
          ], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Icon(icon, size: size * 0.4, color: Colors.white),
      );

  Widget _buttons({required bool tv}) {
    final handle = _rows.row('buttons');
    final library = MusicLibrary.instance;
    final buttons = <({IconData icon, String label, VoidCallback onTap})>[
      if (_songs.isNotEmpty) ...[
        (
          icon: Icons.play_arrow,
          label: _isArtist ? tr('Top songs') : tr('Play'),
          onTap: () => _play()
        ),
        (
          icon: Icons.shuffle,
          label: tr('Shuffle'),
          onTap: () => _play(shuffled: true)
        ),
      ],
      if (_isArtist)
        (icon: Icons.radio, label: tr('Mix'), onTap: () => unawaited(_mix())),
      if (musicCanPlayOnTv && !_mood && (_isArtist || _songs.isNotEmpty))
        (
          icon: Icons.cast,
          label: tr('Play on TV'),
          onTap: () => unawaited(_playOnTv())
        ),
      if (_page?.allSongs case final all? when _isArtist)
        (
          icon: Icons.library_music,
          label: tr('All songs'),
          onTap: () => unawaited(openMusicPage(context, all))
        ),
      if (_remote && library != null && !_mood)
        (
          icon: library.isSaved(_item!.id)
              ? Icons.bookmark
              : Icons.bookmark_border,
          label: library.isSaved(_item!.id) ? tr('Saved') : tr('Save'),
          onTap: () => unawaited(_toggleSaved())
        ),
      if (_songs.isNotEmpty && _remote && library != null)
        (
          icon: Icons.playlist_add,
          label: tr('Add to playlist…'),
          onTap: () => unawaited(showAddToPlaylist(context, _songs))
        ),
      if (widget.local == MusicLocalKind.playlist)
        (
          icon: Icons.more_horiz,
          label: tr('More'),
          onTap: () => unawaited(_playlistMenu())
        ),
      if (widget.local == MusicLocalKind.history && _songs.isNotEmpty)
        (
          icon: Icons.delete_sweep_outlined,
          label: tr('Clear history'),
          onTap: () => unawaited(_clearHistory())
        ),
    ];
    if (buttons.isEmpty) return const SizedBox(height: 8);
    handle.count = buttons.length;
    return SizedBox(
      height: 64,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: tv ? 28 : 16, vertical: 6),
        itemCount: buttons.length,
        itemBuilder: (context, i) {
          final b = buttons[i];
          final primary = i == 0 && _songs.isNotEmpty;
          return Padding(
            padding: const EdgeInsets.only(right: 10),
            child: MusicTile(
              focusNode: handle.node(i),
              autofocus: false,
              onFocus: () => handle.last = i,
              onTap: b.onTap,
              radius: 26,
              builder: (context, focused) => Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: primary
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(26),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(b.icon,
                      size: 22, color: primary ? Colors.black : Colors.white),
                  const SizedBox(width: 8),
                  Text(b.label,
                      style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: primary ? Colors.black : Colors.white)),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  /// [i]: two shelves can share a title; the row key needs its place too
  /// (alpha 1195 review).
  Widget _shelf(MusicShelf shelf, int i, {required bool tv}) {
    final handle = _rows.row('shelf-$i-${shelf.title}');
    final items = shelf.items;
    return MusicCardShelf(
      handle: handle,
      title: shelf.title,
      count: items.length,
      tv: tv,
      cardSize: tv ? 170 : 150,
      card: (context, i, node, size, onFocus) => musicItemCard(
          context, items[i],
          node: node, size: size, onFocus: onFocus),
    );
  }
}

/// A shelf item as a card: a song plays (with its radio), a page opens.
Widget musicItemCard(BuildContext context, Object item,
    {required FocusNode node,
    required double size,
    required VoidCallback onFocus,
    List<MusicTrack>? songsAround}) {
  if (item is MusicTrack) {
    return MusicCard(
      focusNode: node,
      onFocus: onFocus,
      size: size,
      title: item.title,
      subtitle: item.artistLine,
      image: item.thumbnailAt(400),
      icon: Icons.music_note,
      onTap: () => unawaited(MusicPlayer.instance.playSong(item)),
      onHold: () => unawaited(showSongMenu(context, item)),
    );
  }
  final c = item as MusicCollection;
  return MusicCard(
    focusNode: node,
    onFocus: onFocus,
    size: size,
    title: c.title,
    subtitle: c.subtitle,
    image: c.thumbnail,
    round: c.kind == MusicCollectionKind.artist,
    icon: c.kind == MusicCollectionKind.artist ? Icons.person : Icons.album,
    onTap: () => unawaited(openMusicPage(context, c)),
  );
}
