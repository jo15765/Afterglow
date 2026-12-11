import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/channel.dart';
import '../models/xtream_series.dart';
import 'archive_discovery_service.dart';
import 'catalog_database.dart';
import 'storage_service.dart';

typedef TmdbTrendingItem = ({
  String tmdbId,
  String title,
  String? originalTitle,
  DateTime? releaseDate,
  String? posterUrl,
  String? backdropUrl,
});

class TmdbEnrichmentService {
  TmdbEnrichmentService(this._storage, this._db,
      {http.Client? client, DateTime Function()? now})
      : _client = client ?? _sharedClient,
        _now = now ?? DateTime.now;

  final StorageService _storage;
  final CatalogDatabase _db;
  final http.Client _client;
  final DateTime Function() _now;

  static const _base = 'https://api.themoviedb.org/3';

  static const _imageBase = 'https://image.tmdb.org/t/p/w500';

  static const _backdropImageBase = 'https://image.tmdb.org/t/p/w1280';

  static const _concurrency = 8;

  static const recheckAfter = Duration(days: 30);

  static final _sharedClient = http.Client();

  @visibleForTesting
  static bool needsLookup(DateTime? releaseDate, String? posterUrl,
          int? checkedMs, DateTime now) =>
      (releaseDate == null || posterUrl == null) &&
      (checkedMs == null ||
          now.millisecondsSinceEpoch - checkedMs > recheckAfter.inMilliseconds);

  Future<void> enrichVod(List<Channel> items,
      {void Function(int done, int total)? onProgress,
      bool Function()? stop}) async {
    final key = _storage.getTmdbApiKey();
    final now = _now();
    final pending = items
        .where((c) =>
            needsLookup(c.releaseDate, c.posterUrl, c.tmdbCheckedMs, now))
        .toList();
    if (key == null || key.isEmpty || pending.isEmpty) {
      onProgress?.call(0, 0);
      return;
    }
    await _enrich(pending, 'movies', items.length, onProgress, stop, (c) async {
      final art = await _lookup(c.name, c.tmdbId, key, isMovie: true);
      final at = _now().millisecondsSinceEpoch;
      if (art?.releaseDate case final d?) c.releaseDate = d;
      if (art?.posterUrl case final p?) c.posterUrl = p;
      if (art?.backdropUrl case final b?) c.backdropUrl = b;
      c.tmdbCheckedMs = at;
      unawaited(_db
          .setVodTmdb(c.id,
              releaseDate: art?.releaseDate,
              posterUrl: art?.posterUrl,
              backdropUrl: art?.backdropUrl,
              checkedMs: at)
          .catchError((Object _) {}));
      return art != null;
    });
  }

  Future<void> enrichSeries(List<XtreamSeries> items,
      {void Function(int done, int total)? onProgress,
      bool Function()? stop}) async {
    final key = _storage.getTmdbApiKey();
    final now = _now();
    final pending = items
        .where((s) =>
            needsLookup(s.releaseDate, s.posterUrl, s.tmdbCheckedMs, now))
        .toList();
    if (key == null || key.isEmpty || pending.isEmpty) {
      onProgress?.call(0, 0);
      return;
    }
    await _enrich(pending, 'shows', items.length, onProgress, stop, (s) async {
      final art = await _lookup(s.name, s.tmdbId, key, isMovie: false);
      final at = _now().millisecondsSinceEpoch;
      if (art?.releaseDate case final d?) s.releaseDate = d;
      if (art?.posterUrl case final p?) s.posterUrl = p;
      if (art?.backdropUrl case final b?) s.backdropUrl = b;
      s.tmdbCheckedMs = at;
      unawaited(_db
          .setSeriesTmdb(s.id,
              releaseDate: art?.releaseDate,
              posterUrl: art?.posterUrl,
              backdropUrl: art?.backdropUrl,
              checkedMs: at)
          .catchError((Object _) {}));
      return art != null;
    });
  }

  Future<void> _enrich<T>(
      List<T> pending,
      String what,
      int shown,
      void Function(int done, int total)? onProgress,
      bool Function()? stop,
      Future<bool> Function(T item) one) async {
    final watch = Stopwatch()..start();
    var next = 0, done = 0, found = 0, missing = 0, failed = 0;
    Future<void> worker() async {
      while (next < pending.length && !(stop?.call() ?? false)) {
        final item = pending[next++];
        try {
          (await one(item)) ? found++ : missing++;
        } catch (_) {

          failed++;
        } finally {
          done++;
          onProgress?.call(done, pending.length);
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < math.min(_concurrency, pending.length); i++) worker()
    ]);
    debugPrint('TmdbEnrich: $what ${pending.length} of $shown looked up in '
        '${watch.elapsedMilliseconds} ms (found $found, not on TMDB $missing, '
        'no answer $failed)');
  }

  Future<({DateTime? releaseDate, String? posterUrl, String? backdropUrl})?>
      _lookup(String rawTitle, String? providerId, String apiKey,
          {required bool isMovie}) async {
    final id = providerId?.trim();
    if (id != null && id.isNotEmpty && id != '0') {
      final data = await _getJson(
          '${isMovie ? 'movie' : 'tv'}/${Uri.encodeComponent(id)}',
          {'api_key': apiKey});
      if (data != null) return _artOf(data, isMovie: isMovie);

    }
    final cleaned = _cleanTitleForSearch(rawTitle);
    if (cleaned.title.isEmpty) return null;
    final data = await _getJson(isMovie ? 'search/movie' : 'search/tv', {
      'api_key': apiKey,
      'query': cleaned.title,
      if (cleaned.year != null)
        (isMovie ? 'year' : 'first_air_date_year'): cleaned.year.toString(),
    });
    final results = data?['results'];
    if (results is! List || results.isEmpty || results.first is! Map) {
      return null;
    }
    return _artOf(results.first as Map, isMovie: isMovie);
  }

  static ({DateTime? releaseDate, String? posterUrl, String? backdropUrl})
      _artOf(Map data, {required bool isMovie}) {
    final rawDate =
        '${(isMovie ? data['release_date'] : data['first_air_date']) ?? ''}';
    final posterPath = data['poster_path'];
    final backdropPath = data['backdrop_path'];
    return (
      releaseDate: rawDate.isNotEmpty ? DateTime.tryParse(rawDate) : null,
      posterUrl: posterPath is String && posterPath.isNotEmpty
          ? '$_imageBase$posterPath'
          : null,
      backdropUrl: backdropPath is String && backdropPath.isNotEmpty
          ? '$_backdropImageBase$backdropPath'
          : null,
    );
  }

  static DateTime? _pausedUntil;

  Future<Map<String, dynamic>?> _getJson(
      String path, Map<String, String> query) async {
    final uri = Uri.parse('$_base/$path').replace(queryParameters: query);
    for (var attempt = 0;; attempt++) {
      final wait = _pausedUntil?.difference(DateTime.now());
      if (wait != null && wait > Duration.zero) {
        await Future<void>.delayed(wait);
      }
      final response =
          await _client.get(uri).timeout(const Duration(seconds: 10));
      switch (response.statusCode) {
        case 200:
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          if (data is Map<String, dynamic>) return data;
          throw const FormatException('TMDB answered something else');
        case 404:
          return null;
        case 429 when attempt < 2:
          final seconds =
              int.tryParse(response.headers['retry-after'] ?? '') ?? 2;
          _pausedUntil =
              DateTime.now().add(Duration(seconds: seconds.clamp(1, 10)));
        default:
          throw Exception('TMDB HTTP ${response.statusCode}');
      }
    }
  }

  static final RegExp _leadingProviderTag =
      RegExp(r'^[A-Za-z0-9]+(?:[-_][A-Za-z0-9]+)*\s*-\s*');
  static final RegExp _trailingBracketTag = RegExp(r'\s*\[[^\]]*\]\s*$');
  static final RegExp _trailingYear = RegExp(r'\s*\((\d{4})\)\s*$');

  ({String title, int? year}) _cleanTitleForSearch(String raw) {
    var title = raw;
    while (true) {
      final stripped = title.replaceFirst(_trailingBracketTag, '');
      if (stripped == title) break;
      title = stripped;
    }
    int? year;
    final yearMatch = _trailingYear.firstMatch(title);
    if (yearMatch != null) {
      year = int.tryParse(yearMatch.group(1)!);
      title = title.replaceFirst(_trailingYear, '');
    }
    title = title.replaceFirst(_leadingProviderTag, '');
    return (title: title.trim(), year: year);
  }

  Future<List<TmdbTrendingItem>> fetchTrendingMovies(String apiKey,
          {int page = 1}) =>
      _fetchTrending('movie', apiKey, page: page);

  Future<List<TmdbTrendingItem>> fetchTrendingSeries(String apiKey,
          {int page = 1}) =>
      _fetchTrending('tv', apiKey, page: page);

  Future<List<TmdbTrendingItem>> _fetchTrending(String mediaType, String apiKey,
      {required int page}) async {
    try {
      final uri = Uri.parse('$_base/trending/$mediaType/week')
          .replace(queryParameters: {'api_key': apiKey, 'page': '$page'});
      final response =
          await _client.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return const [];
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final results = (data['results'] as List?) ?? const [];
      return results
          .whereType<Map<String, dynamic>>()
          .map((item) {
            final id = item['id']?.toString();
            final title = (mediaType == 'movie' ? item['title'] : item['name'])
                ?.toString();
            final original = (mediaType == 'movie'
                    ? item['original_title']
                    : item['original_name'])
                ?.toString();
            final rawDate = (mediaType == 'movie'
                    ? item['release_date']
                    : item['first_air_date'])
                ?.toString();
            final posterPath = item['poster_path'] as String?;
            final backdropPath = item['backdrop_path'] as String?;
            return (
              tmdbId: id ?? '',
              title: title ?? '',
              originalTitle: original,
              releaseDate: (rawDate != null && rawDate.isNotEmpty)
                  ? DateTime.tryParse(rawDate)
                  : null,
              posterUrl: (posterPath != null && posterPath.isNotEmpty)
                  ? '$_imageBase$posterPath'
                  : null,
              backdropUrl: (backdropPath != null && backdropPath.isNotEmpty)
                  ? '$_backdropImageBase$backdropPath'
                  : null,
            );
          })
          .where((item) => item.tmdbId.isNotEmpty && item.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  String cleanTitleForMatching(String raw) => _cleanTitleForSearch(raw).title;

  Future<({String title, String? originalTitle, int? year})?> fetchTitle(
      String tmdbId, String apiKey,
      {required bool isMovie}) async {
    try {
      final path = isMovie ? 'movie' : 'tv';
      final uri = Uri.parse('$_base/$path/$tmdbId?api_key=$apiKey');
      final response =
          await _client.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final title = (isMovie ? data['title'] : data['name'])?.toString() ?? '';
      if (title.isEmpty) return null;
      final date =
          (isMovie ? data['release_date'] : data['first_air_date'])?.toString();
      return (
        title: title,
        originalTitle:
            (isMovie ? data['original_title'] : data['original_name'])
                ?.toString(),
        year: DateTime.tryParse(date ?? '')?.year,
      );
    } catch (_) {
      return null;
    }
  }

  static final RegExp _yearInName =
      RegExp(r'[(\[]((?:19|20)\d{2})[)\]]|\s[-–]\s*((?:19|20)\d{2})\s*$');
  static final RegExp _trailingDashYear =
      RegExp(r'\s[-–]\s*(?:19|20)\d{2}\s*$');

  static int? yearInName(String name) {
    final m = _yearInName.firstMatch(name);
    if (m == null) return null;
    return int.parse(m.group(1) ?? m.group(2)!);
  }

  static String titleKey(String name) => ArchiveDiscoveryService.titleKey(
      name.replaceFirst(_trailingDashYear, ''));

  static bool sameTitle({
    required String tmdbId,
    required String tmdbTitle,
    String? originalTitle,
    int? tmdbYear,
    required String name,
    String? otherTmdb,
    DateTime? otherDate,
  }) {
    final other = otherTmdb?.trim() ?? '';
    if (other.isNotEmpty && other != tmdbId) return false;
    final key = titleKey(name);
    if (key.isEmpty) return false;
    final keys = {
      titleKey(tmdbTitle),
      if (originalTitle != null) titleKey(originalTitle),
    }..remove('');
    if (!keys.contains(key)) return false;
    final year = yearInName(name) ?? otherDate?.year;
    return tmdbYear == null || year == null || (tmdbYear - year).abs() <= 1;
  }
}
