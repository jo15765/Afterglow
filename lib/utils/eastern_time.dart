// Copyright (C) 2026 Afterglow TV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class EasternTime {
  EasternTime._();

  static bool _ready = false;
  static tz.Location? _eastern;

  static void ensureInitialized() {
    if (_ready) return;
    _ready = true;
    try {
      tzdata.initializeTimeZones();
      _eastern = tz.getLocation('America/New_York');
    } catch (_) {

      _eastern = null;
    }
  }

  static DateTime toEastern(DateTime t) {
    ensureInitialized();
    final loc = _eastern;
    if (loc == null) {
      return t.toUtc().add(const Duration(hours: -5));
    }
    return tz.TZDateTime.from(t, loc);
  }

  static String zoneAbbreviation(DateTime t) {
    final e = toEastern(t);
    if (e is tz.TZDateTime) return e.timeZone.abbreviation;
    return 'EST';
  }
}
