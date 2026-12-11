import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/storage_service.dart';
import '../utils/skip_step.dart';
import 'glass_menu.dart';
import 'tv_dialog_option.dart';

Future<void> showSkipStepPicker(BuildContext context) async {
  final storage = context.read<StorageService>();
  final current = SkipStep.seconds;
  final picked = await showGlassMenu<int>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 280,
      title: Text(tr('Skip buttons')),
      children: [
        for (final sec in SkipStep.choices)
          TvDialogOption(
            autofocus: sec == current,
            onPressed: () => Navigator.of(context).pop(sec),
            child: Row(children: [
              Expanded(child: Text(tr('{seconds} s', {'seconds': '$sec'}))),
              if (sec == current)
                const Icon(Icons.check, size: 18, color: Colors.white),
            ]),
          ),
      ],
    ),
  );
  if (picked == null || picked == current) return;
  SkipStep.seconds = picked;
  await storage.setSkipSeconds(picked);
}
