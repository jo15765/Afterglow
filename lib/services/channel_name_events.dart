import '../l10n/l10n.dart';
import '../models/epg_program.dart';

class ChannelNameEvent {
  const ChannelNameEvent(this.title, this.start, {this.note});

  final String title;

  final DateTime start;

  final String? note;

  static const length = Duration(hours: 3);

  DateTime get stop => start.add(length);

  @override
  bool operator ==(Object other) =>
      other is ChannelNameEvent &&
      other.title == title &&
      other.start == start &&
      other.note == note;

  @override
  int get hashCode => Object.hash(title, start, note);

  @override
  String toString() => 'ChannelNameEvent($title, $start, $note)';
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

final _tail = RegExp(
    r'^\s*(?:(\d{1,2})(?:st|nd|rd|th)?\s+([a-z]{3})[a-z]*\.?'
    r'|([a-z]{3})[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?)'

    r',?\s+(\d{1,2}):(\d{2})\s*(?:([ap])\.?m\.?(?![a-z]))?\s*'
    r'([a-z]+(?:\s*[+-]\s*\d{1,2}(?::?\d{2})?)?)'
    r'\s*(?:[-|]\s*(.*))?$',
    caseSensitive: false);

final _numberedPrefix = RegExp(r'^[^:|]{0,40}?\d{1,4}\s*[:|]\s*');
final _trailingJunk = RegExp(r'[\s\-|,:]+$');

ChannelNameEvent? parseChannelNameEvent(String name, {DateTime? now}) {
  final at = name.lastIndexOf('@');
  if (at <= 0) return null;
  final m = _tail.firstMatch(name.substring(at + 1));
  if (m == null) return null;

  final month = _months[(m[2] ?? m[3])!.toLowerCase()];
  final day = int.parse((m[1] ?? m[4])!);
  var hour = int.parse(m[5]!);
  final minute = int.parse(m[6]!);
  if (month == null || minute > 59) return null;
  final ampm = m[7]?.toLowerCase();
  if (ampm != null) {
    if (hour < 1 || hour > 12) return null;
    if (ampm == 'p' && hour < 12) hour += 12;
    if (ampm == 'a' && hour == 12) hour = 0;
  } else if (hour > 23) {
    return null;
  }
  final zone = _Zone.parse(m[8]!);
  if (zone == null) return null;

  final ref = (now ?? DateTime.now()).toUtc();
  DateTime? best;
  for (final year in [ref.year - 1, ref.year, ref.year + 1]) {
    if (DateTime.utc(year, month, day).month != month) continue;
    final start = zone.toUtc(year, month, day, hour, minute);
    if (best == null ||
        start.difference(ref).abs() < best.difference(ref).abs()) {
      best = start;
    }
  }
  if (best == null) return null;

  final title = name
      .substring(0, at)
      .trim()
      .replaceFirst(_numberedPrefix, '')
      .replaceFirst(_trailingJunk, '')
      .trim();
  if (title.isEmpty) return null;
  final note = m[9]?.trim();
  return ChannelNameEvent(title, best,
      note: note == null || note.isEmpty ? null : note);
}

bool isEventChannelName(String name) {
  final n = name.trim();
  if (n.contains('@') && parseChannelNameEvent(n) != null) return true;
  return isIdleEventChannelName(n);
}

bool isIdleEventChannelName(String name) {
  final n = name.trim();
  final m = _numberedPrefix.firstMatch(n);
  if (m == null) return false;
  final rest = n.substring(m.end).trim();
  return rest.isEmpty || _filler.hasMatch(rest.toLowerCase());
}

bool mayBeIdleEventChannelName(String name) {
  final t = name.trimRight();

  var sep = 0;
  while (sep < t.length) {
    final c = t.codeUnitAt(sep);
    if (c == 0x3A || c == 0x7C) break;
    sep++;
  }
  if (sep == 0 || sep == t.length) return false;
  var j = sep - 1;
  while (j >= 0 && _isSpace(t.codeUnitAt(j))) {
    j--;
  }
  if (j < 0) return false;
  final digit = t.codeUnitAt(j);
  if (digit < 0x30 || digit > 0x39) return false;
  final last = t.codeUnitAt(t.length - 1);
  if (last == 0x3A || last == 0x7C) return true;
  return _fillerWord.hasMatch(t.substring(sep + 1));
}

bool _isSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

final _fillerWord =
    RegExp(r'no |off|stand|announced|tb[ad]$|n/a$', caseSensitive: false);

List<EpgProgram> noGameRow(String channelId, DateTime now) {
  final local = now.toLocal();
  final from = DateTime(local.year, local.month, local.day, local.hour)
      .subtract(const Duration(hours: 6));
  return [
    EpgProgram(
        channelId: channelId,
        title: noGameTitle,
        start: from,
        stop: from.add(const Duration(hours: 36))),
  ];
}

final _filler =
    RegExp(r'^(?:no (?:events?|games?|programmes?|programs?|program data|'
        r'information|info|title)\b.*|signing off\b.*|sign off|off air\b.*|'
        r'stand ?by|to be announced|tba|tbd|n/a)$');

bool isFillerProgrammeTitle(String title) {
  final t = title.trim().toLowerCase();
  return _filler.hasMatch(t) || t == tr('No Title').toLowerCase();
}

List<EpgProgram> mergeChannelNameEvent(
    List<EpgProgram> programs, ChannelNameEvent event, String channelId,
    {DateTime? fillAround}) {
  final start = event.start.toLocal();
  final stop = event.stop.toLocal();
  if (programs.isEmpty && fillAround != null) {
    return _filledAround(event, channelId, fillAround);
  }
  final out = <EpgProgram>[];
  for (final p in programs) {
    if (!p.start.isBefore(stop) || !p.stop.isAfter(start)) {
      out.add(p);
      continue;
    }
    if (!isFillerProgrammeTitle(p.title)) return programs;
    if (p.start.isBefore(start)) out.add(_retimed(p, p.start, start));
    if (p.stop.isAfter(stop)) out.add(_retimed(p, stop, p.stop));
  }
  out
    ..add(EpgProgram(
        channelId: channelId,
        title: event.title,
        description: event.note,
        start: start,
        stop: stop))
    ..sort((a, b) => a.start.compareTo(b.start));
  return out;
}

String get noGameTitle => tr('No game at this time');

List<EpgProgram> _filledAround(
    ChannelNameEvent event, String channelId, DateTime now) {
  final start = event.start.toLocal();
  final stop = event.stop.toLocal();
  final local = now.toLocal();
  final from = DateTime(local.year, local.month, local.day, local.hour)
      .subtract(const Duration(hours: 6));
  final to = from.add(const Duration(hours: 36));
  final title = noGameTitle;
  EpgProgram filler(DateTime a, DateTime b) =>
      EpgProgram(channelId: channelId, title: title, start: a, stop: b);

  return [
    if (start.isAfter(from)) filler(from, start.isBefore(to) ? start : to),
    EpgProgram(
        channelId: channelId,
        title: event.title,
        description: event.note,
        start: start,
        stop: stop),
    if (stop.isBefore(to)) filler(stop.isAfter(from) ? stop : from, to),
  ]..sort((a, b) => a.start.compareTo(b.start));
}

EpgProgram _retimed(EpgProgram p, DateTime start, DateTime stop) => EpgProgram(
    channelId: p.channelId,
    title: p.title,
    description: p.description,
    start: start,
    stop: stop);

class _Zone {
  const _Zone(this.baseMinutes, this.rule);

  final int baseMinutes;
  final _Dst rule;

  static const _us = {
    'et': -5, 'est': -5, 'edt': -5, 'eastern': -5,
    'ct': -6, 'cst': -6, 'cdt': -6, 'central': -6,
    'mt': -7, 'mst': -7, 'mdt': -7, 'mountain': -7,
    'pt': -8, 'pst': -8, 'pdt': -8, 'pacific': -8,
  };
  static const _uk = {
    'london', 'uk', 'bst', 'dublin', 'lisbon', 'wet', 'west',
  };
  static const _cet = {
    'cet', 'cest', 'oslo', 'stockholm', 'amsterdam', 'berlin', 'paris',
    'madrid', 'rome', 'copenhagen', 'brussels', 'vienna', 'zurich',
    'warsaw', 'prague', 'budapest', 'belgrade', 'zagreb',
  };
  static const _eet = {
    'eet', 'eest', 'helsinki', 'athens', 'bucharest', 'sofia', 'kyiv',
  };
  static final _fixed =
      RegExp(r'^(gmt|utc)(?:\s*([+-])\s*(\d{1,2})(?::?(\d{2}))?)?$');

  static _Zone? parse(String raw) {
    final z = raw.trim().toLowerCase();
    final us = _us[z];
    if (us != null) return _Zone(us * 60, _Dst.us);
    if (_uk.contains(z)) return const _Zone(0, _Dst.eu);
    if (_cet.contains(z)) return const _Zone(60, _Dst.eu);
    if (_eet.contains(z)) return const _Zone(120, _Dst.eu);
    final f = _fixed.firstMatch(z);
    if (f == null) return null;
    if (f[2] == null) return const _Zone(0, _Dst.none);
    final minutes = int.parse(f[3]!) * 60 + int.parse(f[4] ?? '0');
    if (minutes > 14 * 60) return null;
    return _Zone(f[2] == '-' ? -minutes : minutes, _Dst.none);
  }

  DateTime toUtc(int year, int month, int day, int hour, int minute) {
    final wall = DateTime.utc(year, month, day, hour, minute);
    final standard = wall.subtract(Duration(minutes: baseMinutes));
    final summer = switch (rule) {

      _Dst.us =>
        !wall.isBefore(DateTime.utc(year, 3, _sunday(year, 3, 2), 2)) &&
            wall.isBefore(DateTime.utc(year, 11, _sunday(year, 11, 1), 2)),

      _Dst.eu =>
        !standard.isBefore(DateTime.utc(year, 3, _lastSunday(year, 3), 1)) &&
            standard.isBefore(DateTime.utc(year, 10, _lastSunday(year, 10), 1)),
      _Dst.none => false,
    };
    return summer ? standard.subtract(const Duration(hours: 1)) : standard;
  }

  static int _sunday(int year, int month, int nth) {
    final first = DateTime.utc(year, month).weekday;
    return 1 + (7 - first) % 7 + 7 * (nth - 1);
  }

  static int _lastSunday(int year, int month) {
    final last = DateTime.utc(year, month + 1, 0);
    return last.day - last.weekday % 7;
  }
}

enum _Dst { us, eu, none }
