import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/catchup.dart';
import '../models/channel.dart';
import '../models/xtream_category.dart';
import 'cloud_catalog_secret.dart';
import 'epg_database.dart';
import 'playlist_session.dart';

class _CloudLiveBuilt {
  const _CloudLiveBuilt(this.categories, this.channels, this.stamp);

  final List<XtreamCategory> categories;
  final List<Channel> channels;
  final String stamp;
}

/// Parses a catalog response away from the UI thread. [playlistId] is
/// paired with the raw bytes because [compute] takes one message. The
/// bytes stay encoded until this isolate: turning them into a string on
/// the UI thread copied the whole live list before the parse even started.
_CloudLiveBuilt _buildCloudLive(List<Object> message) {
  final playlistId = message[0] as String;
  final decoded = jsonDecode(utf8.decode(message[1] as List<int>));
  final categories = <XtreamCategory>[];
  final channels = <Channel>[];
  if (decoded is Map) {
    final rawCategories = decoded['categories'];
    if (rawCategories is List) {
      for (final raw in rawCategories) {
        if (raw is Map) {
          categories.add(XtreamCategory(
            id: '${raw['id'] ?? ''}',
            name: '${raw['name'] ?? ''}',
          ));
        }
      }
    }
    final rawChannels = decoded['channels'];
    if (rawChannels is List) {
      for (final raw in rawChannels) {
        if (raw is Map) channels.add(_channelFromCloud(raw, playlistId));
      }
    }
  }
  final unique = Channel.withUniqueIds(channels);
  return _CloudLiveBuilt(
      categories, unique, _stampCloudLive(categories, unique));
}

List<EpgRow> _guideRows(List<int> bytes) {
  final decoded = jsonDecode(utf8.decode(bytes));
  final rows = <EpgRow>[];
  if (decoded is Map) {
    final raw = decoded['programmes'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final id = '${item['channelId'] ?? ''}'.trim().toLowerCase();
        final title = '${item['title'] ?? ''}'.trim();
        final start = int.tryParse('${item['start'] ?? ''}');
        final stop = int.tryParse('${item['stop'] ?? ''}');
        if (id.isEmpty || title.isEmpty || start == null || stop == null) {
          continue;
        }
        final description = item['description']?.toString();
        rows.add((
          channelId: id,
          startMs: start,
          stopMs: stop,
          title: title,
          description: (description == null || description.isEmpty)
              ? null
              : description,
        ));
      }
    }
  }
  return rows;
}

String _stampCloudLive(List<XtreamCategory> categories, List<Channel> channels) {
  final b = StringBuffer();
  for (final c in categories) {
    b..write(c.id)..write('\t')..write(c.name)..write('\n');
  }
  b.write('#\n');
  for (final c in channels) {
    b
      ..write(c.rawId)
      ..write('\t')
      ..write(c.sourceName)
      ..write('\t')
      ..write(c.group)
      ..write('\n');
  }
  return sha1.convert(utf8.encode(b.toString())).toString();
}

Channel _channelFromCloud(Map raw, String playlistId) {
  final streamId = '${raw['id'] ?? ''}';
  final epg = '${raw['epgChannelId'] ?? ''}'.trim();
  final rawId = epg.isNotEmpty ? epg : 'xt_live_$streamId';
  final archive = raw['tvArchive'] == true || raw['tvArchive'] == 1;
  final days = archive
      ? (int.tryParse('${raw['tvArchiveDuration'] ?? ''}') ?? 0).clamp(0, 30)
      : 0;
  return Channel(
    id: '$playlistId::$rawId',
    rawId: rawId,
    playlistId: playlistId,
    name: '${raw['name'] ?? 'Unnamed Channel'}',
    group: '${raw['groupTitle'] ?? 'Uncategorized'}',
    url: '${raw['streamUrl'] ?? ''}',
    logoUrl: raw['logoUrl']?.toString(),
    streamId: streamId,
    catchupDays: days,
    catchupKind: days > 0 ? CatchupKind.xc : null,
  );
}

/// Reads the household catalog from the API. The ingestion worker keeps
/// PostgreSQL current; this only downloads a live list when that catalog's
/// revision changed, then leaves the screen alone when it did not.
class CloudCatalog {
  CloudCatalog._();

  static final instance = CloudCatalog._();

  static const _etagKey = 'afterglow_catalog_etag';
  static const _guideEtagKey = 'afterglow_guide_etag';

  bool get isConfigured =>
      CloudCatalogSecret.baseUrl.isNotEmpty &&
      CloudCatalogSecret.apiKey.isNotEmpty &&
      CloudCatalogSecret.deviceToken.isNotEmpty &&
      CloudCatalogSecret.email.contains('@');

  /// True when the catalog was checked. A failure returns false so the
  /// caller can still refresh from the playlist server.
  Future<bool> syncLive(List<PlaylistSession> sessions) async {
    if (!isConfigured || sessions.isEmpty) return false;
    final session = _sessionFor(sessions);
    if (session == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedEtag = session.liveChannels.isEmpty
          ? null
          : prefs.getString(_etagKey);
      final response = await _getCatalog(storedEtag);
      if (response.notModified) {
        debugPrint('CloudCatalog: live unchanged');
        return true;
      }
      final built = await compute(
          _buildCloudLive, [session.profile.id, response.bytes]);
      final applied = await session.replaceLiveList(
        categories: built.categories,
        channels: built.channels,
        stamp: built.stamp,
      );
      if (applied && response.etag != null) {
        await prefs.setString(_etagKey, response.etag!);
      }
      debugPrint('CloudCatalog: live ${built.channels.length}');
      return applied;
    } catch (e) {
      debugPrint('CloudCatalog: $e');
      return false;
    }
  }

  /// Drops the saved guide stamp so the next pull cannot be answered
  /// with "unchanged" when this device never stored any programmes.
  Future<void> forgetGuideStamp() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_guideEtagKey);
  }

  /// The guide window the catalog API is serving now. [unchanged] means the
  /// copy already stored on this device is still current. [ignoreStamp]
  /// asks for the body even when a stamp was saved.
  Future<({List<EpgRow> rows, bool unchanged})> fetchGuide(
      {bool ignoreStamp = false}) async {
    if (!isConfigured) return (rows: const <EpgRow>[], unchanged: false);
    try {
      final prefs = await SharedPreferences.getInstance();
      final response = await _get(
        '/api/catalog/epg',
        const {},
        ignoreStamp ? null : prefs.getString(_guideEtagKey),
      );
      if (response.notModified) {
        debugPrint('CloudCatalog: guide unchanged');
        return (rows: const <EpgRow>[], unchanged: true);
      }
      final rows = await compute(_guideRows, response.bytes);
      // An empty body must not be remembered. The next pull would be told
      // the guide was unchanged and would never store the programmes.
      if (rows.isNotEmpty && response.etag != null) {
        await prefs.setString(_guideEtagKey, response.etag!);
      } else if (rows.isEmpty) {
        await prefs.remove(_guideEtagKey);
      }
      debugPrint('CloudCatalog: guide ${rows.length}');
      return (rows: rows, unchanged: false);
    } catch (e) {
      debugPrint('CloudCatalog: guide $e');
      return (rows: const <EpgRow>[], unchanged: false);
    }
  }

  PlaylistSession? _sessionFor(List<PlaylistSession> sessions) {
    for (final s in sessions) {
      final host = (s.profile.xtreamServer ?? '').toLowerCase();
      if (host.contains('infinity.gives') ||
          host.contains('getjohnathan.com')) {
        return s;
      }
    }
    for (final s in sessions) {
      if (s.liveChannels.isNotEmpty) return s;
    }
    return sessions.isEmpty ? null : sessions.first;
  }

  Future<_CatalogResponse> _getCatalog(String? etag) =>
      _get('/api/catalog/sync', {'kind': 'live'}, etag);

  Future<_CatalogResponse> _get(
      String path, Map<String, String> query, String? etag) async {
    final uri = Uri.parse(CloudCatalogSecret.baseUrl).replace(
      path: path,
      queryParameters: {'email': CloudCatalogSecret.email, ...query},
    );
    final headers = {
      'Accept': 'application/json',
      'Accept-Encoding': 'gzip',
      'X-Olympus-Api-Key': CloudCatalogSecret.apiKey,
      'X-Device-Id': CloudCatalogSecret.deviceId,
      'X-Device-Token': CloudCatalogSecret.deviceToken,
    };
    if (etag != null && etag.isNotEmpty) headers['If-None-Match'] = etag;
    final res = await http
        .get(uri, headers: headers)
        .timeout(const Duration(minutes: 3));
    if (res.statusCode == 304) {
      return _CatalogResponse.notModified(etag);
    }
    if (res.statusCode != 200) {
      throw Exception('catalog $path ${res.statusCode}');
    }
    if (res.bodyBytes.isEmpty) {
      throw Exception('catalog $path was empty');
    }
    return _CatalogResponse(
        bytes: _plainJson(res.bodyBytes, res.headers['content-encoding']),
        etag: res.headers['etag']);
  }
}

/// The catalog answers in gzip when asked. Dart leaves that body compressed
/// once Accept-Encoding is set, and a compressed guide was thrown away as
/// "not JSON", so no programmes were stored.
List<int> _plainJson(List<int> bytes, String? encoding) {
  final gzipped = (encoding ?? '').toLowerCase().contains('gzip') ||
      (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b);
  if (!gzipped) return bytes;
  try {
    return gzip.decode(bytes);
  } catch (_) {
    return bytes;
  }
}

class _CatalogResponse {
  _CatalogResponse({required this.bytes, this.etag}) : notModified = false;

  _CatalogResponse.notModified(this.etag)
      : bytes = const [],
        notModified = true;

  final List<int> bytes;
  final String? etag;
  final bool notModified;
}
