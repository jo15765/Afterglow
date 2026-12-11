import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/storage_service.dart';
import '../services/vod_buffering.dart';
import 'tv_dialog_option.dart';

const _liveBufferChoices = [
  (0, 'Off'),

  (-1, 'Gradual (starts fast, builds up)'),
  (1500, 'Small (1.5 seconds)'),
  (4000, '4 seconds'),
  (8000, '8 seconds'),
  (12000, '12 seconds'),
];

List<(int, String)> liveBufferChoices() => _liveBufferChoices;

String liveBufferName(int ms) {
  final choices = liveBufferChoices();
  return choices.firstWhere((c) => c.$1 == ms, orElse: () => choices.first).$2;
}

String liveBufferShortName(int ms) => switch (ms) {
      < 0 => tr('Gradual'),
      0 => tr('Off'),
      _ => tr('{seconds} s', {
          'seconds': (ms % 1000 == 0
              ? '${ms ~/ 1000}'
              : (ms / 1000).toStringAsFixed(1))
        }),
    };

Future<int?> pickLiveBuffer(BuildContext context) async {
  final storage = context.read<StorageService>();
  final current = storage.getLiveBufferMs();
  final picked = await showDialog<int>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: Text(tr('Live buffer')),
      children: [
        for (final (ms, label) in liveBufferChoices())
          TvDialogOption(
            autofocus: ms == current,
            onPressed: () => Navigator.of(dialogContext).pop(ms),
            child: Row(children: [
              Icon(ms == current ? Icons.check_circle : Icons.circle_outlined),
              const SizedBox(width: 12),
              Text(tr(label)),
            ]),
          ),
      ],
    ),
  );
  if (picked == null) return null;
  await storage.setLiveBufferMs(picked);
  await VodBuffering.setLiveBufferDefault(picked);
  return picked;
}
