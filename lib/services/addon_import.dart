import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/archive_models.dart';
import 'addon_service.dart';
import 'archive_api_service.dart';
import 'archive_service.dart';

class AddonImportResult {
  final added = <String>[];
  final subtitles = <String>[];
  final alreadyThere = <String>[];

  final nowOn = <String>[];

  final unusable = <String>[];
  final unreachable = <String>[];

  int get total =>
      added.length +
      nowOn.length +
      subtitles.length +
      alreadyThere.length +
      unusable.length +
      unreachable.length;
}

class AddonImporter {
  AddonImporter(this._archive, this._addons);

  final ArchiveService _archive;
  final AddonService _addons;

  static List<String> linksIn(String text) {
    final seen = <String>{};
    return [
      for (final m in RegExp(r'(?:https?|stremio)://\S+?/manifest\.json')
          .allMatches(text))
        if (seen.add(ArchiveApiService.normalizeManifestUrl(m[0]!)))
          ArchiveApiService.normalizeManifestUrl(m[0]!),
    ];
  }

  Future<AddonImportResult> importLinks(List<String> links,
      {Map<String, String> names = const {}, Set<String>? profiles}) async {
    final result = AddonImportResult();
    final checked = <ArchiveSource>[];
    final subtitleLinks = <String>{
      for (final a in _addons.addons) a.manifestUrl,
    };
    final newSubtitles = <Addon>[];
    String nameOf(String url) => names[url] ?? Uri.parse(url).host;
    final existing = <String>[];

    await Future.wait(links.map((url) async {
      if (_archive.hasSource(url)) {
        existing.add(url);
        return;
      }
      try {
        checked.add(await _archive.checkSource(url));
        return;
      } on ArchiveApiException {

      } catch (e) {
        debugPrint('AddonImporter: $url failed: $e');
        result.unreachable.add(nameOf(url));
        return;
      }
      try {
        final sub = await AddonService.fetchManifest(url);
        if (sub == null) {
          result.unusable.add(nameOf(url));
        } else if (!subtitleLinks.add(sub.manifestUrl)) {
          result.alreadyThere.add(sub.name);
        } else {
          newSubtitles.add(sub);
        }
      } catch (_) {
        result.unusable.add(nameOf(url));
      }
    }));

    for (final s
        in await _archive.addCheckedSources(checked, profiles: profiles)) {
      result.added.add(s.name);
    }

    final turnedOn = {
      for (final s in await _archive.addSourceProfiles(existing, profiles))
        s.manifestUrl,
    };
    for (final url in existing) {
      final name = nameOf(url);
      (turnedOn.contains(ArchiveApiService.normalizeManifestUrl(url))
              ? result.nowOn
              : result.alreadyThere)
          .add(name);
    }
    if (newSubtitles.isNotEmpty) {
      await _addons.save([..._addons.addons, ...newSubtitles]);
      result.subtitles.addAll(newSubtitles.map((a) => a.name));
    }
    return result;
  }
}

class StremioAddon {
  const StremioAddon(this.url, this.name);
  final String url;
  final String name;
}

class StremioAccount {
  StremioAccount({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _link = 'https://link.stremio.com/api/v2';
  static const _api = 'https://api.strem.io/api';
  static const _timeout = Duration(seconds: 15);

  Future<({String code, String link})> createCode() async {
    final r = await _client
        .get(Uri.parse('$_link/create?type=Create'))
        .timeout(_timeout);
    final j = jsonDecode(r.body) as Map;
    final res = (j['result'] ?? j) as Map;
    return (code: res['code'] as String, link: res['link'] as String);
  }

  Future<String?> sessionFor(String code) async {
    final r = await _client
        .get(Uri.parse(
            '$_link/read?type=Read&code=${Uri.encodeQueryComponent(code)}'))
        .timeout(_timeout);
    final j = jsonDecode(r.body);
    if (j is! Map) return null;
    final res = j['result'];
    final key = res is Map ? res['authKey'] : j['authKey'];
    return key is String && key.isNotEmpty ? key : null;
  }

  Future<List<StremioAddon>> addons(String authKey) async {
    final r = await _client
        .post(Uri.parse('$_api/addonCollectionGet'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'type': 'AddonCollectionGet',
              'authKey': authKey,
              'update': true,
            }))
        .timeout(_timeout);
    final j = jsonDecode(r.body) as Map;
    if (j['error'] != null) throw StateError('${j['error']}');
    final list = ((j['result'] as Map?)?['addons'] as List?) ?? const [];
    return [
      for (final a in list.whereType<Map>())
        if (a['transportUrl'] case final String url
            when url.startsWith('https://') || url.startsWith('http://'))
          if ((a['flags'] as Map?)?['protected'] != true &&
              !Uri.parse(url).host.startsWith('127.') &&
              Uri.parse(url).host != 'localhost' &&
              !url.contains('v3-cinemeta.strem.io'))
            StremioAddon(
                url, ((a['manifest'] as Map?)?['name'] ?? url).toString()),
    ];
  }

  Future<void> signOut(String authKey) async {
    try {
      await _client
          .post(Uri.parse('$_api/logout'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'type': 'Logout', 'authKey': authKey}))
          .timeout(_timeout);
    } catch (e) {
      debugPrint('StremioAccount: sign-out failed: $e');
    }
  }
}
