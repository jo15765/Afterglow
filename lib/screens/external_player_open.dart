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

Widget? externalPlayerOption<T>(
        BuildContext menuContext, Channel? channel, T result) =>
    channel == null || !ExternalPlayer.instance.canOpen(channel)
        ? null
        : TvDialogOption(
            onPressed: () => Navigator.of(menuContext).pop(result),
            child: Text(tr('Open in external player')),
          );

Future<void> openInExternalPlayer(BuildContext context, Channel channel) async {
  final nav = Navigator.of(context);
  final playback = context.read<PlaybackService>();
  if (await ExternalPlayer.instance.handOff(channel, force: true)) return;
  if (!nav.mounted || !ExternalPlayer.instance.canOpen(channel)) return;

  await playback.play(channel);
  if (!nav.mounted) return;
  await nav
      .push(PlayerPageRoute(builder: (_) => PlayerScreen(channel: channel)));
}
