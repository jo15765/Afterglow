import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:nox_iptv/services/aether/aether_player.dart';
import 'package:nox_iptv/widgets/desktop_data_pool_card.dart';

/// The AetherEngine player's Dart half (dev-notes/aether-engine.md) against
/// a fake `vesper/aether` plugin.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vesper/aether');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Map<String, Object?> Function(MethodCall call) answer;

  setUp(() {
    calls = [];
    answer = (call) => {'ok': true};
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return answer(call);
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  /// The plugin sends [event] for player [id].
  Future<void> send(int id, Map<String, Object?> event) async {
    const codec = StandardMethodCodec();
    final done = Completer<void>();
    await messenger.handlePlatformMessage(
        'vesper/aether',
        codec.encodeMethodCall(MethodCall('event', {...event, 'id': id})),
        (_) => done.complete());
    await done.future;
  }

  Map<Object?, Object?> argsOf(String method) =>
      calls.lastWhere((c) => c.method == method).arguments as Map;

  test('open sends the link, headers, live window and audio delay', () async {
    final aether = AetherPlayer(tag: 'test');
    final player = Player(platformPlayer: aether);
    expect(await aether.created, isTrue);
    await player.open(Media('http://example.com/live/1.ts', httpHeaders: const {
      'User-Agent': 'VesperTV'
    }, extras: const {
      'aether': {'live': true, 'dvrSeconds': 1800, 'audioDelaySeconds': 0.2},
    }));
    final args = argsOf('open');
    expect(args['id'], aether.id);
    expect(args['url'], 'http://example.com/live/1.ts');
    expect(args['headers'], {'User-Agent': 'VesperTV'});
    expect(args['live'], isTrue);
    expect(args['dvr'], 1800.0);
    expect(args['audioDelay'], 0.2);
    expect(args['autoplay'], isTrue);
    await player.dispose();
    expect(calls.last.method, 'dispose');
  });

  test('a movie opens at its place, paused when asked', () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    await player.open(
        Media('http://example.com/movie.mkv',
            start: const Duration(seconds: 90, milliseconds: 500)),
        play: false);
    final args = argsOf('open');
    expect(args['start'], 90.5);
    expect(args['live'], isFalse);
    expect(args['dvr'], isNull);
    expect(args['autoplay'], isFalse);
    await player.dispose();
  });

  test('events become media_kit state and streams', () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    final playing = <bool>[];
    final sub = player.stream.playing.listen(playing.add);
    await player.open(Media('http://example.com/movie.mkv'));

    await send(aether.id, {
      'type': 'state',
      'state': 'playing',
      'phase': 'rebuffering',
    });
    expect(player.state.playing, isTrue);
    expect(player.state.buffering, isTrue);

    await send(
        aether.id, {'type': 'state', 'state': 'playing', 'phase': 'playing'});
    expect(player.state.buffering, isFalse);

    await send(aether.id, {
      'type': 'time',
      'pos': 12.5,
      'dur': 5400.0,
      'buf': 40.0,
      'live': false,
    });
    expect(player.state.position, const Duration(milliseconds: 12500));
    expect(player.state.duration, const Duration(seconds: 5400));
    expect(player.state.buffer, const Duration(seconds: 40));
    expect(aether.liveRange.value, isNull);

    await send(aether.id, {
      'type': 'video',
      'w': 3840,
      'h': 1608,
      'par': 1.0,
      'format': 'dolbyVision',
      'codec': 'hevc',
      'fps': 23.976,
      'videoDecoder': 'VideoToolbox HEVC (HW)',
      'container': 'matroska,webm',
      'audioDelivery': 'streamCopy',
    });
    expect(player.state.width, 3840);
    expect(player.state.height, 1608);
    expect(aether.info.value!.dynamicRangeLabel, 'Dolby Vision');
    expect(aether.info.value!.ratio, closeTo(3840 / 1608, 1e-9));

    await send(aether.id, {
      'type': 'sub',
      'lines': ['Hello', 'there']
    });
    expect(player.state.subtitle, ['Hello', 'there']);
    await send(aether.id, {'type': 'sub', 'lines': <String>[]});
    expect(player.state.subtitle, ['', '']);

    await send(aether.id, {'type': 'ended'});
    expect(player.state.completed, isTrue);
    expect(player.state.playing, isFalse);
    await pumpEventQueue();
    await sub.cancel();
    expect(playing, [true, false]);
    await player.dispose();
  });

  test('live: no length, and what the engine keeps', () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    await player.open(Media('http://example.com/live/1.ts'));
    await send(aether.id, {
      'type': 'time',
      'pos': 100.0,
      'dur': 130.0,
      'buf': 104.0,
      'live': true,
      'lo': 10.0,
      'hi': 128.0,
      'edge': 130.0,
      'behind': 30.0,
    });
    expect(player.state.duration, Duration.zero);
    final range = aether.liveRange.value!;
    expect(range.start, const Duration(seconds: 10));
    expect(range.end, const Duration(seconds: 128));
    expect(range.edge, const Duration(seconds: 130));
    expect(range.behind, const Duration(seconds: 30));
    await player.dispose();
  });

  test('tracks: ids, names, the playing ones and Atmos', () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    await player.open(Media('http://example.com/movie.mkv'));
    await send(aether.id, {
      'type': 'tracks',
      'audio': [
        {
          'id': 1,
          'name': 'English',
          'language': 'eng',
          'codec': 'eac3',
          'channels': 6,
          'atmos': true
        },
        {
          'id': 2,
          'name': null,
          'language': 'fra',
          'codec': 'ac3',
          'channels': 6,
          'commentary': true
        },
      ],
      'sub': [
        {'id': 3, 'name': 'English', 'language': 'eng', 'codec': 'subrip'},
        {
          'id': 4,
          'name': null,
          'language': 'eng',
          'codec': 'hdmv_pgs_subtitle',
          'forced': true
        },
      ],
      'audioActive': 1,
      'subActive': null,
    });
    final audio = player.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    expect(audio.map((t) => t.id), ['1', '2']);
    expect(audio.first.channelscount, 6);
    expect(audio.first.codec, 'eac3');
    expect(audio.last.title, 'Commentary');
    expect(player.state.track.audio.id, '1');
    expect(player.state.track.subtitle.id, 'no');
    expect(aether.atmosTracks, {'1'});
    final subs = player.state.tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    expect(subs.last.image, isTrue);
    expect(subs.last.title, 'Forced');

    await player.setAudioTrack(audio.last);
    expect(argsOf('audioTrack')['index'], 2);
    await player.setSubtitleTrack(subs.first);
    expect(argsOf('subtitleTrack')['index'], 3);
    await player.setSubtitleTrack(SubtitleTrack.no());
    expect(argsOf('subtitleTrack')['index'], -1);
    expect(player.state.track.subtitle.id, 'no');
    await player.dispose();
  });

  test('a failed open: error stream, failure with its kind, not playing',
      () async {
    answer = (call) => call.method == 'open'
        ? {
            'ok': false,
            'kind': 'sourceRefused',
            'message':
                'The origin answered 403 for http://user:pass@host/live/1.ts',
            'code': 403,
          }
        : {'ok': true};
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    final errors = <String>[];
    final failures = <AetherFailure>[];
    final e = player.stream.error.listen(errors.add);
    final f = aether.failures.listen(failures.add);
    await player.open(Media('http://example.com/live/1.ts'));
    await pumpEventQueue();
    expect(errors, hasLength(1));
    expect(failures.single.kind, 'sourceRefused');
    expect(failures.single.code, 403);
    expect(failures.single.providerRefused, isTrue);
    expect(failures.single.describe(), isNot(contains('user:pass')));
    expect(player.state.playing, isFalse);
    await e.cancel();
    await f.cancel();
    await player.dispose();
  });

  test('a cancelled open (a newer one took over) is no failure', () async {
    answer = (call) =>
        call.method == 'open' ? {'ok': false, 'cancelled': true} : {'ok': true};
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    final failures = <AetherFailure>[];
    final f = aether.failures.listen(failures.add);
    await player.open(Media('http://example.com/live/1.ts'));
    await pumpEventQueue();
    expect(failures, isEmpty);
    await f.cancel();
    await player.dispose();
  });

  test('transport and volume go to the engine', () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    await player.open(Media('http://example.com/movie.mkv'));
    await player.seek(const Duration(minutes: 2));
    expect(argsOf('seek')['seconds'], 120.0);
    expect(player.state.position, const Duration(minutes: 2));
    await player.setVolume(40);
    expect(argsOf('volume')['volume'], 0.4);
    await player.setRate(1.5);
    expect(argsOf('rate')['rate'], 1.5);
    await player.pause();
    expect(calls.last.method, 'pause');
    expect(player.state.playing, isFalse);
    await player.play();
    expect(calls.last.method, 'play');
    await aether.setAudioDelay(const Duration(milliseconds: -250));
    expect(argsOf('audioDelay')['seconds'], -0.25);
    await player.dispose();
  });

  test('the engine not starting fails the open', () async {
    answer = (call) => call.method == 'create'
        ? {'ok': false, 'why': 'needs iOS / tvOS 18'}
        : {'ok': true};
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    final failures = <AetherFailure>[];
    final f = aether.failures.listen(failures.add);
    await player.open(Media('http://example.com/movie.mkv'));
    await pumpEventQueue();
    expect(failures.single.kind, 'engineDidNotStart');
    expect(calls.where((c) => c.method == 'open'), isEmpty);
    await f.cancel();
    await player.dispose();
  });

  test('the Data pool reads the engine under mpv\'s names', () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    await player.open(Media('http://example.com/movie.mkv'));
    await send(aether.id, {
      'type': 'video',
      'w': 1920,
      'h': 1080,
      'format': 'hdr10',
      'codec': 'hevc',
      'fps': 50.0,
      'bitrate': 8000000,
      'videoDecoder': 'VideoToolbox HEVC (HW)',
      'container': 'mpegts',
      'audioDelivery': 'streamCopy',
    });
    final stats =
        DesktopStreamStats(DesktopStreamStats.aetherValues(player, aether));
    expect(stats.integer('video-params/w'), 1920);
    expect(stats.hdr, 'HDR10');
    expect(stats.container, 'MPEG-TS');
    expect(stats.decoder, contains('videotoolbox'));
    expect(stats['current-ao'], 'AetherEngine (streamCopy)');
    await player.dispose();
  });

  test(
      'Rebuffers: stalls after it played, not the first load, a seek or a pause',
      () async {
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    Future<void> phase(String phase, {String state = 'playing'}) =>
        send(aether.id, {'type': 'state', 'state': state, 'phase': phase});

    aether.beginRebuffers('ch1');
    await player.open(Media('http://example.com/live.ts'));
    // The first fill.
    await phase('rebuffering');
    await phase('playing');
    expect(aether.rebuffers.count, 0);

    // A real stall, then a reconnect.
    await phase('rebuffering');
    await phase('playing');
    await phase('stalled(reconnecting: true)');
    await phase('playing');
    expect(aether.rebuffers.count, 2);

    // A seek's own wait.
    await phase('seeking');
    await phase('rebuffering');
    await phase('playing');
    expect(aether.rebuffers.count, 2);

    // Paused by the viewer.
    await player.pause();
    await phase('rebuffering', state: 'paused');
    await phase('paused', state: 'paused');
    expect(aether.rebuffers.count, 2);

    // The same channel again (a reopen) carries on; another starts from 0.
    aether.beginRebuffers('ch1');
    expect(aether.rebuffers.count, 2);
    aether.beginRebuffers('ch2');
    expect(aether.rebuffers.count, 0);
    await player.dispose();
  });

  test('links never reach Send log', () {
    expect(
        AetherChannel.withoutLinks(
            'open http://user:secret@provider.example:8080/live/u/p/1.ts failed'),
        'open <provider.example> failed');
  });

  test("the engine's video codec as the quality tags name it", () {
    expect(AetherVideoInfo.codecLabel('hevc'), 'HEVC');
    expect(AetherVideoInfo.codecLabel('HEVC Main 10'), 'HEVC');
    expect(AetherVideoInfo.codecLabel('h264'), 'H.264');
    expect(AetherVideoInfo.codecLabel('av1'), 'AV1');
    expect(AetherVideoInfo.codecLabel('mpeg2video'), 'MPEG-2');
    expect(AetherVideoInfo.codecLabel(''), isNull);
    expect(AetherVideoInfo.codecLabel(null), isNull);
  });

  test('Atmos reaches the receiver only when passed through or rendered', () {
    // LOG-V9EEWV (1160): the Dolby Vision copy's English E-AC-3 Atmos was
    // passed through; the HDR10 copy's TrueHD Atmos went through the E-AC-3
    // bridge (5.1, no heights).
    expect(AetherPlayer.atmosPath('Stream-copy (EAC3+JOC Atmos)'), isTrue);
    expect(AetherPlayer.atmosPath('TRUEHD Atmos → 7.1.4 PCM'), isTrue);
    expect(AetherPlayer.atmosPath('DTS:X → 7.1.4 PCM'), isTrue);
    expect(AetherPlayer.atmosPath('TRUEHD → EAC3 bridge'), isFalse);
    expect(AetherPlayer.atmosPath('TRUEHD Atmos → EAC3 bridge'), isFalse);
    expect(AetherPlayer.atmosPath('Stream-copy (AC3)'), isFalse);
  });

  test("the engine's telemetry: what the overlay's lines read (owner, 1164)",
      () {
    final t = AetherTelemetry.fromMap(const {
      'net': 42.5,
      'avg': 17.2,
      'buf': 8.4,
      'drop': 3,
      'bytes': 123456789,
      'fps': -1,
    });
    expect(t.networkMbps, 42.5);
    expect(t.averageMbps, 17.2);
    expect(t.bufferSeconds, 8.4);
    expect(t.droppedFrames, 3);
    expect(t.bytes, 123456789);
    expect(t.fps, isNull); // not measured on this route
    expect(AetherTelemetry.fromMap(const {}).networkMbps, isNull);
  });
}
