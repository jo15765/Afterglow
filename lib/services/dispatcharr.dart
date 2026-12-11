import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../widgets/top_notice_overlay.dart';
import 'live_stream_format.dart';
import 'playlist_user_agent.dart';
import 'storage_service.dart';

part 'dispatcharr_dvr.dart';

class DispatcharrLogin {
  const DispatcharrLogin(
      {required this.server, required this.apiKey, required this.username});

  final String server;
  final String apiKey;
  final String username;

  Map<String, dynamic> toJson() =>
      {'server': server, 'apiKey': apiKey, 'username': username};

  static DispatcharrLogin? parse(String raw) {
    if (raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final server = j['server'] as String? ?? '';
      final key = j['apiKey'] as String? ?? '';
      if (server.isEmpty || key.isEmpty) return null;
      return DispatcharrLogin(
          server: server,
          apiKey: key,
          username: j['username'] as String? ?? '');
    } catch (_) {
      return null;
    }
  }
}

class DispatcharrAccount {
  const DispatcharrAccount(
      {required this.login,
      this.xcPassword,
      this.admin = false,
      this.dvr = DispatcharrDvrAccess.none});
  final DispatcharrLogin login;

  final DispatcharrDvrAccess dvr;

  final String? xcPassword;
  final bool admin;
}

class DispatcharrStream {
  const DispatcharrStream({
    required this.id,
    required this.name,
    required this.hash,
    this.accountId,
    this.resolution,
    this.videoCodec,
    this.fps,
    this.stale = false,
    this.profileId,
    this.url,
  });

  factory DispatcharrStream.fromJson(Map<String, dynamic> j) {
    final stats = j['stream_stats'];
    final s = stats is Map ? stats : const {};
    final fps = s['source_fps'];
    final url = j['url'];
    return DispatcharrStream(
      id: (j['id'] as num).toInt(),
      name: (j['name'] as String? ?? '').trim(),
      hash: j['stream_hash'] as String? ?? '',
      accountId: (j['m3u_account'] as num?)?.toInt(),
      resolution: s['resolution'] as String?,
      videoCodec: s['video_codec'] as String?,
      fps: fps is num ? fps.toDouble() : null,
      stale: j['is_stale'] == true,
      profileId: (j['stream_profile_id'] as num?)?.toInt(),
      url: url is String && url.isNotEmpty ? url : null,
    );
  }

  final int id;
  final String name;
  final String hash;
  final int? accountId;

  final int? profileId;

  final String? url;

  final String? resolution;
  final String? videoCodec;
  final double? fps;

  final bool stale;

  String? get quality {
    final parts = <String>[];
    final h = int.tryParse(resolution?.split('x').last ?? '');
    if (h != null && h > 0) {
      parts.add(h >= 2000
          ? '4K'
          : h >= 1400
              ? '1440p'
              : '${h}p');
    }
    final codec = switch (videoCodec?.toLowerCase()) {
      'h264' => 'H.264',
      'hevc' || 'h265' => 'HEVC',
      'mpeg2video' => 'MPEG-2',
      'av1' => 'AV1',
      null || '' => null,
      final c => c.toUpperCase(),
    };
    if (codec != null) parts.add(codec);
    final f = fps;
    if (f != null && f > 0) parts.add('${f.round()} fps');
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

class DispatcharrException implements Exception {
  DispatcharrException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => 'DispatcharrException($message)';
}

class DispatcharrLoginException extends DispatcharrException {
  DispatcharrLoginException() : super('login', status: 401);
}

class DispatcharrNetworkException extends DispatcharrException {
  DispatcharrNetworkException() : super('network', status: 403);
}

class DispatcharrKeyLookupException extends DispatcharrException {
  DispatcharrKeyLookupException(int? status)
      : super('API key lookup', status: status);
}

class DispatcharrNotFoundException extends DispatcharrException {
  DispatcharrNotFoundException(int? status)
      : super('not Dispatcharr', status: status);
}

class DispatcharrChannelRef {
  const DispatcharrChannelRef({this.id, this.uuid});
  final int? id;
  final String? uuid;
  @override
  String toString() => id != null ? 'id $id' : 'uuid ${uuid ?? '?'}';
}

String? dispatcharrOutputFormat(String url) {
  final u = Uri.tryParse(LiveStreamFormat.urlFor(url));
  if (u == null) return null;
  final path = u.path.toLowerCase();
  if (path.endsWith('.m3u8')) return 'hls';
  if (path.endsWith('.ts')) return 'mpegts';
  if (path.endsWith('.mp4')) return 'fmp4';
  final q = (u.queryParameters['output_format'] ?? u.queryParameters['output'])
      ?.toLowerCase();
  return switch (q) {
    'hls' || 'm3u8' => 'hls',
    'ts' || 'mpegts' => 'mpegts',
    'mp4' || 'fmp4' => 'fmp4',
    _ => null,
  };
}

String dispatcharrTsUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return url;
  var out = u;
  if (u.path.toLowerCase().endsWith('.m3u8')) {
    out = out.replace(
        path: '${u.path.substring(0, u.path.length - '.m3u8'.length)}.ts');
  }
  final q = Map<String, String>.of(out.queryParameters);
  var changed = false;
  for (final key in const ['output_format', 'output']) {
    if (q.containsKey(key)) {
      q[key] = 'mpegts';
      changed = true;
    }
  }
  if (changed) out = out.replace(queryParameters: q);
  return out == u ? url : out.toString();
}

bool isDispatcharrFavoritesGroup(String title) {
  var name = title.trim().toLowerCase();
  if (name.startsWith('_')) name = name.substring(1).trim();
  return name == 'favorites' || name == 'favourites';
}

DispatcharrChannelRef? dispatcharrChannelRef(String server, String url) {
  final base = Uri.tryParse(server);
  final u = Uri.tryParse(url);
  if (base == null || u == null || base.host.isEmpty) return null;
  if (u.host.toLowerCase() != base.host.toLowerCase()) return null;
  int portOf(Uri x) => x.hasPort ? x.port : (x.scheme == 'https' ? 443 : 80);
  if (base.scheme == u.scheme && portOf(base) != portOf(u)) return null;
  if (base.scheme != u.scheme &&
      base.hasPort &&
      u.hasPort &&
      base.port != u.port) {
    return null;
  }
  final prefix = base.pathSegments.where((s) => s.isNotEmpty).toList();
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.length < prefix.length) return null;
  for (var i = 0; i < prefix.length; i++) {
    if (segs[i] != prefix[i]) return null;
  }
  final rest = segs.sublist(prefix.length);
  if (rest.length == 4 && rest[0] == 'live') {
    final id = int.tryParse(rest[3].split('.').first);
    return id == null ? null : DispatcharrChannelRef(id: id);
  }
  if (rest.length == 4 &&
      rest[0] == 'proxy' &&
      rest[1] == 'ts' &&
      rest[2] == 'stream') {
    final id = rest[3];

    return RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)
        ? DispatcharrChannelRef(uuid: id)
        : null;
  }
  return null;
}

class DispatcharrApi {
  DispatcharrApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 12);

  static String normalizeUrl(String input) {
    var u = input.trim();
    final hash = u.indexOf('#');
    if (hash >= 0) u = u.substring(0, hash);
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    u = u.replaceAll(RegExp(r'/+$'), '');
    u = u.replaceFirst(
        RegExp(
            r'/(channels|login|dashboard|stats|guide|settings|m3u|epg|users|plugins|dvr|vod)(/.*)?$',
            caseSensitive: false),
        '');
    return u.replaceAll(RegExp(r'/+$'), '');
  }

  static String streamUrl(String server, String hash,
      {String? format, bool skipRedirect = false}) {
    final query = [
      if (format != null) 'output_format=$format',
      if (skipRedirect) 'skip_redirect=true',
    ];
    return '$server/proxy/ts/stream/$hash'
        '${query.isEmpty ? '' : '?${query.join('&')}'}';
  }

  static Map<String, String> _headers({String? apiKey, String? bearer}) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'User-Agent': 'AfterglowTV',
        if (apiKey != null) 'X-API-Key': apiKey,
        if (bearer != null) 'Authorization': 'Bearer $bearer',
      };

  dynamic _decode(http.Response r) {
    if (r.statusCode == 401) throw DispatcharrLoginException();
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw DispatcharrException('HTTP ${r.statusCode}', status: r.statusCode);
    }
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw DispatcharrException('not Dispatcharr');
    }
  }

  Future<dynamic> _get(String server, String path,
          {String? apiKey, String? bearer}) async =>
      _decode(await _client
          .get(Uri.parse('$server$path'),
              headers: _headers(apiKey: apiKey, bearer: bearer))
          .timeout(_timeout));

  Future<dynamic> _post(String server, String path, Object body,
          {String? apiKey, String? bearer}) async =>
      _decode(await _client
          .post(Uri.parse('$server$path'),
              headers: _headers(apiKey: apiKey, bearer: bearer),
              body: jsonEncode(body))
          .timeout(_timeout));

  Future<String> version(String server) async {
    final dynamic j;
    try {
      j = await _get(server, '/api/core/version/');
    } on DispatcharrException catch (e) {
      throw DispatcharrNotFoundException(e.status);
    }
    final v = j is Map ? j['version'] : null;
    if (v is! String) throw DispatcharrNotFoundException(null);
    return v;
  }

  Future<DispatcharrAccount> signIn(
      String server, String username, String password) async {
    await version(server);
    final dynamic tokens;
    try {
      tokens = await _post(server, '/api/accounts/token/',
          {'username': username, 'password': password});
    } on DispatcharrException catch (e) {
      if (e.status == 403) throw DispatcharrNetworkException();
      rethrow;
    }
    final access = tokens is Map ? tokens['access'] as String? : null;
    if (access == null) throw DispatcharrLoginException();
    debugPrint('Dispatcharr: password accepted, asking for the API key');
    String? key;
    try {
      final existing =
          await _get(server, '/api/accounts/api-keys/', bearer: access);
      key = existing is Map ? existing['key'] as String? : null;
      if (key == null || key.isEmpty) {
        final made = await _post(server, '/api/accounts/api-keys/generate/', {},
            bearer: access);
        key = made is Map ? made['key'] as String? : null;
      }
    } on DispatcharrException catch (e) {
      throw DispatcharrKeyLookupException(e.status);
    }
    if (key == null || key.isEmpty) {
      throw DispatcharrException('no API key');
    }
    return check(
        DispatcharrLogin(server: server, apiKey: key, username: username));
  }

  Future<DispatcharrAccount> withKey(String server, String apiKey) async {
    await version(server);
    return check(
        DispatcharrLogin(server: server, apiKey: apiKey, username: ''));
  }

  Future<DispatcharrAccount> check(DispatcharrLogin login) async {
    final dynamic me;
    try {
      me = await _get(login.server, '/api/accounts/users/me/',
          apiKey: login.apiKey);
    } on DispatcharrException catch (e) {

      if (e.status == 403) throw DispatcharrLoginException();
      rethrow;
    }
    if (me is! Map) throw DispatcharrException('not Dispatcharr');
    final props = me['custom_properties'];
    final xc = props is Map ? props['xc_password'] : null;
    final level = me['user_level'];
    return DispatcharrAccount(
      login: DispatcharrLogin(
          server: login.server,
          apiKey: login.apiKey,
          username: me['username'] as String? ?? login.username),
      xcPassword: xc is String && xc.isNotEmpty ? xc : null,
      admin: level is num && level >= 10,
      dvr: DispatcharrDvrAccess.of(me),
    );
  }

  Future<int?> channelIdForUuid(DispatcharrLogin login, String uuid) async {
    final j = await _post(
        login.server,
        '/api/channels/channels/by-uuids/',
        {
          'uuids': [uuid]
        },
        apiKey: login.apiKey);
    if (j is! List || j.isEmpty || j.first is! Map) return null;
    return ((j.first as Map)['id'] as num?)?.toInt();
  }

  Future<String?> channelUuid(DispatcharrLogin login, int channelId) async {
    final j = await _get(login.server, '/api/channels/channels/$channelId/',
        apiKey: login.apiKey);
    final uuid = j is Map ? j['uuid'] : null;
    return uuid is String && uuid.isNotEmpty ? uuid : null;
  }

  Future<void> changeStream(
      DispatcharrLogin login, String uuid, int streamId) async {
    await _post(
        login.server, '/proxy/ts/change_stream/$uuid', {'stream_id': streamId},
        apiKey: login.apiKey);
  }

  Future<int?> activeStreamId(DispatcharrLogin login, String uuid) async {
    final j = await _get(login.server, '/proxy/ts/status/$uuid',
        apiKey: login.apiKey);
    final id = j is Map ? j['stream_id'] : null;
    return id is num ? id.toInt() : (id is String ? int.tryParse(id) : null);
  }

  Future<Stream<List<int>>> openStream(
      String url, Map<String, String> headers) async {
    final request = http.Request('GET', Uri.parse(url))
      ..headers.addAll({'User-Agent': 'AfterglowTV', ...headers});
    final r = await _client.send(request).timeout(_timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      unawaited(r.stream.listen(null).cancel());
      throw DispatcharrException('HTTP ${r.statusCode}', status: r.statusCode);
    }
    return r.stream;
  }

  Future<int?> newClientBehindSeconds(DispatcharrLogin login) async {
    final j =
        await _get(login.server, '/api/core/settings/', apiKey: login.apiKey);
    final list = j is List ? j : (j is Map ? j['results'] : null);
    if (list is! List) return null;
    for (final s in list) {
      if (s is! Map || s['key'] != 'proxy_settings') continue;
      var value = s['value'];
      if (value is String) {
        try {
          value = jsonDecode(value);
        } catch (_) {
          return null;
        }
      }
      final behind = value is Map ? value['new_client_behind_seconds'] : null;
      return behind is num
          ? behind.round()
          : (behind is String ? int.tryParse(behind) : null);
    }
    return null;
  }

  Future<({Set<int> redirect, int? defaultId})?> streamProfiles(
      DispatcharrLogin login) async {
    try {
      final profiles = await _get(login.server, '/api/core/streamprofiles/',
          apiKey: login.apiKey);
      final list = profiles is List
          ? profiles
          : (profiles is Map ? profiles['results'] : null);
      if (list is! List) return null;
      final redirect = <int>{
        for (final p in list)
          if (p is Map &&
              p['id'] is num &&
              p['locked'] == true &&
              p['name'] == 'Redirect')
            (p['id'] as num).toInt(),
      };
      int? defaultId;
      final settings =
          await _get(login.server, '/api/core/settings/', apiKey: login.apiKey);
      final all = settings is List
          ? settings
          : (settings is Map ? settings['results'] : null);
      if (all is List) {
        for (final s in all) {
          if (s is! Map || s['key'] != 'stream_settings') continue;
          var value = s['value'];
          if (value is String) {
            try {
              value = jsonDecode(value);
            } catch (_) {
              value = null;
            }
          }
          final id = value is Map ? value['default_stream_profile'] : null;
          defaultId =
              id is num ? id.toInt() : (id is String ? int.tryParse(id) : null);
        }
      }
      return (redirect: redirect, defaultId: defaultId);
    } on DispatcharrException {
      return null;
    }
  }

  Future<List<DispatcharrStream>> channelStreams(
      DispatcharrLogin login, int channelId) async {
    final j = await _get(
        login.server, '/api/channels/channels/$channelId/streams/',
        apiKey: login.apiKey);
    if (j is! List) return const [];
    return [
      for (final s in j)
        if (s is Map<String, dynamic>) DispatcharrStream.fromJson(s),
    ].where((s) => s.hash.isNotEmpty).toList();
  }

  Future<Map<int, String>> accountNames(DispatcharrLogin login) async {
    try {
      final j =
          await _get(login.server, '/api/m3u/accounts/', apiKey: login.apiKey);
      final list = j is List ? j : (j is Map ? j['results'] : null);
      if (list is! List) return const {};
      return {
        for (final a in list)
          if (a is Map && a['id'] is num && a['name'] is String)
            (a['id'] as num).toInt(): (a['name'] as String).trim(),
      };
    } on DispatcharrException {
      return const {};
    }
  }
}

enum DispatcharrSources {

  first,

  only,

  vesper;

  static DispatcharrSources parse(String? name) =>
      values.where((v) => v.name == name).firstOrNull ?? first;
}

List<T> arrangeDispatcharrSources<T>(DispatcharrSources mode, List<T> app,
    List<T> streams, bool Function(T) isCurrent) {
  if (app.isEmpty) return streams;
  final rest = app.skip(1);
  return switch (mode) {
    DispatcharrSources.first => [app.first, ...streams, ...rest],
    DispatcharrSources.only => [
        app.first,
        ...streams,
        ...rest.where(isCurrent)
      ],
    DispatcharrSources.vesper => [
        ...app,
        ...streams.where(isCurrent),
      ],
  };
}

class Dispatcharr {
  Dispatcharr._();
  static final instance = Dispatcharr._();

  DispatcharrApi api = DispatcharrApi();

  StorageService? _storage;

  final login = ValueNotifier<DispatcharrLogin?>(null);

  final Map<String, int?> _uuidIds = {};
  final Map<int, String?> _idUuids = {};

  Future<bool>? _admin;

  Future<int?>? _behind;

  final Map<String, ({Channel channel, DispatcharrChannelRef ref, int id})>
      _picks = {};
  final Map<int, ({DateTime at, List<DispatcharrStream> streams})> _streams =
      {};
  ({DateTime at, Map<int, String> names})? _names;
  ({DateTime at, ({Set<int> redirect, int? defaultId})? profiles})? _profiles;

  DispatcharrSources get sources =>
      DispatcharrSources.parse(_storage?.getDispatcharrSources());
  Future<void> setSources(DispatcharrSources value) async =>
      _storage?.setDispatcharrSources(value.name);

  void attach(StorageService storage) {
    _storage = storage;
    login.value = DispatcharrLogin.parse(storage.getDispatcharr());
    final l = login.value;
    if (l != null) debugPrint('Dispatcharr: signed in to ${hostOf(l.server)}');
  }

  static String hostOf(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return '?';
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
  }

  Future<void> save(DispatcharrLogin? value) async {
    login.value = value;
    _uuidIds.clear();
    _idUuids.clear();
    _admin = null;
    _behind = null;
    _picks.clear();
    _streams.clear();
    _names = null;
    _profiles = null;
    await _storage
        ?.setDispatcharr(value == null ? '' : jsonEncode(value.toJson()));
  }

  DispatcharrChannelRef? refOf(Channel channel) {
    final l = login.value;
    if (l == null || channel.url.isEmpty) return null;
    return dispatcharrChannelRef(l.server, channel.url);
  }

  Future<
          ({
            List<DispatcharrStream> streams,
            Map<int, String> accounts,
            Set<int> redirects,
          })?>
      streamsFor(Channel channel,
          {Duration timeout = const Duration(seconds: 4)}) async {
    final l = login.value;
    final ref = refOf(channel);
    if (l == null) return null;
    if (ref == null) {

      debugPrint('Dispatcharr: "${channel.name}" plays from '
          '${hostOf(channel.url)}, not ${hostOf(l.server)}: no streams listed');
      return null;
    }
    try {
      return await _streamsFor(l, ref).timeout(timeout);
    } on TimeoutException {
      debugPrint('Dispatcharr: streams for $ref timed out');
      return null;
    } on DispatcharrLoginException {
      debugPrint('Dispatcharr: the API key was refused');
      return null;
    } catch (e) {
      debugPrint('Dispatcharr: streams for $ref failed ($e)');
      return null;
    }
  }

  void notePick(String url, Channel channel, int streamId) {
    final ref = refOf(channel);
    if (ref != null) _picks[url] = (channel: channel, ref: ref, id: streamId);
  }

  Future<bool> isAdmin() {
    final l = login.value;
    if (l == null) return Future.value(false);
    return _admin ??= api.check(l).then((a) => a.admin).catchError((Object e) {
      debugPrint('Dispatcharr: account check failed ($e)');
      _admin = null;
      return false;
    });
  }

  Future<String?> _uuidOf(DispatcharrLogin l, DispatcharrChannelRef ref) async {
    if (ref.uuid != null) return ref.uuid;
    final id = ref.id;
    if (id == null) return null;
    if (!_idUuids.containsKey(id)) _idUuids[id] = await api.channelUuid(l, id);
    return _idUuids[id];
  }

  Future<Channel?> switchChannelTo(Channel source) async {
    final pick = _picks[source.url];
    final l = login.value;
    if (pick == null || l == null) return null;
    try {
      if (!await isAdmin().timeout(const Duration(seconds: 4))) {
        debugPrint('Dispatcharr: not an admin, the stream plays on its own');
        return null;
      }
      final uuid =
          await _uuidOf(l, pick.ref).timeout(const Duration(seconds: 4));
      if (uuid == null) return null;
      await api
          .changeStream(l, uuid, pick.id)
          .timeout(const Duration(seconds: 8));
      debugPrint('Dispatcharr: channel ${pick.ref} switched to stream '
          '${pick.id}');
      return pick.channel;
    } catch (e) {
      debugPrint('Dispatcharr: switch to stream ${pick.id} failed ($e), '
          'it plays on its own');
      return null;
    }
  }

  Future<Duration> reconnectDelay() async {
    final l = login.value;
    int? behind;
    if (l != null) {
      try {
        behind = await (_behind ??=
                api.newClientBehindSeconds(l).catchError((Object e) {
          debugPrint('Dispatcharr: proxy settings not read ($e)');
          return null;
        }))
            .timeout(const Duration(seconds: 3));
      } on TimeoutException {
        _behind = null;
      }
    }
    final seconds = (behind ?? 5).clamp(0, 30);
    return Duration(seconds: seconds) + _upstreamStart;
  }

  static const _upstreamStart = Duration(seconds: 2);

  Future<Future<void> Function()?> holdChannel(Channel channel,
      {Duration wait = const Duration(seconds: 4),
      Duration longest = const Duration(seconds: 30)}) async {
    StreamSubscription<List<int>>? sub;
    Timer? limit;
    var released = false;
    Future<void> release() async {
      if (released) return;
      released = true;
      limit?.cancel();
      try {
        await sub?.cancel().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }

    try {
      final stream = await api
          .openStream(dispatcharrTsUrl(channel.url),
              PlaylistUserAgent.instance.channelHeaders(channel))
          .timeout(wait);
      final first = Completer<void>();
      sub = stream.listen((_) {
        if (!first.isCompleted) first.complete();
      }, onError: (Object e) {
        if (!first.isCompleted) first.completeError(e);
      }, onDone: () {
        if (!first.isCompleted) first.completeError('closed by the server');
      }, cancelOnError: true);
      await first.future.timeout(wait);
      limit = Timer(longest, () => unawaited(release()));
      debugPrint('Dispatcharr: holding the channel while the player '
          'reconnects');
      return release;
    } catch (e) {
      debugPrint('Dispatcharr: could not hold the channel ($e)');
      await release();
      return null;
    }
  }

  Future<int?> activeStreamOf(Channel channel,
      {Duration timeout = const Duration(seconds: 2)}) async {
    final l = login.value;
    final ref = refOf(channel);
    if (l == null || ref == null) return null;
    try {
      if (!await isAdmin().timeout(timeout)) return null;
      final uuid = await _uuidOf(l, ref).timeout(timeout);
      if (uuid == null) return null;
      return await api.activeStreamId(l, uuid).timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  Future<
      ({
        List<DispatcharrStream> streams,
        Map<int, String> accounts,
        Set<int> redirects,
      })?> _streamsFor(DispatcharrLogin l, DispatcharrChannelRef ref) async {
    var id = ref.id;
    final uuid = ref.uuid;
    if (id == null && uuid != null) {
      if (!_uuidIds.containsKey(uuid)) {
        _uuidIds[uuid] = await api.channelIdForUuid(l, uuid);
      }
      id = _uuidIds[uuid];
    }
    if (id == null) return null;
    final now = DateTime.now();
    var cached = _streams[id];
    if (cached == null || now.difference(cached.at).inSeconds > 30) {
      cached = (at: now, streams: await api.channelStreams(l, id));
      _streams[id] = cached;
    }
    var names = _names;
    if (names == null || now.difference(names.at).inMinutes > 10) {
      names = (at: now, names: await api.accountNames(l));
      _names = names;
    }
    var profiles = _profiles;
    if (profiles == null || now.difference(profiles.at).inMinutes > 10) {

      final read = await api.streamProfiles(l).catchError((Object e) {
        debugPrint('Dispatcharr: stream profiles not read ($e)');
        return null;
      });
      profiles = (at: now, profiles: read);
      _profiles = profiles;
    }
    final known = profiles.profiles;
    final redirects = <int>{
      if (known != null)
        for (final s in cached.streams)
          if (known.redirect.contains(s.profileId ?? known.defaultId)) s.id,
    };
    debugPrint('Dispatcharr: channel $id has ${cached.streams.length} '
        'streams${redirects.isEmpty ? '' : ', ${redirects.length} on Redirect'}');
    return (
      streams: cached.streams,
      accounts: names.names,
      redirects: redirects,
    );
  }
}
