// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/multiview_presets.dart';
import '../services/storage_service.dart';
import 'glass_menu.dart';
import 'hold_to_activate.dart';
import 'move_to_group_dialog.dart';
import 'tv_dialog_option.dart';

/// The screens on show, for Save / Replace: each place's channel (null =
/// empty), the 1 + 3 layout, picture in picture, the screen with the sound.
typedef MultiviewScreensNow = ({
  List<Channel?> channels,
  bool main,
  int audio,
  bool pip
});

/// Multiview's **Presets** menu (header button, and on opening Multiview
/// empty when presets exist): the viewer's presets (OK opens one; hold =
/// Rename… / Replace with these screens / Delete) and **Save these screens
/// as a preset** (at most [MultiviewPresets.max]: when full, it asks which
/// one to replace). Saves itself; returns the preset to open, or null.
/// Same menu on every platform (remote, mouse hold, touch long-press).
///
/// [nine]: the screens on show are the 9 screens (3x3) layout.
Future<MultiviewPreset?> showMultiviewPresets(BuildContext context,
    {MultiviewScreensNow? now, bool nine = false}) async {
  final storage = context.read<StorageService>();
  final current = now == null
      ? null
      : MultiviewPresets.fromScreens(
          channels: now.channels,
          main: now.main,
          pip: now.pip,
          nine: nine,
          audio: now.audio);
  String? focusId;
  while (true) {
    if (!context.mounted) return null;
    final presets = MultiviewPresets.read(storage);
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => _PresetsMenu(
          presets: presets, canSave: current != null, focusId: focusId),
    );
    if (choice == null || !context.mounted) return null;
    if (choice.startsWith('open:')) {
      final id = choice.substring(5);
      for (final p in presets) {
        if (p.id == id) return p;
      }
      return null;
    }
    if (choice == 'save' && current != null) {
      await _save(context, storage, presets, current);
      return null;
    }
    if (choice.startsWith('manage:')) {
      final id = choice.substring(7);
      final preset = presets.where((p) => p.id == id).firstOrNull;
      if (preset == null) continue;
      focusId =
          await _manage(context, storage, presets, preset, current) ? id : null;
    }
  }
}

Future<void> _save(BuildContext context, StorageService storage,
    List<MultiviewPreset> presets, MultiviewPreset current) async {
  var preset = current;
  if (presets.length >= MultiviewPresets.max) {
    final replace = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(tr('Replace which preset?')),
        children: [
          _Note(tr(
              'You can keep 5 presets. Pick the one these screens replace.')),
          for (final (i, p) in presets.indexed)
            TvDialogOption(
              autofocus: i == 0,
              onPressed: () => Navigator.of(context).pop(p.id),
              child: _PresetRow(p),
            ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (replace == null || !context.mounted) return;
    preset = MultiviewPreset(
        id: replace,
        name: current.name,
        main: current.main,
        pip: current.pip,
        nine: current.nine,
        screens: current.screens,
        audio: current.audio);
  }
  await MultiviewPresets.write(storage, MultiviewPresets.put(presets, preset));
  debugPrint('MultiviewPresets: saved "${preset.name}" '
      '(${preset.count} screen(s), '
      '${preset.nine ? '9 screens' : preset.pip ? 'picture in picture' : preset.main ? '1 + 3' : 'equal'})');
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 3),
      content: Text(tr('Saved as a preset: {name}', {'name': preset.name}))));
}

/// Hold on a preset. True when it is still there (focus it again).
Future<bool> _manage(
    BuildContext context,
    StorageService storage,
    List<MultiviewPreset> presets,
    MultiviewPreset preset,
    MultiviewPreset? current) async {
  final action = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      title: Text(preset.name),
      children: [
        TvDialogOption(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop('rename'),
          child: Text(tr('Rename…')),
        ),
        if (current != null)
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('replace'),
            child: Text(tr('Replace with these screens')),
          ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop('delete'),
          child: Text(tr('Delete')),
        ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
  if (!context.mounted) return true;
  switch (action) {
    case 'rename':
      final entered = await askPresetName(context, preset.name);
      if (entered == null) return true;
      final name = entered.isEmpty
          ? MultiviewPresets.autoName([for (final s in preset.screens) s?.name])
          : entered;
      await MultiviewPresets.write(
          storage, MultiviewPresets.put(presets, preset.copyWith(name: name)));
      return true;
    case 'replace':
      if (current == null) return true;
      // A name the viewer gave stays; one made from the old channels
      // follows the new ones.
      final auto =
          MultiviewPresets.autoName([for (final s in preset.screens) s?.name]);
      await MultiviewPresets.write(
          storage,
          MultiviewPresets.put(
              presets,
              MultiviewPreset(
                  id: preset.id,
                  name: preset.name == auto ? current.name : preset.name,
                  main: current.main,
                  pip: current.pip,
                  nine: current.nine,
                  screens: current.screens,
                  audio: current.audio)));
      return true;
    case 'delete':
      await MultiviewPresets.write(
          storage, MultiviewPresets.remove(presets, preset.id));
      debugPrint('MultiviewPresets: deleted "${preset.name}"');
      return false;
  }
  return true;
}

class _PresetsMenu extends StatelessWidget {
  const _PresetsMenu(
      {required this.presets, required this.canSave, this.focusId});

  final List<MultiviewPreset> presets;
  final bool canSave;
  final String? focusId;

  @override
  Widget build(BuildContext context) {
    final focusAt = presets.indexWhere((p) => p.id == focusId);
    return GlassMenuDialog(
      title: Text(tr('Multiview presets')),
      children: [
        if (presets.isEmpty)
          _Note(tr(
              'No presets yet. Save the screens on show to bring them back in one step.')),
        for (final (i, p) in presets.indexed)
          HoldToActivate(
            onTap: () => Navigator.of(context).pop('open:${p.id}'),
            onHold: () => Navigator.of(context).pop('manage:${p.id}'),
            child: TvDialogOption(
              autofocus: focusAt >= 0 ? i == focusAt : i == 0,
              onPressed: () => Navigator.of(context).pop('open:${p.id}'),
              child: _PresetRow(p),
            ),
          ),
        if (canSave)
          TvDialogOption(
            autofocus: presets.isEmpty,
            onPressed: () => Navigator.of(context).pop('save'),
            child: Row(
              children: [
                const Icon(Icons.bookmark_add_outlined, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text(tr('Save these screens as a preset'))),
              ],
            ),
          ),
        TvDialogOption(
          autofocus: presets.isEmpty && !canSave,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        if (presets.isNotEmpty)
          _Note(tr('Hold a preset to rename, replace or delete it')),
      ],
    );
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow(this.preset);

  final MultiviewPreset preset;

  @override
  Widget build(BuildContext context) {
    final count = preset.count;
    final layout = preset.nine
        ? tr('9 screens')
        : preset.pip
            ? tr('Picture-in-picture')
            : preset.main
                ? tr('1 + 3 screens')
                : count == 1
                    ? tr('1 screen')
                    : tr('{n} screens', {'n': count});
    return Row(
      children: [
        Icon(
            preset.nine
                ? Icons.apps
                : preset.pip
                    ? Icons.picture_in_picture_alt
                    : preset.main
                        ? Icons.view_quilt
                        : Icons.grid_view,
            size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(preset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(layout,
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.6))),
            ],
          ),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
        child: Text(text,
            style: TextStyle(
                fontSize: 13,
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.6))),
      );
}

/// After a preset opened: says how many of its channels weren't found
/// (hidden since, or gone from the playlist).
void tellMissingPresetChannels(BuildContext context, int missing, int total) {
  if (missing <= 0) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
    duration: const Duration(seconds: 4),
    content: Text(missing >= total
        ? tr("This preset's channels weren't found")
        : tr("{n} of this preset's channels weren't found", {'n': missing})),
  ));
}
