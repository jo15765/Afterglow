// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/playlist_dns.dart';

/// A playlist's DNS (`PlaylistDns`): System / Cloudflare / Google. Playlist
/// Manager and Add Playlist.
class PlaylistDnsField extends StatelessWidget {
  const PlaylistDnsField(
      {super.key,
      required this.value,
      required this.onChanged,
      this.focusNode});

  final PlaylistDnsChoice value;
  final ValueChanged<PlaylistDnsChoice> onChanged;
  final FocusNode? focusNode;

  static String _label(PlaylistDnsChoice c) => switch (c) {
        PlaylistDnsChoice.system => tr('System'),
        PlaylistDnsChoice.cloudflare => 'Cloudflare (1.1.1.1)',
        PlaylistDnsChoice.google => 'Google (8.8.8.8)',
      };

  @override
  Widget build(BuildContext context) =>
      DropdownButtonFormField<PlaylistDnsChoice>(
        initialValue: value,
        focusNode: focusNode,
        decoration: InputDecoration(
          labelText: tr('DNS for this provider'),
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final c in PlaylistDnsChoice.values)
            DropdownMenuItem(value: c, child: Text(_label(c))),
        ],
        onChanged: (c) {
          if (c != null) onChanged(c);
        },
      );
}
