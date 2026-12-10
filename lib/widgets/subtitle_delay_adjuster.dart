import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/storage_service.dart';
import '../services/subtitle_delay.dart';

/// The Subtitle sync adjuster (the player's Subtitle sync button and
/// Subtitles > Subtitle sync), built like Audio sync's: one focus target,
/// Left / Right move the subtitles by [SubtitleDelay.stepMs] (holding
/// repeats and speeds up), OK or Back closes. Every change applies at once to
/// the playing [channel], so the viewer lines it up by eye, and is kept for
/// its title ([SubtitleDelay]). Touch: the - / + / Reset buttons, which never
/// take D-pad focus.
Future<void> showSubtitleDelayAdjuster(BuildContext context, Channel channel) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black26,
    builder: (_) => _SubtitleDelayDialog(channel: channel),
  );
}

class _SubtitleDelayDialog extends StatefulWidget {
  const _SubtitleDelayDialog({required this.channel});

  final Channel channel;

  @override
  State<_SubtitleDelayDialog> createState() => _SubtitleDelayDialogState();
}

class _SubtitleDelayDialogState extends State<_SubtitleDelayDialog> {
  /// Key repeats of the arrow being held (0 on a fresh press).
  int _repeats = 0;

  late final StorageService _storage = context.read<StorageService>();

  int get _ms => SubtitleDelay.instance.of(_storage, widget.channel);

  void _change(int direction, {int by = SubtitleDelay.stepMs}) {
    SubtitleDelay.instance.set(
        _storage, widget.channel, SubtitleDelay.step(_ms, direction, by: by));
  }

  @override
  void dispose() {
    // Saved now rather than a moment later: the dialog is done.
    unawaited(SubtitleDelay.instance.flush());
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _repeats = event is KeyRepeatEvent ? _repeats + 1 : 0;
      _change(key == LogicalKeyboardKey.arrowLeft ? -1 : 1,
          by: SubtitleDelay.stepFor(_repeats));
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.gameButtonA)) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    // Up/Down stay here: nothing else in the dialog takes focus.
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _touchButton(IconData icon, VoidCallback onTap) => Material(
        color: Colors.white10,
        shape: const CircleBorder(),
        child: InkWell(
          canRequestFocus: false,
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: SubtitleDelay.instance,
      builder: (context, _) {
        final ms = _ms;
        return Dialog(
          backgroundColor: const Color(0xE61A1A1A),
          alignment: Alignment.bottomCenter,
          insetPadding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
          child: Focus(
            autofocus: true,
            onKeyEvent: _onKey,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Subtitle sync'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _touchButton(Icons.remove, () => _change(-1)),
                        Expanded(
                          child: Text(
                            SubtitleDelay.label(ms),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: ms == 0 ? Colors.white : accent,
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        _touchButton(Icons.add, () => _change(1)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr(
                        'Subtitles too early? Press Right. Too late? Press Left. Hold to go faster. OK when they match.',
                      ),
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      SubtitleDelay.keptFor(widget.channel),
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    if (ms != 0)
                      TextButton(
                        style: ButtonStyle(
                          overlayColor:
                              WidgetStateProperty.all(Colors.transparent),
                        ),
                        onPressed: () => SubtitleDelay.instance
                            .set(_storage, widget.channel, 0),
                        child: Text(
                          tr('Reset'),
                          style: const TextStyle(color: Colors.white54),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
