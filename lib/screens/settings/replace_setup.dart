import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/catalog_database.dart';
import '../../services/epg_service.dart';
import '../../services/playback_service.dart';
import '../../services/storage_service.dart';
import '../../l10n/l10n.dart';
import '../../utils/alpha_build.dart';

Future<void> replaceSetupAndExit(
  BuildContext context, {
  required String title,
  required Future<void> Function(StorageService storage) importer,
}) async {
  final storage = context.read<StorageService>();
  final catalogDb = context.read<CatalogDatabase>();
  final epg = context.read<EpgService>();

  await context.read<PlaybackService>().stop();
  await storage.clearCache();
  await epg.clearAll();
  await catalogDb.clearAll();
  await importer(storage);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(title),

      content: Text(tr(
          '{app} will close now. Open it again to load your playlists.',
          {'app': kAppDisplayName})),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('OK')),
        ),
      ],
    ),
  );
  exit(0);
}
