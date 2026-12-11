import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import 'tracker_api.dart';

class HubReleaseNote {
  const HubReleaseNote({this.date, this.season, this.network});

  final String? date;

  final int? season;

  final String? network;
}

class HubDigitalReleases {
  HubDigitalReleases({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const url = 'vesper:digital-releases';
  static const movieCatalogId = 'trakt.digital';
  static const showCatalogId = 'trakt.premieres';

  static ArchiveSource get source => ArchiveSource(
        manifestUrl: url,
        name: 'Trakt',
        description: tr('Movies out on digital in the last 30 days'),
        listOnly: true,
        catalogs: [
          ArchiveCatalog(
              type: ArchiveType.movie,
              id: movieCatalogId,
              name: tr("What's New")),
          ArchiveCatalog(
              type: ArchiveType.series,
              id: showCatalogId,
              name: tr("What's New")),
        ],
      );

  static bool isSource(ArchiveSource s) => s.manifestUrl == url;

  static bool get available => TrackerApi.isConfigured(TrackerKind.trakt);

  static const days = 30;

  static const maxTitles = 40;

  static const checkTitles = 60;

  static const theatresBefore = Duration(days: 180);

  static const _parallel = 6;

  final _memo = <ArchiveType, ({String day, List<ArchiveMeta> items})>{};

  static final _notes = <String, HubReleaseNote>{};

  static HubReleaseNote? noteOf(String id) => _notes[id];

  Future<List<ArchiveMeta>> fetch(ArchiveType type,
      {DateTime? now, String? tmdbKey, String? country}) async {
    final today = now ?? DateTime.now();
    final key = tmdbKey?.trim() ?? '';
    final useTmdb = type == ArchiveType.movie && key.isNotEmpty;
    final day = '${_date(today)}|${useTmdb ? 'tmdb' : 'trakt'}';
    if (_memo[type] case final memo? when memo.day == day) return memo.items;
    final region =
        (country ?? PlatformDispatcher.instance.locale.countryCode ?? 'US')
            .toUpperCase();
    List<ArchiveMeta>? items;
    if (useTmdb) {
      try {
        items = await _tmdbFilms(key, today, region);
        if (items.isEmpty) items = null;
      } catch (e) {
        debugPrint('HubDigital: TMDB unavailable ($e), Trakt instead');
      }
    }
    items ??= type == ArchiveType.movie
        ? await _traktFilms(today, region)
        : await _traktShows(today);
    _memo[type] = (day: day, items: items);
    return items;
  }

  Future<Object?> _trakt(String path) async {
    final response =
        await _client.get(Uri.parse('https://api.trakt.tv/$path'), headers: {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': kTraktClientId,
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('Trakt $path: HTTP ${response.statusCode}');
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<List<ArchiveMeta>> _traktShows(DateTime today) async {
    final start = _date(today.subtract(const Duration(days: days)));
    final decoded = await _trakt(
        'calendars/all/shows/premieres/$start/${days + 1}?extended=full');
    final entries = decoded is List ? decoded : const <Object?>[];
    final items = pickShows(entries);
    debugPrint('HubDigital: series calendar=${entries.length} '
        'titles=${items.length}');
    return items;
  }

  Future<List<ArchiveMeta>> _traktFilms(DateTime today, String region) async {
    final start = _date(today.subtract(const Duration(days: days)));
    final window = '$start/${days + 1}?extended=full';
    final streaming = await _trakt('calendars/all/streaming/$window');
    Object? dvd;
    try {
      dvd = await _trakt('calendars/all/dvd/$window');
    } catch (_) {

    }
    final entries = <Object?>[
      if (streaming is List) ...streaming,
      if (dvd is List) ...dvd,
    ];
    final candidates = candidatesOf(entries, today);
    var failed = 0;
    final firsts = <String, String?>{};
    await _each(candidates, (c) async {
      try {
        final releases = await _trakt('movies/${c.traktId}/releases');
        firsts[c.meta.id] =
            firstDigital(releases is List ? releases : const [], region);
      } catch (_) {
        failed++;
      }
    });
    if (candidates.isNotEmpty && failed == candidates.length) {

      debugPrint('HubDigital: movie release dates unavailable, calendar dates');
      return pick(entries, today);
    }
    final items = [
      for (final c in candidates)
        if (firsts[c.meta.id] case final date?)
          (
            date,
            c.votes.toDouble(),
            metaOf(c.movie, ArchiveType.movie, released: date)!
          ),
    ];
    final picked = bestKnownFirst(items, today);
    debugPrint('HubDigital: movie trakt calendar=${entries.length} '
        'checked=${candidates.length} failed=$failed new=${picked.length} '
        '(first digital, $region)');
    return picked;
  }

  static const minTmdbVotes = 20;

  Future<List<ArchiveMeta>> _tmdbFilms(
      String key, DateTime today, String region) async {
    final start = _date(today.subtract(const Duration(days: days)));
    final found = <Map<String, dynamic>>[];
    for (var page = 1; page <= 3 && found.length < checkTitles; page++) {
      final response = await _client
          .get(Uri.https('api.themoviedb.org', '/3/discover/movie', {
            'api_key': key,
            'region': region,
            'with_release_type': '4',
            'release_date.gte': start,
            'release_date.lte': _date(today),
            'sort_by': 'popularity.desc',

            'vote_count.gte': '$minTmdbVotes',
            'include_adult': 'false',
            'language': L10n.code,
            'page': '$page',
          }))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('TMDB discover: HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final results = decoded is Map ? decoded['results'] : null;
      for (final r in results is List ? results : const []) {
        if (r is Map && r['id'] is num) found.add(Map.from(r));
      }
      final pages = decoded is Map ? (decoded['total_pages'] as num?) : null;
      if (pages != null && page >= pages) break;
    }
    final items = <(String, double, ArchiveMeta)>[];
    await _each(found.take(checkTitles).toList(), (r) async {
      try {
        final response = await _client
            .get(Uri.https('api.themoviedb.org', '/3/movie/${r['id']}', {
              'api_key': key,
              'language': L10n.code,
              'append_to_response': 'release_dates,external_ids',
            }))
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) return;
        final d = jsonDecode(utf8.decode(response.bodyBytes));
        if (d is! Map) return;
        final dates = d['release_dates'] is Map
            ? (d['release_dates'] as Map)['results']
            : null;
        final first =
            firstTmdbDigital(dates is List ? dates : const [], region);
        if (first == null) return;
        final meta = tmdbMetaOf(Map<String, dynamic>.from(d), first);
        if (meta == null) return;

        items.add((first, ((d['popularity'] as num?) ?? 0).toDouble(), meta));
      } catch (_) {

      }
    });
    final picked = bestKnownFirst(items, today);
    debugPrint('HubDigital: movie tmdb found=${found.length} '
        'new=${picked.length} (first digital, $region)');
    return picked;
  }

  static Future<void> _each<T>(
      List<T> list, Future<void> Function(T item) run) async {
    var next = 0;
    Future<void> worker() async {
      while (next < list.length) {
        await run(list[next++]);
      }
    }

    await Future.wait([
      for (var i = 0; i < _parallel && i < list.length; i++) worker(),
    ]);
  }

  @visibleForTesting
  static List<
      ({
        Map<String, dynamic> movie,
        ArchiveMeta meta,
        int votes,
        String traktId
      })> candidatesOf(List<Object?> entries, DateTime today) {
    final seen = <String>{};
    final oldest = _date(
        today.subtract(const Duration(days: days)).subtract(theatresBefore));
    final out = <({
      Map<String, dynamic> movie,
      ArchiveMeta meta,
      int votes,
      String traktId
    })>[];
    for (final e in entries) {
      if (e is! Map || e['movie'] is! Map) continue;
      final movie = Map<String, dynamic>.from(e['movie'] as Map);
      final year = (movie['year'] as num?)?.toInt();
      if (year == null || year < today.year - 1) continue;
      final theatres = '${movie['released'] ?? ''}';
      if (theatres.length >= 10 &&
          theatres.substring(0, 10).compareTo(oldest) < 0) {
        continue;
      }
      final ids = movie['ids'];
      final trakt = ids is Map ? ids['trakt'] ?? ids['slug'] : null;
      final meta = metaOf(movie, ArchiveType.movie);
      if (trakt == null || meta == null || !seen.add(meta.id)) continue;
      out.add((
        movie: movie,
        meta: meta,
        votes: (movie['votes'] as num?)?.toInt() ?? 0,
        traktId: '$trakt',
      ));
    }
    out.sort((a, b) => b.votes.compareTo(a.votes));
    return out.take(checkTitles).toList();
  }

  @visibleForTesting
  static String? firstDigital(List<Object?> releases, String country) {
    String? earliest(bool Function(String c) where) {
      String? best;
      for (final r in releases) {
        if (r is! Map || r['release_type'] != 'digital') continue;
        final c = '${r['country'] ?? ''}'.toLowerCase();
        final date = '${r['release_date'] ?? ''}';
        if (date.length < 10 || !where(c)) continue;
        final day = date.substring(0, 10);
        if (best == null || day.compareTo(best) < 0) best = day;
      }
      return best;
    }

    final mine = country.toLowerCase();
    return earliest((c) => c == mine) ??
        earliest((c) => c == 'us') ??
        earliest((_) => true);
  }

  @visibleForTesting
  static String? firstTmdbDigital(List<Object?> results, String country) {
    String? earliest(bool Function(String c) where) {
      String? best;
      for (final r in results) {
        if (r is! Map || !where('${r['iso_3166_1'] ?? ''}'.toUpperCase())) {
          continue;
        }
        final dates = r['release_dates'];
        for (final d in dates is List ? dates : const []) {
          if (d is! Map || d['type'] != 4) continue;
          final date = '${d['release_date'] ?? ''}';
          if (date.length < 10) continue;
          final day = date.substring(0, 10);
          if (best == null || day.compareTo(best) < 0) best = day;
        }
      }
      return best;
    }

    final mine = country.toUpperCase();
    return earliest((c) => c == mine) ??
        earliest((c) => c == 'US') ??
        earliest((_) => true);
  }

  @visibleForTesting
  static List<ArchiveMeta> bestKnownFirst(
      List<(String, double, ArchiveMeta)> items, DateTime today) {
    final start = _date(today.subtract(const Duration(days: days)));
    final end = _date(today);
    final kept = [
      for (final it in items)
        if (it.$1.compareTo(start) >= 0 && it.$1.compareTo(end) <= 0) it,
    ]..sort((a, b) {
        final byScore = b.$2.compareTo(a.$2);
        return byScore != 0 ? byScore : b.$1.compareTo(a.$1);
      });
    return [
      for (final (date, _, meta) in kept.take(maxTitles))
        () {
          _notes[meta.id] = HubReleaseNote(date: date);
          return meta;
        }(),
    ];
  }

  @visibleForTesting
  static ArchiveMeta? tmdbMetaOf(Map<String, dynamic> d, String digital) {
    final ids = d['external_ids'];
    final imdb = (ids is Map ? ids['imdb_id'] : d['imdb_id'])?.toString();
    final name = (d['title'] ?? d['original_title'])?.toString().trim();
    if (imdb == null || !RegExp(r'^tt\d+$').hasMatch(imdb)) return null;
    if (name == null || name.isEmpty) return null;
    final genres = d['genres'];
    final runtime = d['runtime'];
    final release = '${d['release_date'] ?? ''}';
    return ArchiveMeta(
      id: imdb,
      imdbId: imdb,
      type: ArchiveType.movie,
      name: name,
      posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
      backgroundUrl: 'https://images.metahub.space/background/medium/$imdb/img',
      logoUrl: 'https://images.metahub.space/logo/medium/$imdb/img',
      year: release.length >= 4 ? release.substring(0, 4) : null,
      description: d['overview'] is String && '${d['overview']}'.isNotEmpty
          ? d['overview'] as String
          : null,
      genres: [
        for (final g in genres is List ? genres : const [])
          if (g is Map && g['name'] is String) g['name'] as String,
      ],
      runtime: runtime is num && runtime > 0 ? '$runtime min' : null,
      released: digital,
      popularity: (d['popularity'] as num?)?.toDouble(),
    );
  }

  @visibleForTesting
  static List<ArchiveMeta> pick(List<Object?> entries, DateTime today) {
    final seen = <String>{};
    final films = <(int, ArchiveMeta)>[];
    for (final e in entries) {
      if (e is! Map || e['movie'] is! Map) continue;
      final movie = Map<String, dynamic>.from(e['movie'] as Map);
      final year = (movie['year'] as num?)?.toInt();
      if (year == null || year < today.year - 1) continue;
      final digital = '${e['released'] ?? ''}';
      final meta = metaOf(movie, ArchiveType.movie, released: digital);
      if (meta == null || !seen.add(meta.id)) continue;
      _notes[meta.id] = HubReleaseNote(date: meta.released);
      films.add(((movie['votes'] as num?)?.toInt() ?? 0, meta));
    }
    films.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, m) in films.take(maxTitles)) m];
  }

  @visibleForTesting
  static List<ArchiveMeta> pickShows(List<Object?> entries) {
    final seen = <String>{};
    final shows = <(int, ArchiveMeta)>[];
    for (final e in entries) {
      if (e is! Map || e['show'] is! Map) continue;
      final show = Map<String, dynamic>.from(e['show'] as Map);
      final aired = '${e['first_aired'] ?? ''}';
      final meta = metaOf(show, ArchiveType.series, released: aired);
      if (meta == null || !seen.add(meta.id)) continue;
      final episode = e['episode'];
      _notes[meta.id] = HubReleaseNote(
        date: meta.released,
        season: episode is Map ? (episode['season'] as num?)?.toInt() : null,
        network: show['network'] is String && '${show['network']}'.isNotEmpty
            ? show['network'] as String
            : null,
      );
      shows.add(((show['votes'] as num?)?.toInt() ?? 0, meta));
    }
    shows.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, m) in shows.take(maxTitles)) m];
  }

  @visibleForTesting
  static ArchiveMeta? metaOf(Map<String, dynamic> item, ArchiveType type,
      {String? released}) {
    final ids = item['ids'];
    final imdb = ids is Map ? ids['imdb']?.toString() : null;
    final name = item['title']?.toString().trim();
    if (imdb == null || !RegExp(r'^tt\d+$').hasMatch(imdb)) return null;
    if (name == null || name.isEmpty) return null;
    final genres = item['genres'];
    final runtime = item['runtime'];
    return ArchiveMeta(
      id: imdb,
      imdbId: imdb,
      type: type,
      name: name,

      posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
      backgroundUrl: 'https://images.metahub.space/background/medium/$imdb/img',
      logoUrl: 'https://images.metahub.space/logo/medium/$imdb/img',
      year: item['year']?.toString(),
      description: item['overview'] is String ? item['overview'] : null,
      genres: [
        for (final g in genres is List ? genres : const [])
          if (g is String && g.isNotEmpty) genreName(g),
      ],
      runtime: runtime is num && runtime > 0 ? '$runtime min' : null,
      released: released != null && released.length >= 10
          ? released.substring(0, 10)
          : null,
      popularity: (item['votes'] as num?)?.toDouble(),
    );
  }

  static String genreName(String slug) => slug
      .split('-')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
