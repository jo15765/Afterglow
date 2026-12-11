import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart';

import '../models/archive_models.dart';
import '../utils/app_store.dart';
import 'archive_left_out.dart';
import 'archive_stream_session.dart' show ArchiveLeftOut;
import 'usenet_streams.dart';

class ArchiveApiException implements Exception {
  ArchiveApiException(this.message, {this.statusCode});
  final int? statusCode;
  final String message;
  @override
  String toString() => 'ArchiveApiException: $message';
}

class ArchiveApiService {
  ArchiveApiService({http.Client? client, this.diagnostics})
      : _client = client ?? http.Client();

  final void Function(String)? diagnostics;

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

  Future<http.Response> _get(Uri uri) async {
    try {
      return await _client.get(uri).timeout(_timeout);
    } on http.ClientException catch (e) {
      diagnostics?.call('ArchiveApi: retry after ${errorText(e)}');
      return _client.get(uri).timeout(_timeout);
    }
  }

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

  static String _seg(String s) => Uri.encodeComponent(s).replaceAll('%3A', ':');

  static String? _version(Map j) {
    final v = j['version']?.toString().trim() ?? '';
    return v.isEmpty || v.length > 24 ? null : v;
  }

  static String? _addonId(Map j) {
    final v = j['id']?.toString().trim() ?? '';
    return v.isEmpty || v.length > 120 ? null : v;
  }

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

    final hasStreams = resources.contains('stream');
    final catalogs = <ArchiveCatalog>[];
    for (final c in (j['catalogs'] as List? ?? const [])) {
      if (c is! Map) continue;
      final required = {
        for (final e in (c['extra'] as List? ?? const []))
          if (e is Map && e['isRequired'] == true) e['name'],
        ...(c['extraRequired'] as List? ?? const []),
      };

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

  static String _extraPath(Map<String, String> extra) {
    if (extra.isEmpty) return '';
    return '/${[
      for (final e in extra.entries)
        '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}'
    ].join('&')}';
  }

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

  static String episodeId(String seriesId, int season, int episode) =>
      '$seriesId:$season:$episode';

  void close() => _client.close();
}
