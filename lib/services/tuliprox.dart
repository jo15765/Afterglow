import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/playlist_profile.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import 'storage_service.dart';

part 'tuliprox_player_extras.dart';

class TuliproxLogin {
  const TuliproxLogin(
      {required this.base,
      required this.username,
      required this.token,
      required this.issuedAt});

  final String base;
  final String username;
  final String token;
  final DateTime issuedAt;

  TuliproxLogin withToken(String t) => TuliproxLogin(
      base: base, username: username, token: t, issuedAt: DateTime.now());

  Map<String, dynamic> toJson() => {
        'base': base,
        'username': username,
        'token': token,
        'issuedAt': issuedAt.toIso8601String(),
      };

  static TuliproxLogin? parse(String raw) {
    if (raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final base = j['base'] as String? ?? '';
      final token = j['token'] as String? ?? '';
      if (base.isEmpty || token.isEmpty) return null;
      return TuliproxLogin(
          base: base,
          username: j['username'] as String? ?? '',
          token: token,
          issuedAt: DateTime.tryParse(j['issuedAt'] as String? ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0));
    } catch (_) {
      return null;
    }
  }
}

class TuliproxException implements Exception {
  TuliproxException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => 'TuliproxException($message)';
}

class TuliproxLoginException extends TuliproxException {
  TuliproxLoginException({super.status}) : super('login');
}

class TuliproxForbiddenException extends TuliproxException {
  TuliproxForbiddenException() : super('forbidden', status: 403);
}

class TuliproxStatus {
  const TuliproxStatus(
      {required this.version,
      required this.activeUsers,
      required this.providerConnections});
  final String version;
  final int activeUsers;

  final Map<String, int> providerConnections;

  static TuliproxStatus fromJson(Map<String, dynamic> j) {
    final conns = <String, int>{};
    final raw = j['active_provider_connections'];
    if (raw is Map) {
      for (final e in raw.entries) {
        conns['${e.key}'] = _int(e.value) ?? 0;
      }
    }
    return TuliproxStatus(
      version: '${j['version'] ?? ''}',
      activeUsers: _int(j['active_users']) ?? 0,
      providerConnections: conns,
    );
  }
}

class TuliproxStream {
  const TuliproxStream(
      {required this.uid,
      required this.username,
      required this.virtualId,
      this.groupVirtualId,
      this.startedAt = 0,
      this.title = '',
      this.memberTitle,
      this.memberInput,
      this.memberVid});
  final int uid;
  final String username;
  final int virtualId;
  final int? groupVirtualId;
  final int startedAt;
  final String title;
  final String? memberTitle;
  final String? memberInput;
  final int? memberVid;

  static TuliproxStream? fromJson(Map<String, dynamic> j) {
    final uid = _int(j['uid']);
    final ch = j['channel'];
    if (uid == null || ch is! Map) return null;
    final vid = _int(ch['virtual_id']);
    if (vid == null) return null;
    final m = j['member_info'];
    return TuliproxStream(
      uid: uid,
      username: '${j['username'] ?? ''}',
      virtualId: vid,
      groupVirtualId: _int(ch['group_virtual_id']),
      startedAt: _int(j['started_at']) ?? _int(j['ts']) ?? 0,
      title: '${ch['title'] ?? ''}',
      memberTitle: m is Map ? '${m['title'] ?? ''}' : null,
      memberInput: m is Map ? '${m['input_name'] ?? ''}' : null,
      memberVid: m is Map ? _int(m['member_vid']) : null,
    );
  }

  bool isOf(String user, int id) =>
      username == user && (virtualId == id || groupVirtualId == id);
}

class TuliproxMember {
  const TuliproxMember(
      {required this.vid,
      required this.title,
      required this.input,
      this.hasArchive = false,
      this.quality,
      this.failing = false,
      this.degraded = false,
      this.qos24h,
      this.qos7d,
      this.retryAfterSecs});
  final int vid;
  final String title;

  final String input;
  final bool hasArchive;

  final String? quality;

  final bool failing;

  final bool degraded;

  final int? qos24h;
  final int? qos7d;

  final int? retryAfterSecs;

  TuliproxMember withInput(String name) => TuliproxMember(
      vid: vid,
      title: title,
      input: name,
      hasArchive: hasArchive,
      quality: quality,
      failing: failing,
      degraded: degraded,
      qos24h: qos24h,
      qos7d: qos7d,
      retryAfterSecs: retryAfterSecs);
}

String? tuliproxMemberLabel(TuliproxMember m) {
  if (m.failing) {
    final retry = m.retryAfterSecs;
    return retry != null && retry > 0
        ? tr('Not working right now · tried again in {n} s', {'n': '$retry'})
        : tr('Not working right now');
  }
  final parts = [
    if (m.degraded) tr('Unstable'),
    if (m.quality != null) m.quality!,
    if (m.qos24h != null) tr('{n} % reliable', {'n': '${m.qos24h}'}),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String? tuliproxHealthLabel(Object? health) {
  if (health is! Map) return null;
  final parts = <String>[];
  final res = '${health['resolution'] ?? ''}';
  final height = int.tryParse(res.replaceFirst(RegExp(r'^P'), ''));
  if (height != null) {
    parts.add(height >= 2160
        ? '4K'
        : height >= 1440
            ? '1440p'
            : '${height}p');
  } else if (res == 'SD') {
    parts.add('SD');
  }
  final codec = switch ('${health['video_codec'] ?? ''}') {
    'H264' => 'H.264',
    'H265' => 'HEVC',
    'AV1' => 'AV1',
    'MPEG4' => 'MPEG-4',
    _ => null,
  };
  if (codec != null) parts.add(codec);
  final kbps = _int(health['bitrate_kbps']);
  if (kbps != null && kbps > 0) {
    parts.add('${(kbps / 1000).toStringAsFixed(1)} Mbit/s');
  }
  return parts.isEmpty ? null : parts.join(' · ');
}

class TuliproxGroup {
  const TuliproxGroup(
      {required this.uid,
      required this.name,
      required this.members,
      this.currentVid,
      this.player});
  final int uid;
  final String name;
  final List<TuliproxMember> members;
  final int? currentVid;

  final TuliproxLogin? player;

  TuliproxGroup withMembers(List<TuliproxMember> list) => TuliproxGroup(
      uid: uid,
      name: name,
      members: list,
      currentVid: currentVid,
      player: player);

  static TuliproxGroup fromJson(int uid, Map<String, dynamic> j,
      {TuliproxLogin? player}) {
    final members = <TuliproxMember>[];
    for (final m in (j['members'] as List? ?? const [])) {
      if (m is! Map) continue;
      final vid = _int(m['member_vid']);
      if (vid == null) continue;
      final health = m['health'];
      final state = health is Map ? health['state'] : null;
      members.add(TuliproxMember(
        vid: vid,
        title: '${m['title'] ?? ''}',
        input: '${m['input_name'] ?? ''}',
        hasArchive: m['has_archive'] == true,
        quality: tuliproxHealthLabel(health),
        failing: state == 'failing',
        degraded: state == 'degraded',
        qos24h: health is Map ? _int(health['qos_24h']) : null,
        qos7d: health is Map ? _int(health['qos_7d']) : null,
        retryAfterSecs: health is Map ? _int(health['retry_after_secs']) : null,
      ));
    }
    var current = _int(j['current_member_vid']);
    if (current == null) {
      for (final m in (j['members'] as List? ?? const [])) {
        if (m is Map && m['current'] == true) current = _int(m['member_vid']);
      }
    }
    return TuliproxGroup(
      uid: uid,
      name: '${j['group_name'] ?? ''}',
      members: members,
      currentVid: current,
      player: player,
    );
  }
}

int? _int(Object? v) => switch (v) {
      int i => i,
      num n => n.toInt(),
      String s => int.tryParse(s),
      _ => null,
    };

class TuliproxChannelRef {
  const TuliproxChannelRef(
      {required this.username,
      required this.id,
      this.password = '',
      this.base = ''});
  final String username;
  final int id;

  final String base;

  final String password;
  @override
  String toString() => 'channel $id';
}

class TuliproxCapabilities {
  const TuliproxCapabilities(
      {this.sourceSwitch = false,
      this.joinable = false,
      this.maxConnections = 0,
      this.activeConnections = 0,
      this.streamSplit = false,
      this.watchProgress = false,
      this.eventStream = false,
      this.recording = 'none',
      this.recordingEnabled = false,
      this.permissions = const {},
      this.maxRecordingRules,
      this.freeSharedJoins = false,
      this.maxFreeSharedJoins = 0,
      this.freeSharedJoinsInUse = 0,
      this.sharedJoins = 0,
      this.shareLiveStreams = false,
      this.targetName,
      this.vesperSync = false,
      this.vesperSyncPath});
  final bool sourceSwitch;
  final bool joinable;
  final int maxConnections;
  final int activeConnections;

  final bool streamSplit;
  final bool watchProgress;

  final bool eventStream;

  final String recording;

  final bool recordingEnabled;

  final Set<String> permissions;
  final int? maxRecordingRules;
  final bool freeSharedJoins;
  final int maxFreeSharedJoins;
  final int freeSharedJoinsInUse;
  final int sharedJoins;
  final bool shareLiveStreams;

  final String? targetName;

  final bool vesperSync;
  final String? vesperSyncPath;

  bool get canReadRecordings =>
      recordingEnabled &&
      recording != 'none' &&
      (permissions.isEmpty || permissions.contains('recording.read'));

  bool get canRecord =>
      recordingEnabled &&
      (recording == 'private' || recording == 'shared') &&
      (permissions.isEmpty || permissions.contains('recording.create'));

  static TuliproxCapabilities fromJson(Map<String, dynamic> j) {
    final target = j['target_name'] ?? j['target'];
    return TuliproxCapabilities(
      sourceSwitch: j['source_switch'] == true,
      joinable: j['joinable_streams'] == true,
      maxConnections: _int(j['max_connections']) ?? 0,
      activeConnections: _int(j['active_connections']) ?? 0,
      streamSplit: j['stream_split'] == true,
      watchProgress: j['watch_progress'] == true,
      eventStream: j['event_stream'] == true,
      recording: '${j['recording'] ?? 'none'}',
      recordingEnabled: j['recording_enabled'] == true,
      permissions: {
        for (final p in (j['effective_permissions'] as List? ?? const [])) '$p'
      },
      maxRecordingRules: _int(j['max_recording_rules']),
      freeSharedJoins: j['free_shared_joins'] == true,
      maxFreeSharedJoins: _int(j['max_free_shared_joins']) ?? 0,
      freeSharedJoinsInUse: _int(j['free_shared_joins_in_use']) ?? 0,
      sharedJoins: _int(j['shared_joins']) ?? 0,
      shareLiveStreams: j['share_live_streams'] == true,
      targetName: target is String && target.isNotEmpty ? target : null,
      vesperSync: j['vesper_sync'] == true,
      vesperSyncPath: j['vesper_sync_path'] is String
          ? j['vesper_sync_path'] as String
          : null,
    );
  }
}

class TuliproxOwnStream {
  const TuliproxOwnStream(
      {required this.uid,
      required this.virtualId,
      this.groupVirtualId,
      this.memberVid,
      this.startedAt = 0,
      this.userAgent = '',
      this.shared = false,
      this.protocol = ''});
  final int uid;
  final int virtualId;
  final int? groupVirtualId;
  final int? memberVid;

  final int startedAt;
  final String userAgent;

  final bool shared;

  final String protocol;

  bool isOf(int id) => virtualId == id || groupVirtualId == id;

  static TuliproxOwnStream? fromJson(Map<String, dynamic> j) {
    final uid = _int(j['uid']);
    final vid = _int(j['virtual_id']);
    if (uid == null || vid == null) return null;
    return TuliproxOwnStream(
      uid: uid,
      virtualId: vid,
      groupVirtualId: _int(j['group_virtual_id']),
      memberVid: _int(j['member_vid']),
      startedAt: _int(j['started_at']) ?? 0,
      userAgent: '${j['user_agent'] ?? ''}',
      shared: j['shared'] == true,
      protocol: '${j['protocol'] ?? ''}',
    );
  }
}

class TuliproxJoinable {
  const TuliproxJoinable(
      {required this.virtualId,
      required this.title,
      this.freeSlotNeeded = false});
  final int virtualId;
  final String title;

  final bool freeSlotNeeded;
}

class TuliproxSwitchRefused extends TuliproxException {
  TuliproxSwitchRefused(super.message, {super.status});
}

TuliproxChannelRef? tuliproxChannelRef(String base, String url) {
  final b = Uri.tryParse(base);
  final u = Uri.tryParse(url);
  if (b == null || u == null || b.host.isEmpty) return null;
  if (u.host.toLowerCase() != b.host.toLowerCase()) return null;
  var segs = u.pathSegments.where((s) => s.isNotEmpty).toList();

  final basePath = b.pathSegments.where((s) => s.isNotEmpty).toList();
  var skip = 0;
  while (skip < basePath.length - 1 &&
      skip < segs.length &&
      segs[skip] == basePath[skip]) {
    skip++;
  }
  segs = segs.sublist(skip);

  if (segs.isNotEmpty && segs[0] == 'm3u-stream') {
    segs = segs.sublist(1);
    if (segs.length == 4 && segs[3] == 'live.m3u8') {
      segs = segs.sublist(0, 3);
    }
  }
  List<String>? rest;
  if (segs.length == 4 && segs[0] == 'live') rest = segs.sublist(1);
  if (segs.length == 3) rest = segs;
  if (rest == null) return null;
  final id = int.tryParse(rest[2].split('.').first);
  if (id == null) return null;
  return TuliproxChannelRef(
      username: Uri.decodeComponent(rest[0]),
      password: Uri.decodeComponent(rest[1]),
      id: id,
      base: base);
}

class TuliproxApi {
  TuliproxApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 12);

  static String normalizeUrl(String input) {
    var u = input.trim();
    final hash = u.indexOf('#');
    if (hash >= 0) u = u.substring(0, hash);
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    u = u.replaceAll(RegExp(r'/+$'), '');
    u = u.replaceFirst(RegExp(r'/(index\.html|login)$'), '');
    return u.replaceAll(RegExp(r'/+$'), '');
  }

  static Map<String, String> _headers({String? bearer}) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'User-Agent': 'AfterglowTV',
        if (bearer != null) 'Authorization': 'Bearer $bearer',
      };

  dynamic _decode(http.Response r, {bool empty = false}) {
    if (r.statusCode == 401) throw TuliproxLoginException(status: 401);
    if (r.statusCode == 403) throw TuliproxForbiddenException();
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw TuliproxException('HTTP ${r.statusCode}', status: r.statusCode);
    }
    if (empty || r.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw TuliproxException('not Tuliprox');
    }
  }

  Future<dynamic> _get(TuliproxLogin l, String path) async =>
      _decode(await _client
          .get(Uri.parse('${l.base}$path'), headers: _headers(bearer: l.token))
          .timeout(_timeout));

  Future<TuliproxLogin> signIn(
      String base, String username, String password) async {
    final http.Response r;
    try {
      r = await _client
          .post(Uri.parse('$base/auth/token'),
              headers: _headers(),
              body: jsonEncode({'username': username, 'password': password}))
          .timeout(_timeout);
    } on TimeoutException {
      throw TuliproxException('timeout');
    }
    if (r.statusCode == 404 || r.statusCode == 405) {
      throw TuliproxException('no Tuliprox Web UI here', status: r.statusCode);
    }
    if (r.statusCode == 400 || r.statusCode == 403) {
      throw TuliproxLoginException(status: r.statusCode);
    }
    final j = _decode(r);
    final token = j is Map ? j['token'] : null;
    if (token is! String || token.isEmpty) {
      throw TuliproxException('not Tuliprox');
    }
    return TuliproxLogin(
        base: base, username: username, token: token, issuedAt: DateTime.now());
  }

  Future<TuliproxLogin> refresh(TuliproxLogin l) async {
    final j = _decode(await _client
        .post(Uri.parse('${l.base}/auth/refresh'),
            headers: _headers(bearer: l.token))
        .timeout(_timeout));
    final token = j is Map ? j['token'] : null;
    if (token is! String || token.isEmpty) throw TuliproxLoginException();
    return l.withToken(token);
  }

  Future<TuliproxStatus> status(TuliproxLogin l) async {
    final j = await _get(l, '/api/v1/status');
    if (j is! Map<String, dynamic>) throw TuliproxException('not Tuliprox');
    return TuliproxStatus.fromJson(j);
  }

  Future<List<TuliproxStream>> streams(TuliproxLogin l) async {
    final j = await _get(l, '/api/v1/streams');
    final list = j is List ? j : (j is Map ? j['streams'] : null);
    return [
      for (final s in (list as List? ?? const []))
        if (s is Map<String, dynamic>) TuliproxStream.fromJson(s),
    ].whereType<TuliproxStream>().toList();
  }

  Future<TuliproxGroup?> members(TuliproxLogin l, int uid) async {
    try {
      final j = await _get(l, '/api/v1/streams/$uid/failover-members');
      return j is Map<String, dynamic> ? TuliproxGroup.fromJson(uid, j) : null;
    } on TuliproxException catch (e) {
      if (e.status == 400 || e.status == 404) return null;
      rethrow;
    }
  }

  Future<TuliproxUsers> users(TuliproxLogin l) async {
    final j = await _get(l, '/api/v1/config/apiproxy');
    if (j is! Map<String, dynamic>) throw TuliproxException('not Tuliprox');
    return TuliproxUsers.fromJson(j);
  }

  Future<void> createUser(TuliproxLogin l, String target,
      {required String username,
      required String password,
      required String server,
      int maxConnections = 1,
      String? comment}) async {
    _decode(
        await _client
            .post(
                Uri.parse(
                    '${l.base}/api/v1/user/${Uri.encodeComponent(target)}'),
                headers: _headers(bearer: l.token),
                body: jsonEncode({
                  'username': username,
                  'password': password,
                  'proxy': 'reverse',
                  if (server.isNotEmpty) 'server': server,
                  'max_connections': maxConnections,
                  'status': 'Active',
                  'ui_enabled': false,
                  'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
                  if (comment != null) 'comment': comment,
                }))
            .timeout(_timeout),
        empty: true);
  }

  Future<void> switchMember(TuliproxLogin l, int uid, int memberVid) async {
    _decode(
        await _client
            .post(Uri.parse('${l.base}/api/v1/streams/$uid/failover-switch'),
                headers: _headers(bearer: l.token),
                body: jsonEncode({'member_vid': memberVid}))
            .timeout(_timeout),
        empty: true);
  }

  Future<TuliproxCapabilities?> capabilities(TuliproxLogin l) async {
    try {
      final j = await _get(l, '/api/v1/me/capabilities');
      return j is Map<String, dynamic>
          ? TuliproxCapabilities.fromJson(j)
          : null;
    } on TuliproxForbiddenException {
      return null;
    } on TuliproxException catch (e) {
      if (e.status == 404 || e.status == 405) return null;
      rethrow;
    }
  }

  Future<List<TuliproxOwnStream>> ownStreams(TuliproxLogin l) async {
    final j = await _get(l, '/api/v1/me/streams');
    return [
      for (final s in (j is List ? j : const []))
        if (s is Map<String, dynamic>) TuliproxOwnStream.fromJson(s),
    ].whereType<TuliproxOwnStream>().toList();
  }

  Future<TuliproxGroup?> ownMembers(TuliproxLogin l, int uid) async {
    try {
      final j = await _get(l, '/api/v1/me/streams/$uid/failover-members');
      return j is Map<String, dynamic>
          ? TuliproxGroup.fromJson(uid, j, player: l)
          : null;
    } on TuliproxException catch (e) {
      if (e.status == 400 || e.status == 404) return null;
      rethrow;
    }
  }

  Future<void> switchOwn(TuliproxLogin l, int uid, int memberVid) async {
    final r = await _client
        .post(Uri.parse('${l.base}/api/v1/me/streams/$uid/failover-switch'),
            headers: _headers(bearer: l.token),
            body: jsonEncode({'member_vid': memberVid}))
        .timeout(_timeout);
    if (r.statusCode >= 200 && r.statusCode < 300) return;
    if (r.statusCode == 401) throw TuliproxLoginException(status: 401);
    throw TuliproxSwitchRefused(utf8.decode(r.bodyBytes).trim(),
        status: r.statusCode);
  }

  Future<bool> stopOwn(TuliproxLogin l, int uid) async {
    final r = await _client
        .delete(Uri.parse('${l.base}/api/v1/me/streams/$uid'),
            headers: _headers(bearer: l.token))
        .timeout(const Duration(seconds: 3));
    if (r.statusCode == 404) return false;
    _decode(r, empty: true);
    return true;
  }

  Future<List<TuliproxJoinable>> joinable(TuliproxLogin l) async {
    final j = await _get(l, '/api/v1/me/streams/joinable');
    return [
      for (final s in (j is List ? j : const []))
        if (s is Map && _int(s['virtual_id']) != null)
          TuliproxJoinable(
            virtualId: _int(s['virtual_id'])!,
            title: '${s['title'] ?? ''}',
            freeSlotNeeded: s['requires_free_slot'] == true,
          ),
    ];
  }
}

class TuliproxUser {
  const TuliproxUser(
      {required this.target,
      required this.username,
      this.status = '',
      this.maxConnections = 0,
      this.server = ''});

  final String target;
  final String username;
  final String status;
  final int maxConnections;

  final String server;
}

class TuliproxUsers {
  const TuliproxUsers({required this.users, required this.servers});
  final List<TuliproxUser> users;

  final Map<String, String> servers;

  List<String> get targets => [
        for (final u in users) u.target,
      ].fold<List<String>>([], (l, t) => l.contains(t) ? l : (l..add(t)));

  String? addressOf(TuliproxUser user) =>
      servers[user.server] ?? servers.values.firstOrNull;

  String? serverNameFor(String target) {
    final counts = <String, int>{};
    for (final u in users) {
      if (u.target == target && u.server.isNotEmpty) {
        counts[u.server] = (counts[u.server] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return servers.keys.firstOrNull;
    return (counts.entries.toList()..sort((a, b) => b.value - a.value))
        .first
        .key;
  }

  static TuliproxUsers fromJson(Map<String, dynamic> j) {
    final servers = <String, String>{};
    for (final s in (j['server'] as List? ?? const [])) {
      if (s is! Map) continue;
      final name = '${s['name'] ?? ''}';
      final host = '${s['host'] ?? ''}'.trim();
      if (name.isEmpty || host.isEmpty) continue;
      final protocol = '${s['protocol'] ?? 'http'}'.trim().toLowerCase();
      final port = '${s['port'] ?? ''}'.trim();
      final defaultPort = (protocol == 'https' && port == '443') ||
          (protocol == 'http' && port == '80');
      var path = '${s['path'] ?? ''}'.trim();
      if (path.isNotEmpty && !path.startsWith('/')) path = '/$path';
      path = path.replaceAll(RegExp(r'/+$'), '');
      servers[name] =
          '$protocol://$host${port.isEmpty || defaultPort ? '' : ':$port'}$path';
    }
    final users = <TuliproxUser>[];
    for (final t in (j['user'] as List? ?? const [])) {
      if (t is! Map) continue;
      final target = '${t['target'] ?? ''}';
      for (final c in (t['credentials'] as List? ?? const [])) {
        if (c is! Map) continue;
        final name = '${c['username'] ?? ''}';
        if (target.isEmpty || name.isEmpty) continue;
        users.add(TuliproxUser(
          target: target,
          username: name,
          status: '${c['status'] ?? ''}',
          maxConnections: _int(c['max_connections']) ?? 0,
          server: '${c['server'] ?? ''}',
        ));
      }
    }
    return TuliproxUsers(users: users, servers: servers);
  }
}

({String username, String password}) newTuliproxCredentials([Random? random]) {
  final r = random ?? Random.secure();
  String pick(String chars, int n) =>
      List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  return (
    username: 'vesper${pick('abcdefghjkmnpqrstuvwxyz23456789', 4)}',
    password:
        pick('ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789', 12),
  );
}

class TuliproxSyncHome {
  const TuliproxSyncHome(
      {required this.root,
      required this.base,
      required this.user,
      required this.pass});
  final String root, base, user, pass;
}

class Tuliprox {
  Tuliprox._();
  static final instance = Tuliprox._();

  TuliproxApi api = TuliproxApi();

  StorageService? _storage;

  final login = ValueNotifier<TuliproxLogin?>(null);

  final Map<String, ({int uid, TuliproxMember member, TuliproxLogin? player})>
      _picks = {};

  final Map<String, TuliproxLogin> _players = {};
  final Map<String, DateTime> _playerRefused = {};
  final Map<String, ({DateTime at, TuliproxCapabilities? caps})> _caps = {};

  final Map<String, int> _ownUid = {};
  final Map<String, DateTime> _playStart = {};

  @visibleForTesting
  Duration ownLookupDelay = const Duration(seconds: 3);

  final Map<String, String> _fallbackOf = {};
  List<TuliproxJoinable> _joinable = const [];
  String? _joinableFor;

  final Map<String, Future<bool>> _joinableReads = {};

  static const joinMark = '#tuliprox-join';

  final fallbackNotice = ValueNotifier<({String url, String reason})?>(null);

  Timer? _keepAlive;

  void onResumed() {
    final l = login.value;
    if (l != null) unawaited(_fresh(l));
  }

  void attach(StorageService storage) {
    _storage = storage;
    _keepAlive?.cancel();
    _keepAlive = Timer.periodic(const Duration(hours: 6), (_) => onResumed());
    _found.clear();
    try {
      final found = jsonDecode(storage.getTuliproxFound());
      if (found is Map) {
        for (final e in found.entries) {
          if (e.value is String) _found['${e.key}'] = e.value as String;
        }
      }
    } catch (_) {

    }
    login.value = TuliproxLogin.parse(storage.getTuliprox());
    final l = login.value;
    if (l != null) {
      debugPrint('Tuliprox: Settings > Tuliprox admin login saved for '
          '${hostOf(l.base)}');
      unawaited(_fresh(l).then((_) {}, onError: (_) {}));
    }
  }

  String _playlistOf(TuliproxChannelRef ref) {

    final mine = [
      for (final p in _storage?.getPlaylists() ?? const <PlaylistProfile>[])
        if (ref.username ==
            (p.xtreamUsername ??
                Uri.tryParse(p.m3uUrl ?? '')?.queryParameters['username']))
          p
    ];

    final p = mine
            .where((p) =>
                hostOf(p.xtreamServer ?? p.m3uUrl ?? '') == hostOf(ref.base))
            .firstOrNull ??
        (mine.length == 1 ? mine.single : null);
    return p == null
        ? 'a playlist not found by its login'
        : 'playlist "${p.name}"';
  }

  static String hostOf(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return '?';
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
  }

  Future<void> save(TuliproxLogin? value) async {
    final old = login.value;
    login.value = value;
    _picks.clear();

    if (old?.base != value?.base || old?.username != value?.username) {
      _players.clear();
      _playerRefused.clear();
      _namesRefused.clear();
      _caps.clear();
      _ownUid.clear();
      _playStart.clear();
      _fallbackOf.clear();
      _joinable = const [];
      _joinableFor = null;
      _playing.clear();
      _splittable.clear();
      _targets.clear();
      _progressSentAt.clear();
      _progressRead.clear();
      _ownSwitchAt = null;
      _eventsIdle?.cancel();
      await _closeEvents();
    }
    await _storage
        ?.setTuliprox(value == null ? '' : jsonEncode(value.toJson()));
  }

  Future<TuliproxLogin?> fresh() async {
    final l = login.value;
    return l == null ? null : _fresh(l);
  }

  Future<TuliproxLogin> _fresh(TuliproxLogin l) async {
    if (DateTime.now().difference(l.issuedAt) < const Duration(hours: 1)) {
      return l;
    }
    try {
      final next = await api.refresh(l);
      if (login.value?.base == l.base) await save(next);
      debugPrint('Tuliprox: token refreshed');
      return next;
    } catch (e) {
      debugPrint('Tuliprox: token refresh failed ($e)');
      return l;
    }
  }

  TuliproxChannelRef? refOf(Channel channel) {
    if (channel.url.isEmpty) return null;
    final l = login.value;
    if (l != null) {
      final ref = tuliproxChannelRef(l.base, channel.url);
      if (ref != null) return ref;
    }
    if (_found.isEmpty) return null;
    final host = Uri.tryParse(channel.url)?.host.toLowerCase() ?? '';
    final base = _found[host];
    return base == null ? null : tuliproxChannelRef(base, channel.url);
  }

  final Map<String, String> _found = {};

  void noteServer(String server, Object? playerApiPath) {
    final u = Uri.tryParse(server);
    final host = u?.host.toLowerCase() ?? '';
    if (u == null || host.isEmpty) return;
    final old = _found[host];
    if (playerApiPath is String && playerApiPath.startsWith('/')) {
      final path = playerApiPath == '/'
          ? ''
          : playerApiPath.replaceFirst(RegExp(r'/+$'), '');

      final prefix = u.path
          .replaceFirst(RegExp(r'/player_api\.php$'), '')
          .replaceFirst(RegExp(r'/+$'), '');
      final base = '${hostOf(server)}$prefix$path';
      if (old == base) return;
      _found[host] = base;
      debugPrint('Tuliprox: Player API found on ${hostOf(server)}');
    } else {
      if (old == null) return;
      _found.remove(host);
      debugPrint('Tuliprox: no Player API on ${hostOf(server)} any more');
    }
    unawaited(
        _storage?.setTuliproxFound(_found.isEmpty ? '' : jsonEncode(_found)));
  }

  void noteM3uServer(String listUrl, String? path, {String? streamUrl}) {
    final root = tuliproxServerRoot(listUrl) ??
        (streamUrl == null ? null : tuliproxServerRoot(streamUrl));
    if (root == null) return;
    noteServer(root, path);
  }

  void noteOwnUid(Channel channel, int uid) {
    if (_playStart[channel.url] == null || _ownUid[channel.url] == uid) {
      return;
    }
    _ownUid[channel.url] = uid;
    debugPrint('Tuliprox: own stream $uid for ${refOf(channel)} (header)');
  }

  Future<TuliproxLogin?> playerLogin(TuliproxChannelRef ref) async {
    final l0 = login.value;
    if (l0 != null && l0.base == ref.base && l0.username == ref.username) {
      return _fresh(l0);
    }
    if (ref.base.isEmpty) return null;
    final key = '${ref.base}|${ref.username}';
    final now = DateTime.now();
    final cached = _players[key];
    if (cached != null &&
        now.difference(cached.issuedAt) < const Duration(minutes: 20)) {
      return cached;
    }
    final refused = _playerRefused[key];
    if (refused != null &&
        now.difference(refused) < const Duration(minutes: 10)) {
      return null;
    }
    if (ref.password.isEmpty) return null;
    try {
      final l = await api.signIn(ref.base, ref.username, ref.password);
      _players[key] = l;
      debugPrint('Tuliprox: player routes signed in for ${_playlistOf(ref)}');
      return l;
    } catch (e) {
      _playerRefused[key] = now;
      debugPrint('Tuliprox: no player routes for ${_playlistOf(ref)} ($e)');
      return null;
    }
  }

  void _forgetPlayer(String base, String user) {
    _players.remove('$base|$user');
    _caps.remove('$base|$user');
  }

  Future<TuliproxCapabilities?> _capsOf(TuliproxLogin l) async {
    final key = '${l.base}|${l.username}';
    final now = DateTime.now();
    final cached = _caps[key];
    if (cached != null &&
        now.difference(cached.at) < const Duration(minutes: 5)) {
      return cached.caps;
    }
    TuliproxCapabilities? caps;
    try {
      caps = await api.capabilities(l);
    } on TuliproxLoginException {

      _forgetPlayer(l.base, l.username);
      debugPrint('Tuliprox: player sign-in refused, signing in again later');
      return null;
    } catch (e) {
      debugPrint('Tuliprox: capabilities not read ($e)');
    }
    _caps[key] = (at: now, caps: caps);
    serverDvr.value =
        _caps.values.any((c) => c.caps?.canReadRecordings ?? false);
    debugPrint(caps == null
        ? 'TuliproxRec: no capabilities for this playlist user '
            '(serverDvr=${serverDvr.value})'
        : 'TuliproxRec: capabilities: dvr=${caps.recordingEnabled ? 'on' : 'off'} '
            'level=${caps.recording} '
            'permissions=${caps.permissions.isEmpty ? 'all' : caps.permissions.where((p) => p.startsWith('recording.')).join(',')} '
            'canList=${caps.canReadRecordings} canRecord=${caps.canRecord} '
            '-> serverDvr=${serverDvr.value}');
    return caps;
  }

  Future<List<TuliproxSyncHome>> syncHomes(
      Iterable<({String server, String user, String pass})> logins) async {
    final homes = <String, TuliproxSyncHome>{};
    for (final login in logins) {
      final host = Uri.tryParse(login.server)?.host.toLowerCase() ?? '';
      final base = _found[host];
      if (host.isEmpty || base == null || homes.containsKey(host)) continue;
      if (login.user.isEmpty || login.pass.isEmpty) continue;
      final l = await playerLogin(TuliproxChannelRef(
          username: login.user, id: 0, password: login.pass, base: base));
      if (l == null) continue;
      final caps = await _capsOf(l);
      if (caps == null || !caps.vesperSync) continue;
      homes[host] = TuliproxSyncHome(
          root: syncRootOf(base, caps.vesperSyncPath),
          base: base,
          user: login.user,
          pass: login.pass);
      debugPrint('Tuliprox: keeps Afterglow TV sync on ${hostOf(base)}');
    }
    return homes.values.toList();
  }

  static String syncRootOf(String base, String? path) {
    const routes = '/api/v1/me/vesper-sync';
    if (path == null || path.isEmpty || path.endsWith(routes)) {
      return '$base$routes';
    }
    final u = Uri.parse(base);
    final p = path.startsWith('/') ? path : '/$path';
    return '${u.scheme}://${u.authority}$p'.replaceFirst(RegExp(r'/+$'), '');
  }

  Future<Map<String, String>> syncAuth(String base, String user, String pass,
      {bool fresh = false}) async {
    final key = '$base|$user';
    if (fresh) {
      _players.remove(key);
      _playerRefused.remove(key);
    }
    final l = await playerLogin(
        TuliproxChannelRef(username: user, id: 0, password: pass, base: base));
    return l == null ? const {} : {'Authorization': 'Bearer ${l.token}'};
  }

  Future<TuliproxOwnStream?> _ownStream(
      TuliproxLogin l, TuliproxChannelRef ref, String url) async {
    final mine = (await api.ownStreams(l)).where((s) => s.isOf(ref.id)).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    final known = _ownUid[url];
    if (known != null) {
      for (final s in mine) {
        if (s.uid == known) return s;
      }
    }
    final start = _playStart[url];
    final since = start == null ? 0 : start.millisecondsSinceEpoch ~/ 1000 - 5;
    for (final s in mine) {
      if (s.startedAt >= since || s.startedAt == 0) return s;
    }
    return null;
  }

  void noteStarted(Channel channel) {
    final ref = refOf(channel);
    if (ref == null) return;
    final url = channel.url;
    final at = DateTime.now();
    _playStart[url] = at;
    _playing[url] = channel;
    _eventsIdle?.cancel();
    _ownUid.remove(url);
    _fallbackOf.remove(url);
    if (_joinableFor == url) {
      _joinable = const [];
      _joinableFor = null;
    }
    unawaited(Future<void>.delayed(ownLookupDelay, () async {
      if (_playStart[url] != at) return;
      if (_ownUid.containsKey(url)) return;
      try {
        final l = await playerLogin(ref);
        final caps = l == null ? null : await _capsOf(l);
        if (l == null || caps == null) return;
        _ensureEvents(l, caps);
        final own = await _ownStream(l, ref, url);
        if (_playStart[url] != at || own == null) return;
        _ownUid[url] = own.uid;
        debugPrint('Tuliprox: own stream ${own.uid} for ${ref.toString()}');
      } catch (e) {
        debugPrint('Tuliprox: own stream lookup failed ($e)');
      }
    }));
  }

  Future<void> release(Channel channel) async {
    final url = channel.url;
    final startedAt = _playStart[url];
    final started = startedAt != null;
    var uid = _ownUid.remove(url);

    bool restarted() => _playStart[url] != startedAt;
    final ref = refOf(channel);
    if (ref == null || (uid == null && !started)) {
      _playStart.remove(url);
      _forget(url);
      return;
    }
    try {
      final l = await playerLogin(ref);
      if (l == null) return;

      if (uid == null) {
        if (await _capsOf(l) == null) return;
        uid = (await _ownStream(l, ref, url))?.uid;
        if (uid == null || restarted()) return;
      }
      final ended = await api.stopOwn(l, uid);
      debugPrint('Tuliprox: released stream $uid '
          '(${ended ? 'ended' : 'already gone'})');
    } catch (e) {
      debugPrint('Tuliprox: release of stream $uid failed ($e)');
    } finally {
      if (!restarted()) {
        _playStart.remove(url);
        _forget(url);
      }
    }
  }

  void _forget(String url) {
    _playing.remove(url);
    _splittable.remove(url);

    if (_playing.isNotEmpty || _events == null) return;
    _eventsIdle?.cancel();
    _eventsIdle = Timer(const Duration(minutes: 1), () {
      if (_playing.isEmpty) unawaited(_closeEvents());
    });
  }

  Future<bool> noteFallback(Channel channel, String reason) async {
    final url = channel.url;
    if (_fallbackOf[url] == reason) return false;
    _fallbackOf[url] = reason;
    debugPrint('Tuliprox: fallback "$reason" for ${channel.name}');
    if (_joinableFor != url) {
      _joinable = const [];
      _joinableFor = null;
    }
    try {
      if (reason != 'provider_connections_exhausted' &&
          reason != 'user_connections_exhausted') {
        return false;
      }
      return await _readJoinable(channel);
    } finally {
      fallbackNotice.value = (url: url, reason: reason);
    }
  }

  Future<bool> _readJoinable(Channel channel) {
    final url = channel.url;
    final running = _joinableReads[url];
    if (running != null) return running;
    final read = _fetchJoinable(channel);
    _joinableReads[url] = read;
    return read.whenComplete(() => _joinableReads.remove(url));
  }

  Future<bool> _fetchJoinable(Channel channel) async {
    final url = channel.url;
    final ref = refOf(channel);
    if (ref == null) return false;
    try {
      final l = await playerLogin(ref);
      if (l == null) return false;
      final caps = await _capsOf(l);
      if (caps == null || !caps.joinable) return false;
      final list = [
        for (final j in await api.joinable(l))
          if (!j.freeSlotNeeded) j
      ];
      _joinable = list;
      _joinableFor = url;
      debugPrint('Tuliprox: ${list.length} channels playing on the server '
          'can be joined');
      return list.isNotEmpty;
    } catch (e) {
      debugPrint('Tuliprox: joinable streams not read ($e)');
      return false;
    }
  }

  Future<void> joinableSettled(Channel channel,
      {Duration max = const Duration(seconds: 3)}) async {
    final read = _joinableReads[channel.url];
    if (read == null) return;
    try {
      await read.timeout(max);
    } catch (_) {

    }
  }

  String? fallbackOf(Channel channel) => _fallbackOf[channel.url];

  List<TuliproxJoinable> joinableFor(Channel channel) =>
      _joinableFor == channel.url ? _joinable : const [];

  List<String> get joinableTitles => [
        for (final j in _joinable)
          if (j.title.isNotEmpty) j.title
      ];

  bool isJoin(Channel c) => c.url.endsWith(joinMark);

  Channel joinTarget(Channel c) => isJoin(c)
      ? c.copyWith(url: c.url.substring(0, c.url.length - joinMark.length))
      : c;

  Future<({bool usable, TuliproxGroup? group})> _playerGroup(
      TuliproxChannelRef ref, Channel channel) async {
    final l = await playerLogin(ref);
    if (l == null) return (usable: false, group: null);
    final caps = await _capsOf(l);
    if (caps == null || !caps.sourceSwitch) {
      return (usable: false, group: null);
    }
    final own = await _ownStream(l, ref, channel.url);
    _ensureEvents(l, caps);

    if (own != null &&
        caps.streamSplit &&
        own.shared &&
        own.protocol != 'hls' &&
        own.protocol != 'dash') {
      _splittable[channel.url] = true;
    } else {
      _splittable.remove(channel.url);
    }
    if (own == null) {
      debugPrint('Tuliprox: no own open stream of $ref');

      if (caps.joinable && _joinableFor != channel.url) {
        await _readJoinable(channel);
      }
      return (usable: true, group: null);
    }
    _ownUid[channel.url] = own.uid;
    final g = await api.ownMembers(l, own.uid);
    debugPrint(g == null
        ? 'Tuliprox: $ref is not a failover group'
        : 'Tuliprox: $ref has ${g.members.length} sources (player routes), '
            'on ${g.currentVid}');
    return (usable: true, group: g);
  }

  Future<TuliproxGroup?> groupFor(Channel channel,
      {Duration timeout = const Duration(seconds: 4)}) async {
    final l0 = login.value;
    final ref = refOf(channel);
    if (ref == null) {
      if (l0 != null) {
        debugPrint('Tuliprox: "${channel.name}" plays from '
            '${hostOf(channel.url)}, not ${hostOf(l0.base)}: '
            'no sources listed');
      }
      return null;
    }
    try {
      return await () async {
        final player = await _playerGroup(ref, channel);
        if (player.usable) {
          final g = player.group;
          if (g == null || l0 == null || l0.base != ref.base) return g;
          return _withInputNames(g, l0);
        }

        if (l0 == null || l0.base != ref.base) return null;
        final l = await _fresh(l0);
        final mine = (await api.streams(l))
            .where((s) => s.isOf(ref.username, ref.id))
            .toList()
          ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
        if (mine.isEmpty) {
          debugPrint('Tuliprox: no open stream of $ref for this user');
          return null;
        }
        final g = await api.members(l, mine.first.uid);
        debugPrint(g == null
            ? 'Tuliprox: $ref is not a failover group'
            : 'Tuliprox: $ref has ${g.members.length} sources, on '
                '${g.currentVid}');
        return g;
      }()
          .timeout(timeout);
    } on TimeoutException {
      debugPrint('Tuliprox: sources of $ref timed out');
    } on TuliproxForbiddenException {
      debugPrint('Tuliprox: this login may not read streams (not an admin)');
    } on TuliproxLoginException {
      _forgetPlayer(ref.base, ref.username);
      debugPrint('Tuliprox: the saved sign-in was refused');
    } catch (e) {
      debugPrint('Tuliprox: sources of $ref failed ($e)');
    }
    return null;
  }

  final _namesRefused = <String>{};

  Future<TuliproxGroup> _withInputNames(
      TuliproxGroup g, TuliproxLogin l0) async {
    final key = '${l0.base} ${l0.username}';
    if (_namesRefused.contains(key) || g.members.every((m) => m.input != '')) {
      return g;
    }
    try {

      final admin = await api
          .members(await _fresh(l0), g.uid)
          .timeout(const Duration(milliseconds: 1500));
      final names = {
        for (final m in admin?.members ?? const <TuliproxMember>[])
          if (m.input.isNotEmpty) m.vid: m.input,
      };
      if (names.isEmpty) return g;
      return g.withMembers([
        for (final m in g.members)
          if (m.input.isEmpty && names[m.vid] != null)
            m.withInput(names[m.vid]!)
          else
            m,
      ]);
    } on TuliproxForbiddenException {
      _namesRefused.add(key);
      debugPrint('Tuliprox: input names need an admin sign-in');
    } catch (e) {
      debugPrint('Tuliprox: input names unavailable ($e)');
    }
    return g;
  }

  String notePick(Channel own, int uid, TuliproxMember member,
      {TuliproxLogin? player}) {
    final url = '${own.url}#tuliprox-${member.vid}';
    _picks[url] = (uid: uid, member: member, player: player);
    return url;
  }

  bool isPick(Channel source) => _picks.containsKey(source.url);

  Future<String?> switchTo(Channel source) async {
    final pick = _picks[source.url];
    if (pick == null) return null;
    final player = pick.player;
    if (player != null) {

      _ownSwitchAt = DateTime.now();
      await api
          .switchOwn(player, pick.uid, pick.member.vid)
          .timeout(const Duration(seconds: 12));
      debugPrint('Tuliprox: own stream ${pick.uid} switched to source '
          '${pick.member.vid} (player routes)');
      return pick.member.title;
    }
    final l0 = login.value;
    if (l0 == null) throw TuliproxSwitchRefused('no_admin_login');
    final l = await _fresh(l0);
    await api
        .switchMember(l, pick.uid, pick.member.vid)
        .timeout(const Duration(seconds: 10));
    debugPrint('Tuliprox: stream ${pick.uid} switched to source '
        '${pick.member.vid} (${pick.member.input})');
    return pick.member.title;
  }

  final Map<String, Channel> _playing = {};

  final Map<String, bool> _splittable = {};

  static const splitMark = '#tuliprox-split';

  bool canSplit(Channel playing) => _splittable[playing.url] == true;

  bool isSplit(Channel c) => c.url.endsWith(splitMark);

  static bool sameStream(String a, String b) =>
      a == b || _undedicated(a) == _undedicated(b);

  static String _undedicated(String url) => url
      .replaceFirst(RegExp(r'[?&]dedicated=1(?=&|#|$)'), '')
      .replaceFirst(RegExp(r'[?&]$'), '');

  Future<String> split(Channel playing) async {
    final ref = refOf(playing);
    if (ref == null) throw TuliproxSwitchRefused('not_tuliprox');
    final l = await playerLogin(ref);
    if (l == null) throw TuliproxSwitchRefused('no_player_api');
    final uid =
        _ownUid[playing.url] ?? (await _ownStream(l, ref, playing.url))?.uid;
    if (uid == null) {
      throw TuliproxSwitchRefused('stream not found', status: 404);
    }
    final path = await api.split(l, uid);
    _splittable.remove(playing.url);
    debugPrint('Tuliprox: stream $uid of $ref split off to its own '
        'connection');

    final root = tuliproxServerRoot(playing.url) ?? hostOf(playing.url);
    return '$root${path.startsWith('/') ? '' : '/'}$path';
  }

  TuliproxEventSocket? _events;
  String? _eventsKey;
  Timer? _eventsIdle;
  DateTime? _ownSwitchAt;

  final eventNotice = ValueNotifier<({String url, String text})?>(null);

  final recordingsChanged = ValueNotifier<int>(0);

  final serverDvr = ValueNotifier<bool>(false);

  List<Channel> onePerPlaylist(Iterable<Channel> channels) {
    final checked = <String>{};
    return [
      for (final c in channels)
        if (checked.add(c.playlistId) && refOf(c) != null) c
    ];
  }

  bool _serverDvrChecked = false;

  Future<void> checkServerDvrOnce(Iterable<Channel> channels) async {
    if (_serverDvrChecked) return;
    _serverDvrChecked = true;
    final tuliprox = onePerPlaylist(channels);
    debugPrint('TuliproxRec: checking ${tuliprox.length} Tuliprox '
        'playlist(s) for a server DVR');
    var withDvr = 0;
    for (final c in tuliprox) {
      if (await dvrFor(c) != null) withDvr++;
    }
    debugPrint('TuliproxRec: $withDvr of ${tuliprox.length} list recordings '
        'for this account (serverDvr=${serverDvr.value})');
  }

  void _ensureEvents(TuliproxLogin l, TuliproxCapabilities caps) {
    if (!caps.eventStream) return;
    final key = '${l.base}|${l.username}';

    if (_eventsKey == key && _events != null) return;
    unawaited(_closeEvents());
    _eventsKey = key;
    final socket = TuliproxEventSocket(l, (e) => _onEvent(l, e));
    _events = socket;
    unawaited(socket.open());
  }

  Future<void> _closeEvents() async {
    final old = _events;
    _events = null;
    _eventsKey = null;
    await old?.close();
  }

  Iterable<Channel> _playingOf(TuliproxLogin l) sync* {
    for (final c in _playing.values) {
      final ref = refOf(c);
      if (ref != null && ref.base == l.base && ref.username == l.username) {
        yield c;
      }
    }
  }

  @visibleForTesting
  void onEventForTest(TuliproxLogin l, Map<String, dynamic> e) =>
      _onEvent(l, e);

  void _onEvent(TuliproxLogin l, Map<String, dynamic> e) {

    debugPrint('Tuliprox: event ${e['type']} ${{
      for (final k in const [
        'uid',
        'virtual_id',
        'reason',
        'group_virtual_id',
        'from_member_vid',
        'to_member_vid',
        'state',
        'max_connections',
      ])
        if (e[k] != null) k: e[k]
    }}');
    switch (e['type']) {
      case 'connection_denied':

        for (final c in _playingOf(l).toList()) {
          unawaited(noteFallback(c, 'user_connections_exhausted'));
        }
      case 'stream_ended':
        final uid = _int(e['uid']);
        final reason = '${e['reason'] ?? ''}';
        String? url;
        for (final entry in _ownUid.entries) {
          if (entry.value == uid) url = entry.key;
        }
        final channel = url == null ? null : _playing[url];
        if (channel == null) return;
        debugPrint('Tuliprox: stream $uid ended on the server ($reason)');
        if (reason == 'kicked') {
          eventNotice.value = (
            url: channel.url,
            text: tr('Another device on your account took over this stream.'),
          );
        } else if (reason == 'preempted') {
          unawaited(noteFallback(channel, 'low_priority_preempted'));
        }
      case 'failover_member_switched':
        final group = _int(e['group_virtual_id']);
        final mine = _ownSwitchAt;
        if (mine != null &&
            DateTime.now().difference(mine) < const Duration(seconds: 20)) {
          return;
        }
        for (final c in _playingOf(l)) {
          if (refOf(c)?.id != group) continue;
          debugPrint('Tuliprox: the server moved $group to another source');
          eventNotice.value = (
            url: c.url,
            text: tr('Tuliprox moved this channel to another of its sources.'),
          );
        }
      case 'recording_finished':
        recordingsChanged.value++;
        final failed = e['state'] == 'failed';
        eventNotice.value = (
          url: '',
          text: failed
              ? tr('A recording on the Tuliprox server failed.')
              : tr('A recording on the Tuliprox server is ready.'),
        );
      case 'resync_required':
        recordingsChanged.value++;
    }
  }

  final Map<String, String> _targets = {};

  Future<
      ({
        TuliproxLogin login,
        TuliproxCapabilities caps,
        TuliproxChannelRef ref
      })?> dvrFor(Channel channel) async {
    final ref = refOf(channel);
    if (ref == null) return null;
    try {
      final l = await playerLogin(ref);
      if (l == null) return null;
      final caps = await _capsOf(l);
      if (caps == null || !caps.canReadRecordings) return null;
      return (login: l, caps: caps, ref: ref);
    } catch (e) {
      debugPrint('Tuliprox: DVR not available ($e)');
      return null;
    }
  }

  bool canRecordNow(Channel channel) {
    final ref = refOf(channel);
    if (ref == null) return false;
    final cached = _caps['${ref.base}|${ref.username}'];
    return cached?.caps?.canRecord ?? false;
  }

  Future<String?> _targetOf(TuliproxLogin l, TuliproxCapabilities caps) async {
    final key = '${l.base}|${l.username}';
    final known = caps.targetName ?? _targets[key];
    if (known != null) return _targets[key] = known;
    try {
      for (final r in await api.recordingRules(l)) {
        if (r.own && r.targetId.isNotEmpty) return _targets[key] = r.targetId;
      }
    } catch (_) {

    }
    return null;
  }

  Future<void> recordOnServer(Channel channel,
      {required String title,
      required DateTime start,
      required DateTime end}) async {
    final dvr = await dvrFor(channel);
    if (dvr == null || !dvr.caps.canRecord) {
      debugPrint('TuliproxRec: record once refused here '
          '(${dvr == null ? 'no server DVR for this playlist' : 'this account may not record'})');
      throw TuliproxRecordingError('recording_forbidden', status: 403);
    }
    debugPrint('TuliproxRec: record once ${dvr.ref}: '
        '${end.difference(start).inMinutes} min, starts in '
        '${start.difference(DateTime.now()).inMinutes} min');
    final l = dvr.login;
    final vid = dvr.ref.id;
    var pre = const Duration(minutes: 1);
    var post = const Duration(minutes: 5);
    final target = await _targetOf(l, dvr.caps);
    Future<void> rest() => api.createRecording(l,
        targetId: target ?? '',
        vid: vid,
        title: title,
        start: start,
        end: end,
        preRoll: pre,
        postRoll: post,
        channelId: channel.epgId,
        channelName: channel.name,
        idempotencyKey: 'vesper-$vid-${start.millisecondsSinceEpoch ~/ 1000}-'
            '${end.millisecondsSinceEpoch ~/ 1000}');
    try {
      try {
        await rest();
      } on TuliproxRecordingError catch (e) {

        if (e.code != 'recording_padding_limit_exceeded') rethrow;
        pre = post = Duration.zero;
        await rest();
      }
    } on TuliproxRecordingError catch (e) {

      if (target != null || e.code != 'recording_invalid_source') rethrow;
      debugPrint('Tuliprox: this server needs the target named, asking its '
          'MCP tool');
      final text = await api.mcpTool(l, 'me_record_program', {
        'vid': vid,
        'program_start': start.millisecondsSinceEpoch ~/ 1000,
        'program_end': end.millisecondsSinceEpoch ~/ 1000,
        'title': title,
        'pre_roll_secs': pre.inSeconds,
        'post_roll_secs': post.inSeconds,
      });
      if (text == null) throw TuliproxRecordingError('recording_needs_target');
    }
    debugPrint('Tuliprox: server recording asked for ${dvr.ref}');
    recordingsChanged.value++;
  }

  Future<TuliproxRecordingRule?> recordWeeklyOnServer(Channel channel,
      {required DateTime start, required Duration duration}) async {
    final dvr = await dvrFor(channel);
    if (dvr == null || !dvr.caps.canRecord) {
      debugPrint('TuliproxRec: weekly refused here '
          '(${dvr == null ? 'no server DVR for this playlist' : 'this account may not record'})');
      throw TuliproxRecordingError('recording_forbidden', status: 403);
    }
    final zone = await deviceTimeZone();
    final at = zone == null ? start.toUtc() : start.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    debugPrint('TuliproxRec: weekly ${dvr.ref}: weekday=${at.weekday} '
        'start=${two(at.hour)}:${two(at.minute)} '
        'duration=${duration.inMinutes} min timezone=${zone ?? 'UTC'} '
        '(${zone == null ? 'no IANA zone from this device: UTC' : 'device zone'}, '
        'device offset ${start.toLocal().timeZoneOffset.inMinutes} min, '
        '${start.toLocal().timeZoneName})');
    final rule = await api.createRecordingRule(dvr.login,
        vid: dvr.ref.id,
        weekday: at.weekday,
        start: '${two(at.hour)}:${two(at.minute)}',
        duration: duration,
        timezone: zone ?? 'UTC',
        preRoll: const Duration(minutes: 1),
        postRoll: const Duration(minutes: 5),
        channelId: channel.epgId);
    if (rule != null && rule.targetId.isNotEmpty) {
      _targets['${dvr.login.base}|${dvr.login.username}'] = rule.targetId;
    }
    debugPrint('Tuliprox: weekly server recording for ${dvr.ref}');
    recordingsChanged.value++;
    return rule;
  }

  static Future<String?> deviceTimeZone() async {
    if (kIsWeb || !(Platform.isAndroid || isAppleTv)) return null;
    try {
      final id = await (isAppleTv
              ? const MethodChannel('vespertv/tvos')
              : const MethodChannel('com.nox.nox_iptv/device_type'))
          .invokeMethod<String>('timeZoneId');
      if (id == null || id.isEmpty) {
        debugPrint('TuliproxRec: the device gave no time zone');
        return null;
      }
      return id;
    } catch (e) {
      debugPrint('TuliproxRec: device time zone not read ($e)');
      return null;
    }
  }

  Future<List<TuliproxServerRecordings>> serverRecordings(
      Iterable<Channel> channels) async {
    final seen = <String>{};
    final out = <TuliproxServerRecordings>[];
    for (final c in channels) {
      final ref = refOf(c);
      if (ref == null || !seen.add('${ref.base}|${ref.username}')) continue;
      final dvr = await dvrFor(c);
      if (dvr == null) continue;
      try {
        final snapshot = await api.recordingSnapshot(dvr.login);
        var rules = const <TuliproxRecordingRule>[];
        try {
          rules = await api.recordingRules(dvr.login);
        } catch (_) {}
        out.add(TuliproxServerRecordings(
            login: dvr.login,
            caps: dvr.caps,
            server: hostOf(dvr.login.base),
            snapshot: snapshot,
            rules: rules,
            channel: c));
      } catch (e) {
        debugPrint('Tuliprox: recordings of ${hostOf(dvr.login.base)} not '
            'read ($e)');
      }
    }
    return out;
  }

  Channel recordingChannel(TuliproxServerRecordings at, TuliproxRecording r) =>
      Channel(
        id: '${at.channel.playlistId}::tpxrec_${r.id}',
        rawId: 'tpxrec_${r.id}',
        playlistId: at.channel.playlistId,
        name: r.title.isEmpty ? r.channelName : r.title,
        group: tr('Recordings'),
        url: api.recordingPlaybackUrl(at.login, r.id),
        httpHeaders: api.recordingHeaders(at.login),
        onDemand: true,
      );

  final Map<String, DateTime> _progressSentAt = {};
  final Map<String, ({DateTime at, Map<String, TuliproxProgress> items})>
      _progressRead = {};

  ({TuliproxChannelRef ref, String kind})? vodRefOf(Channel channel) {
    final u = Uri.tryParse(channel.url);
    if (u == null || u.host.isEmpty) return null;
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    final at = segs.indexWhere((s) => s == 'movie' || s == 'series');
    if (at < 0 || segs.length != at + 4) return null;
    final id = int.tryParse(segs[at + 3].split('.').first);
    if (id == null || id <= 0) return null;
    final l = login.value;
    var base = l != null &&
            Uri.tryParse(l.base)?.host.toLowerCase() == u.host.toLowerCase()
        ? l.base
        : _found[u.host.toLowerCase()];
    if (base == null) return null;
    return (
      ref: TuliproxChannelRef(
          username: Uri.decodeComponent(segs[at + 1]),
          password: Uri.decodeComponent(segs[at + 2]),
          id: id,
          base: base),
      kind: segs[at] == 'movie' ? 'movie' : 'episode',
    );
  }

  Future<void> noteVodProgress(
      Channel channel, Duration position, Duration duration,
      {bool done = false}) async {
    final vod = vodRefOf(channel);
    if (vod == null || duration <= Duration.zero) return;
    final now = DateTime.now();
    final last = _progressSentAt[channel.url];
    if (!done &&
        last != null &&
        now.difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _progressSentAt[channel.url] = now;
    try {
      final l = await playerLogin(vod.ref);
      if (l == null) return;
      final caps = await _capsOf(l);
      if (caps == null || !caps.watchProgress) return;
      await api.saveProgress(l, vod.kind, vod.ref.id,
          positionSecs: position.inSeconds,
          durationSecs: duration.inSeconds,
          seriesId: channel.seriesId);
      _progressRead.remove('${l.base}|${l.username}');
    } catch (e) {
      debugPrint('Tuliprox: progress not saved (${e.runtimeType})');
    }
  }

  Future<bool> pullVodProgress(
      Iterable<Channel> items, StorageService storage) async {
    var changed = false;
    for (final c in items) {
      if (storage.getLastPosition(c.id) > 0) continue;
      final vod = vodRefOf(c);
      if (vod == null) continue;
      try {
        final l = await playerLogin(vod.ref);
        if (l == null) continue;
        final caps = await _capsOf(l);
        if (caps == null || !caps.watchProgress) continue;
        final key = '${l.base}|${l.username}';
        var read = _progressRead[key];
        if (read == null ||
            DateTime.now().difference(read.at) > const Duration(minutes: 1)) {
          final list = await api.progressList(l);
          read = (
            at: DateTime.now(),
            items: {for (final p in list) '${p.kind}:${p.itemId}': p},
          );
          _progressRead[key] = read;
        }
        final p = read.items['${vod.kind}:${vod.ref.id}'];
        if (p == null || p.positionSecs <= 0) continue;
        final duration = p.durationSecs ?? 0;
        final position = p.watched && duration > 0 ? duration : p.positionSecs;
        await storage.setLastPosition(c.id, position * 1000);
        if (duration > 0) await storage.setLastDuration(c.id, duration * 1000);
        changed = true;
      } catch (e) {
        debugPrint('Tuliprox: progress not read (${e.runtimeType})');
      }
    }
    return changed;
  }
}

class TuliproxServerRecordings {
  const TuliproxServerRecordings(
      {required this.login,
      required this.caps,
      required this.server,
      required this.snapshot,
      required this.rules,
      required this.channel});
  final TuliproxLogin login;
  final TuliproxCapabilities caps;

  final String server;
  final TuliproxRecordingSnapshot snapshot;
  final List<TuliproxRecordingRule> rules;

  final Channel channel;
}

String? tuliproxServerRoot(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.isScheme('http') && !u.isScheme('https')) return null;
  if (u.host.isEmpty) return null;
  const routes = {
    'get.php',
    'apiget',
    'm3u',
    'player_api.php',
    'live',
    'm3u-stream',
  };
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  var cut = segs.indexWhere(routes.contains);
  if (cut < 0) cut = segs.isEmpty ? 0 : segs.length - 1;
  final prefix = segs.take(cut).join('/');
  return '${Tuliprox.hostOf(url)}${prefix.isEmpty ? '' : '/$prefix'}';
}

String? tuliproxReasonOf(String raw) =>
    RegExp(r'\[Tuliprox ([a-z_]+)\]').firstMatch(raw)?.group(1);

String tuliproxSplitRefusalText(Object error) {
  if (error is! TuliproxSwitchRefused) {
    return tr("Tuliprox couldn't give this channel its own connection.");
  }
  final code = error.message;
  if (code.contains('stream_not_shared')) {
    return tr(
        "You're the only one watching it on the server: pick the source you want directly.");
  }
  if (code.contains('unsupported_protocol')) {
    return tr(
        'Only a .ts stream can get its own connection. This one plays as HLS.');
  }
  if (error.status == 429 || code.contains('cooldown')) {
    return tr('Wait a moment before switching again.');
  }
  return tr("Tuliprox couldn't give this channel its own connection.");
}

String? tuliproxFallbackText(String reason) {
  switch (reason) {
    case 'channel_unavailable':
      return tr(
          "Tuliprox couldn't start this channel from any of its sources. Try again later, or pick another channel.");
    case 'user_connections_exhausted':
      return tr(
          'Your account is already watching on all the screens it allows. Stop one of them, or wait a moment and try again.');
    case 'provider_connections_exhausted':
      return tr(
          "All of the server's provider connections are in use. Try again later, or watch a channel that's already playing.");
    case 'low_priority_preempted':
      return tr(
          'A stream or recording with a higher priority took this connection.');
    case 'user_account_expired':
      return tr('Your account on this server has expired.');
    case 'provisioning':
      return tr(
          'The server is still setting up this account. Try again in a few minutes.');
    case 'hls_session_or_lease_expired':
      return tr('The stream session ended. Start the channel again.');
    case 'maintenance':
      return tr('This source is in maintenance. Try again later.');
  }
  return null;
}

String? tuliproxFallbackMessage(String reason) {
  final said = tuliproxFallbackText(reason);
  if (said == null) return null;
  final join = Tuliprox.instance.joinableTitles.take(4).join(', ');
  return [
    said,
    if (join.isNotEmpty)
      tr('Playing now on the server, ready to join (in Sources): {channels}',
          {'channels': join}),
  ].join('\n');
}

bool tuliproxSwitchReopened(Object error) =>
    error is TuliproxSwitchRefused &&
    (error.status == 502 || error.message.contains('returned to current'));

String tuliproxRefusalText(Object error, {bool canSplit = false}) {
  if (error is! TuliproxSwitchRefused) {
    return tr("Tuliprox didn't switch the source.");
  }
  final code = error.message;
  if (code.contains('shared_stream')) {
    return canSplit
        ? tr(
            "Someone else is watching this channel on the server. Pick \"Your own connection\" in Sources first, then the source.")
        : tr(
            "Someone else is watching this channel on the server, so its source can't be switched just for you.");
  }
  if (code.contains('in_progress')) {
    return tr('Tuliprox is already switching. Try again in a moment.');
  }
  if (error.status == 429 || code.contains('cooldown')) {
    return tr('Wait a moment before switching again.');
  }
  if (error.status == 502) {
    return tr("That source didn't start. Still on the one before.");
  }
  return tr("Tuliprox didn't switch the source.");
}
