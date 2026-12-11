import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/archive_models.dart';

const String kTraktClientId = 'tlQvMtQLHSWR4BkAIq5GW-1Wlt3vNR-y3-1EObmeXNo';
const String kSimklClientId =
    '3a52e9ae19612f2c38d983b9a46538e09dfd767842eb4e112ea4333e799df56f';

const String kTraktRedirectUri = 'https://vespertv.app/trakt';

class TrackerAuthException implements Exception {
  TrackerAuthException(this.reason);
  final String reason;
  @override
  String toString() => 'TrackerAuthException: $reason';
}

class TrackerDeviceCode {
  const TrackerDeviceCode({
    required this.kind,
    required this.userCode,
    required this.verificationUrl,
    required this.deviceCode,
    required this.expiresIn,
    required this.interval,
    this.qrUrl,
  });

  final TrackerKind kind;
  final String userCode;
  final String verificationUrl;
  final String deviceCode;
  final Duration expiresIn;
  final Duration interval;

  final String? qrUrl;
}

class TrackedItem {
  const TrackedItem.movie(this.imdb, {this.tmdb})
      : season = null,
        episode = null;
  const TrackedItem.episode(this.imdb,
      {this.tmdb, required int this.season, required int this.episode});

  final String? imdb;

  final String? tmdb;
  final int? season;
  final int? episode;

  bool get isEpisode => season != null;
  bool get hasIds => imdb != null || tmdb != null;

  Map<String, dynamic> get ids => {
        if (imdb != null) 'imdb': imdb,
        if (tmdb != null) 'tmdb': int.tryParse(tmdb!) ?? tmdb,
      };

  Map<String, dynamic> toBody() => isEpisode
      ? {
          'show': {'ids': ids},
          'episode': {'season': season, 'number': episode},
        }
      : {
          'movie': {'ids': ids}
        };

  Map<String, dynamic> toHistoryBody() => isEpisode
      ? {
          'shows': [
            {
              'ids': ids,
              'seasons': [
                {
                  'number': season,
                  'episodes': [
                    {'number': episode}
                  ],
                }
              ],
            }
          ]
        }
      : {
          'movies': [
            {'ids': ids}
          ]
        };
}

class PausedItem {
  const PausedItem({
    required this.type,
    required this.title,
    required this.progress,
    required this.pausedAt,
    this.imdb,
    this.tmdb,
    this.trakt,
    this.year,
    this.season,
    this.episode,
  });

  final ArchiveType type;
  final String title;

  final double progress;
  final DateTime pausedAt;
  final String? imdb;
  final String? tmdb;
  final String? trakt;
  final String? year;
  final int? season;
  final int? episode;
}

class UpNextShow {
  const UpNextShow({
    required this.title,
    this.imdb,
    this.trakt,
    this.year,
    this.lastWatched,
    this.season,
    this.episode,
  });

  final String title;
  final String? imdb;
  final String? trakt;
  final String? year;
  final DateTime? lastWatched;
  final int? season;
  final int? episode;
}

class TrackerHistory {
  TrackerHistory({
    Map<String, Set<String>>? episodes,
    Set<String>? movies,
    List<PausedItem>? paused,
  })  : episodes = episodes ?? {},
        movies = movies ?? {},
        paused = paused ?? [];

  final Map<String, Set<String>> episodes;
  final Set<String> movies;
  final List<PausedItem> paused;

  static List<String> keys({String? imdb, String? tmdb}) => [
        if (imdb != null && imdb.isNotEmpty) 'imdb:$imdb',
        if (tmdb != null && tmdb.isNotEmpty && tmdb != '0') 'tmdb:$tmdb',
      ];

  static List<String> _keysOf(Object? ids) => ids is Map
      ? keys(imdb: ids['imdb']?.toString(), tmdb: ids['tmdb']?.toString())
      : const [];

  void merge(TrackerHistory other) {
    other.episodes
        .forEach((k, v) => episodes.putIfAbsent(k, () => <String>{}).addAll(v));
    movies.addAll(other.movies);
    paused.addAll(other.paused);
    paused.sort((a, b) => b.pausedAt.compareTo(a.pausedAt));
    final seen = <String>{};
    paused.retainWhere((p) => seen.add(
        '${p.type.wire}|${p.imdb ?? p.tmdb ?? p.title}|${p.season}:${p.episode}'));
  }

  bool episodeWatched(List<String> showKeys, int season, int episode) =>
      showKeys.any((k) => episodes[k]?.contains('$season:$episode') ?? false);

  bool movieWatched(List<String> keys) => keys.any(movies.contains);

  PausedItem? pausedEpisode(List<String> showKeys, int season, int episode) =>
      paused
          .where((p) =>
              p.type == ArchiveType.series &&
              p.season == season &&
              p.episode == episode &&
              keys(imdb: p.imdb, tmdb: p.tmdb).any(showKeys.contains))
          .firstOrNull;

  PausedItem? pausedMovie(List<String> movieKeys) => paused
      .where((p) =>
          p.type == ArchiveType.movie &&
          keys(imdb: p.imdb, tmdb: p.tmdb).any(movieKeys.contains))
      .firstOrNull;
}

class TrackerApi {
  TrackerApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 20);
  static const _trakt = 'https://api.trakt.tv';
  static const _simkl = 'https://api.simkl.com';
  static const _pageSize = 100;

  static String clientId(TrackerKind k) =>
      k == TrackerKind.trakt ? kTraktClientId : kSimklClientId;

  static bool isConfigured(TrackerKind k) => clientId(k).isNotEmpty;

  Map<String, String> _headers(TrackerKind k, [String? token]) => {
        'Content-Type': 'application/json',
        if (k == TrackerKind.trakt) ...{
          'trakt-api-version': '2',
          'trakt-api-key': kTraktClientId,
        } else ...{
          'simkl-api-key': kSimklClientId,
          'app-name': 'vespertv',
          'app-version': '1',
          'User-Agent': 'AfterglowTV',
        },
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Object? _decode(http.Response r) {
    if (r.body.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  Future<TrackerDeviceCode> startSignIn(TrackerKind k) async {
    final http.Response r;
    if (k == TrackerKind.trakt) {
      r = await _client
          .post(Uri.parse('$_trakt/oauth/device/code'),
              headers: _headers(k),
              body: jsonEncode({'client_id': kTraktClientId}))
          .timeout(_timeout);
    } else {

      r = await _client
          .post(Uri.parse('$_simkl/oauth2/device'),
              headers: _headers(k),
              body: jsonEncode({
                'client_id': kSimklClientId,
                'scope': 'media:read media:write',
              }))
          .timeout(_timeout);
    }
    final j = _decode(r);
    if (r.statusCode != 200 || j is! Map || j['user_code'] == null) {
      throw TrackerAuthException('start ${r.statusCode}');
    }
    final page = j['verification_url'] ?? j['verification_uri'];
    return TrackerDeviceCode(
      kind: k,
      userCode: '${j['user_code']}',
      verificationUrl:
          '${page ?? (k == TrackerKind.trakt ? 'https://auth.trakt.tv/activate' : 'https://simkl.com/pin')}',

      qrUrl: j['verification_uri_complete']?.toString(),
      deviceCode: '${j['device_code']}',
      expiresIn: Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 600),
      interval: Duration(seconds: (j['interval'] as num?)?.toInt() ?? 5),
    );
  }

  Future<TrackerLogin?> pollSignIn(TrackerDeviceCode code) async {
    final trakt = code.kind == TrackerKind.trakt;
    final r = await _client
        .post(
            Uri.parse(
                trakt ? '$_trakt/oauth/device/token' : '$_simkl/oauth2/token'),
            headers: _headers(code.kind),
            body: jsonEncode(trakt
                ? {'code': code.deviceCode, 'client_id': kTraktClientId}
                : {
                    'grant_type':
                        'urn:ietf:params:oauth:grant-type:device_code',
                    'device_code': code.deviceCode,
                    'client_id': kSimklClientId,
                  }))
        .timeout(_timeout);
    final j = _decode(r);
    if (r.statusCode == 200 && j is Map && j['access_token'] != null) {
      return _withUser(_login(code.kind, Map<String, dynamic>.from(j)));
    }

    if (trakt && (r.statusCode == 400 || r.statusCode == 429)) return null;
    final error = j is Map ? j['error']?.toString() : null;
    if (!trakt && (error == 'authorization_pending' || error == 'slow_down')) {
      return null;
    }
    throw TrackerAuthException('${code.kind.name} ${r.statusCode} $error');
  }

  TrackerLogin _login(TrackerKind kind, Map<String, dynamic> j) {
    final created = (j['created_at'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final expiresIn = (j['expires_in'] as num?)?.toInt() ??
        (kind == TrackerKind.trakt ? 86400 : 604800);
    return TrackerLogin(
      kind: kind,
      accessToken: '${j['access_token']}',
      refreshToken: j['refresh_token']?.toString(),
      expiresAtMs: (created + expiresIn) * 1000,
    );
  }

  Future<TrackerLogin> _withUser(TrackerLogin login) async {
    try {
      final base = login.kind == TrackerKind.trakt ? _trakt : _simkl;
      final r = await _client
          .get(Uri.parse('$base/users/settings'),
              headers: _headers(login.kind, login.accessToken))
          .timeout(_timeout);
      final j = _decode(r);
      final user = j is Map ? j['user'] : null;
      final name =
          user is Map ? (user['username'] ?? user['name'])?.toString() : null;
      if (name == null || name.isEmpty) return login;
      return TrackerLogin(
        kind: login.kind,
        accessToken: login.accessToken,
        refreshToken: login.refreshToken,
        expiresAtMs: login.expiresAtMs,
        userName: name,
      );
    } catch (_) {
      return login;
    }
  }

  Future<TrackerLogin> refresh(TrackerLogin login) async {
    if (login.refreshToken == null) return login;
    final trakt = login.kind == TrackerKind.trakt;
    final r = await _client
        .post(Uri.parse(trakt ? '$_trakt/oauth/token' : '$_simkl/oauth2/token'),
            headers: _headers(login.kind),
            body: jsonEncode({
              'refresh_token': login.refreshToken,
              'client_id': trakt ? kTraktClientId : kSimklClientId,
              'grant_type': 'refresh_token',
              if (trakt) 'redirect_uri': kTraktRedirectUri,
            }))
        .timeout(_timeout);
    final j = _decode(r);
    if (r.statusCode != 200 || j is! Map || j['access_token'] == null) {
      throw TrackerAuthException('refresh ${r.statusCode}');
    }
    final fresh = _login(login.kind, Map<String, dynamic>.from(j));
    return TrackerLogin(
      kind: fresh.kind,
      accessToken: fresh.accessToken,

      refreshToken: fresh.refreshToken ?? login.refreshToken,
      expiresAtMs: fresh.expiresAtMs,
      userName: login.userName,
    );
  }

  static List<ArchiveCatalog> catalogsFor(TrackerKind k) => switch (k) {
        TrackerKind.trakt => const [
            ArchiveCatalog(
                type: ArchiveType.movie,
                id: 'trakt.playback',
                name: 'Continue watching on Trakt'),
            ArchiveCatalog(
                type: ArchiveType.series,
                id: 'trakt.playback',
                name: 'Continue watching on Trakt'),
            ArchiveCatalog(
                type: ArchiveType.movie,
                id: 'trakt.watchlist',
                name: 'Trakt watchlist'),
            ArchiveCatalog(
                type: ArchiveType.series,
                id: 'trakt.watchlist',
                name: 'Trakt watchlist'),
            ArchiveCatalog(
                type: ArchiveType.movie,
                id: 'trakt.trending',
                name: 'Trending on Trakt'),
            ArchiveCatalog(
                type: ArchiveType.series,
                id: 'trakt.trending',
                name: 'Trending on Trakt'),
          ],
        TrackerKind.simkl => const [
            ArchiveCatalog(
                type: ArchiveType.movie,
                id: 'simkl.playback',
                name: 'Continue watching on Simkl'),
            ArchiveCatalog(
                type: ArchiveType.series,
                id: 'simkl.playback',
                name: 'Continue watching on Simkl'),
            ArchiveCatalog(
                type: ArchiveType.series,
                id: 'simkl.watching',
                name: 'Watching on Simkl'),
            ArchiveCatalog(
                type: ArchiveType.movie,
                id: 'simkl.plantowatch',
                name: 'Simkl plan to watch'),
            ArchiveCatalog(
                type: ArchiveType.series,
                id: 'simkl.plantowatch',
                name: 'Simkl plan to watch'),
          ],
      };

  Future<List<ArchiveMeta>> fetchCatalog(
      TrackerLogin login, ArchiveCatalog catalog,
      {int skip = 0}) async {
    final movies = catalog.type == ArchiveType.movie;
    if (catalog.id.endsWith('.playback')) {

      if (skip > 0) return const [];
      final paused = await fetchPaused(login);

      if (login.kind == TrackerKind.trakt &&
          catalog.type == ArchiveType.series) {
        return _traktContinueShows(login, paused);
      }
      final seen = <String>{};
      return [
        for (final p in paused)
          if (p.type == catalog.type && p.imdb != null && seen.add(p.imdb!))
            ArchiveMeta(
              id: p.imdb!,
              type: p.type,
              name: p.title,
              year: p.year,
              posterUrl:
                  'https://images.metahub.space/poster/medium/${p.imdb}/img',
              backgroundUrl:
                  'https://images.metahub.space/background/medium/${p.imdb}/img',
            ),
      ];
    }
    final Uri uri;
    if (login.kind == TrackerKind.trakt) {
      final page = '${skip ~/ _pageSize + 1}';
      final path = switch (catalog.id) {
        'trakt.trending' => movies ? '/movies/trending' : '/shows/trending',
        _ => movies ? '/sync/watchlist/movies' : '/sync/watchlist/shows',
      };
      uri = Uri.parse('$_trakt$path')
          .replace(queryParameters: {'page': page, 'limit': '$_pageSize'});
    } else {
      if (skip > 0) return const [];
      final status =
          catalog.id == 'simkl.watching' ? 'watching' : 'plantowatch';
      uri = Uri.parse(
          '$_simkl/sync/all-items/${movies ? 'movies' : 'shows'}/$status');
    }
    final r = await _client
        .get(uri, headers: _headers(login.kind, login.accessToken))
        .timeout(_timeout);
    if (r.statusCode == 401) throw TrackerAuthException('401');
    if (r.statusCode != 200) return const [];
    final j = _decode(r);

    final items = j is List
        ? j
        : j is Map
            ? (j[movies ? 'movies' : 'shows'] as List? ?? const [])
            : const [];
    final key = movies ? 'movie' : 'show';
    return [
      for (final it in items)
        if (it is Map && it[key] is Map)
          if (metaFor(Map<String, dynamic>.from(it[key] as Map),
                  movies ? ArchiveType.movie : ArchiveType.series)
              case final m?)
            m,
    ];
  }

  static const _upNextPages = 10;

  Future<List<UpNextShow>> fetchUpNext(TrackerLogin login) async {
    final out = <UpNextShow>[];
    final starts = <String>{};
    for (var page = 1; page <= _upNextPages; page++) {
      final body = await _getJson(login, '$_trakt/sync/progress/up_next_nitro',
          {'intent': 'continue', 'page': '$page', 'limit': '100'});
      if (body is! List || body.isEmpty) break;
      if (!starts.add(jsonEncode(body.first))) break;
      for (final it in body) {
        if (it is! Map || it['show'] is! Map) continue;
        final show = Map<String, dynamic>.from(it['show'] as Map);
        final ids = show['ids'];
        final title = show['title']?.toString().trim();
        if (ids is! Map || title == null || title.isEmpty) continue;
        final progress = it['progress'];
        final next = progress is Map ? progress['next_episode'] : null;
        int? n(Object? v) => v is num ? v.toInt() : int.tryParse('$v');
        out.add(UpNextShow(
          title: title,
          imdb: ids['imdb']?.toString(),
          trakt: ids['trakt']?.toString(),
          year: show['year']?.toString(),
          lastWatched: progress is Map
              ? DateTime.tryParse('${progress['last_watched_at']}')
              : null,
          season: next is Map ? n(next['season']) : null,
          episode: next is Map ? n(next['number']) : null,
        ));
      }
      if (body.length < 100) break;
    }
    return out;
  }

  Future<Set<String>> _traktHiddenShows(TrackerLogin login) async {
    final out = <String>{};
    for (final path in ['progress_watched', 'dropped']) {
      try {
        final rows = await _traktPages(
            login, '$_trakt/users/hidden/$path', {'type': 'show'});
        for (final r in rows) {
          if (r is! Map || r['season'] != null) continue;
          final ids = r['show'] is Map ? (r['show'] as Map)['ids'] : null;
          if (ids is Map) {
            if (ids['trakt'] != null) out.add('trakt:${ids['trakt']}');
            if (ids['imdb'] != null) out.add('imdb:${ids['imdb']}');
          }
        }
      } catch (e) {
        debugPrint('TraktContinue: hidden $path unavailable: $e');
      }
    }
    return out;
  }

  Future<List<ArchiveMeta>> _traktContinueShows(
      TrackerLogin login, List<PausedItem> paused) async {
    List<UpNextShow>? upNext;
    try {
      upNext = await fetchUpNext(login);
    } catch (e) {
      if (e is TrackerAuthException && e.reason == '401') rethrow;
      debugPrint('TraktContinue: up next unavailable ($e): paused episodes '
          'only');
    }
    final inUpNext = {for (final u in upNext ?? const <UpNextShow>[]) u.imdb};
    final pausedOnly = paused
        .where(
            (p) => p.type == ArchiveType.series && !inUpNext.contains(p.imdb))
        .toList();
    final hidden = upNext != null && pausedOnly.isNotEmpty
        ? await _traktHiddenShows(login)
        : const <String>{};
    final shows = continueShows(paused, upNext, hidden: hidden);
    debugPrint('TraktContinue: up next ${upNext?.length ?? 'failed'}, '
        'paused episodes ${paused.where((p) => p.type == ArchiveType.series).length} '
        '(${pausedOnly.length} of shows not in up next, ${hidden.length} '
        'hidden ids) -> ${shows.length} shows');
    return shows;
  }

  @visibleForTesting
  static List<ArchiveMeta> continueShows(
      List<PausedItem> paused, List<UpNextShow>? upNext,
      {Set<String> hidden = const {}}) {
    final latest = <String, (DateTime, ArchiveMeta)>{};
    void add(String? imdb, String title, String? year, DateTime at) {
      if (imdb == null || !imdb.startsWith('tt')) return;
      final had = latest[imdb];
      if (had != null && !at.isAfter(had.$1)) return;
      latest[imdb] =
          (at, had?.$2 ?? _posterMeta(imdb, ArchiveType.series, title, year));
    }

    for (final u in upNext ?? const <UpNextShow>[]) {
      add(u.imdb, u.title, u.year, u.lastWatched ?? DateTime(2000));
    }
    final upNextIds = {for (final u in upNext ?? const <UpNextShow>[]) u.imdb};
    for (final p in paused) {
      if (p.type != ArchiveType.series) continue;
      if (!upNextIds.contains(p.imdb) &&
          (hidden.contains('imdb:${p.imdb}') ||
              (p.trakt != null && hidden.contains('trakt:${p.trakt}')))) {
        continue;
      }
      add(p.imdb, p.title, p.year, p.pausedAt);
    }
    final sorted = latest.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final e in sorted) e.$2];
  }

  static ArchiveMeta _posterMeta(
          String imdb, ArchiveType type, String title, String? year) =>
      ArchiveMeta(
        id: imdb,
        type: type,
        name: title,
        year: year,
        posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
        backgroundUrl:
            'https://images.metahub.space/background/medium/$imdb/img',
      );

  static ArchiveMeta? metaFor(Map<String, dynamic> j, ArchiveType type) {
    final ids = j['ids'];
    final imdb = ids is Map ? ids['imdb']?.toString() : null;
    final title = j['title']?.toString().trim();
    if (imdb == null || !imdb.startsWith('tt') || title == null) return null;
    return ArchiveMeta(
      id: imdb,
      type: type,
      name: title,
      year: j['year']?.toString(),
      posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
      backgroundUrl: 'https://images.metahub.space/background/medium/$imdb/img',
    );
  }

  Future<Object?> _getJson(TrackerLogin login, String url,
          [Map<String, String>? query]) async =>
      _decode(await _get(login, url, query));

  Future<http.Response> _get(TrackerLogin login, String url,
      [Map<String, String>? query]) async {
    var uri = Uri.parse(url);
    if (login.kind == TrackerKind.simkl) {
      query = {
        ...?query,
        'client_id': kSimklClientId,
        'app-name': 'vespertv',
        'app-version': '1',
      };
    }
    if (query != null) uri = uri.replace(queryParameters: query);
    final r = await _client
        .get(uri, headers: _headers(login.kind, login.accessToken))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode == 401) throw TrackerAuthException('401');
    if (r.statusCode != 200) {
      throw TrackerAuthException('history ${r.statusCode}');
    }
    return r;
  }

  static const _maxPages = 250;

  Future<List<Object?>> _traktPages(TrackerLogin login, String url,
      [Map<String, String>? query]) async {
    final out = <Object?>[];
    final starts = <String>{};
    for (var page = 1; page <= _maxPages; page++) {
      final r =
          await _get(login, url, {...?query, 'page': '$page', 'limit': '250'});
      final body = _decode(r);
      if (body is! List || body.isEmpty) break;
      if (!starts.add(jsonEncode(body.first))) break;
      out.addAll(body);
      final pages = int.tryParse(r.headers['x-pagination-page-count'] ?? '');
      if (pages != null && page >= pages) break;
    }
    return out;
  }

  Future<TrackerHistory> fetchHistory(TrackerLogin login) async {
    final h = TrackerHistory();
    void addShow(Object? show, Object? seasons) {
      final keys = TrackerHistory._keysOf(show is Map ? show['ids'] : null);
      if (keys.isEmpty || seasons is! List) return;
      final eps = <String>{
        for (final s in seasons)
          if (s is Map)
            for (final e in (s['episodes'] as List? ?? const []))
              if (e is Map) '${s['number']}:${e['number']}',
      };
      for (final k in keys) {
        h.episodes.putIfAbsent(k, () => <String>{}).addAll(eps);
      }
    }

    void addMovie(Object? movie) => h.movies
        .addAll(TrackerHistory._keysOf(movie is Map ? movie['ids'] : null));

    if (login.kind == TrackerKind.trakt) {

      final shows = await _traktPages(
          login, '$_trakt/sync/watched/shows', {'extended': 'progress'});
      for (final s in shows) {
        if (s is Map) addShow(s['show'], s['seasons']);
      }
      final movies = await _traktPages(login, '$_trakt/sync/watched/movies');
      for (final m in movies) {
        if (m is Map) addMovie(m['movie']);
      }
    } else {
      final shows = await _getJson(login, '$_simkl/sync/all-items/shows/all',
          {'extended': 'full', 'include_all_episodes': 'yes'});
      for (final s
          in (shows is Map ? shows['shows'] as List? ?? const [] : const [])) {
        if (s is Map) addShow(s['show'], s['seasons']);
      }
      final movies =
          await _getJson(login, '$_simkl/sync/all-items/movies/completed');
      for (final m in (movies is Map
          ? movies['movies'] as List? ?? const []
          : const [])) {
        if (m is Map) addMovie(m['movie']);
      }
    }
    h.paused.addAll(await fetchPaused(login));
    h.paused.sort((a, b) => b.pausedAt.compareTo(a.pausedAt));
    return h;
  }

  Future<List<PausedItem>> fetchPaused(TrackerLogin login) async {
    final out = <PausedItem>[];
    final playback = login.kind == TrackerKind.trakt
        ? await _traktPages(login, '$_trakt/sync/playback')
        : await _getJson(login, '$_simkl/sync/playback');
    for (final p in (playback is List ? playback : const [])) {
      if (p is! Map) continue;
      final episode = p['episode'];
      final isEpisode = episode is Map;
      final owner = (isEpisode ? p['show'] : p['movie']);
      if (owner is! Map) continue;
      final ids = owner['ids'];
      final progress = (p['progress'] as num?)?.toDouble();
      final title = owner['title']?.toString();
      if (progress == null || title == null || ids is! Map) continue;
      int? n(Object? v) => v is num ? v.toInt() : int.tryParse('$v');
      out.add(PausedItem(
        type: isEpisode ? ArchiveType.series : ArchiveType.movie,
        title: title,
        progress: progress,
        pausedAt: DateTime.tryParse('${p['paused_at']}') ?? DateTime(2000),
        imdb: ids['imdb']?.toString(),
        tmdb: ids['tmdb']?.toString(),
        trakt: ids['trakt']?.toString(),
        year: owner['year']?.toString(),
        season: isEpisode ? n(episode['season']) : null,

        episode: isEpisode ? n(episode['number'] ?? episode['episode']) : null,
      ));
    }
    out.sort((a, b) => b.pausedAt.compareTo(a.pausedAt));
    if (login.kind == TrackerKind.trakt) {
      final movies = out.where((p) => p.type == ArchiveType.movie);

      debugPrint('TraktPaused: movies ${movies.length} '
          '(${movies.where((p) => p.imdb == null).length} without IMDb), '
          'episodes ${out.length - movies.length} '
          '(${playback is List ? playback.length : 0} items read)');
    }
    return out;
  }

  Future<bool> setWatched(TrackerLogin login, TrackedItem item,
      {required bool watched}) async {
    final base = login.kind == TrackerKind.trakt ? _trakt : _simkl;
    try {
      final r = await _client
          .post(Uri.parse('$base/sync/history${watched ? '' : '/remove'}'),
              headers: _headers(login.kind, login.accessToken),
              body: jsonEncode(item.toHistoryBody()))
          .timeout(_timeout);
      return r.statusCode == 200 || r.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setSeasonWatched(
      TrackerLogin login, TrackedItem show, int season, List<int> episodes,
      {required bool watched}) async {
    if (!show.hasIds || episodes.isEmpty) return false;
    final base = login.kind == TrackerKind.trakt ? _trakt : _simkl;
    try {
      final response = await _client
          .post(
            Uri.parse('$base/sync/history${watched ? '' : '/remove'}'),
            headers: _headers(login.kind, login.accessToken),
            body: jsonEncode({
              'shows': [
                {
                  'ids': show.ids,
                  'seasons': [
                    {
                      'number': season,
                      'episodes': [
                        for (final n in episodes.toSet()) {'number': n}
                      ]
                    }
                  ]
                }
              ]
            }),
          )
          .timeout(_timeout);
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  Future<bool> scrobble(TrackerLogin login, TrackedItem item, String action,
      double progress) async {
    final base = login.kind == TrackerKind.trakt ? _trakt : _simkl;
    try {
      final r = await _client
          .post(Uri.parse('$base/scrobble/$action'),
              headers: _headers(login.kind, login.accessToken),
              body: jsonEncode({
                ...item.toBody(),
                'progress': double.parse(progress.toStringAsFixed(2))
              }))
          .timeout(_timeout);
      final ok = r.statusCode == 201 ||
          r.statusCode == 200 ||

          r.statusCode == 409;
      if (action != 'start' || !ok) {

        debugPrint('TrackerScrobble: ${login.kind.name} $action '
            '${_what(item)} '
            '${progress.toStringAsFixed(1)} % -> HTTP ${r.statusCode}');
      }
      return ok;
    } catch (e) {
      debugPrint('TrackerScrobble: ${login.kind.name} $action failed: '
          '${e.runtimeType}');
      return false;
    }
  }

  static String _what(TrackedItem item) => [
        if (item.imdb != null) item.imdb,
        if (item.imdb == null && item.tmdb != null) 'tmdb ${item.tmdb}',
        if (item.season != null) 'S${item.season}E${item.episode}'
      ].join(' ');

  void close() => _client.close();
}
