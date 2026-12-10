// Copyright (C) 2026 Afterglow TV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Afterglow TV house rule: every clock in the app reads in US Eastern
/// Time (America/New_York — EST in winter, EDT in summer, handled by the
/// IANA rules) on a 12-hour dial, in US English. The viewer's device zone
/// is deliberately ignored: a box in another zone still shows Eastern
/// programme times, which is what this fork's households asked for.
///
/// "EST" here names the Eastern Time *zone*, not standard time all year —
/// freezing UTC-5 through daylight saving would drift an hour from every
/// Eastern clock on the wall from March to November.
class EasternTime {
  EasternTime._();

  static bool _ready = false;
  static tz.Location? _eastern;

  /// Load the IANA database and resolve America/New_York. Safe to call
  /// repeatedly; called once from `main` before the first frame.
  static void ensureInitialized() {
    if (_ready) return;
    _ready = true;
    try {
      tzdata.initializeTimeZones();
      _eastern = tz.getLocation('America/New_York');
    } catch (_) {
      // No database (should not happen — the data ships with the app):
      // [toEastern] falls back to a fixed UTC-5 conversion rather than
      // crashing the clock.
      _eastern = null;
    }
  }

  /// The same instant as [t], expressed in America/New_York.
  static DateTime toEastern(DateTime t) {
    ensureInitialized();
    final loc = _eastern;
    if (loc == null) {
      return t.toUtc().add(const Duration(hours: -5));
    }
    return tz.TZDateTime.from(t, loc);
  }

  /// "EST" or "EDT" for the instant [t], for labels that name the zone.
  static String zoneAbbreviation(DateTime t) {
    final e = toEastern(t);
    if (e is tz.TZDateTime) return e.timeZone.abbreviation;
    return 'EST';
  }
}
