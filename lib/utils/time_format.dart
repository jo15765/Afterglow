import 'package:intl/intl.dart';

import 'eastern_time.dart';

/// Afterglow TV house rule (see FORK.md): every clock, programme and game
/// time shows in US Eastern Time (America/New_York — EST/EDT by the IANA
/// rules) on a 12-hour dial with AM/PM, in US English, regardless of the
/// device's own zone or locale.
///
/// Upstream VesperTV had a Settings > General > "24-hour clock" toggle.
/// This fork removes the choice: [use24h] is fixed false, kept only so
/// existing call sites that read it keep agreeing with what is shown.
class TimeFormat {
  /// Always false in this fork: times are 12-hour ("9:30 PM").
  static const bool use24h = false;

  /// Eastern-Time "9:30 PM" formatter. Deliberately the same `.format(t)`
  /// shape as the [DateFormat] this used to return, and it converts [t]
  /// to Eastern Time itself — callers pass the original instant (with or
  /// without `.toLocal()` first; the instant is what matters).
  static EasternHmFormat get hm => const EasternHmFormat();

  /// "2026-10-16 9:30 PM" (Settings "last updated"), Eastern Time.
  static String dateTime(DateTime t) {
    final e = EasternTime.toEastern(t);
    return '${DateFormat('yyyy-MM-dd', 'en_US').format(e)} '
        '${DateFormat('h:mm a', 'en_US').format(e)}';
  }

  /// "Fri, Oct 16 9:30 PM" — US-English day + Eastern 12-hour time.
  static String dayTime(DateTime t) {
    final e = EasternTime.toEastern(t);
    return '${DateFormat.MMMEd('en_US').format(e)} '
        '${DateFormat('h:mm a', 'en_US').format(e)}';
  }
}

/// Formats an instant as Eastern-Time "h:mm a" (e.g. "9:30 PM").
class EasternHmFormat {
  const EasternHmFormat();

  String format(DateTime t) =>
      DateFormat('h:mm a', 'en_US').format(EasternTime.toEastern(t));
}
