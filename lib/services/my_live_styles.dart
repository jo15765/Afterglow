import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'live_group_styles.dart';
import 'storage_service.dart';

enum MyStylesProblem {

  notStyles,

  nothingUsable,

  download,

  tooBig,
}

class MyStylesError implements Exception {
  const MyStylesError(this.problem, [this.detail]);
  final MyStylesProblem problem;
  final String? detail;

  @override
  String toString() =>
      'MyStylesError(${problem.name}${detail == null ? '' : ': $detail'})';
}

class MyStylesImport {
  const MyStylesImport(
      {required this.ids, required this.replaced, required this.skipped});

  final List<String> ids;

  final int replaced;

  final int skipped;
}

class MyLiveStyles {
  MyLiveStyles._();
  static final instance = MyLiveStyles._();

  static const idPrefix = 'my-';

  static const maxStyles = 60;

  static const maxBytes = 200 * 1024;

  @visibleForTesting
  static http.Client? debugClient;

  StorageService? _storage;
  List<_Source> _sources = const [];
  Future<void>? _refreshing;
  bool _refreshed = false;

  void attach(StorageService storage) {
    _storage = storage;
    _sources = _decode(storage.getMyLiveStyles());
    _refreshed = false;
    _publish();
  }

  List<LiveGroupStyle> get styles => [
        for (final source in _sources)
          for (final raw in source.styles)
            if (LiveGroupStyle.fromJson(raw) case final style?) style,
      ];

  String? linkOf(String id) {
    for (final source in _sources) {
      if (source.styles.any((s) => s['id'] == id)) return source.url;
    }
    return null;
  }

  int countFrom(String link) => _sources
      .where((s) => s.url == link)
      .fold(0, (n, s) => n + s.styles.length);

  Future<MyStylesImport> import(String input) async {
    final text = input.trim();
    if (text.isEmpty) throw const MyStylesError(MyStylesProblem.notStyles);
    final uri = Uri.tryParse(text);
    final isLink = uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        !text.contains(RegExp(r'\s'));
    if (isLink) {
      final body = await _download(uri);
      final (styles, skipped) = _entries(body);
      return _add(_Source(text, styles), skipped);
    }
    if (utf8.encode(text).length > maxBytes) {
      throw const MyStylesError(MyStylesProblem.tooBig);
    }
    final (styles, skipped) = _entries(text);
    return _add(_Source(null, styles), skipped);
  }

  Future<MyStylesImport> importJson(Object? json) {
    final (styles, skipped) = _entriesOfJson(json);
    return _add(_Source(null, styles), skipped);
  }

  Future<void> remove(String id) async {
    final link = linkOf(id);
    final next = link != null
        ? [
            for (final s in _sources)
              if (s.url != link) s
          ]
        : [
            for (final s in _sources)
              _Source(s.url, [
                for (final style in s.styles)
                  if (style['id'] != id) style
              ])
          ];
    await _save(next..removeWhere((s) => s.styles.isEmpty));
  }

  Future<void> refreshLinks() {
    if (_refreshed) return Future.value();
    return _refreshing ??= _refreshLinks().whenComplete(() {
      _refreshing = null;
      _refreshed = true;
    });
  }

  Future<void> _refreshLinks() async {
    var next = _sources;
    var changed = false;
    for (final source in _sources) {
      final link = source.url;
      if (link == null) continue;
      try {
        final (styles, _) = _entries(await _download(Uri.parse(link)));
        if (jsonEncode(styles) == jsonEncode(source.styles)) continue;
        next = [
          for (final s in next)
            if (s.url == link) _Source(link, styles) else s
        ];
        changed = true;
      } catch (e) {
        debugPrint('MyLiveStyles: $link not refreshed: $e');
      }
    }
    if (changed) await _save(next);
  }

  Future<MyStylesImport> _add(_Source source, int skipped) async {
    if (source.styles.isEmpty) {
      throw const MyStylesError(MyStylesProblem.nothingUsable);
    }
    final ids = [for (final s in source.styles) s['id'] as String];
    final have = {
      for (final s in _sources)
        for (final style in s.styles) style['id'] as String
    };
    final replaced = ids.where(have.contains).length;

    final rest = <_Source>[
      for (final s in _sources)
        if (source.url == null || s.url != source.url)
          _Source(s.url, [
            for (final style in s.styles)
              if (!ids.contains(style['id'])) style
          ]),
    ]..removeWhere((s) => s.styles.isEmpty);
    var next = [source, ...rest];

    var count = 0;
    next = [
      for (final s in next)
        if (count < maxStyles)
          _Source(s.url, [
            for (final style in s.styles)
              if (count++ < maxStyles) style
          ]),
    ]..removeWhere((s) => s.styles.isEmpty);
    await _save(next);
    debugPrint('MyLiveStyles: imported ${ids.length} '
        '(${source.url == null ? 'text' : 'link'}), $skipped left out');
    return MyStylesImport(ids: ids, replaced: replaced, skipped: skipped);
  }

  Future<String> _download(Uri uri) async {
    final client = debugClient ?? http.Client();
    try {
      final response = await client.get(uri, headers: const {
        'Accept': 'application/json, text/plain, */*'
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw MyStylesError(
            MyStylesProblem.download, 'HTTP ${response.statusCode}');
      }
      if (response.bodyBytes.length > maxBytes) {
        throw const MyStylesError(MyStylesProblem.tooBig);
      }
      return utf8.decode(response.bodyBytes, allowMalformed: true);
    } on MyStylesError {
      rethrow;
    } on TimeoutException {
      throw const MyStylesError(MyStylesProblem.download, 'timeout');
    } catch (e) {
      throw MyStylesError(MyStylesProblem.download, e.runtimeType.toString());
    } finally {
      if (debugClient == null) client.close();
    }
  }

  static (List<Map<String, Object?>>, int) _entries(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const MyStylesError(MyStylesProblem.notStyles);
    }
    return _entriesOfJson(json);
  }

  static (List<Map<String, Object?>>, int) _entriesOfJson(Object? json) {
    final entries = LiveGroupStyles.entriesOf(json);
    if (entries.isEmpty) throw const MyStylesError(MyStylesProblem.notStyles);
    final out = <Map<String, Object?>>[];
    final seen = <String>{};
    var skipped = 0;
    for (final entry in entries) {
      final style = _ours(entry);
      if (style == null || !seen.add(style['id'] as String)) {
        skipped++;
        continue;
      }
      out.add(style);
    }
    return (out, skipped);
  }

  @visibleForTesting
  static Map<String, Object?>? ours(Object? entry) => _ours(entry);

  static Map<String, Object?>? _ours(Object? entry) {
    if (entry is! Map) return null;
    final style = <String, Object?>{
      for (final e in entry.entries)
        if (e.key is String) e.key as String: e.value
    };
    var id = (style['id'] is String ? style['id'] as String : '')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (id.startsWith(idPrefix)) id = id.substring(idPrefix.length);
    if (id.isEmpty) return null;
    if (id.length > 40) id = id.substring(0, 40).replaceAll(RegExp(r'-+$'), '');
    id = '$idPrefix$id';
    style['id'] = id;
    final name = style['name'];
    if (name is Map) {
      final names = <String, String>{
        for (final e in name.entries)
          if (e.key is String && e.value is String && '${e.value}'.trim() != '')
            e.key as String: (e.value as String).trim()
      };
      if (names.isNotEmpty) names.putIfAbsent('en', () => names.values.first);
      style['name'] = names.isEmpty ? id.substring(idPrefix.length) : names;
    } else if (name is! String || name.trim().isEmpty) {
      style['name'] = id.substring(idPrefix.length);
    }
    style['category'] = LiveGroupStyles.mineCategory;

    final engine = style['engine'];
    if (style['scene'] != null && (engine is! num || engine < 2)) {
      style['engine'] = 2;
    }
    return LiveGroupStyle.fromJson(style) == null ? null : style;
  }

  Future<void> _save(List<_Source> next) async {
    _sources = next;
    _publish();
    await _storage?.setMyLiveStyles(next.isEmpty
        ? ''
        : jsonEncode([
            for (final s in next) {'url': s.url, 'styles': s.styles}
          ]));
  }

  void _publish() => LiveGroupStyles.instance.useMine(styles);

  static List<_Source> _decode(String saved) {
    if (saved.isEmpty) return const [];
    try {
      final json = jsonDecode(saved);
      if (json is! List) return const [];
      return [
        for (final s in json)
          if (s is Map && s['styles'] is List)
            _Source(
              s['url'] is String ? s['url'] as String : null,
              [
                for (final style in s['styles'] as List)
                  if (style is Map)
                    {
                      for (final e in style.entries)
                        if (e.key is String) e.key as String: e.value
                    }
              ],
            ),
      ]..removeWhere((s) => s.styles.isEmpty);
    } catch (e) {
      debugPrint('MyLiveStyles: saved styles unreadable: $e');
      return const [];
    }
  }

  @visibleForTesting
  void debugReset() {
    _storage = null;
    _sources = const [];
    _refreshed = false;
    _refreshing = null;
    LiveGroupStyles.instance.useMine(const []);
  }
}

class _Source {
  const _Source(this.url, this.styles);
  final String? url;
  final List<Map<String, Object?>> styles;
}
