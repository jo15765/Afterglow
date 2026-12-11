// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';

class CatchupDays {
  CatchupDays._();

  static const _slot = Duration(minutes: 30);

  static DateTime? floorOf(Channel c, DateTime now) {
    if (!c.hasCatchup) return null;
    final t = now.subtract(Duration(days: c.catchupDays));
    return DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 30)
        .add(_slot);
  }

  static DateTime dayStart(int offset, DateTime now) =>
      DateTime(now.year, now.month, now.day + offset);

  static int offsetOf(DateTime t, DateTime now) {
    final a = DateTime.utc(t.year, t.month, t.day);
    final b = DateTime.utc(now.year, now.month, now.day);
    return a.difference(b).inDays;
  }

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

  static List<Channel> reaching(
          List<Channel> channels, DateTime at, DateTime now) =>
      [
        for (final c in channels)
          if (floorOf(c, now) case final f? when !f.isAfter(at)) c,
      ];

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
