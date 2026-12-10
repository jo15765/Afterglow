// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/playlist_profile.dart';
import '../../services/epg_service.dart';
import '../../services/free_guides.dart';
import '../../services/playlist_manager.dart';
import '../../services/storage_service.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/settings_scaffold.dart';

/// Settings > TV guide (EPG) > More guides > Free guides by country: the
/// free site's guides for one playlist ([FreeGuides]), the countries its
/// groups name ticked first; Add loads them and links the channels without
/// a guide ([FreeGuideFill]). OK on a country already added removes it.
class FreeGuidesScreen extends StatefulWidget {
  const FreeGuidesScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  State<FreeGuidesScreen> createState() => _FreeGuidesScreenState();
}

class _FreeGuidesScreenState extends State<FreeGuidesScreen> {
  List<FreeGuideChoice>? _choices;
  Object? _error;
  final _ticked = <String>{};
  final _addNode = FocusNode(debugLabel: 'free-guides-add');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _addNode.dispose();
    super.dispose();
  }

  PlaylistProfile? get _profile => context
      .read<PlaylistManager>()
      .profiles
      .where((p) => p.id == widget.playlistId)
      .firstOrNull;

  int get _room =>
      PlaylistProfile.maxExtraGuides - (_profile?.extraEpgUrls.length ?? 0);

  Future<void> _load({bool fresh = false}) async {
    setState(() {
      _choices = null;
      _error = null;
    });
    try {
      final guides = await FreeGuides.fetchIndex(fresh: fresh);
      if (!mounted) return;
      final choices = freeGuideChoices(guides,
          playlists: context.read<PlaylistManager>(),
          epg: context.read<EpgService>(),
          playlistId: widget.playlistId);
      // The countries the playlist's groups name, with channels to fill,
      // ticked first (as many as there is room for).
      var room = _room;
      _ticked.clear();
      for (final c in choices) {
        if (c.added || c.withoutGuide == 0 || c.guides.length > room) continue;
        _ticked.add(c.key);
        room -= c.guides.length;
      }
      setState(() => _choices = choices);
    } catch (e) {
      debugPrint('FreeGuides: list not read: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  List<FreeGuide> get _tickedGuides => [
        for (final c in _choices ?? const <FreeGuideChoice>[])
          if (_ticked.contains(c.key)) ...c.guides
      ];

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _toggle(FreeGuideChoice c) {
    if (_ticked.contains(c.key)) {
      setState(() => _ticked.remove(c.key));
      return;
    }
    if (_tickedGuides.length + c.guides.length > _room) {
      _say(tr('Up to {count} extra guides per playlist.',
          {'count': PlaylistProfile.maxExtraGuides}));
      return;
    }
    setState(() => _ticked.add(c.key));
  }

  Future<void> _add() async {
    final guides = _tickedGuides;
    if (guides.isEmpty) return;
    await FreeGuideFill.instance.add(guides,
        playlistId: widget.playlistId,
        playlists: context.read<PlaylistManager>(),
        epg: context.read<EpgService>(),
        storage: context.read<StorageService>());
  }

  Future<void> _remove(FreeGuideChoice c) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${c.flag} ${c.name}'),
        content: Text(tr(
            'Remove this guide from the playlist? The channels it filled go back to no guide.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('Cancel'))),
          TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('Remove'))),
        ],
      ),
    );
    if (remove != true || !mounted) return;
    final playlists = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    final storage = context.read<StorageService>();
    for (final g in c.guides) {
      await FreeGuideFill.instance.remove(g.url,
          playlistId: widget.playlistId,
          playlists: playlists,
          epg: epg,
          storage: storage);
    }
    if (mounted) await _load();
  }

  void _finished() {
    FreeGuideFill.instance.progress.value = null;
    unawaited(_load());
  }

  static String _size(int bytes) => bytes <= 0
      ? ''
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.0', '')} MB';

  @override
  Widget build(BuildContext context) {
    return withTvThemeIfNeeded(
      context,
      (context) => SettingsScaffold(
        title: tr('Free guides by country'),
        body: ValueListenableBuilder<FreeGuideProgress?>(
          valueListenable: FreeGuideFill.instance.progress,
          builder: (context, progress, _) {
            if (progress != null && progress.playlistId == widget.playlistId) {
              return switch (progress.step) {
                FreeGuideStep.done ||
                FreeGuideStep.failed =>
                  _Result(progress: progress, onOk: _finished),
                _ => _Working(progress: progress),
              };
            }
            return _list(context, busyElsewhere: progress != null);
          },
        ),
      ),
    );
  }

  Widget _list(BuildContext context, {required bool busyElsewhere}) {
    final text = Theme.of(context).textTheme;
    final choices = _choices;
    if (_error != null) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr('The list of free guides did not answer. Try again later.'),
            style: text.bodyMedium),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            autofocus: true,
            icon: const Icon(Icons.refresh),
            label: Text(tr('Try again')),
            onPressed: () => _load(fresh: true),
          ),
        ),
      ]);
    }
    if (choices == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(tr('Reading the list of free guides…')),
        ]),
      );
    }
    final ticked = _tickedGuides.length;
    final suggested = [
      for (final c in choices)
        if (!c.added && c.withoutGuide > 0) c
    ];
    final added = [
      for (final c in choices)
        if (c.added) c
    ];
    final countries = [
      for (final c in choices)
        if (!c.added && c.withoutGuide == 0 && c.isCountry) c
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final networks = [
      for (final c in choices)
        if (!c.added && c.withoutGuide == 0 && !c.isCountry) c
    ];
    Widget header(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 4),
          child: Text(title, style: text.titleSmall),
        );
    Widget row(FreeGuideChoice c) {
      final details = [
        if (c.added)
          tr('Added')
        else if (c.withoutGuide > 0)
          tr('{count} channels without a guide', {'count': c.withoutGuide}),
        if (_size(c.bytes).isNotEmpty) _size(c.bytes),
      ].join(' · ');
      final title = Text('${c.flag}  ${c.name}');
      final subtitle = details.isEmpty ? null : Text(details);
      if (c.added) {
        return ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: title,
          subtitle: subtitle,
          trailing: const Icon(Icons.delete_outline),
          onTap: () => _remove(c),
        );
      }
      return CheckboxListTile(
        value: _ticked.contains(c.key),
        onChanged: busyElsewhere ? null : (_) => _toggle(c),
        controlAffinity: ListTileControlAffinity.leading,
        title: title,
        subtitle: subtitle,
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          tr('Fill the channels that have no guide with free guides from {site}, a free site run on donations. Afterglow TV links your channels to their channels by name. A guide only fills the channels no earlier guide fills.',
              {'site': FreeGuides.site}),
          style: text.bodyMedium,
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            focusNode: _addNode,
            autofocus: true,
            icon: const Icon(Icons.download),
            label:
                Text(tr('Add the ticked guides ({count})', {'count': ticked})),
            onPressed: ticked == 0 || busyElsewhere ? null : _add,
          ),
        ),
        const SizedBox(height: 4),
        Text(
            tr('Up to {count} extra guides per playlist.',
                {'count': PlaylistProfile.maxExtraGuides}),
            style: text.bodySmall),
        if (suggested.isNotEmpty) ...[
          header(tr('Suggested for this playlist')),
          for (final c in suggested) row(c),
        ],
        if (added.isNotEmpty) ...[
          header(tr('Added to this playlist')),
          for (final c in added) row(c),
        ],
        if (countries.isNotEmpty) ...[
          header(tr('Countries')),
          for (final c in countries) row(c),
        ],
        if (networks.isNotEmpty) ...[
          header(tr('Networks and sports')),
          for (final c in networks) row(c),
        ],
      ],
    );
  }
}

class _Working extends StatelessWidget {
  const _Working({required this.progress});
  final FreeGuideProgress progress;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final what = switch (progress.step) {
      FreeGuideStep.linking => tr('Linking your channels…'),
      FreeGuideStep.loading => tr('Loading the programmes…'),
      _ => tr('Downloading the guides…'),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 20),
          Text(what, style: text.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(progress.names.join(', '),
              style: text.bodyMedium, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Text(
              tr('This can take a few minutes. You can leave this page: it carries on.'),
              style: text.bodySmall,
              textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.progress, required this.onOk});
  final FreeGuideProgress progress;
  final VoidCallback onOk;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final report = progress.report;
    final lines = <String>[
      if (report == null)
        tr('Adding the guides did not work: {error}',
            {'error': progress.error ?? ''})
      else if (report.linked == 0)
        tr('No channel was linked: the names in these guides did not match your channels.')
      else
        tr('{count} channels now have a guide.', {'count': report.linked}),
      if (report != null)
        for (final e in report.byGuide.entries) '${e.key}: ${e.value}',
      if (report != null && report.unsure > 0)
        tr('{count} more might be a match: link them yourself in EPG Matching (the next tab).',
            {'count': report.unsure}),
      if (report != null && report.notLoaded.isNotEmpty)
        tr('Not downloaded: {names}. They are tried again at the next guide update.',
            {'names': report.notLoaded.join(', ')}),
    ];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(report == null ? Icons.error_outline : Icons.check_circle_outline,
            size: 40),
        const SizedBox(height: 12),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(l, style: text.bodyMedium),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            autofocus: true,
            onPressed: onOk,
            child: Text(tr('OK')),
          ),
        ),
      ],
    );
  }
}
