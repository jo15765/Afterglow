import 'dart:convert';

import 'package:http/http.dart' as http;

/// One household's Jellyseerr. The API key belongs to that server, which
/// already sends requests on to Sonarr, Radarr and SABnzbd.
class JellyseerrClient {
  JellyseerrClient({required this.baseUrl, required this.apiKey});

  final String baseUrl;
  final String apiKey;

  /// One connection pool for every search and request. A new connection
  /// per tap is the slow part on a TV box talking to a server on the LAN.
  static final http.Client _http = http.Client();

  /// `host:5055` becomes `http://host:5055`, and a trailing slash is dropped.
  static String normalize(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    if (!url.contains('://')) url = 'http://$url';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'X-Api-Key': apiKey,
      };

  Future<void> check() async {
    final me = await _get('/api/v1/auth/me');
    if (me.statusCode == 200) return;
    if (me.statusCode == 404) {
      final requests = await _get('/api/v1/request?take=1');
      if (requests.statusCode == 200) return;
      throw JellyseerrException(_error(requests));
    }
    throw JellyseerrException(_error(me));
  }

  Future<List<JellyseerrHit>> search(String query) async {
    final res = await _get(
        '/api/v1/search?page=1&query=${Uri.encodeQueryComponent(query)}');
    if (res.statusCode != 200) throw JellyseerrException(_error(res));
    final json = jsonDecode(res.body);
    if (json is! Map || json['results'] is! List) return const [];
    final hits = <JellyseerrHit>[];
    for (final item in json['results'] as List) {
      if (item is! Map) continue;
      final hit = JellyseerrHit.fromJson(item);
      if (hit != null) hits.add(hit);
    }
    return hits;
  }

  /// Asks Jellyseerr for the movie, or for every season of the show.
  Future<void> request(JellyseerrHit hit) async {
    final body = <String, Object?>{
      'mediaType': hit.mediaType,
      'mediaId': hit.id,
      if (hit.mediaType == 'tv') 'seasons': 'all',
    };
    final res = await _http
        .post(
          Uri.parse('$baseUrl/api/v1/request'),
          headers: _headers,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw JellyseerrException(_error(res));
    }
  }

  Future<http.Response> _get(String path) => _http
      .get(Uri.parse('$baseUrl$path'), headers: _headers)
      .timeout(const Duration(seconds: 20));

  static String _error(http.Response res) {
    try {
      final json = jsonDecode(res.body);
      if (json is Map && json['message'] is String) {
        return json['message'] as String;
      }
    } catch (_) {}
    if (res.statusCode == 401 || res.statusCode == 403) {
      return 'That API key was rejected';
    }
    return 'Jellyseerr did not answer (${res.statusCode})';
  }
}

class JellyseerrHit {
  const JellyseerrHit({
    required this.id,
    required this.mediaType,
    required this.title,
    this.year,
    this.posterPath,
    this.status,
  });

  final int id;
  final String mediaType;
  final String title;
  final String? year;
  final String? posterPath;
  final int? status;

  bool get available => status == 5;
  bool get requested => status == 2 || status == 3;

  String? get posterUrl {
    final path = posterPath;
    if (path == null || path.isEmpty) return null;
    return 'https://image.tmdb.org/t/p/w185$path';
  }

  static JellyseerrHit? fromJson(Map raw) {
    final type = raw['mediaType'];
    if (type != 'movie' && type != 'tv') return null;
    final id = raw['id'];
    if (id is! int) return null;
    final title = type == 'tv' ? raw['name'] : raw['title'];
    if (title is! String || title.isEmpty) return null;
    final date = type == 'tv' ? raw['firstAirDate'] : raw['releaseDate'];
    final info = raw['mediaInfo'];
    final status = info is Map ? info['status'] : null;
    return JellyseerrHit(
      id: id,
      mediaType: type as String,
      title: title,
      year: date is String && date.length >= 4 ? date.substring(0, 4) : null,
      posterPath: raw['posterPath'] as String?,
      status: status is int ? status : null,
    );
  }

  JellyseerrHit copyWith({int? status}) => JellyseerrHit(
        id: id,
        mediaType: mediaType,
        title: title,
        year: year,
        posterPath: posterPath,
        status: status ?? this.status,
      );
}

class JellyseerrException implements Exception {
  JellyseerrException(this.message);
  final String message;
  @override
  String toString() => message;
}
