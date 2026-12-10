import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/catchup.dart';
import '../models/channel.dart';
import '../models/xtream_category.dart';
import 'cloud_catalog_secret.dart';
import 'playlist_session.dart';

class _CloudLiveBuilt {
  const _CloudLiveBuilt(this.categories, this.channels, this.stamp);

  final List<XtreamCategory> categories;
  final List<Channel> channels;
  final String stamp;
}

/// Parses a catalog response away from the UI thread. [playlistId] is
/// paired with the body because [compute] takes one message.
_CloudLiveBuilt _buildCloudLive(List<String> message) {
  final playlistId = message[0];
  final decoded = jsonDecode(message[1]);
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
          _buildCloudLive, [session.profile.id, response.body]);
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

  Future<_CatalogResponse> _getCatalog(String? etag) async {
    final uri = Uri.parse(CloudCatalogSecret.baseUrl).replace(
      path: '/api/catalog/sync',
      queryParameters: {
        'kind': 'live',
        'email': CloudCatalogSecret.email,
      },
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
      throw Exception('catalog /api/catalog/sync ${res.statusCode}');
    }
    if (res.body.isEmpty) {
      throw Exception('catalog /api/catalog/sync was empty');
    }
    return _CatalogResponse(body: res.body, etag: res.headers['etag']);
  }
}

class _CatalogResponse {
  _CatalogResponse({required this.body, this.etag}) : notModified = false;

  _CatalogResponse.notModified(this.etag)
      : body = '',
        notModified = true;

  final String body;
  final String? etag;
  final bool notModified;
}
