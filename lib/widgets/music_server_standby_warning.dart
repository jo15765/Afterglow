// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/music_server/music_server_keep_awake.dart';
import 'mode_button.dart';

String musicServerStandbyText(MusicServerStandby hint) => switch (hint) {
      MusicServerStandby.lowPowerStandby => tr(
          "This box turns its network off in standby, so phones and Apple TVs can't reach the V-Musik server then. To keep it on, choose Increased energy in the box's energy modes."),
      MusicServerStandby.fireTv => tr(
          'A Fire TV can stop answering while it sleeps, so phones and Apple TVs may lose the V-Musik server until it wakes up.'),
    };

Future<void> showMusicServerStandbyWarning(BuildContext context,
    {MusicServerStandby? hint}) async {
  final found = hint ?? await MusicServerKeepAwake.standbyHint();
  if (found == null || !context.mounted) return;
  final energyModes = found == MusicServerStandby.lowPowerStandby;
  final text = musicServerStandbyText(found);
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: const Color(0xFF15151A),
      title: Text(tr('Keep the V-Musik server reachable')),
      content: SizedBox(width: 480, child: Text(text)),

      actions: [
        if (energyModes)
          ModeButton(
            icon: Icons.settings_outlined,
            label: tr('Open energy modes'),
            selected: false,
            onTap: () {
              Navigator.of(context).pop();
              MusicServerKeepAwake.openStandbySettings();
            },
          ),
        ModeButton(
          label: tr('OK'),
          selected: false,
          autofocus: true,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}
