import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/storage_service.dart';
import '../services/vesper_ai/watch_list.dart';
import 'glass_menu.dart';
import 'tv_dialog_option.dart';

/// Hold OK on a watch list card (Media Hub > Watch list, the Watch list row
/// of Movies / TV Shows): Mark as done (or Mark as not done) first, then
/// Remove from watch list. Hold used to take the title off at once; with
/// Done beside it, a menu keeps a title from going by accident (Critical,
/// Discord, 2026-12-06). Home's Watch list row has the same two in its row
/// menu.
Future<void> showWatchListItemMenu(
    BuildContext context, WatchListItem item) async {
  final storage = context.read<StorageService>();
  final viewer = storage.getActiveViewerId();
  final choice = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      children: [
        TvDialogOption(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop('done'),
          child:
              Text(item.isDone ? tr('Mark as not done') : tr('Mark as done')),
        ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop('remove'),
          child: Text(tr('Remove from watch list')),
        ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
  // Another profile by now (a sync, a profile switch): not its list.
  if (choice == null || storage.getActiveViewerId() != viewer) return;
  if (choice == 'done') {
    await WatchList.instance.setDone(storage, item.id, !item.isDone);
    return;
  }
  await WatchList.instance.remove(storage, item.id);
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
    content: Text(tr('Removed from watch list')),
    duration: const Duration(seconds: 2),
  ));
}
