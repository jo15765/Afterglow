// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class AppleTrailers {
  AppleTrailers._();
  static final instance = AppleTrailers._();

  @visibleForTesting
  static http.Client Function() clientFactory = http.Client.new;

  static const _timeout = Duration(seconds: 6);
  static const _limit = 50;
  final _found = <String, Uri?>{};

  Future<Uri?> previewFor({required String title, int? year}) async {
    final key = '${_fold(title)}|${year ?? ''}';
    if (_found.containsKey(key)) return _found[key];
    final country =
        (PlatformDispatcher.instance.locale.countryCode ?? 'US').toUpperCase();
    Uri? found;
    for (final c in {country, 'US'}) {
      found = await _search(title, year, c);
      if (found != null) break;
    }
    debugPrint('AppleTrailers: ${found == null ? 'no preview' : 'preview'} '
        'for "$title"${year == null ? '' : ' ($year)'}');

    if (found != null) _found[key] = found;
    return found;
  }

  Future<Uri?> _search(String title, int? year, String country) async {
    final client = clientFactory();
    try {
      final uri = Uri.https('itunes.apple.com', '/search',
          {'term': title, 'country': country, 'limit': '$_limit'});
      final res = await client.get(uri).timeout(_timeout);
      if (res.statusCode != 200) {
        debugPrint('AppleTrailers: $country answered HTTP ${res.statusCode}');
        return null;
      }
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      final results = body is Map ? body['results'] : null;
      if (results is! List) return null;
      final found = pick(results, title: title, year: year);
      if (found == null) {
        final films = [
          for (final r in results)
            if (r is Map && r['kind'] == 'feature-movie')
              '${r['trackName']} ${'${r['releaseDate'] ?? ''}'.padRight(4).substring(0, 4)}'
        ];
        debugPrint('AppleTrailers: $country ${results.length} results, '
            '${films.length} films${films.isEmpty ? '' : ': ${films.take(4).join(' / ')}'}');
      }
      return found;
    } catch (e) {
      final why = '$e'.split(RegExp(r'[\r\n]')).first;
      debugPrint('AppleTrailers: $country failed (${e.runtimeType}: $why)');
      return null;
    } finally {
      client.close();
    }
  }

  @visibleForTesting
  static Uri? pick(List<dynamic> results, {required String title, int? year}) {
    final want = _fold(title);
    for (final r in results) {
      if (r is! Map || r['kind'] != 'feature-movie') continue;
      final name = r['trackName'];
      final preview = r['previewUrl'];
      if (name is! String || preview is! String) continue;

      final bare = name.replaceFirst(RegExp(r'\s*\(\d{4}\)\s*$'), '');
      if (_fold(name) != want && _fold(bare) != want) continue;
      if (year != null) {
        final released = int.tryParse(
            '${r['releaseDate'] ?? ''}'.padRight(4).substring(0, 4));
        if (released != null && (released - year).abs() > 1) continue;
      }
      final uri = Uri.tryParse(preview);
      if (uri != null && uri.scheme == 'https') return uri;
    }
    return null;
  }

  static String _fold(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  @visibleForTesting
  void clearForTest() => _found.clear();
}
