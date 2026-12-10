// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/cloud_sync_service.dart' show describeSyncDevice;
import '../../services/music/spotify_export.dart';
import '../../services/music/spotify_file_server.dart';
import '../../services/music/spotify_library_import.dart';
import '../../services/music/ytm_account.dart';
import 'music_menus.dart' show importFromSpotify;
import 'music_settings_screen.dart' show openMusicAccount;
import 'music_widgets.dart';

/// V-Musik > Import from Spotify (Library, V-Musik settings; owner,
/// 2026-12-05: "Build option 1 and 2 ... these settings should all be within
/// V-Musik"): the whole library from Spotify's data download, one playlist
/// or album by its link, or through the viewer's YouTube Music account.
Future<void> openSpotifyImport(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const SpotifyImportScreen(),
        settings: const RouteSettings(name: 'music-spotify')));

bool _tvOf(BuildContext context) =>
    context.read<AppPreferences?>()?.isTelevision ?? false;

/// A page of V-Musik's import: black, a title, centred on a wide screen.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: MusicStyle.background,
        appBar: AppBar(
          backgroundColor: MusicStyle.background,
          foregroundColor: Colors.white,
          title: Text(title),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
              children: children,
            ),
          ),
        ),
      );
}

/// One way in: icon, name, what it does.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.autofocus = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: MusicTile(
        autofocus: autofocus,
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        builder: (context, focused) => Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(MusicStyle.corner)),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(subtitle,
                    style: const TextStyle(
                        color: MusicStyle.muted, fontSize: 14.5)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: Colors.white38),
        ]),
      ),
    );
  }
}

Widget _text(String text,
        {Color color = MusicStyle.muted, double size = 15.5}) =>
    Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Text(text, style: TextStyle(color: color, fontSize: size)),
    );

Widget _step(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Text(text,
          style: const TextStyle(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
    );

/// A link: a QR code on a TV box (open it on the phone), a button elsewhere.
Widget _link(BuildContext context, String url, String label,
    {String? caption}) {
  if (_tvOf(context)) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(10)),
          child: QrImageView(data: url, size: 130),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text('$label\n${caption ?? url}',
              style: const TextStyle(color: MusicStyle.muted, fontSize: 15)),
        ),
      ]),
    );
  }
  return Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 10),
      child: TextButton.icon(
        onPressed: () => unawaited(
            launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)),
        icon: const Icon(Icons.open_in_new),
        label: Text(label),
      ),
    ),
  );
}

class SpotifyImportScreen extends StatelessWidget {
  const SpotifyImportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tv = _tvOf(context);
    return _Page(title: tr('Import from Spotify'), children: [
      _Choice(
        autofocus: tv,
        icon: Icons.library_music,
        title: tr('Your whole Spotify library'),
        subtitle: tr(
            "Liked Songs, every playlist, saved albums and artists, from Spotify's own data download."),
        onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const SpotifyLibraryImportScreen(),
            settings: const RouteSettings(name: 'music-spotify-library')))),
      ),
      _Choice(
        icon: Icons.link,
        title: tr('One playlist or album'),
        subtitle: tr("A public playlist's or album's link."),
        onTap: () => unawaited(importFromSpotify(context, tv: tv)),
      ),
      _Choice(
        icon: Icons.swap_horiz,
        title: tr('Through your YouTube Music account'),
        subtitle: tr(
            'A transfer service copies Spotify to YouTube Music; sign in here and it shows in Library.'),
        onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const SpotifyTransferGuideScreen(),
            settings: const RouteSettings(name: 'music-spotify-transfer')))),
      ),
    ]);
  }
}

/// Option 1: Spotify's data download -> V-Musik.
class SpotifyLibraryImportScreen extends StatefulWidget {
  const SpotifyLibraryImportScreen({super.key});

  @override
  State<SpotifyLibraryImportScreen> createState() =>
      _SpotifyLibraryImportScreenState();
}

class _SpotifyLibraryImportScreenState
    extends State<SpotifyLibraryImportScreen> {
  final _import = SpotifyLibraryImport.instance;
  SpotifyExport? _export;
  SpotifyFileServer? _server;
  String? _qr;
  String? _error;
  bool _reading = false;
  bool _liked = true;
  bool _playlists = true;
  bool _albums = true;
  bool _artists = true;
  bool _quickPicks = true;
  bool _toAccount = false;
  final _firstNode = FocusNode(debugLabel: 'spotify-library-first');

  /// The QR's Cancel: the remote lands on it and the page scrolls the QR on
  /// screen (apple session on 1198: nothing focused, the QR below the
  /// screen). Import: Down from the choices lands on it (it found Cancel).
  final _cancelNode = FocusNode(debugLabel: 'spotify-library-cancel');
  final _importNode = FocusNode(debugLabel: 'spotify-library-import');

  @override
  void initState() {
    super.initState();
    _import.addListener(_changed);
    YtmAccounts.instance.addListener(_changed);
  }

  @override
  void dispose() {
    _import.removeListener(_changed);
    YtmAccounts.instance.removeListener(_changed);
    unawaited(_server?.stop());
    _firstNode.dispose();
    _cancelNode.dispose();
    _importNode.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _focusFirst() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tvOf(context) && _firstNode.context != null) {
          _firstNode.requestFocus();
        }
      });

  void _got(SpotifyExport? export) {
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (export == null || export.isEmpty) {
        _error = tr(
            "That isn't Spotify's data download. Pick the ZIP from Spotify's email.");
      } else {
        _export = export;
        _error = null;
        _quickPicks = export.played.isNotEmpty;
      }
    });
    _focusFirst();
  }

  /// Phones and computers: the system's file picker.
  Future<void> _pick() async {
    const group = XTypeGroup(
      label: 'Spotify',
      extensions: ['zip', 'json'],
      mimeTypes: [
        'application/zip',
        'application/x-zip-compressed',
        'application/json',
        'application/octet-stream',
      ],
      uniformTypeIdentifiers: ['public.zip-archive', 'public.json'],
    );
    final List<XFile> files;
    try {
      files = await openFiles(acceptedTypeGroups: const [group]);
    } catch (e) {
      setState(() => _error = tr("This device can't open a file picker."));
      return;
    }
    if (files.isEmpty || !mounted) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    final bytes = <String, List<int>>{
      for (final f in files) f.name: await f.readAsBytes()
    };
    _got(await compute(readSpotifyUpload, bytes));
  }

  /// TV boxes: from the phone's browser over the Wi-Fi.
  Future<void> _fromPhone() async {
    setState(() => _error = null);
    final label = await describeSyncDevice();
    final server = SpotifyFileServer(tvName: label.name);
    final url = await server.start();
    if (!mounted) {
      unawaited(server.stop());
      return;
    }
    if (url == null) {
      setState(() => _error =
          tr("This device has no Wi-Fi address, so a phone can't reach it."));
      return;
    }
    setState(() {
      _server = server;
      _qr = url;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cancel = _cancelNode.context;
      if (!mounted || cancel == null) return;
      _cancelNode.requestFocus();
      // The whole QR and its Cancel on screen.
      Scrollable.ensureVisible(cancel,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
    final export = await server.result;
    if (!mounted) return;
    setState(() {
      _server = null;
      _qr = null;
    });
    if (export != null) _got(export);
  }

  Future<void> _start() async {
    final export = _export;
    if (export == null) return;
    setState(() => _export = null);
    await _import.run(
        export,
        SpotifyImportChoices(
          liked: _liked,
          playlists: _playlists,
          albums: _albums,
          artists: _artists,
          quickPicks: _quickPicks && export.played.isNotEmpty,
          toAccount: _toAccount && YtmAccounts.instance.active != null,
        ));
    _focusFirst();
  }

  @override
  Widget build(BuildContext context) {
    final tv = _tvOf(context);
    final title = tr('Your whole Spotify library');
    if (_import.running) return _Page(title: title, children: _progress());
    final export = _export;
    if (export != null) return _Page(title: title, children: _choices(export));
    if (_import.result case final result?) {
      return _Page(title: title, children: _result(result));
    }
    final accent = Theme.of(context).colorScheme.primary;
    final qr = _qr;
    final pickHere = !tv && !kIsWeb;
    return _Page(title: title, children: [
      _text(
          tr("V-Musik finds every song on YouTube Music and fills your Library: Liked Songs, playlists, saved albums and artists. Nothing is sent to Afterglow TV, and no Spotify sign-in is needed."),
          color: Colors.white70),
      _step(tr('1. Ask Spotify for your data')),
      _text(tr(
          "On spotify.com: Account > Privacy > Download your data. Tick Account data and ask for it. Spotify emails you a link when it's ready; it can take a few days.")),
      _link(context, 'https://www.spotify.com/account/privacy/',
          tr("Spotify's privacy page")),
      _step(tr('2. Bring the file here')),
      if (qr != null) ...[
        Center(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(MusicStyle.corner)),
            child: QrImageView(data: qr, size: 220),
          ),
        ),
        const SizedBox(height: 14),
        _text(
            tr("Scan this with your phone, on the same Wi-Fi, and pick the ZIP from Spotify's email."),
            color: Colors.white70),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            focusNode: _cancelNode,
            onPressed: () => unawaited(_server?.stop()),
            child: Text(tr('Cancel')),
          ),
        ),
      ] else ...[
        _text(tr(
            "The ZIP from Spotify's email (my_spotify_data.zip), or the JSON files inside it.")),
        Wrap(spacing: 12, runSpacing: 10, children: [
          if (tv || Platform.isLinux)
            FilledButton.icon(
              autofocus: tv,
              onPressed: _reading ? null : () => unawaited(_fromPhone()),
              icon: const Icon(Icons.qr_code),
              label: Text(tr('Send it from my phone')),
            ),
          if (pickHere)
            FilledButton.icon(
              onPressed: _reading ? null : () => unawaited(_pick()),
              icon: const Icon(Icons.folder_open),
              label: Text(tr('Choose the file')),
            ),
        ]),
      ],
      if (_reading)
        const Padding(
            padding: EdgeInsets.only(top: 16),
            child: LinearProgressIndicator()),
      if (_error case final error?)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Text(error, style: TextStyle(color: accent, fontSize: 15)),
        ),
    ]);
  }

  Widget _switch(String title, bool value, ValueChanged<bool> onChanged,
          {String? subtitle, FocusNode? focusNode}) =>
      SwitchListTile(
        focusNode: focusNode,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MusicStyle.corner)),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 16.5)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle,
                style: const TextStyle(color: MusicStyle.muted, fontSize: 14)),
        value: value,
        onChanged: onChanged,
      );

  List<Widget> _choices(SpotifyExport export) {
    final signedIn = YtmAccounts.instance.active != null;
    final songs = {
      if (_liked)
        for (final s in export.liked) SpotifyExport.keyOf(s),
      if (_playlists)
        for (final p in export.playlists)
          for (final s in p.songs) SpotifyExport.keyOf(s),
    }.length;
    return [
      _text(tr('In the file:'), color: Colors.white70),
      if (export.liked.isNotEmpty)
        _switch(tr('Liked Songs ({n})', {'n': '${export.liked.length}'}),
            _liked, (v) => setState(() => _liked = v),
            focusNode: _firstNode),
      if (export.playlists.isNotEmpty)
        _switch(tr('Playlists ({n})', {'n': '${export.playlists.length}'}),
            _playlists, (v) => setState(() => _playlists = v),
            focusNode: export.liked.isEmpty ? _firstNode : null),
      if (export.albums.isNotEmpty)
        _switch(tr('Saved albums ({n})', {'n': '${export.albums.length}'}),
            _albums, (v) => setState(() => _albums = v)),
      if (export.artists.isNotEmpty)
        _switch(
            tr('Artists you follow ({n})', {'n': '${export.artists.length}'}),
            _artists,
            (v) => setState(() => _artists = v)),
      if (export.played.isNotEmpty)
        _switch(tr('Start my Quick picks from what I played on Spotify'),
            _quickPicks, (v) => setState(() => _quickPicks = v)),
      if (signedIn)
        _switch(tr('Also add them to my YouTube Music account'), _toAccount,
            (v) => setState(() => _toAccount = v),
            subtitle: tr(
                'Liked Songs and playlists, so the YouTube Music app has them too.')),
      const SizedBox(height: 10),
      _text(tr(
          'Each song is looked up on YouTube Music, so a big library takes a while ({n} songs). You can leave this page: it carries on while Afterglow TV is open.',
          {'n': '$songs'})),
      // Import full width under the choices, so Down lands on it; Cancel
      // under it.
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          focusNode: _importNode,
          onPressed: () => unawaited(_start()),
          icon: const Icon(Icons.download),
          label: Text(tr('Import')),
        ),
      ),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => setState(() => _export = null),
          child: Text(tr('Cancel')),
        ),
      ),
    ];
  }

  List<Widget> _progress() {
    final i = _import;
    final n = '${i.done}';
    final total = '${i.total}';
    final line = switch (i.stage) {
      SpotifyImportStage.finding => tr(
          'Finding your songs on YouTube Music: {n} of {total}',
          {'n': n, 'total': total}),
      SpotifyImportStage.collections => tr(
          'Finding your albums and artists: {n} of {total}',
          {'n': n, 'total': total}),
      SpotifyImportStage.saving => tr('Saving to your library…'),
      SpotifyImportStage.account => tr(
          'Adding to your YouTube Music account: {n} of {total}',
          {'n': n, 'total': total}),
    };
    return [
      const SizedBox(height: 20),
      Text(line, style: const TextStyle(color: Colors.white, fontSize: 18)),
      const SizedBox(height: 14),
      LinearProgressIndicator(
          value: i.total == 0 ? null : (i.done / i.total).clamp(0.0, 1.0)),
      const SizedBox(height: 16),
      _text(
          tr('You can leave this page: it carries on while Afterglow TV is open.')),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          autofocus: true,
          onPressed: i.cancel,
          child: Text(tr('Stop (nothing is added)')),
        ),
      ),
    ];
  }

  List<Widget> _result(SpotifyImportResult r) {
    final accent = Theme.of(context).colorScheme.primary;
    return [
      const SizedBox(height: 12),
      Text(
          tr('{found} of {total} songs found on YouTube Music.',
              {'found': '${r.found}', 'total': '${r.songs}'}),
          style: const TextStyle(
              color: Colors.white, fontSize: 19, fontWeight: FontWeight.w600)),
      const SizedBox(height: 10),
      _text(
          tr(
              'Added: {liked} liked songs, {playlists} playlists, {saved} albums and artists.',
              {
                'liked': '${r.liked}',
                'playlists': '${r.playlists}',
                'saved': '${r.saved}'
              }),
          color: Colors.white70),
      if (r.plays > 0)
        _text(tr('Your Quick picks start from what you played on Spotify.')),
      if (r.accountLiked > 0 || r.accountPlaylists > 0)
        _text(tr(
            'On your YouTube Music account: {liked} liked songs, {playlists} playlists.',
            {
              'liked': '${r.accountLiked}',
              'playlists': '${r.accountPlaylists}'
            })),
      if (r.stopped)
        _text(
            tr("YouTube Music stopped answering part way. Import the same file again later: only what's missing is added."),
            color: accent),
      Wrap(spacing: 12, runSpacing: 10, children: [
        FilledButton(
          focusNode: _firstNode,
          autofocus: true,
          onPressed: () {
            _import.result = null;
            Navigator.of(context).pop();
          },
          child: Text(tr('Done')),
        ),
        OutlinedButton(
          onPressed: () => setState(() => _import.result = null),
          child: Text(tr('Import another file')),
        ),
      ]),
      if (r.missing.isNotEmpty) ...[
        _step(tr(
            'Not found on YouTube Music ({n})', {'n': '${r.missing.length}'})),
        for (final s in r.missing.take(150))
          _text('${s.title}  ·  ${s.artists.join(', ')}', size: 14.5),
        if (r.missing.length > 150)
          _text(tr('…and {n} more.', {'n': '${r.missing.length - 150}'})),
      ],
    ];
  }
}

/// Option 2: a transfer service copies Spotify to YouTube Music, then the
/// viewer signs in to YouTube Music here and Library shows it all.
class SpotifyTransferGuideScreen extends StatelessWidget {
  const SpotifyTransferGuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tv = _tvOf(context);
    return ListenableBuilder(
      listenable: YtmAccounts.instance,
      builder: (context, _) {
        final signIn = YtmAccounts.instance.active;
        return _Page(
            title: tr('Through your YouTube Music account'),
            children: [
              _step(tr('1. Copy Spotify to YouTube Music')),
              _text(tr(
                  'A transfer service such as TuneMyMusic or Soundiiz copies your Spotify playlists and liked songs to your YouTube Music account. Do it on your phone or computer. Their free plans copy a limited number of songs.')),
              _link(context, 'https://www.tunemymusic.com', 'TuneMyMusic'),
              _link(context, 'https://soundiiz.com', 'Soundiiz'),
              _step(tr('2. Sign in to YouTube Music here')),
              if (signIn != null)
                _text(
                    tr('Signed in as {name}.',
                        {'name': signIn.name ?? 'YouTube Music'}),
                    color: Colors.white70)
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    autofocus: tv,
                    onPressed: () => unawaited(openMusicAccount(context)),
                    icon: const Icon(Icons.account_circle),
                    label: Text(tr('YouTube Music account')),
                  ),
                ),
              _step(tr('3. Open Library')),
              _text(tr(
                  'Your YouTube Music playlists, albums and artists show in Library, with Liked Music among the playlists.')),
            ]);
      },
    );
  }
}
