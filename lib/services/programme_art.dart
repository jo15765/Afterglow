// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/image_urls.dart';
import '../utils/title_search.dart';
import 'storage_service.dart';

/// A programme's picture from TMDB ([ProgrammeArt]): its backdrop, and the
/// title's logo when TMDB has one (asked only where a logo shows).
class ProgrammeArtImage {
  const ProgrammeArtImage({required this.backdropPath, this.logoPath});

  /// TMDB file paths (`/abc.jpg`).
  final String backdropPath;
  final String? logoPath;

  /// The backdrop at the size a box of [px] device pixels needs.
  String backdropUrl(int px) => hdImageUrl(
      'https://image.tmdb.org/t/p/w780$backdropPath', ImageKind.backdrop, px);

  /// The logo (a transparent PNG / SVG) at [px] wide; null = none.
  String? logoUrl(int px) {
    final path = logoPath;
    if (path == null || path.isEmpty) return null;
    // Logos use the poster widths' ladder (w500 is plenty for a box).
    return hdImageUrl(
        'https://image.tmdb.org/t/p/w500$path', ImageKind.poster, px);
  }
}

/// Programme pictures from TMDB (.r.o.m.a.n., Discord 2026-12-07: "Benefits
/// all platforms"): the guide's programme on now, as TMDB pictures it, in
/// the preview box when nothing plays and on the Dispatcharr server's
/// recording cards. Only with the viewer's own TMDB key (no embedded key):
/// without one, nothing here runs and every place keeps its logo.
///
/// Matching is strict: the title (its "New" / "Live" tags and an episode
/// part after a colon taken off when the full one doesn't match) against
/// TMDB's TV search, then its movie search; only an exact title match,
/// case and accents aside, is taken. A year in the guide's title must agree
/// within one; nothing is guessed. Generic titles (News, Paid Programming,
/// the idle event names) and games (team vs team) are never asked.
///
/// One request per title (a logo is a second one, only where a logo shows),
/// three at a time; TMDB's 429 pauses them all. Results, a miss included,
/// are kept by folded title for 30 days (memory + one small saved map,
/// [maxEntries]); this device only, never transferred or synced.
class ProgrammeArt extends ChangeNotifier {
  ProgrammeArt({http.Client? client, DateTime Function()? now})
      : _client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  static final instance = ProgrammeArt();

  final http.Client _client;
  final DateTime Function() _now;

  static const maxEntries = 3000;
  static const keep = Duration(days: 30);
  static const _workers = 3;

  StorageService? _storage;
  final Map<String, _Entry> _cache = {};
  final Set<String> _pending = {};
  final Set<String> _logoPending = {};
  final List<_Job> _queue = [];
  int _running = 0;
  DateTime? _pausedUntil;
  Timer? _saveTimer;

  /// Not asked again before this (a request that failed: no network).
  final Map<String, DateTime> _retryAt = {};

  /// Reads the saved map once (the first place that shows a picture).
  void use(StorageService storage) {
    if (identical(_storage, storage)) return;
    _storage = storage;
    _cache.clear();
    final raw = storage.getProgrammeArtCache();
    if (raw == null || raw.isEmpty) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return;
      final now = _now();
      data.forEach((k, v) {
        final e = _Entry.fromJson(v);
        if (k is String && e != null && now.difference(e.at) < keep) {
          _cache[k] = e;
        }
      });
    } catch (_) {
      // A broken map: start again.
    }
  }

  /// The title as asked of TMDB, or null when it is never asked: generic
  /// listings, idle event names, games.
  static String? lookupTitle(String raw) {
    var t = raw.trim();
    if (t.isEmpty) return null;
    // "New: X", "LIVE - X", "(New) X", "[Live] X".
    final tag = RegExp(
        r'^\s*(?:[\(\[]\s*)?(new|live|premiere|en direct|nouveau)\s*[\)\]]?\s*[:\-–|]?\s+',
        caseSensitive: false);
    t = t.replaceFirst(tag, '');
    // "X (New)", "X - Live", "X *NEW*".
    t = t
        .replaceAll(
            RegExp(r'\s*[\(\[\*]\s*(new|live|hd|uhd|4k)\s*[\)\]\*]\s*$',
                caseSensitive: false),
            '')
        .replaceAll(
            RegExp(r'\s+[\-–|]\s*(new|live)\s*$', caseSensitive: false), '')
        .trim();
    if (t.isEmpty || isGame(t)) return null;
    final folded = TitleSearch.fold(_withoutYear(t).$1);
    if (folded.length < 2 || _generic.contains(folded)) return null;
    if (RegExp(r'^\d+$').hasMatch(folded)) return null;
    return t;
  }

  /// A sports game in a guide title: two sides with vs / v / @ between
  /// them ("Leafs vs Canadiens", "NBA: Lakers @ Celtics").
  static bool isGame(String title) =>
      RegExp(r'\S\s+(vs\.?|v\.?|versus|@)\s+\S', caseSensitive: false)
          .hasMatch(title);

  /// Titles that name no programme TMDB could picture.
  static const _generic = {
    'news',
    'the news',
    'local news',
    'news at 6',
    'news at 11',
    'newscast',
    'nouvelles',
    'le journal',
    'telejournal',
    'noticias',
    'notizie',
    'nachrichten',
    'paid programming',
    'paid program',
    'paid programme',
    'infomercial',
    'programmation payee',
    'publicite',
    'no program data',
    'no programme data',
    'no program data available',
    'no information',
    'no information available',
    'no programme information',
    'no data',
    'no epg',
    'no epg data',
    'not available',
    'tba',
    'tbd',
    'to be announced',
    'to be determined',
    'coming soon',
    'coming up',
    'movie',
    'movies',
    'film',
    'films',
    'feature film',
    'cinema',
    'sign off',
    'signoff',
    'signing off',
    'sign on',
    'closedown',
    'close down',
    'off air',
    'station off air',
    'end of transmission',
    'test card',
    'no event',
    'no events',
    'no event scheduled',
    'no game at this time',
    'event not started',
    'event ended',
    'stay tuned',
    'off air stay tuned',
    'program',
    'programme',
    'programming',
    'show',
    'episode',
    'live',
    'new',
    'sports',
    'sport',
    'music',
    'weather',
    'teleshopping',
    'shopping',
  };

  static (String, int?) _withoutYear(String title) {
    final m = RegExp(r'\s*\((\d{4})\)\s*$').firstMatch(title);
    if (m == null) return (title, null);
    return (title.substring(0, m.start).trim(), int.parse(m.group(1)!));
  }

  /// "Deadliest Catch: Runaway Train" -> "Deadliest Catch"; also "X - S2E4"
  /// and "X S02E04". Null when nothing comes off.
  static String? withoutEpisode(String title) {
    var t = title;
    final colon = RegExp(r'\s*[:|]\s+').firstMatch(t);
    if (colon != null && colon.start > 1) t = t.substring(0, colon.start);
    t = t
        .replaceAll(
            RegExp(r'\s*[\-–]?\s*\(?\s*s\d{1,2}\s*e\d{1,3}\s*\)?.*$',
                caseSensitive: false),
            '')
        .replaceAll(RegExp(r'\s+[\-–]\s+.*$'), '')
        .trim();
    return t.isEmpty || t == title ? null : t;
  }

  /// What is known for [rawTitle] now: its picture, or null (none, still
  /// looking, or never asked). Never waits.
  ProgrammeArtImage? peek(String rawTitle) {
    final t = lookupTitle(rawTitle);
    if (t == null) return null;
    final e = _cache[TitleSearch.fold(t)];
    if (e == null || e.backdrop.isEmpty) return null;
    return ProgrammeArtImage(
        backdropPath: e.backdrop,
        logoPath: e.logo?.isEmpty ?? true ? null : e.logo);
  }

  /// Looks [rawTitle] up with [apiKey] when it isn't known (and its logo
  /// when [logo] and not asked yet). Returns at once; listeners hear when
  /// it is in.
  void want(String rawTitle, {required String apiKey, bool logo = false}) {
    final key = apiKey.trim();
    if (key.isEmpty) return;
    final t = lookupTitle(rawTitle);
    if (t == null) return;
    final folded = TitleSearch.fold(t);
    final e = _cache[folded];
    final now = _now();
    if (e != null && now.difference(e.at) < keep) {
      if (logo &&
          e.backdrop.isNotEmpty &&
          e.logo == null &&
          _logoPending.add(folded)) {
        _enqueue(_Job(folded, t, key, logoOf: e));
      }
      return;
    }
    final retry = _retryAt[folded];
    if (retry != null && now.isBefore(retry)) return;
    if (!_pending.add(folded)) return;
    _enqueue(_Job(folded, t, key, wantLogo: logo));
  }

  void _enqueue(_Job job) {
    _queue.add(job);
    _pump();
  }

  void _pump() {
    final paused = _pausedUntil;
    if (paused != null && _now().isBefore(paused)) return;
    while (_running < _workers && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _running++;
      unawaited(_run(job).whenComplete(() {
        _running--;
        _pump();
      }));
    }
  }

  Future<void> _run(_Job job) async {
    try {
      if (job.logoOf case final entry?) {
        final logo = await _logo(job.apiKey, entry.type, entry.id);
        _logoPending.remove(job.folded);
        _put(job.folded, entry.withLogo(logo ?? ''));
        return;
      }
      final found = await _match(job.title, job.apiKey);
      _pending.remove(job.folded);
      if (found == null) {
        _put(job.folded, _Entry.none(_now()));
        debugPrint('ProgrammeArt: no exact TMDB match for a title');
        return;
      }
      String? logo;
      if (job.wantLogo && found.backdrop.isNotEmpty) {
        logo = await _logo(job.apiKey, found.type, found.id) ?? '';
      }
      _put(job.folded, logo == null ? found : found.withLogo(logo));
    } on _RateLimited catch (e) {
      // Back in the queue once TMDB lets us ask again.
      _pausedUntil = _now().add(e.wait);
      debugPrint('ProgrammeArt: TMDB says slow down, '
          'waiting ${e.wait.inSeconds} s');
      _queue.insert(0, job);
      Timer(e.wait, _pump);
    } catch (e) {
      _pending.remove(job.folded);
      _logoPending.remove(job.folded);
      _retryAt[job.folded] = _now().add(const Duration(minutes: 10));
      debugPrint('ProgrammeArt: lookup failed (${e.runtimeType})');
    }
  }

  /// The backdrop path of TMDB's exact match for [title] ('' = matched,
  /// no backdrop), or null when nothing matches. Tests.
  @visibleForTesting
  Future<String?> matchBackdrop(String title, String apiKey) async =>
      (await _match(title, apiKey))?.backdrop;

  /// TMDB's exact match for [title] (a TV show first, then a film), or null.
  Future<_Entry?> _match(String title, String apiKey) async {
    final (full, year) = _withoutYear(title);
    final shorter = withoutEpisode(full);
    for (final query in [full, if (shorter != null) shorter]) {
      for (final type in const ['tv', 'movie']) {
        final hit = await _search(type, query, year, apiKey);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  Future<_Entry?> _search(
      String type, String query, int? year, String apiKey) async {
    final json = await _get(
        '/3/search/$type', {'query': query, 'include_adult': 'false'}, apiKey);
    final results = json is Map ? json['results'] : null;
    if (results is! List) return null;
    final want = TitleSearch.fold(query);
    final nameKey = type == 'tv' ? 'name' : 'title';
    final originalKey = type == 'tv' ? 'original_name' : 'original_title';
    final dateKey = type == 'tv' ? 'first_air_date' : 'release_date';
    Map? best;
    for (final r in results) {
      if (r is! Map) continue;
      final names = [r[nameKey], r[originalKey]].whereType<String>();
      if (!names.any((n) => TitleSearch.fold(n) == want)) continue;
      if (year != null) {
        final y = int.tryParse('${r[dateKey] ?? ''}'.split('-').first);
        if (y == null || (y - year).abs() > 1) continue;
      }
      final pop = (r['popularity'] as num?) ?? 0;
      if (best == null || pop > ((best['popularity'] as num?) ?? 0)) best = r;
    }
    if (best == null) return null;
    final id = best['id'];
    if (id is! int) return null;
    final backdrop = best['backdrop_path'];
    return _Entry(
        at: _now(),
        type: type,
        id: id,
        backdrop: backdrop is String ? backdrop : '');
  }

  /// The title's logo (English or no language first), '' = none.
  Future<String?> _logo(String apiKey, String type, int id) async {
    final json = await _get(
        '/3/$type/$id/images', {'include_image_language': 'en,null'}, apiKey);
    final logos = json is Map ? json['logos'] : null;
    if (logos is! List) return '';
    for (final lang in ['en', null]) {
      for (final l in logos) {
        if (l is Map && l['iso_639_1'] == lang && l['file_path'] is String) {
          return l['file_path'] as String;
        }
      }
    }
    return '';
  }

  Future<Object?> _get(
      String path, Map<String, String> query, String apiKey) async {
    final res = await _client
        .get(Uri.https(
            'api.themoviedb.org', path, {...query, 'api_key': apiKey}))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode == 429) {
      final s = int.tryParse(res.headers['retry-after'] ?? '');
      throw _RateLimited(Duration(seconds: (s ?? 10).clamp(1, 120)));
    }
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw http.ClientException('HTTP ${res.statusCode}');
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  void _put(String folded, _Entry e) {
    _cache[folded] = e;
    if (_cache.length > maxEntries) {
      final oldest = _cache.entries.toList()
        ..sort((a, b) => a.value.at.compareTo(b.value.at));
      for (final o in oldest.take(_cache.length - maxEntries)) {
        _cache.remove(o.key);
      }
    }
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), save);
  }

  /// Writes the map now (tests; otherwise 3 s after the last change).
  @visibleForTesting
  Future<void> save() async {
    _saveTimer?.cancel();
    final storage = _storage;
    if (storage == null) return;
    await storage.setProgrammeArtCache(jsonEncode({
      for (final e in _cache.entries) e.key: e.value.toJson(),
    }));
  }

  @visibleForTesting
  int get cached => _cache.length;
}

class _Job {
  _Job(this.folded, this.title, this.apiKey,
      {this.wantLogo = false, this.logoOf});
  final String folded, title, apiKey;
  final bool wantLogo;
  final _Entry? logoOf;
}

class _RateLimited implements Exception {
  _RateLimited(this.wait);
  final Duration wait;
}

/// One title: its TMDB match ([backdrop] '' = none found), [logo] null =
/// not asked yet, '' = none.
class _Entry {
  _Entry(
      {required this.at,
      required this.type,
      required this.id,
      required this.backdrop,
      this.logo});

  _Entry.none(this.at)
      : type = '',
        id = 0,
        backdrop = '',
        logo = '';

  final DateTime at;
  final String type;
  final int id;
  final String backdrop;
  final String? logo;

  _Entry withLogo(String logo) =>
      _Entry(at: at, type: type, id: id, backdrop: backdrop, logo: logo);

  Object toJson() => [
        at.millisecondsSinceEpoch ~/ 1000,
        type,
        id,
        backdrop,
        if (logo != null) logo,
      ];

  static _Entry? fromJson(Object? json) {
    if (json is! List || json.length < 4) return null;
    final at = json[0], type = json[1], id = json[2], backdrop = json[3];
    if (at is! int || type is! String || id is! int || backdrop is! String) {
      return null;
    }
    return _Entry(
        at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
        type: type,
        id: id,
        backdrop: backdrop,
        logo: json.length > 4 && json[4] is String ? json[4] as String : null);
  }
}
