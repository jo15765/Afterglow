import 'package:intl/intl.dart';

import 'eastern_time.dart';

class TimeFormat {

  static const bool use24h = false;

  static EasternHmFormat get hm => const EasternHmFormat();

  static String dateTime(DateTime t) {
    final e = EasternTime.toEastern(t);
    return '${DateFormat('yyyy-MM-dd', 'en_US').format(e)} '
        '${DateFormat('h:mm a', 'en_US').format(e)}';
  }

  static String dayTime(DateTime t) {
    final e = EasternTime.toEastern(t);
    return '${DateFormat.MMMEd('en_US').format(e)} '
        '${DateFormat('h:mm a', 'en_US').format(e)}';
  }
}

class EasternHmFormat {
  const EasternHmFormat();

  String format(DateTime t) =>
      DateFormat('h:mm a', 'en_US').format(EasternTime.toEastern(t));
}
