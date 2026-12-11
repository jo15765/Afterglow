import 'package:flutter/material.dart';

import '../screens/settings/check_updates_screen.dart';
import '../utils/app_store.dart';
import '../widgets/update_prompt.dart';
import 'app_update_service.dart';
import 'startup_quiet.dart';
import 'storage_service.dart';

class LaunchUpdate {
  LaunchUpdate._();

  static bool _checked = false;

  @visibleForTesting
  static void reset() => _checked = false;

  static Future<UpdateInfo?> find(StorageService storage) async {
    if (_checked || appStoreBuild) return null;
    _checked = true;
    final channel = UpdateChannel.parse(storage.getUpdateChannel());

    await StartupQuiet.after(const Duration(seconds: 3));
    UpdateInfo? update;
    try {
      update = await AppUpdateService().checkForUpdate(channel: channel);
    } catch (_) {
      return null;
    }
    if (update == null) return null;
    if (storage.getSkippedUpdateVersion() == update.version) return null;
    return update;
  }

  static Future<void> offer(
      BuildContext context, StorageService storage, UpdateInfo update) async {
    final choice = await UpdatePromptDialog.show(context, update);
    if (!context.mounted) return;
    switch (choice) {
      case UpdatePromptChoice.update:
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => CheckUpdatesScreen(startWith: update)));
      case UpdatePromptChoice.skip:
        await storage.setSkippedUpdateVersion(update.version);
      case UpdatePromptChoice.later:
      case null:
        break;
    }
  }
}
