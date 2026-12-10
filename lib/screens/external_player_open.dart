// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/external_player.dart';
import '../services/playback_service.dart';
import '../widgets/tv_dialog_option.dart';
import 'player_screen.dart';

/// The hold menus' "Open in external player" row (Android, a stream another
/// app can open: [ExternalPlayer.canOpen]); null when it doesn't apply.
/// Pops [result] from the menu.
Widget? externalPlayerOption<T>(
        BuildContext menuContext, Channel? channel, T result) =>
    channel == null || !ExternalPlayer.instance.canOpen(channel)
        ? null
        : TvDialogOption(
            onPressed: () => Navigator.of(menuContext).pop(result),
            child: Text(tr('Open in external player')),
          );

/// Open in external player (owner, 2026-12-03: "per stream"): [channel] in
/// the viewer's player app whatever Settings' automatic choice says. When
/// that app can't open it, its notice says VesperTV plays it: the
/// full-screen player opens here. Completes when the other app closes (a
/// movie's place is saved by then).
Future<void> openInExternalPlayer(BuildContext context, Channel channel) async {
  final nav = Navigator.of(context);
  final playback = context.read<PlaybackService>();
  if (await ExternalPlayer.instance.handOff(channel, force: true)) return;
  if (!nav.mounted || !ExternalPlayer.instance.canOpen(channel)) return;
  // Awaited before the push, as Search does (PlayerScreen's own play is
  // then a no-op on the same channel).
  await playback.play(channel);
  if (!nav.mounted) return;
  await nav
      .push(PlayerPageRoute(builder: (_) => PlayerScreen(channel: channel)));
}
