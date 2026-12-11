import '../models/trailer.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/catchup.dart';
import '../models/channel.dart';
import '../models/series_details.dart';
import '../models/xtream_category.dart';
import '../models/xtream_series.dart';
import '../models/vod_details.dart';
import '../l10n/l10n.dart';
import '../utils/constants.dart';
import '../utils/provider_year.dart';
import '../utils/xtream.dart';
import 'plain_reply.dart';
import 'playlist_user_agent.dart';
import 'tuliprox.dart';
import 'xtream_bulk_list.dart';

class XtreamApiService {
  XtreamApiService({
    required String server,
    required this.username,
    required this.password,
    required this.playlistId,
    this.userAgent,
  }) : server = XtreamHelper.normalizeServer(server);

  final String server;
  final String username;
  final String password;

  final String playlistId;

  final String? userAgent;

  Map<String, String> get _headers {
    final agent =
        userAgent ?? PlaylistUserAgent.instance.forPlaylist(playlistId);
    return agent == null ? const {} : {PlaylistUserAgent.header: agent};
  }

  int? maxConnections;

  bool unlimitedConnections = false;

  DateTime? expiryDate;

  Duration? serverTimeOffset;

  String? serverTimeZone;

  Uri _apiUri(String action, [Map<String, String>? extra]) {
    return Uri.parse('$server/player_api.php').replace(queryParameters: {
      'username': username,
      'password': password,
      if (action.isNotEmpty) 'action': action,
      ...?extra,
    });
  }

  Future<dynamic> _getJson(String action, [Map<String, String>? extra]) async {
    final response = await PlainReply.get(
        _apiUri(action, extra), _headers, const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw XtreamHttpError(
          response.statusCode,
          tr('Xtream request to {server} failed: {action} (HTTP {code})', {
            'server': server,
            'action': action,
            'code': response.statusCode
          }));
    }

    return compute(_decodeJsonBody, response.body);
  }

  Future<List<Map<String, dynamic>>> _getList(String action,
      [Map<String, String>? extra]) async {
    final decoded = await _getJson(action, extra);
    if (decoded is! List) return [];
    return decoded.cast<Map<String, dynamic>>();
  }

  Future<({int? max, int? active})> connectionStatus() async {
    final decoded = await _getJson('');
    final info = decoded is Map ? decoded['user_info'] : null;
    if (info is! Map) return (max: null, active: null);
    return (
      max: int.tryParse(info['max_connections']?.toString() ?? ''),
      active: int.tryParse(info['active_cons']?.toString() ?? ''),
    );
  }

  Future<void> authenticate() async {
    final decoded = await _getJson('');
    if (decoded is! Map<String, dynamic>) {
      throw Exception(tr('Unexpected Xtream API response'));
    }
    final userInfo = decoded['user_info'] as Map<String, dynamic>?;
    if (userInfo == null || userInfo['auth'] != 1) {
      throw Exception(tr('Invalid Xtream username/password'));
    }
    final status = userInfo['status'] as String?;
    if (status != 'Active') {
      throw Exception(tr('Xtream account is not active (status: {status})',
          {'status': status}));
    }
    final rawMaxConnections =
        int.tryParse(userInfo['max_connections']?.toString() ?? '');

    maxConnections = (rawMaxConnections != null && rawMaxConnections > 0)
        ? rawMaxConnections
        : null;
    unlimitedConnections = rawMaxConnections == 0;
    final rawExpDate = int.tryParse(userInfo['exp_date']?.toString() ?? '');
    expiryDate = (rawExpDate != null && rawExpDate > 0)
        ? DateTime.fromMillisecondsSinceEpoch(rawExpDate * 1000)
        : null;
    final serverInfo = decoded['server_info'];
    if (serverInfo is Map) {
      Tuliprox.instance.noteServer(server, serverInfo['player_api_path']);
      serverTimeZone = serverInfo['timezone']?.toString();
      serverTimeOffset = serverTimeOffsetFrom(serverInfo);
      if (serverTimeOffset != null) {
        debugPrint('Catchup: server tz=$serverTimeZone '
            'offset=${formatServerOffset(serverTimeOffset!)}');
      }
    }
  }

  static Duration? serverTimeOffsetFrom(Map serverInfo) {
    final local = DateTime.tryParse(
        '${serverInfo['time_now'] ?? ''}'.trim().replaceFirst(' ', 'T'));
    final epoch = int.tryParse('${serverInfo['timestamp_now'] ?? ''}'.trim());
    if (local == null || epoch == null) return null;
    final asUtc = DateTime.utc(local.year, local.month, local.day, local.hour,
        local.minute, local.second);
    final diff = asUtc.difference(
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true));
    final quarters = (diff.inSeconds / 900).round();
    return Duration(minutes: quarters * 15);
  }

  static String formatServerOffset(Duration d) {
    final sign = d.isNegative ? '-' : '+';
    final m = d.inMinutes.abs();
    return '$sign${(m ~/ 60).toString().padLeft(2, '0')}:'
        '${(m % 60).toString().padLeft(2, '0')}';
  }

  List<XtreamCategory> _toCategories(List<Map<String, dynamic>> raw) => raw
      .map((c) => XtreamCategory(
            id: c['category_id']?.toString() ?? '',
            name: c['category_name']?.toString() ?? 'Uncategorized',
          ))
      .where((c) => c.id.isNotEmpty)
      .toList();

  Future<List<XtreamGuideListing>> shortGuide(Iterable<String> streamIds,
      {int workers = 20}) async {
    final ids = streamIds.where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final minStop = now - AppConstants.epgPastRetention.inMilliseconds;
    final maxStart = now + AppConstants.epgFutureWindow.inMilliseconds;
    final out = <XtreamGuideListing>[];
    var next = 0;
    var failed = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= ids.length) return;
        try {

          final response = await PlainReply.get(
              _apiUri('get_short_epg', {
                'stream_id': ids[i],
                'limit': '120',
              }),
              _headers,
              const Duration(seconds: 30));
          if (response.statusCode != 200) {
            failed++;
            continue;
          }
          final decoded = jsonDecode(response.body);
          final raw = decoded is Map ? decoded['epg_listings'] : null;
          if (raw is! List) continue;
          for (final item in raw) {
            if (item is! Map) continue;
            final listing = _listingFrom(item, minStop: minStop, maxStart: maxStart);
            if (listing != null) out.add(listing);
          }
        } catch (e) {
          failed++;
          if (failed <= 3) {
            debugPrint('Xtream short guide: stream ${ids[i]} failed: $e');
          }
        }
        if (i > 0 && i % 500 == 0) {
          debugPrint('Xtream short guide: $i of ${ids.length}');
        }
      }
    }

    final pool = ids.length < workers ? ids.length : workers;
    await Future.wait([for (var n = 0; n < pool; n++) worker()]);
    debugPrint('Xtream short guide: ${out.length} programmes for '
        '${ids.length} stream(s), $failed failed');
    return out;
  }

  XtreamGuideListing? _listingFrom(Map item,
      {required int minStop, required int maxStart}) {
    final channelId = '${item['channel_id'] ?? ''}'.trim();
    if (channelId.isEmpty) return null;
    final start = _epochMs(item['start_timestamp']) ?? _epochMs(item['start']);
    final stop = _epochMs(item['stop_timestamp']) ?? _epochMs(item['end']);
    if (start == null || stop == null || stop <= start) return null;
    if (stop <= minStop || start >= maxStart) return null;
    final title = _guideText(item['title']);
    if (title.isEmpty) return null;
    final description = _guideText(item['description']);
    return XtreamGuideListing(
      channelId: channelId,
      startMs: start,
      stopMs: stop,
      title: title,
      description: description.isEmpty ? null : description,
    );
  }

  int? _epochMs(Object? raw) {
    final text = '${raw ?? ''}'.trim();
    if (text.isEmpty) return null;
    final n = int.tryParse(text);
    if (n != null && n > 0) {
      return n < 100000000000 ? n * 1000 : n;
    }
    final parsed = DateTime.tryParse(text.replaceFirst(' ', 'T'));
    return parsed?.toUtc().millisecondsSinceEpoch;
  }

  Future<List<XtreamCategory>> getLiveCategories() =>
      _getList('get_live_categories').then(_toCategories);

  Future<List<XtreamCategory>> getVodCategories() =>
      _getList('get_vod_categories').then(_toCategories);

  Future<List<XtreamCategory>> getSeriesCategories() =>
      _getList('get_series_categories').then(_toCategories);

  Future<List<Channel>> liveChannelsFromList(
      XtreamBulkList list, Map<String, String> categoryNames) {
    return compute(
      _liveChannelsFromFile,
      _LiveFileArgs(
        path: list.path,
        charset: list.charset,
        categoryNames: categoryNames,
        server: server,
        username: username,
        password: password,
        playlistId: playlistId,
      ),
    );
  }

  Future<List<Channel>> getLiveStreams(
      {required Map<String, String> categoryNames}) async {
    final raw = await _getList('get_live_streams');

    return compute(
      _buildLiveChannels,
      _LiveStreamsArgs(
        raw: raw,
        categoryNames: categoryNames,
        server: server,
        username: username,
        password: password,
        playlistId: playlistId,
      ),
    );
  }

  Future<XtreamBulkList> downloadList(String action,
          {bool Function()? stop,
          void Function(int bytes)? progress,
          void Function(int received, int? total, int items)? detail}) =>
      XtreamBulkList.download(_apiUri(action),
          name: action,

          headers: PlainReply.isPlain(_apiUri(action))
              ? {..._headers, ...PlainReply.identity}
              : _headers,
          stop: stop,
          progress: progress,
          detail: detail);

  Future<List<Channel>> vodFromList(
          XtreamBulkList list, String categoryId, String categoryName) =>
      compute(
          _vodFromList,
          _VodListArgs(
            path: list.path,
            runs: list.runsOf(categoryId),
            charset: list.charset,
            categoryName: categoryName,
            server: server,
            username: username,
            password: password,
            playlistId: playlistId,
          ));

  Future<List<XtreamSeries>> seriesFromList(
          XtreamBulkList list, String categoryId) =>
      compute(
          _seriesFromList,
          _SeriesListArgs(
            path: list.path,
            runs: list.runsOf(categoryId),
            charset: list.charset,
            categoryId: categoryId,
            playlistId: playlistId,
          ));

  Future<(List<Channel>, String)> getVodStreamsSigned(
      String categoryId, String categoryName) async {
    final body = await _getBody('get_vod_streams', {'category_id': categoryId});
    return compute(
        _vodFromBody,
        _VodBodyArgs(
          body: body,
          categoryName: categoryName,
          server: server,
          username: username,
          password: password,
          playlistId: playlistId,
        ));
  }

  Future<(List<XtreamSeries>, String)> getSeriesForCategorySigned(
      String categoryId) async {
    final body = await _getBody('get_series', {'category_id': categoryId});
    return compute(
        _seriesFromBody,
        _SeriesBodyArgs(
            body: body, categoryId: categoryId, playlistId: playlistId));
  }

  Future<String> _getBody(String action, Map<String, String> extra) async {
    final response = await PlainReply.get(
        _apiUri(action, extra), _headers, const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw XtreamHttpError(
          response.statusCode,
          tr('Xtream request to {server} failed: {action} (HTTP {code})', {
            'server': server,
            'action': action,
            'code': response.statusCode
          }));
    }
    return response.body;
  }

  Future<List<Channel>> getVodStreams(
      String categoryId, String categoryName) async {
    final raw = await _getList('get_vod_streams', {'category_id': categoryId});

    return compute(
      _buildVodChannels,
      _VodStreamsArgs(
        raw: raw,
        categoryName: categoryName,
        server: server,
        username: username,
        password: password,
        playlistId: playlistId,
      ),
    );
  }

  Future<String?> getVodDescription(String streamId) async =>
      (await getVodInfo(streamId)).plot;

  Future<VodDetails> getVodInfo(String streamId) async {
    final decoded = await _getJson('get_vod_info', {'vod_id': streamId});
    if (decoded is! Map<String, dynamic>) return VodDetails.empty;
    final info = decoded['info'];
    if (info is! Map) return VodDetails.empty;
    return VodDetails(
      trailers: TrailerLinks.fromMetadata(info),
      plot: _nonEmpty(info['plot']) ?? _nonEmpty(info['description']),
      posterUrl: _httpUrl(info['cover_big']) ?? _httpUrl(info['movie_image']),
      backdropUrls: backdropUrlsOf(info['backdrop_path']),
      genre: _nonEmpty(info['genre']),
      cast: _nonEmpty(info['cast']) ?? _nonEmpty(info['actors']),
      director: _nonEmpty(info['director']),
      releaseDate:
          _nonEmpty(info['releasedate']) ?? _nonEmpty(info['release_date']),
      durationSeconds: _durationSeconds(info),
      rating: _rating(info['rating']),
    );
  }

  static String? _httpUrl(Object? raw) {
    final s = _nonEmpty(raw);
    return (s != null && s.startsWith('http')) ? s : null;
  }

  static List<String> backdropUrlsOf(Object? raw) {
    final out = <String>[];
    if (raw is List) {
      for (final b in raw) {
        final url = _httpUrl(b);
        if (url != null) out.add(url);
      }
    } else {
      final url = _httpUrl(raw);
      if (url != null) out.add(url);
    }
    return out;
  }

  Future<List<XtreamSeries>> getSeriesForCategory(String categoryId) async {
    final raw = await _getList('get_series', {'category_id': categoryId});

    return compute(_buildSeriesItems,
        _SeriesArgs(raw: raw, categoryId: categoryId, playlistId: playlistId));
  }

  Future<SeriesEpisodesResult> getSeriesEpisodes(
    int seriesId,
    String seriesName, {

    bool plotOnly = false,
  }) async {
    final decoded =
        await _getJson('get_series_info', {'series_id': '$seriesId'});
    if (decoded is! Map<String, dynamic>) {
      return (episodes: <int, List<Channel>>{}, plot: null, details: null);
    }

    final info = decoded['info'];
    final rawPlot = info is Map ? info['plot']?.toString() : null;
    final plot = (rawPlot != null && rawPlot.isNotEmpty) ? rawPlot : null;
    if (plotOnly) {

      return (
        episodes: <int, List<Channel>>{},
        plot: plot,
        details: info is Map
            ? SeriesDetails(backdropUrls: backdropUrlsOf(info['backdrop_path']))
            : null,
      );
    }

    final episodeDetails = <String, EpisodeDetails>{};
    final result = <int, List<Channel>>{};
    final episodesByS = decoded['episodes'];
    if (episodesByS is Map) {
      episodesByS.forEach((seasonKey, episodeList) {
        final season = int.tryParse(seasonKey.toString()) ?? 0;
        if (episodeList is! List) return;
        final channels = <Channel>[];
        for (final raw in episodeList) {
          if (raw is! Map) continue;
          final episode = raw;
          final episodeId = episode['id'];
          final ext = episode['container_extension']?.toString() ?? 'mp4';
          final episodeNum = episode['episode_num']?.toString() ?? '?';
          final title = episode['title']?.toString() ?? 'Episode $episodeNum';

          final info = episode['info'];
          final stillUrl = info is Map ? info['movie_image']?.toString() : null;
          final rawId = 'xt_ep_$episodeId';
          final id = '$playlistId::$rawId';
          channels.add(Channel(
            id: id,
            rawId: rawId,
            playlistId: playlistId,
            name: 'S${season}E$episodeNum — $title',
            group: seriesName,
            url: '$server/series/$username/$password/$episodeId.$ext',
            logoUrl:
                (stillUrl != null && stillUrl.isNotEmpty) ? stillUrl : null,
          ));
          episodeDetails[id] = EpisodeDetails(
            season: season,
            episodeNumber: int.tryParse(episodeNum),
            title: episode['title']?.toString(),
            plot: info is Map ? _nonEmpty(info['plot']) : null,
            durationSeconds: info is Map ? _durationSeconds(info) : null,
            airDate: info is Map
                ? (_nonEmpty(info['releasedate']) ??
                    _nonEmpty(info['air_date']))
                : null,
            rating: info is Map ? _rating(info['rating']) : null,
          );
        }
        result[season] = channels;
      });
    }

    final seasonNames = <int, String>{};
    final seasons = decoded['seasons'];
    if (seasons is List) {
      for (final s in seasons) {
        if (s is! Map) continue;
        final number = int.tryParse(s['season_number']?.toString() ?? '');
        final name = _nonEmpty(s['name']);
        if (number != null && name != null) seasonNames[number] = name;
      }
    }

    SeriesDetails? details;
    if (info is Map) {
      final backdrops = backdropUrlsOf(info['backdrop_path']);
      details = SeriesDetails(
        trailers: TrailerLinks.fromMetadata(info),
        backdropUrls: backdrops,
        coverUrl: _nonEmpty(info['cover']),
        genre: _nonEmpty(info['genre']),
        cast: _nonEmpty(info['cast']),
        director: _nonEmpty(info['director']),
        releaseDate:
            _nonEmpty(info['releaseDate']) ?? _nonEmpty(info['release_date']),
        rating: _rating(info['rating']),
        episodeRunTimeMinutes:
            int.tryParse(info['episode_run_time']?.toString() ?? ''),
        seasonNames: seasonNames,
        episodes: episodeDetails,
      );
    } else {
      details =
          SeriesDetails(seasonNames: seasonNames, episodes: episodeDetails);
    }

    return (episodes: result, plot: plot, details: details);
  }

  static String? _nonEmpty(Object? raw) {
    final s = raw?.toString().trim();
    return (s == null || s.isEmpty || s == 'null') ? null : s;
  }

  static String? _rating(Object? raw) {
    final s = _nonEmpty(raw);
    if (s == null) return null;
    final value = double.tryParse(s);
    if (value == null || value <= 0) return null;
    return value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
  }

  static int? _durationSeconds(Map info) {
    final secs = int.tryParse(info['duration_secs']?.toString() ?? '');
    if (secs != null && secs > 0) return secs < 300 ? secs * 60 : secs;
    final raw = _nonEmpty(info['duration']);
    if (raw == null) return null;
    final parts = raw.trim().split(':').map(int.tryParse).toList();
    if (parts.isEmpty || parts.any((p) => p == null)) return null;
    final int total;
    if (parts.length == 1) {
      total = parts[0]! * 60;
    } else if (parts.length == 2) {

      total = parts[0]! <= 4
          ? parts[0]! * 3600 + parts[1]! * 60
          : parts[0]! * 60 + parts[1]!;
    } else {
      total = parts.fold(0, (t, p) => t * 60 + p!);
    }
    return total > 0 ? total : null;
  }
}

dynamic _decodeJsonBody(String body) => jsonDecode(body);

class _LiveFileArgs {
  const _LiveFileArgs({
    required this.path,
    required this.charset,
    required this.categoryNames,
    required this.server,
    required this.username,
    required this.password,
    required this.playlistId,
  });
  final String path;
  final String charset;
  final Map<String, String> categoryNames;
  final String server;
  final String username;
  final String password;
  final String playlistId;
}

List<Channel> _liveChannelsFromFile(_LiveFileArgs args) {
  final bytes = File(args.path).readAsBytesSync();
  final encoding = Encoding.getByName(args.charset) ?? utf8;
  final decoded = jsonDecode(encoding.decode(bytes));
  if (decoded is! List) return [];
  final raw = <Map<String, dynamic>>[
    for (final item in decoded)
      if (item is Map) item.cast<String, dynamic>(),
  ];
  return _buildLiveChannels(_LiveStreamsArgs(
    raw: raw,
    categoryNames: args.categoryNames,
    server: args.server,
    username: args.username,
    password: args.password,
    playlistId: args.playlistId,
  ));
}

class _LiveStreamsArgs {
  const _LiveStreamsArgs({
    required this.raw,
    required this.categoryNames,
    required this.server,
    required this.username,
    required this.password,
    required this.playlistId,
  });
  final List<Map<String, dynamic>> raw;
  final Map<String, String> categoryNames;
  final String server;
  final String username;
  final String password;
  final String playlistId;
}

int xtreamCatchupDays(Map item) {
  if (int.tryParse('${item['tv_archive'] ?? ''}'.trim()) != 1) return 0;
  final days = int.tryParse('${item['tv_archive_duration'] ?? ''}'.trim());
  if (days == null) return 0;
  return days.clamp(0, 30);
}

List<Channel> _buildLiveChannels(_LiveStreamsArgs args) {
  return args.raw.map((item) {
    final streamId = item['stream_id'];
    final epgChannelId = item['epg_channel_id']?.toString();
    final rawId = (epgChannelId != null && epgChannelId.isNotEmpty)
        ? epgChannelId
        : 'xt_live_$streamId';
    final categoryId = item['category_id']?.toString() ?? '';
    final days = xtreamCatchupDays(item);
    final added = int.tryParse(item['added']?.toString() ?? '');
    return Channel(
      id: '${args.playlistId}::$rawId',
      rawId: rawId,
      playlistId: args.playlistId,
      name: item['name']?.toString() ?? 'Unnamed Channel',
      group: args.categoryNames[categoryId] ?? 'Uncategorized',

      url: '${args.server}/live/${args.username}/${args.password}/$streamId.ts',
      logoUrl: item['stream_icon']?.toString(),
      streamId: streamId?.toString(),

      number: Channel.numberFrom(item['num']),
      catchupDays: days,
      catchupKind: days > 0 ? CatchupKind.xc : null,

      addedAt: (added != null && added > 0)
          ? DateTime.fromMillisecondsSinceEpoch(added * 1000)
          : null,
    );
  }).toList();
}

class _VodStreamsArgs {
  const _VodStreamsArgs({
    required this.raw,
    required this.categoryName,
    required this.server,
    required this.username,
    required this.password,
    required this.playlistId,
  });
  final List<Map<String, dynamic>> raw;
  final String categoryName;
  final String server;
  final String username;
  final String password;
  final String playlistId;
}

List<Channel> _buildVodChannels(_VodStreamsArgs args) {
  return args.raw.map((item) {
    final streamId = item['stream_id'];
    final ext = item['container_extension']?.toString() ?? 'mp4';
    final rating = item['rating']?.toString();
    final added = int.tryParse(item['added']?.toString() ?? '');
    final tmdbId = item['tmdb']?.toString();

    final backdrops = XtreamApiService.backdropUrlsOf(item['backdrop_path']);
    final rawId = 'xt_vod_$streamId';
    return Channel(
      id: '${args.playlistId}::$rawId',
      rawId: rawId,
      playlistId: args.playlistId,
      name: item['name']?.toString() ?? 'Unnamed Movie',
      group: args.categoryName,
      url:
          '${args.server}/movie/${args.username}/${args.password}/$streamId.$ext',
      logoUrl: item['stream_icon']?.toString(),
      rating: (rating != null && rating.isNotEmpty && rating != '0')
          ? rating
          : null,
      addedAt: (added != null && added > 0)
          ? DateTime.fromMillisecondsSinceEpoch(added * 1000)
          : null,
      tmdbId: (tmdbId != null && tmdbId.isNotEmpty && tmdbId != '0')
          ? tmdbId
          : null,
      providerYear: providerYearOfItem(item),
      providerBackdropUrl: backdrops.isEmpty ? null : backdrops.first,
    );
  }).toList();
}

class _SeriesArgs {
  const _SeriesArgs(
      {required this.raw, required this.categoryId, required this.playlistId});
  final List<Map<String, dynamic>> raw;
  final String categoryId;
  final String playlistId;
}

List<XtreamSeries> _buildSeriesItems(_SeriesArgs args) {
  return args.raw.map((item) {
    final rating = item['rating']?.toString();

    final lastModified = int.tryParse(item['last_modified']?.toString() ?? '');
    final tmdbId = item['tmdb']?.toString();

    final backdrops = XtreamApiService.backdropUrlsOf(item['backdrop_path']);
    return XtreamSeries(
      seriesId: int.parse(item['series_id'].toString()),
      playlistId: args.playlistId,
      name: item['name']?.toString() ?? 'Unnamed Series',
      categoryId: args.categoryId,
      coverUrl: item['cover']?.toString(),
      rating: (rating != null && rating.isNotEmpty && rating != '0')
          ? rating
          : null,
      addedAt: (lastModified != null && lastModified > 0)
          ? DateTime.fromMillisecondsSinceEpoch(lastModified * 1000)
          : null,
      tmdbId: (tmdbId != null && tmdbId.isNotEmpty && tmdbId != '0')
          ? tmdbId
          : null,
      providerYear: providerYearOfItem(item),
      providerBackdropUrl: backdrops.isEmpty ? null : backdrops.first,
    );
  }).toList();
}

List<Map<String, dynamic>> _entriesOf(Object? decoded) => decoded is List
    ? [
        for (final item in decoded)
          if (item is Map<String, dynamic>) item
      ]
    : <Map<String, dynamic>>[];

String _md5Of(String body) => md5.convert(utf8.encode(body)).toString();

class _VodBodyArgs {
  const _VodBodyArgs({
    required this.body,
    required this.categoryName,
    required this.server,
    required this.username,
    required this.password,
    required this.playlistId,
  });
  final String body;
  final String categoryName;
  final String server;
  final String username;
  final String password;
  final String playlistId;
}

(List<Channel>, String) _vodFromBody(_VodBodyArgs a) => (
      _buildVodChannels(_VodStreamsArgs(
        raw: _entriesOf(jsonDecode(a.body)),
        categoryName: a.categoryName,
        server: a.server,
        username: a.username,
        password: a.password,
        playlistId: a.playlistId,
      )),
      _md5Of(a.body),
    );

class _SeriesBodyArgs {
  const _SeriesBodyArgs(
      {required this.body, required this.categoryId, required this.playlistId});
  final String body;
  final String categoryId;
  final String playlistId;
}

(List<XtreamSeries>, String) _seriesFromBody(_SeriesBodyArgs a) => (
      _buildSeriesItems(_SeriesArgs(
          raw: _entriesOf(jsonDecode(a.body)),
          categoryId: a.categoryId,
          playlistId: a.playlistId)),
      _md5Of(a.body),
    );

class _VodListArgs {
  const _VodListArgs({
    required this.path,
    required this.runs,
    required this.charset,
    required this.categoryName,
    required this.server,
    required this.username,
    required this.password,
    required this.playlistId,
  });
  final String path;
  final Int64List runs;
  final String charset;
  final String categoryName;
  final String server;
  final String username;
  final String password;
  final String playlistId;
}

List<Channel> _vodFromList(_VodListArgs a) => _buildVodChannels(_VodStreamsArgs(
      raw: XtreamBulkList.readEntries(a.path, a.runs, a.charset),
      categoryName: a.categoryName,
      server: a.server,
      username: a.username,
      password: a.password,
      playlistId: a.playlistId,
    ));

class _SeriesListArgs {
  const _SeriesListArgs({
    required this.path,
    required this.runs,
    required this.charset,
    required this.categoryId,
    required this.playlistId,
  });
  final String path;
  final Int64List runs;
  final String charset;
  final String categoryId;
  final String playlistId;
}

List<XtreamSeries> _seriesFromList(_SeriesListArgs a) =>
    _buildSeriesItems(_SeriesArgs(
        raw: XtreamBulkList.readEntries(a.path, a.runs, a.charset),
        categoryId: a.categoryId,
        playlistId: a.playlistId));

class XtreamGuideListing {
  const XtreamGuideListing({
    required this.channelId,
    required this.startMs,
    required this.stopMs,
    required this.title,
    this.description,
  });

  final String channelId;
  final int startMs;
  final int stopMs;
  final String title;
  final String? description;
}

final RegExp _base64Text = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

String _guideText(Object? raw) {
  final text = '${raw ?? ''}'.trim();
  if (text.length < 4 || text.contains(' ') || !_base64Text.hasMatch(text)) {
    return text;
  }
  try {
    var padded = text;
    final mod = padded.length % 4;
    if (mod != 0) padded += '=' * (4 - mod);
    final decoded = utf8.decode(base64.decode(padded)).trim();
    if (decoded.isEmpty) return text;
    for (final c in decoded.codeUnits) {
      if (c < 32 && c != 10 && c != 13 && c != 9) return text;
    }
    return decoded;
  } catch (_) {
    return text;
  }
}

class XtreamHttpError implements Exception {
  const XtreamHttpError(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => 'Exception: $message';
}
