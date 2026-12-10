// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/playlist_wireguard.dart';
import 'mode_button.dart';

/// Before playing a channel of a playlist whose WireGuard tunnel didn't
/// answer (owner, 2026-12-04: ask before playing without it): true = play
/// without it, until the tunnel answers again. Cancel has the remote.
Future<bool> showWireGuardDownDialog(
    BuildContext context, WireGuardTunnel tunnel, String reason) async {
  final play = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: const Color(0xFF15151A),
      title: Text(tr('Play without WireGuard?')),
      content: SizedBox(
        width: 480,
        child: Text(
          '${tunnel.name}: ${wireGuardReason(reason)}\n\n'
          '${tr('Without it, this channel connects straight to the provider and your internet provider can see it. Afterglow TV asks again once the tunnel answers.')}',
        ),
      ),
      // ModeButton: clear D-pad focus (see CheckUpdatesScreen).
      actions: [
        ModeButton(
          label: tr('Cancel'),
          selected: false,
          autofocus: true,
          onTap: () => Navigator.of(context).pop(false),
        ),
        ModeButton(
          icon: Icons.vpn_lock_outlined,
          label: tr('Play without WireGuard'),
          selected: false,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  return play ?? false;
}
