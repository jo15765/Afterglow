// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../youtube_streams.dart' show MusicAudioStream;
import 'music_catalog.dart';
import 'music_library.dart';
import 'music_models.dart';
import 'music_player.dart';
import 'music_proof.dart';
import 'music_wire.dart';

class ServerMusicCatalog implements MusicCatalog {
  ServerMusicCatalog({
    required String base,
    required this.token,
    List<String> others = const [],
    this.onAddresses,
    this.serverId,
    this.proves = false,
    this.onIdentity,
    this.name = '',
    String deviceId = 'vespertv',
    http.Client? client,
    DateTime Function()? now,
  })  : primary = _trim(base),
        _deviceId = deviceId,
        _client = client ?? _newClient(),
        _now = now ?? DateTime.now {
    _bases.add(primary);
    _addOthers(others);
  }

  static String _trim(String base) {
    final b = base.trim();
    return b.endsWith('/') ? b.substring(0, b.length - 1) : b;
  }

  static http.Client _newClient() =>
      IOClient(HttpClient()..connectionTimeout = _connectTimeout);

  static const _connectTimeout = Duration(seconds: 6);

  static String? normalizeAddress(String typed, {required String like}) {
    var text = typed.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final own = Uri.tryParse(like);
    final port =
        uri.hasPort ? uri.port : (own != null && own.hasPort ? own.port : null);
    return _trim(Uri(
            scheme: uri.scheme,
            host: uri.host,
            port: port,
            path: uri.path == '/' ? '' : uri.path)
        .toString());
  }

  static ServerMusicCatalog? get active => changes.value;

  static final changes = ValueNotifier<ServerMusicCatalog?>(null);

  static void use(ServerMusicCatalog? catalog) {
    final now = changes.value;
    if (catalog != null &&
        now != null &&
        now.primary == catalog.primary &&
        now.token == catalog.token) {

      now._addOthers(catalog._bases.skip(1));
      now.onAddresses = catalog.onAddresses;
      now.onIdentity = catalog.onIdentity;
      now.serverId ??= catalog.serverId;
      now.proves = now.proves || catalog.proves;
      return;
    }
    changes.value = catalog;

    if (catalog != null) unawaited(catalog.info());
  }

  static void wireAccount() {
    MusicLibrary.onLiked = (track, liked) {
      final box = active;
      if (box == null || !box.signedIn) return;
      unawaited(box
          .rate(track.videoId, like: liked)
          .catchError((Object e) => debugPrint('MusicServer: like not sent')));
    };
    MusicPlayer.onPlayCounted = (song) {
      final box = active;
      if (box == null || !box.signedIn) return;
      unawaited(box.addToHistory(song.videoId));
    };
  }

  final String primary;

  String get base => _bases[_at];

  final List<String> _bases = [];
  int _at = 0;

  List<String> get addresses => List.unmodifiable(_bases);

  void Function(List<String> others)? onAddresses;

  String? serverId;

  bool proves;

  void Function(String? serverId, bool proves)? onIdentity;

  final String token;

  final String name;

  final String _deviceId;
  final http.Client _client;
  final DateTime Function() _now;

  bool _signedIn = false;

  bool signedOut = false;

  static const _timeout = Duration(seconds: 15);

  @override
  bool get signedIn => _signedIn;

  Map<String, String> get _headers => {
        'authorization': 'MediaBrowser Client="AfterglowTV", Device="AfterglowTV", '
            'DeviceId="$_deviceId", Version="1", Token="$token"',
        'x-emby-token': token,
        'accept': 'application/json',
      };

  Uri _uri(String path, [Map<String, String>? query, String? on]) {
    final uri = Uri.parse('${on ?? base}/VesperMusic/v1/$path');
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: query);
  }

  Object? _answer(http.Response response, String path) {
    final signed = response.headers['x-vesper-signed-in'];
    if (signed != null) _signedIn = signed == '1';
    if (response.statusCode == 200) {
      signedOut = false;
      try {
        return jsonDecode(utf8.decode(response.bodyBytes));
      } catch (_) {
        throw const MusicUnavailable('unreadable');
      }
    }
    debugPrint('MusicServer: $path HTTP ${response.statusCode}');
    if (response.statusCode == 401) {
      signedOut = true;
      throw const MusicUnavailable('signed out');
    }
    throw MusicUnavailable('HTTP ${response.statusCode}');
  }

  Future<Object?> _get(String path,
      [Map<String, String>? query, Duration timeout = _timeout]) async {
    final response = await _send(path,
        (on) => _client.get(_uri(path, query, on), headers: _headers), timeout);
    return _answer(response, path);
  }

  Future<Object?> _post(String path, Map<String, Object?> body) async {
    final response = await _send(
        path,
        (on) => _client.post(_uri(path, null, on),
            headers: {..._headers, 'content-type': 'application/json'},
            body: jsonEncode(body)),
        _timeout,
        post: true);
    return _answer(response, path);
  }

  DateTime? _noneUntil;
  static const _noneFor = Duration(seconds: 30);

  Future<http.Response> _send(String path,
      Future<http.Response> Function(String on) request, Duration timeout,
      {bool post = false}) async {
    final none = _noneUntil;
    if (none != null && none.isAfter(_now())) {
      throw const MusicUnavailable('no connection');
    }
    final tried = base;
    Object failure;
    try {
      final r = await request(tried).timeout(timeout);
      _noneUntil = null;
      return r;
    } catch (e) {
      failure = e;
    }
    final again = !post || _notConnected(failure);
    if (_bases.length > 1 && again) {
      if (await _moveFrom(tried)) {
        try {
          final r = await request(base).timeout(timeout);
          _noneUntil = null;
          return r;
        } catch (e) {
          failure = e;
        }
      } else {
        _noneUntil = _now().add(_noneFor);
      }
    }
    debugPrint('MusicServer: $path failed (${failure.runtimeType})');
    throw const MusicUnavailable('no connection');
  }

  static bool _notConnected(Object e) =>
      e is SocketException || e is http.ClientException || e is HttpException;

  static const _probeTimeout = Duration(seconds: 5);

  Future<bool>? _moving;

  Future<bool> _moveFrom(String failed) {
    if (base != failed) return Future.value(true);
    return _moving ??= () async {
      try {
        final found = await _firstSameBox([
          for (final b in _bases)
            if (b != failed) b
        ]);
        if (found == null) {
          debugPrint('MusicServer: no other address of ${_bases.length} '
              'is this box');
          return false;
        }
        _useAddress(found, 'the one in use gave no answer');
        return true;
      } finally {
        _moving = null;
      }
    }();
  }

  Future<void> recheck() async {
    if (_bases.length < 2) return;
    final found = await _firstSameBox(_bases);
    if (found == null) return;
    _noneUntil = null;
    if (found != base) _useAddress(found, 'proved first');
  }

  Future<String?> _firstSameBox(List<String> bases) {
    if (bases.isEmpty) return Future.value();
    final done = Completer<String?>();
    var left = bases.length;
    for (final b in bases) {
      _sameBox(b).then<void>((same) {
        if (same && !done.isCompleted) done.complete(b);
      }, onError: (Object _) {}).whenComplete(() {
        if (--left == 0 && !done.isCompleted) done.complete(null);
      });
    }
    return done.future;
  }

  Future<bool> _sameBox(String b) async {
    final nonce = MusicProof.newNonce();
    final http.Response r;
    try {
      r = await _client
          .get(Uri.parse('$b/VesperMusic/v1/prove').replace(queryParameters: {
            'n': nonce,
            't': MusicProof.lookup(token, nonce),
          }))
          .timeout(_probeTimeout);
    } catch (_) {
      return false;
    }
    if (r.statusCode == 200) {
      Map json;
      try {
        json = _map(jsonDecode(utf8.decode(r.bodyBytes)));
      } catch (_) {
        return false;
      }
      final id = json['id'], proof = json['p'];
      if (id is! String || proof is! String) return false;
      final known = serverId;
      if (known != null && id != known) return false;
      final ok = MusicProof.same(proof, MusicProof.answer(token, nonce, id));
      if (!ok) {
        debugPrint('MusicServer: ${_kindOf(b)} address answered a wrong '
            'proof (not this box)');
      }
      return ok;
    }
    if ((r.statusCode == 401 || r.statusCode == 404) && !proves) {
      final known = serverId;
      if (known == null || !_homeOrTailscale(b)) {
        debugPrint('MusicServer: ${_kindOf(b)} address can\'t prove it is '
            'this box (an older box${known == null ? ', its id not known' : ''})');
        return false;
      }
      try {
        final pub = await _client
            .get(Uri.parse('$b/System/Info/Public'))
            .timeout(_probeTimeout);
        if (pub.statusCode != 200) return false;
        final json = _map(jsonDecode(utf8.decode(pub.bodyBytes)));
        return json['VesperMusic'] == 1 && json['Id'] == known;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static bool _homeOrTailscale(String base) => _kindOf(base) != _otherKind;

  void _useAddress(String b, String why) {
    final i = _bases.indexOf(b);
    if (i < 0 || i == _at) return;
    _at = i;

    _audio.clear();
    _audioMissUntil.clear();
    debugPrint('MusicServer: address ${i + 1} of ${_bases.length} '
        '(${_kindOf(b)}) now ($why)');
  }

  static const _otherKind = 'a name or another address';

  static String _kindOf(String base) {
    final host = Uri.tryParse(base)?.host ?? '';
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length == 4 && parts.every((p) => p != null)) {
      final a = parts[0]!, b = parts[1]!;
      if (a == 100 && (b & 0xC0) == 64) return 'Tailscale';
      if (a == 10 ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168)) {
        return 'home network';
      }
    }
    return _otherKind;
  }

  void _addOthers(Iterable<String> others) {
    for (final o in others) {
      final b = _trim(o);
      if (b.isNotEmpty && !_bases.contains(b)) _bases.add(b);
    }
  }

  static Map _map(Object? json) => json is Map ? json : const {};

  Future<Map?> info() async {
    try {
      final json = await _get('info');
      if (json is! Map) return null;
      _learn(json['addrs']);
      await _learnIdentity(json);
      return json;
    } on MusicUnavailable {
      return null;
    }
  }

  Future<void> _learnIdentity(Map info) async {
    final v = info['v'];
    final provesNow = v is int && v >= 2;
    var changed = false;
    if (provesNow && !proves) {
      proves = true;
      changed = true;
    }
    if (serverId == null) {
      try {
        final pub = await _client
            .get(Uri.parse('$base/System/Info/Public'))
            .timeout(_probeTimeout);
        final id = pub.statusCode == 200
            ? _map(jsonDecode(utf8.decode(pub.bodyBytes)))['Id']
            : null;
        if (id is String && id.isNotEmpty) {
          serverId = id;
          changed = true;
        }
      } catch (_) {}
    }
    if (changed) onIdentity?.call(serverId, proves);
  }

  void _learn(Object? addrs) {
    if (addrs is! List) return;
    final before = _bases.length;
    _addOthers([
      for (final a in addrs)
        if (a is String &&
            (a.startsWith('http://') || a.startsWith('https://')))
          a,
    ]);
    if (_bases.length == before) return;
    debugPrint('MusicServer: the box named ${_bases.length - before} more '
        'address(es) (${_bases.skip(before).map(_kindOf).join(', ')})');
    onAddresses?.call(_bases.skip(1).toList());
  }

  @override
  Future<MusicSearchResults> search(String query) async =>
      MusicWire.searchFrom(await _get('search', {'q': query}));

  @override
  Future<MusicSearchResults> searchFiltered(
          String query, String params) async =>
      MusicWire.searchFrom(
          await _get('search', {'q': query, 'params': params}));

  @override
  Future<List<MusicTrack>> searchSongs(String query) async =>
      MusicWire.tracksFrom(_map(await _get('songs', {'q': query}))['tr']);

  @override
  Future<({List<String> words, List<Object> items})> suggestions(
      String input) async {
    final json = _map(await _get('suggest', {'q': input}));
    return (
      words: [
        for (final w in (json['w'] is List ? json['w'] as List : const []))
          if (w is String) w,
      ],
      items: MusicWire.itemsFrom(json['items']),
    );
  }

  @override
  Future<List<MusicShelf>> home() async =>
      MusicWire.shelvesFrom(_map(await _get('home'))['sh']);

  @override
  Future<List<MusicShelf>> charts() async =>
      MusicWire.shelvesFrom(_map(await _get('charts'))['sh']);

  @override
  Future<List<MusicShelf>> newReleases() async =>
      MusicWire.shelvesFrom(_map(await _get('new'))['sh']);

  @override
  Future<List<MusicCollection>> moods() async =>
      MusicWire.collectionsFrom(_map(await _get('moods'))['items']);

  @override
  Future<MusicPage> page(String id, {String? params}) async {
    final page = MusicWire.pageFrom(
        await _get('page', {'id': id, if (params != null) 'params': params}));
    if (page == null) throw const MusicUnavailable('unreadable');
    return page;
  }

  @override
  Future<({List<MusicTrack> tracks, String? continuation})> more(
      String continuation,
      {MusicPage? page}) async {
    final json = _map(await _get('more', {
      'c': continuation,
      if (page != null) 'page': page.id,
    }));
    final next = json['c'];
    return (
      tracks: MusicWire.tracksFrom(json['tr']),
      continuation: next is String && next.isNotEmpty ? next : null,
    );
  }

  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) async =>
      MusicWire.radioFrom(await _get('radio', {
        'v': videoId,
        if (playlistId != null) 'pl': playlistId,
        if (params != null) 'params': params,
      }));

  @override
  Future<MusicRadio> radioMore(String continuation,
          {String? playlistId}) async =>
      MusicWire.radioFrom(await _get('radio', {
        'c': continuation,
        if (playlistId != null) 'pl': playlistId,
      }));

  @override
  Future<({String text, String? source})?> lyrics(String videoId) async {
    final json = await _get('lyrics', {'v': videoId});
    if (json is! Map || json['text'] is! String) return null;
    final source = json['source'];
    return (
      text: json['text'] as String,
      source: source is String && source.isNotEmpty ? source : null,
    );
  }

  @override
  Future<List<Object>> library(String browseId, {int pages = 3}) async =>
      MusicWire.itemsFrom(_map(
          await _get('library', {'id': browseId, 'pages': '$pages'}))['items']);

  @override
  Future<void> rate(String videoId, {required bool like}) =>
      _post('rate', {'v': videoId, 'like': like});

  @override
  Future<String?> createPlaylist(String title, List<String> videoIds,
      {String description = ''}) async {
    final json = _map(await _post('playlists',
        {'title': title, 'ids': videoIds, 'description': description}));
    final id = json['id'];
    return id is String && id.isNotEmpty ? id : null;
  }

  @override
  Future<void> addToPlaylist(String playlistId, List<String> videoIds) =>
      _post('playlists/add', {'id': playlistId, 'ids': videoIds});

  @override
  Future<void> addToHistory(String videoId) async {
    try {
      await _post('history', {'v': videoId});
    } on MusicUnavailable {

    }
  }

  final _audio = <String, MusicAudioStream>{};
  final _audioMissUntil = <String, DateTime>{};
  final _audioPending = <String, Future<MusicAudioStream?>>{};

  Future<MusicAudioStream?> audio(String videoId) {
    final kept = _audio[videoId];
    if (kept != null && kept.until.isAfter(_now())) return Future.value(kept);
    final miss = _audioMissUntil[videoId];
    if (miss != null && miss.isAfter(_now())) return Future.value();
    return _audioPending.putIfAbsent(videoId, () async {
      MusicAudioStream? stream;
      try {
        final json = _map(
            await _get('audio', {'v': videoId}, const Duration(seconds: 10)));
        stream = _streamOf(json);
      } on MusicUnavailable catch (e) {
        debugPrint('MusicServer: no audio for $videoId ($e)');
      }
      if (_audio.length >= 200) _audio.remove(_audio.keys.first);
      if (stream == null) {
        _audioMissUntil[videoId] = _now().add(const Duration(minutes: 2));
      } else {
        _audio[videoId] = stream;
        _audioMissUntil.remove(videoId);
      }
      return stream;
    }).whenComplete(() => _audioPending.remove(videoId));
  }

  MusicAudioStream? _streamOf(Map json) {
    Uri? link(Object? path) {
      if (path is! String || path.isEmpty) return null;
      final uri = Uri.parse('$base$path');
      return uri
          .replace(queryParameters: {...uri.queryParameters, 'api_key': token});
    }

    final playlist = link(json['u']);
    if (playlist == null) return null;
    final until = json['x'];
    final gain = json['g'];
    final seconds = json['d'];
    return MusicAudioStream(
      playlist: playlist,
      saverPlaylist: link(json['us']),
      until: until is int
          ? DateTime.fromMillisecondsSinceEpoch(until)
          : _now().add(const Duration(hours: 1)),
      gainDb: gain is num ? gain.toDouble() : 0,
      duration:
          seconds is int && seconds > 0 ? Duration(seconds: seconds) : null,
    );
  }

  void forgetAudio(String videoId) {
    _audio.remove(videoId);
  }
}
