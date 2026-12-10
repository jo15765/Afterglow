// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/music/music_sound.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/tv_dialog_option.dart';

/// V-Musik settings > Sound > Output: Automatic (the system's choice) and
/// the outputs connected now, the one playing marked "In use now". The list
/// follows devices coming and going while it's open; a picked output that
/// isn't connected stays listed (the system's choice plays until it's back).
Future<void> showMusicOutputPicker(BuildContext context,
    {MusicSound? sound}) async {
  final s = sound ?? MusicSound.instance;
  unawaited(s.refreshOutputs());
  final picked = await showGlassMenu<_Pick>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final chosen = s.outputId;
        final outputs = s.outputs;
        final away = chosen != null && !outputs.any((o) => o.id == chosen)
            ? s.chosenOutput
            : null;
        return GlassMenuDialog(
          maxWidth: 480,
          title: Text(tr('Output')),
          children: [
            _row(context,
                key: 'auto',
                icon: Icons.auto_mode,
                title: tr('Automatic'),
                detail: tr("The system's choice"),
                selected: chosen == null,
                autofocus: chosen == null,
                pick: const _Pick(null)),
            for (final o in outputs)
              _row(context,
                  key: o.id,
                  icon: _iconOf(o.kind),
                  title: o.label,
                  detail: [
                    if (o.detail case final d?) d,
                    if (o.inUse) tr('In use now'),
                  ].join(' · '),
                  selected: o.id == chosen,
                  autofocus: o.id == chosen,
                  pick: _Pick(o)),
            if (away != null)
              _row(context,
                  key: away.id,
                  icon: _iconOf(away.kind),
                  title: away.label,
                  detail: tr(
                      "Not connected: the system's choice plays until it's back"),
                  selected: true,
                  autofocus: true,
                  pick: _Pick(away)),
          ],
        );
      },
    ),
  );
  if (picked == null) return;
  await s.setOutput(picked.output);
}

/// A row picked (Automatic = no output), apart from the menu closing.
class _Pick {
  const _Pick(this.output);

  final MusicOutput? output;
}

IconData _iconOf(String kind) => switch (kind) {
      'speaker' => Icons.volume_up,
      'wired' => Icons.headphones,
      'usb' => Icons.usb,
      'bluetooth' => Icons.bluetooth_audio,
      'hearing' => Icons.hearing,
      'hdmi' => Icons.tv,
      'hdmi_arc' => Icons.speaker_group,
      'digital' || 'line' => Icons.cable,
      'dock' => Icons.dock,
      _ => Icons.speaker,
    };

Widget _row(BuildContext context,
    {required String key,
    required IconData icon,
    required String title,
    required String detail,
    required bool selected,
    required bool autofocus,
    required _Pick pick}) {
  final accent = Theme.of(context).colorScheme.primary;
  return TvDialogOption(
    // Kept by output: the remote stays on its row while the list changes.
    key: ValueKey('music-output-$key'),
    autofocus: autofocus,
    onPressed: () => Navigator.of(context).pop(pick),
    child: Row(children: [
      Icon(icon, size: 22, color: selected ? accent : null),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (detail.isNotEmpty)
              Text(detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: Colors.white60)),
          ],
        ),
      ),
      if (selected) Icon(Icons.check, color: accent),
    ]),
  );
}
