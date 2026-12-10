import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/playback_speed.dart';
import 'tv_menu_tile.dart';

/// The player's Speed menu (options row tile `speed`, a phone's pill >
/// More). Returns the speed picked, or null. Every player shares it: the
/// caller applies the pick to its own engine.
Future<double?> showSpeedPicker(BuildContext context, double current) =>
    showModalBottomSheet<double>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      isScrollControlled: true,
      // Not lazy: autofocus needs the current speed's tile built.
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    tr('Playback speed'),
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16),
                  ),
                ),
                for (final speed in PlaybackSpeed.choices)
                  TvMenuTile(
                    autofocus: speed == current,
                    leading: Icon(
                      speed == current
                          ? Icons.check_circle
                          : Icons.circle_outlined,
                      color: speed == current ? Colors.amber : Colors.white54,
                    ),
                    title: PlaybackSpeed.label(speed),
                    trailing: const SizedBox.shrink(),
                    onTap: () => Navigator.of(sheetContext).pop(speed),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
