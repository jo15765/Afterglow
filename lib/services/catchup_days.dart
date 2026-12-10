// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';

/// The Catch-up group's day button (`_TvHomeScreenState._openCatchupDays`,
/// owner 2026-12-02: "filter the catch-up group by time/days ... user
/// friendly"): which days and times the group's catch-up reaches, and which
/// channels reach a time. Days are counted from [now]'s: 0 today, -1
/// yesterday.
class CatchupDays {
  CatchupDays._();

  static const _slot = Duration(minutes: 30);

  /// Where [c]'s catch-up starts, as the Timeline guide counts it
  /// (`_TimelineGuideState._catchupFloor`): [now] less its days, on the next
  /// half hour. Null without catch-up.
  static DateTime? floorOf(Channel c, DateTime now) {
    if (!c.hasCatchup) return null;
    final t = now.subtract(Duration(days: c.catchupDays));
    return DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 30)
        .add(_slot);
  }

  /// Midnight starting day [offset].
  static DateTime dayStart(int offset, DateTime now) =>
      DateTime(now.year, now.month, now.day + offset);

  /// [t]'s day as an offset from [now]'s (calendar days, so a clock change
  /// doesn't shift it).
  static int offsetOf(DateTime t, DateTime now) {
    final a = DateTime.utc(t.year, t.month, t.day);
    final b = DateTime.utc(now.year, now.month, now.day);
    return a.difference(b).inDays;
  }

  /// Today first, then each earlier day some of [channels] reach into, with
  /// how many do.
  static List<({int offset, int channels})> days(
      List<Channel> channels, DateTime now) {
    final floors = _floors(channels, now);
    final out = <({int offset, int channels})>[];
    for (var o = 0; o > -60; o--) {
      final end = dayStart(o + 1, now);
      final reach = floors.where((f) => f.isBefore(end)).length;
      if (reach == 0) break;
      out.add((offset: o, channels: reach));
    }
    return out;
  }

  /// The times offered on day [offset]: each hour from where the oldest
  /// catch-up of [channels] starts (that start first when it isn't on the
  /// hour) to the last one that has begun by [now].
  static List<DateTime> times(
      int offset, List<Channel> channels, DateTime now) {
    final floors = _floors(channels, now);
    if (floors.isEmpty) return const [];
    final oldest = floors.reduce((a, b) => a.isBefore(b) ? a : b);
    final start = dayStart(offset, now);
    final end = dayStart(offset + 1, now);
    final from = oldest.isAfter(start) ? oldest : start;
    final out = <DateTime>[];
    if (from.minute != 0 && from.isBefore(end) && from.isBefore(now)) {
      out.add(from);
    }
    for (var h = 0; h < 24; h++) {
      final t = DateTime(start.year, start.month, start.day, h);
      if (t.isBefore(from) || !t.isBefore(end) || !t.isBefore(now)) continue;
      out.add(t);
    }
    return out;
  }

  /// Where the time menu opens: the time on screen ([shown]) when it is on
  /// that day, else this time of day (today: an hour ago); the last of
  /// [times] that has begun by then ("21:00" at 21:40), else the first.
  static DateTime? suggested(
      List<DateTime> times, int offset, DateTime now, DateTime? shown) {
    if (times.isEmpty) return null;
    final DateTime target;
    if (shown != null && offsetOf(shown, now) == offset) {
      target = shown;
    } else {
      final day = dayStart(offset, now);
      final same = DateTime(day.year, day.month, day.day, now.hour, now.minute);
      target = offset == 0 ? same.subtract(const Duration(hours: 1)) : same;
    }
    return times.lastWhere((t) => !t.isAfter(target),
        orElse: () => times.first);
  }

  /// [channels] whose catch-up reaches [at] (the guide's rows after a pick;
  /// [now] = when it was picked, so a row doesn't drop out as time passes).
  static List<Channel> reaching(
          List<Channel> channels, DateTime at, DateTime now) =>
      [
        for (final c in channels)
          if (floorOf(c, now) case final f? when !f.isAfter(at)) c,
      ];

  /// "Today", "Yesterday", "Tomorrow", else "Sat 29" ("Sat 29 Nov" a week
  /// away or more), as Sports Trak's day menu says it.
  static String dayLabel(int offset, DateTime now) {
    if (offset == -1) return tr('Yesterday');
    if (offset == 0) return tr('Today');
    if (offset == 1) return tr('Tomorrow');
    return DateFormat(offset < -6 || offset > 6 ? 'EEE d MMM' : 'EEE d')
        .format(dayStart(offset, now));
  }

  static List<DateTime> _floors(List<Channel> channels, DateTime now) => [
        for (final c in channels)
          if (floorOf(c, now) case final f?) f,
      ];
}
