// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/app_preferences.dart';
import '../services/play_link.dart';
import '../services/playlist_manager.dart';
import '../utils/desktop_platform.dart';
import 'glass_menu.dart';
import 'tv_dialog_option.dart';

/// Where "Channel link" is offered: Android, which opens these links, and
/// computers, to copy one for an Android device. Not Apple.
bool get offersChannelLink =>
    !isAppleTv &&
    (defaultTargetPlatform == TargetPlatform.android || isDesktopTarget);

/// Channel > hold OK > Channel link: the link that plays [channel]
/// ([PlayLink]), as text and a QR code, with Copy off the TV.
Future<void> showChannelLinkDialog(
    BuildContext context, Channel channel) async {
  final playlist = context.read<PlaylistManager>();
  final tv = context.read<AppPreferences>().isTelevision;
  final several =
      playlist.profiles.where((p) => playlist.isPlaylistEnabled(p.id)).length >=
          2;
  final link = PlayLink.of(channel,
      playlistName:
          several ? playlist.playlistNameFor(channel.playlistId) : null);
  final copy = await showGlassMenu<bool>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 380,
      title: Text(tr('Channel link')),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              Text(channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                // A fixed box: QrImageView asks for its parent's size, which
                // a dialog can't measure.
                child: SizedBox.square(
                    dimension: 150, child: QrImageView(data: link)),
              ),
              const SizedBox(height: 10),
              Text(link,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              Text(
                tr('Opening this link on an Android device with Afterglow TV plays this channel. Use it in a remote or automation app.'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        if (!tv)
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Copy link')),
          ),
        TvDialogOption(
          autofocus: tv,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('Close')),
        ),
      ],
    ),
  );
  if (copy != true) return;
  await Clipboard.setData(ClipboardData(text: link));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(tr('Link copied'))));
}
