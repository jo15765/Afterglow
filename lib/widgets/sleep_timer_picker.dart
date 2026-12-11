// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/sleep_timer.dart';
import '../utils/time_format.dart';
import 'glass_menu.dart';
import 'tv_dialog_option.dart';

Future<void> showSleepTimerPicker(BuildContext context,
    {DateTime? programmeEnd}) async {
  final timer = SleepTimer.instance;
  final current = timer.on ? timer.choice : null;
  final end = programmeEnd != null && programmeEnd.isAfter(DateTime.now())
      ? programmeEnd
      : null;
  final picked = await showGlassMenu<String>(
    context: context,
    builder: (context) {
      Widget option(String value, String label) => TvDialogOption(
            autofocus: value == (current ?? 'off'),
            onPressed: () => Navigator.of(context).pop(value),
            child: Row(children: [
              Expanded(child: Text(label)),
              if (value == (current ?? 'off'))
                const Icon(Icons.check, size: 18, color: Colors.white),
            ]),
          );
      return GlassMenuDialog(
        maxWidth: 320,
        title: Text(tr('Sleep timer')),
        children: [
          option('off', tr('Timer off')),
          for (final minutes in SleepTimer.choices)
            option('$minutes', sleepTimerMinutesLabel(minutes)),
          if (end != null)
            option(
                SleepTimer.untilProgrammeEnd,
                tr('End of this programme ({time})',
                    {'time': TimeFormat.hm.format(end)})),
        ],
      );
    },
  );
  if (picked == null || picked == (current ?? 'off')) return;
  if (picked == 'off') {
    timer.cancel();
  } else if (picked == SleepTimer.untilProgrammeEnd && end != null) {
    timer.startUntil(end);
  } else {
    final minutes = int.tryParse(picked);
    if (minutes != null) timer.start(Duration(minutes: minutes));
  }
}

String sleepTimerMinutesLabel(int minutes) {
  if (minutes < 60) {
    return tr('{n} minutes', {'n': minutes});
  }
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (rest == 0) {
    return trPlural(hours, '{n} hour', '{n} hours');
  }
  return tr('{h} h {m} min', {'h': hours, 'm': rest});
}

String sleepTimerTileLabel(int? minutesLeft) => minutesLeft == null
    ? tr('Sleep')
    : tr('Sleep · {n} min', {'n': minutesLeft < 1 ? 1 : minutesLeft});

class SleepTimerPrompt {
  SleepTimerPrompt._();

  static bool _showing = false;

  static Future<void> show(NavigatorState navigator) async {
    if (_showing) return;
    final timer = SleepTimer.instance;
    if (!timer.on) return;
    _showing = true;
    final context = navigator.context;
    Route<Object?>? route;
    void closeIfDone() {

      if (timer.warning.value) return;
      final r = route;
      if (r != null && r.isActive) navigator.removeRoute(r);
    }

    timer.warning.addListener(closeIfDone);
    try {
      final answer = await showGlassMenu<String>(
        context: context,
        builder: (dialogContext) {
          route = ModalRoute.of(dialogContext);
          return GlassMenuDialog(
            maxWidth: 380,
            title: Text(tr('Still watching?')),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: ValueListenableBuilder<int?>(
                  valueListenable: timer.minutesLeft,
                  builder: (_, __, ___) => Text(
                    tr('The sleep timer stops playback in a minute.'),
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              ),
              TvDialogOption(
                autofocus: true,
                onPressed: () => Navigator.of(dialogContext).pop('keep'),
                child: Text(tr('Keep watching ({n} more minutes)',
                    {'n': SleepTimer.extendBy.inMinutes})),
              ),
              TvDialogOption(
                onPressed: () => Navigator.of(dialogContext).pop('stop'),
                child: Text(tr('Stop now')),
              ),
            ],
          );
        },
      );
      if (!timer.on) return;
      if (answer == 'stop') {

        timer.startUntil(DateTime.now(), label: timer.choice ?? 'stop');
      } else if (answer == 'keep' || answer == null) {

        if (timer.warning.value) timer.extend();
      }
    } finally {
      timer.warning.removeListener(closeIfDone);
      _showing = false;
    }
  }

  @visibleForTesting
  static void debugReset() => _showing = false;
}

class SleepTimerLabel extends StatelessWidget {
  const SleepTimerLabel({super.key, required this.builder});

  final Widget Function(BuildContext context, int? minutesLeft) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int?>(
        valueListenable: SleepTimer.instance.minutesLeft,
        builder: (context, left, _) => builder(context, left),
      );
}
