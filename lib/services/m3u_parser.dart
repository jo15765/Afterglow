import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../models/catchup.dart';
import '../models/channel.dart';
import '../models/stream_drm.dart';
import '../l10n/l10n.dart';
import 'playlist_dns.dart';

({int count, List<int> hold}) _countExtinf(List<int> hold, List<int> piece) {
  const marker = <int>[0x23, 0x45, 0x58, 0x54, 0x49, 0x4E, 0x46];
  final n = hold.length + piece.length;
  int at(int i) => i < hold.length ? hold[i] : piece[i - hold.length];
  var count = 0;
  for (var i = 0; i + marker.length <= n; i++) {
    var match = true;
    for (var j = 0; j < marker.length; j++) {
      if (at(i + j) != marker[j]) {
        match = false;
        break;
      }
    }
    if (!match) continue;
    count++;
    i += marker.length - 1;
  }
  final keep = marker.length - 1;
  return (
    count: count,
    hold: n <= keep
        ? [for (var i = 0; i < n; i++) at(i)]
        : [for (var i = n - keep; i < n; i++) at(i)],
  );
}

class M3uParser {

  static String groupCategory(String title) {
    final lower = title.toLowerCase();
    if (lower.contains('series') || lower.contains('show')) return 'series';
    if (lower.contains('vod') || lower.contains('movie')) return 'vod';
    return 'tv';
  }

  static String entryCategory(String url, String group, [String name = '']) =>
      tabOf(url, name, groupCategory(group));

  static String tabOf(String url, String name, String groupTab) {
    final xtream = xtreamOnDemandTab(url);
    if (xtream != null) return xtream;
    if (groupTab == 'tv') return 'tv';
    if (onDemandLink(url) || _episodeName.hasMatch(name)) return groupTab;
    return liveLink(url) ? 'tv' : groupTab;
  }

  static bool onDemandLink(String url) {
    final path = _pathOf(url);
    final dot = path.lastIndexOf('.');
    if (dot > path.lastIndexOf('/') &&
        _fileExtensions.contains(path.substring(dot + 1))) {
      return true;
    }
    for (final marker in _onDemandPaths) {
      if (path.contains(marker)) return true;
    }
    return false;
  }

  static bool liveLink(String url) {
    final path = _pathOf(url);
    if (path.endsWith('.ts') || path.endsWith('.m3u8')) return true;
    for (final marker in _livePaths) {
      if (path.contains(marker)) return true;
    }
    final scheme = path.indexOf('://');
    final slash = path.indexOf('/', scheme < 0 ? 0 : scheme + 3);
    if (slash < 0) return false;
    final parts = path.substring(slash + 1).split('/');
    return parts.length == 3 &&
        parts[0].isNotEmpty &&
        parts[1].isNotEmpty &&
        _digits.hasMatch(parts[2]);
  }

  static const _livePaths = ['/live/', '/proxy/ts/', '/proxy/hls/'];
  static final RegExp _digits = RegExp(r'^\d+$');

  static String _pathOf(String url) {
    var end = url.length;
    final query = url.indexOf('?');
    if (query >= 0) end = query;
    final hash = url.indexOf('#');
    if (hash >= 0 && hash < end) end = hash;
    return url.substring(0, end).toLowerCase();
  }

  static const _fileExtensions = {
    'mkv', 'mp4', 'avi', 'mov', 'm4v', 'wmv', 'flv', 'webm', 'mpg', 'mpeg',
    'divx', 'xvid', 'ogv', '3gp', 'vob', 'm2ts', 'mk3d', 'ogm', 'asf', 'rmvb',
  };

  static const _onDemandPaths = [
    '/movie/', '/series/', '/vod/', '/videos/', '/library/parts/',
  ];

  static final RegExp _episodeName = RegExp(
      r'\b[Ss]\d{1,4}[\s._\-]*[Ee][Pp]?\s*\d{1,4}(?!\d)|\b\d{1,2}[xX]\d{1,3}\b');

  static String? xtreamOnDemandTab(String url) {
    for (final (marker, tab) in const [
      ('/movie/', 'vod'),
      ('/series/', 'series'),
    ]) {
      final at = url.indexOf(marker);
      if (at < 0) continue;
      final rest = url.substring(at + marker.length).split('/');
      if (rest.length == 3 &&
          rest[0].isNotEmpty &&
          rest[1].isNotEmpty &&
          _xtreamFile.hasMatch(rest[2])) {
        return tab;
      }
    }
    return null;
  }

  static final RegExp _xtreamFile = RegExp(r'^\d+\.[A-Za-z0-9]+$');

  static Channel withCatalogType(Channel channel) => channel.copyWith(
      onDemand:
          entryCategory(channel.url, channel.group, channel.name) != 'tv');

  static String? titleOf(String line) {
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      if (c == 0x22) {
        quoted = !quoted;
      } else if (c == 0x2C && !quoted) {
        return line.substring(i + 1).trim();
      }
    }
    final last = line.lastIndexOf(',');
    return last == -1 ? null : line.substring(last + 1).trim();
  }

  static Map<String, String> attributesOf(String line) {
    final out = <String, String>{};
    var from = 0;
    while (true) {
      final eq = line.indexOf('="', from);
      if (eq < 0) break;
      var start = eq;
      while (start > from && _isKeyChar(line.codeUnitAt(start - 1))) {
        start--;
      }
      if (start == eq) {
        from = eq + 1;
        continue;
      }
      final end = line.indexOf('"', eq + 2);
      if (end < 0) break;
      out[line.substring(start, eq).toLowerCase()] =
          line.substring(eq + 2, end);
      from = end + 1;
    }
    return out;
  }

  static bool _isKeyChar(int c) =>
      (c >= 0x61 && c <= 0x7A) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x30 && c <= 0x39) ||
      c == 0x5F ||
      c == 0x2D;

  static final RegExp _xcUrlPattern =
      RegExp(r'^https?://[^/]+/(live/)?[^/]+/[^/]+/\d+(\.(ts|m3u8))?$');

  static List<String> guideUrlsOf(Map<String, String> header) => {
        for (final key in const ['url-tvg', 'x-tvg-url', 'tvg-url'])
          for (final part in (header[key] ?? '').split(','))
            if (part
                .trim()
                .startsWith(RegExp(r'https?://', caseSensitive: false)))
              part.trim(),
      }.toList();

  static Future<List<String>> fetchHeaderGuideUrls(String url,
      {Duration limit = const Duration(seconds: 30), String? userAgent}) async {
    final client = http.Client();
    try {
      final Stream<List<int>> bytes;
      if (Uri.tryParse(url)?.scheme == 'file') {
        bytes = File.fromUri(Uri.parse(url)).openRead();
      } else {
        final response =
            await client.send(_request(url, userAgent)).timeout(limit);
        if (response.statusCode != 200) {
          throw M3uHttpError(Uri.parse(url).host, response.statusCode);
        }
        bytes = response.stream;
      }
      final lines = bytes
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());

      await for (final raw in lines.timeout(limit)) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        return line.startsWith('#EXTM3U')
            ? guideUrlsOf(attributesOf(line))
            : const <String>[];
      }
      return const <String>[];
    } finally {
      client.close();
    }
  }

  static ({int days, CatchupKind? kind, String? source}) catchupOf(
      Map<String, String> attrs, Map<String, String> header,
      {required String url, required bool onDemand}) {
    const none = (days: 0, kind: null, source: null);
    if (onDemand) return none;
    String? pick(List<String> keys) {
      for (final map in [attrs, header]) {
        for (final k in keys) {
          final v = map[k]?.trim();
          if (v != null && v.isNotEmpty) return v;
        }
      }
      return null;
    }

    final type = pick(const ['catchup', 'catchup-type'])?.toLowerCase();
    final source = pick(const ['catchup-source']);
    final rawDays = pick(const ['catchup-days', 'tvg-rec', 'timeshift']);
    var days = rawDays == null ? null : int.tryParse(rawDays);
    if (type == null && (days == null || days <= 0)) return none;
    CatchupKind? kind = switch (type) {
      null => null,
      'default' => CatchupKind.defaultKind,
      'append' => CatchupKind.append,
      'shift' => CatchupKind.shift,
      'flussonic' || 'flussonic-hls' || 'fs' => CatchupKind.flussonic,
      'flussonic-ts' || 'fs-ts' => CatchupKind.flussonicTs,
      'xc' => CatchupKind.xc,
      _ => null,
    };
    if (type != null && kind == null) return none;
    kind ??= _xcUrlPattern.hasMatch(url.trim())
        ? CatchupKind.xc
        : source != null
            ? CatchupKind.defaultKind
            : CatchupKind.shift;
    days ??= 7;
    days = days.clamp(0, 30);
    if (days == 0) return none;
    return (days: days, kind: kind, source: source);
  }

  static Future<M3uList> fetchAndParseInBackground(String url,
      {required String playlistId,
      String? saveTo,
      Set<String> favorites = const {},
      Map<String, String> epgOverrides = const {},
      void Function(int bytes)? onProgress,
      void Function(int received, int? total, int items)? onDetail,
      String? userAgent}) async {

    final route = await PlaylistDns.instance.routeFor(playlistId);
    final progress = ReceivePort();
    progress.listen((message) {
      if (message is List && message.length >= 3) {
        final received = message[0] as int;
        final total = message[1] as int;
        final items = message[2] as int;
        onProgress?.call(received);
        onDetail?.call(received, total < 0 ? null : total, items);
      } else if (message is int) {
        onProgress?.call(message);
      }
    });
    try {
      return await _runInIsolate(url, playlistId, saveTo, progress.sendPort,
          favorites, epgOverrides, route, userAgent);
    } catch (e) {
      throw friendlyError(e);
    } finally {
      progress.close();
    }
  }

  static Object friendlyError(Object e) => switch (e) {
        M3uHttpError() => Exception(tr(
            'Failed to load playlist from {host} (HTTP {code})',
            {'host': e.host, 'code': e.code})),
        M3uStalledError() => Exception(tr(
            'The server stopped sending the playlist after {mb} MB. Try again later.',
            {'mb': e.bytes >> 20})),
        M3uNoAnswerError() => Exception(tr(
            'The server did not answer within {s} seconds.',
            {'s': firstByteLimit.inSeconds})),

        http.ClientException() when e.message.contains('before full header') =>
          Exception(tr('The server closed the connection without answering.')),
        http.ClientException() => Exception(e.message),

        PathNotFoundException() => Exception(tr(
            'The playlist file is no longer on this device. Choose it again in Playlist Manager.')),
        _ => e,
      };

  static Future<M3uList> _runInIsolate(
          String url,
          String playlistId,
          String? saveTo,
          SendPort progress,
          Set<String> favorites,
          Map<String, String> epgOverrides,
          PlaylistNetRoute? route,
          String? userAgent) =>
      Isolate.run(() async {

        PlaylistDns.installRoute(route);
        var guides = const <String>[];
        ({String? path})? playerApi;
        final channels = Channel.withUniqueIds(await fetchAndParse(url,
            playlistId: playlistId,
            saveTo: saveTo,
            userAgent: userAgent,
            onDetail: (received, total, items) =>
                progress.send(<int>[received, total ?? -1, items]),
            onGuides: (urls) => guides = urls,
            onPlayerApi: (path) => playerApi = (path: path)));
        for (final c in channels) {
          c.isFavorite = favorites.contains(c.id);
          c.epgIdOverride = epgOverrides[c.rawId];
        }
        return M3uList(channels, guideUrls: guides, playerApi: playerApi);
      });

  static const firstByteLimit = Duration(seconds: 60);

  static const stallLimit = Duration(seconds: 60);

  static Future<List<Channel>> fetchAndParse(String url,
      {required String playlistId,
      String? saveTo,
      String? userAgent,
      void Function(int bytes)? onBytes,
      void Function(int received, int? total, int items)? onDetail,
      Duration stall = stallLimit,
      Future<void>? Function(Channel entry)? onEntry,
      void Function(List<String> urls)? onGuides,
      void Function(String? path)? onPlayerApi}) async {
    final part = saveTo == null ? null : File('$saveTo.part');
    final sink = part?.openWrite();
    int? downloadTotal;
    Future<List<Channel>> parse(Stream<List<int>> bytes,
        {String? headerPath}) async {
      final state = _ParseState(playlistId: playlistId, keep: onEntry == null);
      var received = 0;
      var items = 0;
      var markerTail = const <int>[];
      final sinceReport = Stopwatch()..start();
      final lines = bytes
          .timeout(stall, onTimeout: (events) {
            events.addError(M3uStalledError(received));
            events.close();
          })
          .map((chunk) {
            sink?.add(chunk);
            received += chunk.length;
            if (onDetail != null) {
              final counted = _countExtinf(markerTail, chunk);
              items += counted.count;
              markerTail = counted.hold;
            }
            if ((onBytes != null || onDetail != null) &&
                sinceReport.elapsedMilliseconds >= 1000) {
              sinceReport.reset();
              onBytes?.call(received);
              onDetail?.call(received, downloadTotal, items);
            }
            return chunk;
          })
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());
      await for (final line in lines) {
        final entry = state.consumeLine(line);
        if (entry == null || onEntry == null) continue;
        final pending = onEntry(entry);
        if (pending != null) await pending;
      }
      if (sink != null) {
        await sink.close();
        await part!.rename(saveTo!);
      }
      onGuides?.call(guideUrlsOf(state._headerAttrs));
      onPlayerApi
          ?.call(headerPath ?? state._headerAttrs['x-tuliprox-player-api']);
      return state.channels;
    }

    final client = http.Client();
    try {
      if (Uri.tryParse(url)?.scheme == 'file') {
        return await parse(File.fromUri(Uri.parse(url)).openRead());
      }
      final streamedResponse = await client
          .send(_request(url, userAgent))
          .timeout(firstByteLimit, onTimeout: () => throw M3uNoAnswerError());

      if (streamedResponse.statusCode != 200) {
        throw M3uHttpError(Uri.parse(url).host, streamedResponse.statusCode);
      }
      downloadTotal =
          int.tryParse(streamedResponse.headers['content-length'] ?? '');
      return await parse(streamedResponse.stream,
          headerPath: streamedResponse.headers['x-tuliprox-player-api-path']);
    } catch (_) {
      if (sink != null) {
        await sink.close().catchError((_) {});
        if (await part!.exists()) await part.delete();
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  static http.Request _request(String url, String? userAgent) {
    final request = http.Request('GET', Uri.parse(url));
    if (userAgent != null && userAgent.isNotEmpty) {
      request.headers['User-Agent'] = userAgent;
    }
    return request;
  }

  static List<Channel> parse(String content, {required String playlistId}) {
    final state = _ParseState(playlistId: playlistId);
    for (final line in content.split(RegExp(r'\r?\n'))) {
      state.consumeLine(line);
    }
    return state.channels;
  }
}

class M3uHttpError implements Exception {
  const M3uHttpError(this.host, this.code);
  final String host;
  final int code;

  @override
  String toString() => 'Failed to load playlist from $host (HTTP $code)';
}

class M3uList {
  M3uList(this.channels, {this.guideUrls = const [], this.playerApi}) {
    final byTitle = <String, String>{};
    for (final c in channels) {
      byGroup.putIfAbsent(c.group, () => []).add(c);
      final tab = M3uParser.tabOf(
          c.url, c.name, byTitle[c.group] ??= M3uParser.groupCategory(c.group));
      byTab[tab]!.add(c);
      groupsOf[tab]!.putIfAbsent(c.group, () => []).add(c);
    }
  }

  final List<Channel> channels;

  final List<String> guideUrls;

  final ({String? path})? playerApi;

  final Map<String, List<Channel>> byGroup = {};
  final Map<String, List<Channel>> byTab = {'tv': [], 'vod': [], 'series': []};

  final Map<String, Map<String, List<Channel>>> groupsOf = {
    'tv': {},
    'vod': {},
    'series': {},
  };
}

class M3uStalledError implements Exception {
  const M3uStalledError(this.bytes);
  final int bytes;

  @override
  String toString() => 'Playlist download stalled after $bytes bytes';
}

class M3uNoAnswerError implements Exception {
  @override
  String toString() => 'No answer from the playlist server';
}

class _ParseState {
  _ParseState({required this.playlistId, this.keep = true});

  final String playlistId;

  final bool keep;
  final List<Channel> channels = [];
  Map<String, String> _attrs = {};
  Map<String, String> _headerAttrs = const {};
  String? _pendingName;
  String? _pendingSubtitleUrl;

  Map<String, String>? _kodiProps;
  Map<String, String>? _streamHeaders;
  int _autoId = 0;

  final Map<String, String> _groupTitles = {};

  Channel? consumeLine(String rawLine) {
    final line = rawLine.trim();
    if (line.isEmpty) return null;

    if (line.startsWith('#EXTM3U')) {

      _headerAttrs = M3uParser.attributesOf(line);
    } else if (line.startsWith('#EXTINF')) {
      _attrs = M3uParser.attributesOf(line);
      _pendingName = M3uParser.titleOf(line) ?? 'Unnamed Channel';
      _pendingSubtitleUrl = null;
    } else if (line.startsWith('#EXTVLCOPT:sub-file=')) {
      _pendingSubtitleUrl = line.split('=').skip(1).join('=').trim();
    } else if (line.startsWith('#EXTVLCOPT:')) {
      _noteVlcOption(line.substring('#EXTVLCOPT:'.length));
    } else if (line.startsWith('#KODIPROP:')) {
      _noteKodiProp(line.substring('#KODIPROP:'.length));
    } else if (line.startsWith('#EXTHTTP:')) {
      _noteHttpJson(line.substring('#EXTHTTP:'.length));
    } else if (line.startsWith('#EXTGRP:')) {
      _attrs['group-title'] = line.substring('#EXTGRP:'.length).trim();
    } else if (line.startsWith('#')) {

      return null;
    } else {

      Channel? entry;
      if (_pendingName != null) {
        _autoId++;
        final tvgId = _attrs['tvg-id'];
        final rawId =
            (tvgId != null && tvgId.isNotEmpty) ? tvgId : 'ch_$_autoId';
        final groupTitle = _attrs['group-title'];
        final onDemand =
            M3uParser.entryCategory(line, groupTitle ?? '', _pendingName!) !=
                'tv';
        final catchup = M3uParser.catchupOf(_attrs, _headerAttrs,
            url: line, onDemand: onDemand);
        entry = Channel(
            id: '$playlistId::$rawId',
            rawId: rawId,
            playlistId: playlistId,
            onDemand: onDemand,
            name: _pendingName!,
            group: (groupTitle != null && groupTitle.isNotEmpty)
                ? _groupTitles.putIfAbsent(groupTitle, () => groupTitle)
                : 'Uncategorized',
            url: line,
            logoUrl: _attrs['tvg-logo'],
            subtitleUrl: _pendingSubtitleUrl,
            playlistHeaders: _entryHeaders(),
            catchupDays: catchup.days,
            catchupKind: catchup.kind,
            catchupSource: catchup.source,

            number: onDemand ? null : Channel.numberFrom(_attrs['tvg-chno']));
        if (keep) channels.add(entry);
      }
      _pendingName = null;
      _attrs = {};
      _pendingSubtitleUrl = null;
      _kodiProps = null;
      _streamHeaders = null;
      return entry;
    }
    return null;
  }

  void _noteVlcOption(String option) {
    final at = option.indexOf('=');
    if (at <= 0) return;
    final name = switch (option.substring(0, at).trim().toLowerCase()) {
      'http-user-agent' => 'User-Agent',
      'http-referrer' || 'http-referer' => 'Referer',
      'http-origin' => 'Origin',
      'http-cookie' => 'Cookie',
      _ => null,
    };
    if (name == null) return;
    final value = _unquote(option.substring(at + 1));
    if (value.isNotEmpty) (_streamHeaders ??= {})[name] = value;
  }

  void _noteKodiProp(String prop) {
    final at = prop.indexOf('=');
    if (at <= 0) return;
    var name = prop.substring(0, at).trim().toLowerCase();
    const prefix = 'inputstream.adaptive.';
    if (!name.startsWith(prefix)) return;
    name = name.substring(prefix.length);
    final value = prop.substring(at + 1).trim();
    if (name.endsWith('_headers')) {
      final headers = StreamDrm.parseHeaderQuery(value);
      for (final e in headers.entries) {
        (_streamHeaders ??= {})[_headerName(e.key)] = e.value;
      }
      return;
    }
    (_kodiProps ??= {})[name] = value;
  }

  void _noteHttpJson(String raw) {
    Object? json;
    try {
      json = jsonDecode(raw.trim());
    } catch (_) {
      return;
    }
    if (json is! Map) return;
    for (final e in json.entries) {
      final value = e.value;
      if (value is! String || value.isEmpty) continue;
      (_streamHeaders ??= {})[_headerName('${e.key}')] = value;
    }
  }

  static String _headerName(String name) => switch (name.trim().toLowerCase()) {
        'user-agent' || 'useragent' => 'User-Agent',
        'referer' || 'referrer' => 'Referer',
        'origin' => 'Origin',
        'cookie' => 'Cookie',
        _ => name.trim(),
      };

  static String _unquote(String value) {
    var v = value.trim();
    if (v.length >= 2 &&
        ((v.startsWith('"') && v.endsWith('"')) ||
            (v.startsWith("'") && v.endsWith("'")))) {
      v = v.substring(1, v.length - 1).trim();
    }
    return v;
  }

  Map<String, String> _entryHeaders() {
    final props = _kodiProps;
    final drm = props == null ? null : StreamDrm.fromKodiProps(props);
    final headers = _streamHeaders;
    if (drm == null) return headers ?? const {};
    return {...?headers, StreamDrm.headerKey: drm.encode()};
  }
}
