import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../utils/app_store.dart';
import '../utils/desktop_platform.dart';

@immutable
class YouTubeTrailerStream {
  const YouTubeTrailerStream({this.hls, this.muxed, this.muxedHeight = 0});

  final Uri? hls;

  final Uri? muxed;
  final int muxedHeight;

  Uri? get large => hls ?? muxed;

  Uri? get small => muxed ?? hls;
}

@immutable
class MusicAudioStream {
  const MusicAudioStream({
    required this.playlist,
    required this.until,
    this.gainDb = 0,
    this.duration,
    this.saverPlaylist,
  });

  final Uri playlist;

  final Uri? saverPlaylist;

  final DateTime until;

  final double gainDb;

  final Duration? duration;

  double get volume => math.pow(10, gainDb / 20).toDouble().clamp(0.05, 1.0);

  Uri playlistFor({required bool saver}) =>
      saver ? (saverPlaylist ?? playlist) : playlist;
}

@visibleForTesting
({Uri playlist, double? loudness})? audioRenditionOf(String master, Uri base) {
  final renditions = <({String group, Uri uri, double? loudness})>[];
  for (final line in const LineSplitter().convert(master)) {
    if (!line.startsWith('#EXT-X-MEDIA:')) continue;
    final attrs = <String, String>{
      for (final m in RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)')
          .allMatches(line.substring('#EXT-X-MEDIA:'.length)))
        m.group(1)!: m.group(2)!.replaceAll('"', ''),
    };
    if (attrs['TYPE'] != 'AUDIO') continue;
    final raw = attrs['URI'];
    if (raw == null || raw.isEmpty) continue;
    final uri = base.resolve(raw);
    if (uri.scheme != 'https') continue;
    renditions.add((
      group: attrs['GROUP-ID'] ?? '',
      uri: uri,
      loudness: double.tryParse(attrs['YT-EXT-ABSOLUTE-LOUDNESS'] ?? ''),
    ));
  }
  if (renditions.isEmpty) return null;
  int rank(String group) => switch (group) { '234' => 0, '233' => 2, _ => 1 };
  renditions.sort((a, b) => rank(a.group).compareTo(rank(b.group)));
  return (playlist: renditions.first.uri, loudness: renditions.first.loudness);
}

@visibleForTesting
Uri? audioSaverRenditionOf(String master, Uri base) {
  for (final line in const LineSplitter().convert(master)) {
    if (!line.startsWith('#EXT-X-MEDIA:') ||
        !line.contains('TYPE=AUDIO') ||
        !line.contains('GROUP-ID="233"')) {
      continue;
    }
    final raw = RegExp(r'URI="([^"]*)"').firstMatch(line)?.group(1);
    if (raw == null || raw.isEmpty) continue;
    final uri = base.resolve(raw);
    if (uri.scheme == 'https') return uri;
  }
  return null;
}

@visibleForTesting
double loudnessGainDb(Map? audioConfig, {double? fallbackLoudness}) {
  num? read(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');
  final loudness = read(audioConfig?['perceptualLoudnessDb']) ??
      read(audioConfig?['trackAbsoluteLoudnessLkfs']) ??
      fallbackLoudness;
  if (loudness == null) return 0;
  final target = read(audioConfig?['loudnessTargetLkfs']) ?? -14;
  return math.min(0, target - loudness).toDouble();
}

class YouTubeStreams {
  YouTubeStreams({http.Client? client, DateTime Function()? now})
      : _client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  static final instance = YouTubeStreams();

  static bool get supported => !appStoreBuild && !isAppleTv;

  final http.Client _client;
  final DateTime Function() _now;
  final _cache = <String, ({DateTime until, YouTubeTrailerStream? stream})>{};
  final _pending = <String, Future<YouTubeTrailerStream?>>{};

  final _early = <String, Completer<Uri?>>{};
  String? _visitor;
  DateTime? _visitorUntil;
  Future<String?>? _visitorLoad;

  bool get botCheck => _botUntil?.isAfter(_now()) ?? false;
  DateTime? _botUntil;
  bool _botSeen = false, _botTold = false;

  static const _botPause = Duration(minutes: 2);

  bool takeBotNotice() {
    if (!_botSeen || _botTold) return false;
    _botTold = true;
    return true;
  }

  @visibleForTesting
  static bool isBotCheck(String reason) =>
      reason.toLowerCase().contains('not a bot');

  static const _webAgent = 'Mozilla/5.0 (Linux; Android 12; Android TV) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';

  static const _clients = [
    (
      key: 'visionos',
      id: '101',
      version: '1.02',
      agent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
      context: <String, Object>{
        'clientName': 'VISIONOS',
        'clientVersion': '1.02',
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
        'platform': 'MOBILE',
      },
    ),
    (
      key: 'android',
      id: '3',
      version: '20.10.35',
      agent:
          'com.google.android.youtube/20.10.35 (Linux; U; Android 14; en_US) gzip',
      context: <String, Object>{
        'clientName': 'ANDROID',
        'clientVersion': '20.10.35',
        'osName': 'Android',
        'osVersion': '14',
        'platform': 'MOBILE',
        'androidSdkVersion': 34,
      },
    ),
    (
      key: 'ios',
      id: '5',
      version: '20.10.1',
      agent:
          'com.google.ios.youtube/20.10.1 (iPhone16,2; U; CPU iOS 17_4 like Mac OS X)',
      context: <String, Object>{
        'clientName': 'IOS',
        'clientVersion': '20.10.1',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '17.4.0.21E219',
        'platform': 'MOBILE',
      },
    ),
  ];

  Future<YouTubeTrailerStream?> resolve(String videoId) {
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) {
      return Future.value();
    }
    final cached = _cache[videoId];
    if (cached != null && cached.until.isAfter(_now())) {
      return Future.value(cached.stream);
    }
    if (botCheck) return Future.value();
    return _pending.putIfAbsent(videoId, () async {
      final watch = Stopwatch()..start();
      final early = _early[videoId] = Completer<Uri?>();
      final outcome = <String>[];
      final reasons = <String>{};
      YouTubeTrailerStream? stream;
      try {
        stream = await _resolve(videoId, early, outcome, reasons)
            .timeout(const Duration(seconds: 8));
      } catch (_) {
        stream = null;
      }
      final bot = stream == null && reasons.any(isBotCheck);
      _noteBotCheck(refused: bot, answered: stream != null);
      if (!early.isCompleted) early.complete(stream?.small);
      _early.remove(videoId);
      if (_cache.length >= 64) _cache.remove(_cache.keys.first);
      _cache[videoId] = (
        until: _now().add(stream == null ? const Duration(minutes: 2) : _keep),
        stream: stream,
      );
      final said = reasons.isEmpty
          ? ''
          : '; YouTube: ${reasons.map((r) => '"$r"').join(', ')}';
      debugPrint(stream == null
          ? 'Trailer: no YouTube stream for $videoId '
              '(${watch.elapsedMilliseconds} ms; ${outcome.join(', ')}$said)'
          : 'Trailer: YouTube stream ${stream.hls != null ? 'hls' : ''}'
              '${stream.hls != null && stream.muxed != null ? '+' : ''}'
              '${stream.muxed != null ? 'mp4 ${stream.muxedHeight}p' : ''} '
              'in ${watch.elapsedMilliseconds} ms (${outcome.join(', ')})');
      if (bot) {
        debugPrint("Trailer: YouTube's bot check refuses this connection "
            '(a VPN?); no trailer lookups for ${_botPause.inMinutes} min');
      }
      return stream;
    }).whenComplete(() => _pending.remove(videoId));
  }

  static const _keep = Duration(minutes: 20);

  Future<Uri?> resolveSmall(String videoId) {
    final cached = _cache[videoId];
    if (cached != null && cached.until.isAfter(_now())) {
      return Future.value(cached.stream?.small);
    }
    final full = resolve(videoId);
    return _early[videoId]?.future ?? full.then((s) => s?.small);
  }

  void forget(String videoId) => _cache.remove(videoId);

  void _noteBotCheck({required bool refused, required bool answered}) {
    if (refused) {
      _botSeen = true;
      _botUntil = _now().add(_botPause);
    } else if (answered) {
      _botSeen = _botTold = false;
      _botUntil = null;
    }
  }

  final _audio = <String, MusicAudioStream?>{};
  final _audioMissUntil = <String, DateTime>{};
  final _audioPending = <String, Future<MusicAudioStream?>>{};

  Future<MusicAudioStream?> resolveAudio(String videoId) {

    if (kAppStoreBinary) return Future.value();
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) {
      return Future.value();
    }
    final kept = _audio[videoId];
    if (kept != null && kept.until.isAfter(_now())) return Future.value(kept);
    final miss = _audioMissUntil[videoId];
    if (miss != null && miss.isAfter(_now())) return Future.value();
    if (botCheck) return Future.value();
    return _audioPending.putIfAbsent(videoId, () async {
      final watch = Stopwatch()..start();
      var outcome = 'no answer';
      String? reason;
      MusicAudioStream? stream;
      try {
        final client = _clients.firstWhere((c) => c.key == 'visionos');
        final answer = await _player(videoId, client, await _visitorId())
            .timeout(const Duration(seconds: 8));
        outcome = answer.status;
        reason = answer.reason;
        final data = answer.data;
        final master =
            _https((data?['streamingData'] as Map?)?['hlsManifestUrl']);
        if (data != null && master != null) {
          final response = await _client.get(master, headers: {
            'user-agent': client.agent,
          }).timeout(const Duration(seconds: 6));
          outcome = 'master HTTP ${response.statusCode}';
          final text =
              response.statusCode == 200 ? utf8.decode(response.bodyBytes) : '';
          final rendition =
              text.isEmpty ? null : audioRenditionOf(text, master);
          if (rendition != null) {
            final config = (data['playerConfig'] as Map?)?['audioConfig'];
            final lasts = int.tryParse(
                    '${(data['streamingData'] as Map?)?['expiresInSeconds'] ?? ''}') ??
                6 * 3600;
            final seconds = int.tryParse(
                '${(data['videoDetails'] as Map?)?['lengthSeconds'] ?? ''}');
            stream = MusicAudioStream(
              playlist: rendition.playlist,
              saverPlaylist: audioSaverRenditionOf(text, master),
              until: _now().add(Duration(seconds: math.max(600, lasts - 900))),
              gainDb: loudnessGainDb(config is Map ? config : null,
                  fallbackLoudness: rendition.loudness),
              duration: seconds == null || seconds <= 0
                  ? null
                  : Duration(seconds: seconds),
            );
          } else if (response.statusCode == 200) {
            outcome = 'no audio-only rendition';
          }
        }
      } catch (e) {
        outcome = '${e.runtimeType}';
      }
      final bot = stream == null && reason != null && isBotCheck(reason);
      _noteBotCheck(refused: bot, answered: stream != null);
      if (_audio.length >= 200) _audio.remove(_audio.keys.first);
      if (stream == null) {
        _audioMissUntil[videoId] = _now().add(const Duration(minutes: 2));
      } else {
        _audio[videoId] = stream;
        _audioMissUntil.remove(videoId);
      }
      debugPrint(stream == null
          ? 'Music: no YouTube audio for $videoId '
              '(${watch.elapsedMilliseconds} ms; $outcome'
              '${reason == null ? '' : '; YouTube: "$reason"'})'
          : 'Music: YouTube audio for $videoId in '
              '${watch.elapsedMilliseconds} ms '
              '(gain ${stream.gainDb.toStringAsFixed(1)} dB)');
      return stream;
    }).whenComplete(() => _audioPending.remove(videoId));
  }

  void forgetAudio(String videoId) {
    _audio.remove(videoId);
    _audioMissUntil.remove(videoId);
  }

  void warmUp() => unawaited(_visitorId());

  Future<YouTubeTrailerStream?> _resolve(String videoId, Completer<Uri?> early,
      List<String> outcome, Set<String> reasons) async {
    final visitor = await _visitorId();
    Uri? hls;
    Uri? muxed;
    var muxedHeight = 0;
    await Future.wait([
      for (final c in _clients)
        _player(videoId, c, visitor).then((answer) {
          outcome.add('${c.key} ${answer.status}');
          if (answer.reason case final reason?) reasons.add(reason);
          final streaming = answer.data?['streamingData'];
          if (streaming is! Map) return;
          hls ??= _https(streaming['hlsManifestUrl']);
          for (final f in streaming['formats'] is List
              ? streaming['formats'] as List
              : const []) {
            if (f is! Map) continue;
            final url = _https(f['url']);
            final mime = '${f['mimeType'] ?? ''}';
            final height =
                f['height'] is num ? (f['height'] as num).toInt() : 0;

            if (url == null || !mime.startsWith('video/mp4') || height > 1080) {
              continue;
            }
            if (height > muxedHeight) {
              muxed = url;
              muxedHeight = height;
            }
          }
          if (muxed != null && !early.isCompleted) early.complete(muxed);
        }, onError: (Object e) {
          outcome.add('${c.key} ${e.runtimeType}');
        })
    ]);
    if (hls == null && muxed == null) return null;
    return YouTubeTrailerStream(
        hls: hls, muxed: muxed, muxedHeight: muxedHeight);
  }

  static Uri? _https(Object? raw) {
    if (raw is! String) return null;
    final uri = Uri.tryParse(raw);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? uri
        : null;
  }

  Future<({String status, String? reason, Map? data})> _player(
      String videoId,
      ({
        String key,
        String id,
        String version,
        String agent,
        Map<String, Object> context
      }) client,
      String? visitor) async {
    final response = await _client
        .post(
          Uri.https('www.youtube.com', '/youtubei/v1/player',
              {'prettyPrint': 'false'}),
          headers: {
            'content-type': 'application/json',
            'origin': 'https://www.youtube.com',
            'accept-language': 'en-US,en;q=0.9',
            'x-youtube-client-name': client.id,
            'x-youtube-client-version': client.version,
            'user-agent': client.agent,
            if (visitor != null) 'x-goog-visitor-id': visitor,
          },
          body: jsonEncode({
            'videoId': videoId,
            'contentCheckOk': true,
            'racyCheckOk': true,
            'context': {
              'client': {
                ...client.context,
                'hl': 'en',
                'gl': 'US',
                'userAgent': client.agent,
                if (visitor != null) 'visitorData': visitor,
              }
            },
            'playbackContext': {
              'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'}
            },
          }),
        )
        .timeout(const Duration(seconds: 4));
    if (response.statusCode != 200) {
      return (status: 'HTTP ${response.statusCode}', reason: null, data: null);
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map) return (status: 'no answer', reason: null, data: null);
    final playability = data['playabilityStatus'] as Map?;
    final status = '${playability?['status'] ?? 'OK'}';
    final reason = '${playability?['reason'] ?? ''}'.trim();
    return (
      status: status,
      reason: status == 'OK' || reason.isEmpty
          ? null
          : reason.length > 80
              ? reason.substring(0, 80)
              : reason,
      data: status == 'OK' ? data : null,
    );
  }

  Future<String?> _visitorId() {
    final until = _visitorUntil;
    if (until != null && until.isAfter(_now())) return Future.value(_visitor);
    return _visitorLoad ??= () async {
      String? visitor;
      try {
        final response = await _client.get(
            Uri.https('www.youtube.com', '/sw.js_data', {'hl': 'en'}),
            headers: {
              'user-agent': _webAgent,
              'referer': 'https://www.youtube.com/sw.js',
              'accept-language': 'en-US,en;q=0.9',
            }).timeout(const Duration(seconds: 3));
        if (response.statusCode == 200) {
          visitor =
              visitorFromServiceWorkerData(utf8.decode(response.bodyBytes));
        }
      } catch (_) {}
      _visitor = visitor;
      _visitorUntil = _now().add(visitor == null
          ? const Duration(minutes: 1)
          : const Duration(hours: 6));
      return visitor;
    }()
        .whenComplete(() => _visitorLoad = null);
  }

  @visibleForTesting
  static String? visitorFromServiceWorkerData(String body) {
    try {
      var text = body.trimLeft();
      if (text.startsWith(")]}'")) text = text.substring(4);
      final root = jsonDecode(text);
      final value = ((((root as List)[0] as List)[2] as List)[0] as List)[0];
      final visitor = (value as List)[13];
      return visitor is String && visitor.isNotEmpty ? visitor : null;
    } catch (_) {
      return null;
    }
  }
}

String youTubeBotCheckMessage() => tr(
    "YouTube won't play trailers on this connection: it asks to confirm you're not a bot. Using a VPN? Try another server, or turn it off.");
