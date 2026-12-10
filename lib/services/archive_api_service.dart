import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart';

import '../models/archive_models.dart';
import '../utils/app_store.dart';
import 'archive_left_out.dart';
import 'archive_stream_session.dart' show ArchiveLeftOut;
import 'usenet_streams.dart';

/// Thrown when a source answers with something that isn't the schema
/// (wrong status code, not JSON, missing fields).
class ArchiveApiException implements Exception {
  ArchiveApiException(this.message, {this.statusCode});
  final int? statusCode;
  final String message;
  @override
  String toString() => 'ArchiveApiException: $message';
}

/// Plain HTTP client for Stremio-schema servers — no state, no cache
/// (that's `ArchiveService` + `ArchiveCache`). Every call takes a base
/// URL, so any server following the same REST schema works:
///
///   GET {base}/manifest.json
///   GET {base}/catalog/{type}/{catalogId}.json        (+ /skip={n}.json)
///   GET {base}/meta/{type}/{id}.json                  (series episodes)
///   GET {base}/stream/movie/{videoId}.json
///   GET {base}/stream/series/{id}:{season}:{episode}.json
///
/// Catalog/meta calls go to `ArchiveSource.catalogBaseUrl` (the public
/// [ArchiveCatalogProvider] for a stream-only source), stream calls to the
/// source's own `baseUrl`.
class ArchiveApiService {
  ArchiveApiService({http.Client? client, this.diagnostics})
      : _client = client ?? http.Client();

  final void Function(String)? diagnostics;

  // Public title/catalog slugs are useful for replaying a failed request.
  // Keep URLs, long opaque values and configured credentials out of logs.
  static String diagnosticReference(String value) {
    final simple = RegExp(
        r'^(?:tt[0-9]+(?::[0-9]+:[0-9]+)?|[a-zA-Z0-9_-]{1,24}:[a-zA-Z0-9_.-]{1,24})$');
    return simple.hasMatch(value)
        ? value
        : 'hash:${sha1.convert(utf8.encode(value)).toString().substring(0, 12)}';
  }

  static String _sourceKey(String baseUrl) => sha1
      .convert(utf8.encode('$baseUrl/manifest.json'))
      .toString()
      .substring(0, 12);

  final http.Client _client;
  static const _timeout = Duration(seconds: 20);

  /// A GET, asked once more after a connection error. While a movie plays
  /// (or the app sits behind the launcher) the add-on's server can close
  /// the pooled connection, and the next request on it fails at once:
  /// Continue watching from Projectivy seconds after playing showed "No
  /// playable stream" (Homatics, owner 2026-11-13, `ArchiveStreams: ...
  /// failed=ClientException`). The retry gets a fresh connection. A
  /// timeout isn't retried (it already waited [_timeout]).
  Future<http.Response> _get(Uri uri) async {
    try {
      return await _client.get(uri).timeout(_timeout);
    } on http.ClientException catch (e) {
      diagnostics?.call('ArchiveApi: retry after ${errorText(e)}');
      return _client.get(uri).timeout(_timeout);
    }
  }

  /// [error]'s type, plus a connection error's message ("Connection closed
  /// before full header was received") without host names or links.
  static String errorText(Object error) {
    if (error is! http.ClientException) return '${error.runtimeType}';
    final message = error.message
        .replaceAll(
            RegExp(r'[a-z][a-z0-9+.-]*://\S*', caseSensitive: false), '<url>')
        .replaceAll(RegExp(r"'[^']*'"), "'<host>'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final short = message.length > 80 ? message.substring(0, 80) : message;
    return 'ClientException($short)';
  }

  /// Turns whatever the user pasted (`stremio://…`, a base URL, a link
  /// with or without `/manifest.json`) into the manifest URL.
  static String normalizeManifestUrl(String input) {
    var u = input.trim();
    if (!kAppStoreBinary && u.startsWith('stremio://')) {
      u = 'https://${u.substring(10)}';
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    if (!u.endsWith('/manifest.json')) {
      u = '${u.replaceAll(RegExp(r'/+$'), '')}/manifest.json';
    }
    return u;
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final r = await _get(uri);
    if (r.statusCode != 200) {
      throw ArchiveApiException('HTTP ${r.statusCode}',
          statusCode: r.statusCode);
    }
    final body = jsonDecode(utf8.decode(r.bodyBytes));
    if (body is! Map) throw ArchiveApiException('Not a JSON object');
    return Map<String, dynamic>.from(body);
  }

  /// Ids go into the path as one segment each; `:` is legal there and the
  /// schema relies on it for episodes, so only encode what has to be.
  static String _seg(String s) => Uri.encodeComponent(s).replaceAll('%3A', ':');

  /// The manifest's `version`, when it gives a short one ("1.2.0").
  static String? _version(Map j) {
    final v = j['version']?.toString().trim() ?? '';
    return v.isEmpty || v.length > 24 ? null : v;
  }

  /// The manifest's `id` ("aio-metadata"), what collections match on.
  static String? _addonId(Map j) {
    final v = j['id']?.toString().trim() ?? '';
    return v.isEmpty || v.length > 120 ? null : v;
  }

  /// Any JSON document (a collections file is a list, not an object).
  Future<Object?> fetchAnyJson(Uri uri) async {
    final r = await _get(uri);
    if (r.statusCode != 200) {
      throw ArchiveApiException('HTTP ${r.statusCode}',
          statusCode: r.statusCode);
    }
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      throw ArchiveApiException('Not a JSON file');
    }
  }

  /// Fetches and checks a manifest — this is the "does the connection
  /// work" test. A source either serves its own catalogs (any type, any id
  /// scheme: custom types are browsed under Movies, see
  /// [ArchiveType.bucketFor]), or is stream-only on IMDB ids (`tt…`) and
  /// gets its grids from [ArchiveCatalogProvider]. Throws
  /// [ArchiveApiException] when it's neither (stream-only on its own ids
  /// leaves nothing to browse). Without a `stream` resource it can still be
  /// a list-only source ([ArchiveSource.listOnly]): movie/series catalogs
  /// on IMDb ids, played through the user's other sources.
  Future<ArchiveSource> fetchManifest(String input) async {
    final url = normalizeManifestUrl(input);
    final j = await _getJson(Uri.parse(url));
    final resourceList = j['resources'] as List? ?? const [];
    final resources = resourceList
        .map((e) => e is Map ? e['name']?.toString() : e?.toString())
        .toSet();
    final imdbResources = <String, List<String>>{};
    for (final resource in resourceList) {
      final row =
          resource is Map ? resource : <String, dynamic>{'name': resource};
      final name = row['name'];
      if (name != 'meta' && name != 'stream') continue;
      final prefixes = row['idPrefixes'] ?? j['idPrefixes'] ?? const [];
      if (prefixes is! List ||
          (prefixes.isNotEmpty && !prefixes.any((p) => p.toString() == 'tt'))) {
        continue;
      }
      final types = row['types'] ?? j['types'] ?? const [];
      if (types is! List) continue;
      imdbResources[name.toString()] = [
        for (final t in types)
          if (t == 'movie' || t == 'series') t.toString()
      ];
    }
    // A manifest can omit 'catalog' from resources and still list catalogs.
    final hasStreams = resources.contains('stream');
    final catalogs = <ArchiveCatalog>[];
    for (final c in (j['catalogs'] as List? ?? const [])) {
      if (c is! Map) continue;
      final required = {
        for (final e in (c['extra'] as List? ?? const []))
          if (e is Map && e['isRequired'] == true) e['name'],
        ...(c['extraRequired'] as List? ?? const []),
      };
      // Search-only catalogs are valid search endpoints, not browse rows.
      // A required genre alone = a catalog kept off the home screen
      // (ArchiveCatalog.homeHidden): collection tiles still use it.
      if (required.any((name) => name != 'search' && name != 'genre')) {
        continue;
      }
      final cat = ArchiveCatalog.fromJson(Map<String, dynamic>.from(c));
      if (cat != null) catalogs.add(cat);
    }
    if (!hasStreams) {
      final catalogRes =
          resourceList.whereType<Map>().where((r) => r['name'] == 'catalog');
      final prefixes = <String>{
        for (final p in [
          ...(j['idPrefixes'] as List? ?? const []),
          for (final r in catalogRes) ...(r['idPrefixes'] as List? ?? const []),
        ])
          p.toString(),
      };
      final lists = catalogs.where((c) => c.wireType == null).toList();
      final metadataOnly =
          lists.isEmpty && (imdbResources['meta']?.isNotEmpty ?? false);
      // TMDB catalog add-ons (`tmdb:` ids) list each title's `imdb_id` too,
      // which is all the list-only path needs: details from Cinemeta by
      // that id (ArchiveService.meta's fallback), streams from the user's
      // add-ons. User report 2026-11-04 ("The Movie Database Addon"
      // refused as "offers no streams").
      if ((lists.isEmpty && !metadataOnly) ||
          !(prefixes.isEmpty ||
              prefixes
                  .any((p) => p.startsWith('tt') || p.startsWith('tmdb')))) {
        throw ArchiveApiException('This source offers no streams.');
      }
      return ArchiveSource(
        manifestUrl: url,
        name: (j['name']?.toString().trim().isNotEmpty ?? false)
            ? j['name'].toString().trim()
            : Uri.parse(url).host,
        description: j['description']?.toString() ?? '',
        logoUrl: j['logo']?.toString(),
        version: _version(j),
        addonId: _addonId(j),
        catalogs: lists,
        listOnly: true,
        imdbResources: imdbResources,
      );
    }
    String? providerUrl;
    // No movie/series catalog of its own: stream-only when its streams are
    // keyed on IMDB ids (the public provider's grids, Cinemeta). A custom-
    // type catalog alone ("tv", …) doesn't count — up to 1.0.23 those were
    // dropped, and since 1.0.24 keeping them turned such an add-on's IMDb
    // grids into just its custom row under Other (user report, 2026-10-20).
    // An add-on that only has custom catalogs and no IMDb streams keeps
    // them (adult add-ons, browsed under Other).
    if (catalogs.every((c) => c.wireType != null)) {
      final streamRes =
          resourceList.whereType<Map>().where((r) => r['name'] == 'stream');
      final prefixes = <String>{
        for (final p in [
          ...(j['idPrefixes'] as List? ?? const []),
          for (final r in streamRes) ...(r['idPrefixes'] as List? ?? const []),
        ])
          p.toString(),
      };
      final types = <ArchiveType>{
        for (final t in [
          ...(j['types'] as List? ?? const []),
          for (final r in streamRes) ...(r['types'] as List? ?? const []),
        ])
          if (ArchiveType.fromWire(t?.toString()) case final type?) type,
      };
      final imdbStreams = types.isNotEmpty &&
          (prefixes.isEmpty || prefixes.any((p) => p.startsWith('tt')));
      if (imdbStreams) {
        catalogs
          ..clear()
          ..addAll(ArchiveCatalogProvider.catalogsFor(types));
        providerUrl = ArchiveCatalogProvider.baseUrl;
      } else if (catalogs.isEmpty) {
        throw ArchiveApiException('This source has no catalog to browse.');
      }
    }
    return ArchiveSource(
      manifestUrl: url,
      name: (j['name']?.toString().trim().isNotEmpty ?? false)
          ? j['name'].toString().trim()
          : Uri.parse(url).host,
      description: j['description']?.toString() ?? '',
      logoUrl: j['logo']?.toString(),
      version: _version(j),
      addonId: _addonId(j),
      catalogs: catalogs,
      catalogProviderUrl: providerUrl,
      imdbResources: imdbResources,
    );
  }

  /// The schema's extra path segment: `/genre=2026&skip=100`, or '' when
  /// there's nothing to add.
  static String _extraPath(Map<String, String> extra) {
    if (extra.isEmpty) return '';
    return '/${[
      for (final e in extra.entries)
        '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}'
    ].join('&')}';
  }

  /// One page of a catalog. Sources page with `skip` (50-100 a page).
  /// [search] queries a [ArchiveCatalog.searchable] catalog instead.
  Future<List<ArchiveMeta>> fetchCatalog(
    String baseUrl,
    ArchiveCatalog catalog, {
    int skip = 0,
    String? search,
  }) async {
    final extra = _extraPath({
      ...catalog.extra,
      if (search != null) 'search': search,
      if (skip > 0) 'skip': '$skip',
    });
    final j = await _getJson(
        Uri.parse('$baseUrl/catalog/${_seg(catalog.requestWire)}/'
            '${_seg(catalog.id)}$extra.json'));
    final out = [
      for (final m in (j['metas'] as List? ?? const []))
        if (m is Map)
          if (ArchiveMeta.fromJson(Map<String, dynamic>.from(m),
                  fallbackType: catalog.type, fallbackWire: catalog.wire)
              case final meta?)
            meta,
    ];
    diagnostics?.call('ArchiveCatalog: source=${_sourceKey(baseUrl)} '
        'catalog=${diagnosticReference(catalog.id)} skip=$skip '
        'raw=${(j['metas'] as List? ?? const []).length} accepted=${out.length}');
    return out;
  }

  /// Full meta — needed for a series (its `videos` are the episodes) and
  /// for a longer description than the catalog preview carries. [wire]
  /// is the source's own type string when it isn't [type]'s.
  Future<ArchiveMeta?> fetchMeta(String baseUrl, ArchiveType type, String id,
      {String? wire}) async {
    final w = wire ?? type.wire;
    final j =
        await _getJson(Uri.parse('$baseUrl/meta/${_seg(w)}/${_seg(id)}.json'));
    final m = j['meta'];
    if (m is! Map) return null;
    return ArchiveMeta.fromJson(Map<String, dynamic>.from(m),
        fallbackType: type, fallbackWire: w);
  }

  /// Direct, playable streams for a movie id or an episode id
  /// (`{id}:{season}:{episode}`, or whatever id the series meta's video
  /// carries). Torrent and external browser entries are skipped — see
  /// [ArchiveStream]. [onLeftOut] hears when torrent entries were left out
  /// (`leftOutLinks`): a Torrentio without a debrid service answers with
  /// nothing else, and the picker says so instead of "No streams". Usenet
  /// streams (`nzbUrl`) are kept where `UsenetStreams` plays them (Android),
  /// else left out the same way (di5cord20, LOG-ZY594F: AIOStreams' usenet
  /// sent 9, none listed). Never on an App Store build ([kAppStoreBinary]).
  Future<List<ArchiveStream>> fetchStreams(
      String baseUrl, ArchiveType type, String videoId,
      {String? wire, void Function(ArchiveLeftOut leftOut)? onLeftOut}) async {
    final j = await _getJson(Uri.parse(
        '$baseUrl/stream/${_seg(wire ?? type.wire)}/${_seg(videoId)}.json'));
    final out = <ArchiveStream>[];
    var torrents = 0;
    var usenet = 0;
    for (final s in (j['streams'] as List? ?? const [])) {
      if (s is! Map) continue;
      final stream = ArchiveStream.fromJson(s);
      if (!kAppStoreBinary &&
          stream != null &&
          stream.isUsenet &&
          !UsenetStreams.instance.supported) {
        usenet++;
      } else if (stream != null) {
        out.add(stream);
      } else if (!kAppStoreBinary && s['infoHash'] != null) {
        torrents++;
      }
    }
    if (!kAppStoreBinary) {
      final left = leftOutLinks(torrents: torrents, usenet: usenet);
      if (left != null) onLeftOut?.call(left);
    }
    final rows = (j['streams'] as List? ?? const []).whereType<Map>();
    diagnostics?.call('ArchiveStreamResponse: source=${_sourceKey(baseUrl)} '
        'ref=${diagnosticReference(videoId)} type=${wire ?? type.wire} '
        'raw=${(j['streams'] as List? ?? const []).length} '
        'urls=${rows.where((r) => r['url'] is String).length} '
        '${kAppStoreBinary ? '' : 'torrents=${rows.where((r) => r['infoHash'] != null).length} '}'
        'accepted=${out.length}'
        '${kAppStoreBinary || !rows.any((r) => r['nzbUrl'] != null) ? '' : ' nzb=${rows.where((r) => r['nzbUrl'] != null).length}'}');
    return out;
  }

  /// Episode stream id when the series meta has no `videos` to take it
  /// from — the schema's default shape.
  static String episodeId(String seriesId, int season, int episode) =>
      '$seriesId:$season:$episode';

  void close() => _client.close();
}
