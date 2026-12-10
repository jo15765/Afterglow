import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/speed_test.dart';

/// MPEG-TS packets on PID 0x100 with a PCR every [pcrEvery] packets, at
/// [mbps]: [seconds] of the stream's clock starting at [startSec].
Uint8List tsStream(
    {required double seconds,
    double mbps = 2,
    double startSec = 0,
    int pcrEvery = 10}) {
  final packets = (seconds * mbps * 1e6 / 8 / 188).round();
  final out = Uint8List(packets * 188);
  final perPacket = 188 * 8 / (mbps * 1e6);
  for (var n = 0; n < packets; n++) {
    final o = n * 188;
    out[o] = 0x47;
    out[o + 1] = 0x01;
    out[o + 2] = 0x00;
    if (n % pcrEvery == 0) {
      out[o + 3] = 0x30; // adaptation + payload
      out[o + 4] = 7;
      out[o + 5] = 0x10; // PCR flag
      final pcr = ((startSec + n * perPacket) * 27e6).round();
      final base = pcr ~/ 300;
      final ext = pcr % 300;
      out[o + 6] = (base >> 25) & 0xFF;
      out[o + 7] = (base >> 17) & 0xFF;
      out[o + 8] = (base >> 9) & 0xFF;
      out[o + 9] = (base >> 1) & 0xFF;
      out[o + 10] = ((base & 1) << 7) | 0x7E | ((ext >> 8) & 1);
      out[o + 11] = ext & 0xFF;
    } else {
      out[o + 3] = 0x10; // payload only
    }
  }
  return out;
}

Channel live(String url) => Channel(
    id: 'p::1',
    rawId: '1',
    playlistId: 'p',
    name: 'Test channel',
    url: url,
    group: 'G');

void main() {
  group('TsClock', () {
    test('reads the stream clock across odd chunk sizes', () {
      final data = tsStream(seconds: 4, mbps: 3);
      final clock = TsClock();
      for (var i = 0; i < data.length; i += 1000) {
        clock.add(
            data.sublist(i, i + 1000 > data.length ? data.length : i + 1000));
      }
      expect(clock.seconds, closeTo(4, 0.05));
      expect(clock.mbps, closeTo(3, 0.1));
    });

    test('a spliced source (clock jump) adds no time', () {
      final clock = TsClock()
        ..add(tsStream(seconds: 2, startSec: 100))
        ..add(tsStream(seconds: 2, startSec: 30));
      expect(clock.seconds, closeTo(4, 0.05));
    });

    test('looksLike', () {
      expect(TsClock.looksLike(tsStream(seconds: 0.1)), isTrue);
      expect(TsClock.looksLike('#EXTM3U'.codeUnits), isFalse);
    });
  });

  test('HLS playlists: variants, segments, live edge', () {
    final base = Uri.parse('http://x.test/live/a/index.m3u8');
    final master = HlsPlaylist.parse(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\nlow.m3u8\n'
        '#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1,BANDWIDTH=5000000\nhigh/index.m3u8\n',
        base);
    expect(master.variants.map((v) => v.bandwidth), [800000, 5000000]);
    expect(master.variants.last.uri.toString(),
        'http://x.test/live/a/high/index.m3u8');
    final media = HlsPlaylist.parse(
        '#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:120\n'
        '#EXTINF:4.0,\nseg120.ts\n#EXTINF:3.5,\nhttp://cdn.test/seg121.ts\n',
        base);
    expect(media.mediaSequence, 120);
    expect(media.targetDuration, 4);
    expect(media.segmentAt(121)!.uri.toString(), 'http://cdn.test/seg121.ts');
    expect(media.segmentAt(121)!.duration, 3.5);
    expect(media.segmentAt(122), isNull);
    expect(media.ended, isFalse);
  });

  test('verdicts: the slower of the whole test and its second half', () {
    ProviderResult r(double pace, double steady) => ProviderResult(
        format: StreamFormat.ts,
        receivedMbps: 1,
        pace: pace,
        steadyPace: steady);
    expect(r(3, 1).verdict, ProviderVerdict.keepsUp); // burst, then real time
    expect(r(1.5, 0.9).verdict, ProviderVerdict.barely);
    expect(r(2, 0.6).verdict, ProviderVerdict.tooSlow); // burst hid it
    expect(
        const ProviderResult(format: StreamFormat.other, receivedMbps: 5)
            .verdict,
        ProviderVerdict.unknown);
    expect(
        const ProviderResult.failed(ProviderFailure.refused, status: 403)
            .verdict,
        ProviderVerdict.failed);
    expect(InternetTier.of(30), InternetTier.uhd);
    expect(InternetTier.of(10), InternetTier.hd);
    expect(InternetTier.of(4), InternetTier.sd);
    expect(InternetTier.of(1), InternetTier.slow);
    // Cloudflare's two Server-Timing headers (2026-11-30).
    const cloudflare = [
      'cfSpeedEdge;dur=4, cfSpeedWorker;dur=41',
      'cfL4;desc="?proto=TCP&rtt=14875&min_rtt=14634&rtt_var=5969"',
    ];
    expect(SpeedTest.serverMs(cloudflare), 41);
    expect(SpeedTest.serverMs(const []), 0);
    expect(SpeedTest.minRttMs(cloudflare), closeTo(14.634, 0.001));
    expect(SpeedTest.minRttMs(const ['cfSpeedEdge;dur=4']), isNull);
  });

  group('against a local server', () {
    late HttpServer server;
    late String base;
    final seen = <String, String?>{};

    // A live MPEG-TS channel: [pace] = seconds of picture sent per second.
    Future<void> sendTs(HttpResponse res, double pace) async {
      res.headers.contentType = ContentType('video', 'mp2t');
      // An opening burst like Tuliprox's, then [pace] by the wall clock.
      res.add(tsStream(seconds: 1));
      var clock = 1.0;
      final sw = Stopwatch()..start();
      try {
        while (true) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final target = 1 + sw.elapsedMicroseconds / 1e6 * pace;
          res.add(tsStream(seconds: target - clock, startSec: clock));
          clock = target;
          await res.flush();
        }
      } catch (_) {
        // The test hung up.
      }
    }

    setUp(() async {
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        final res = req.response;
        seen[req.uri.path] = req.headers.value('user-agent');
        switch (req.uri.path) {
          case '/__down':
            final n = int.parse(req.uri.queryParameters['bytes'] ?? '0');
            // Two headers, like Cloudflare: one used to throw.
            res.headers.add('server-timing', 'cfSpeedEdge;dur=1');
            res.headers.add('server-timing',
                'cfL4;desc="?proto=TCP&rtt=900&min_rtt=700&rtt_var=50"');
            if (n > 0) {
              final block = Uint8List(64 * 1024);
              var left = n;
              try {
                while (left > 0) {
                  final k = left < block.length ? left : block.length;
                  res.add(k == block.length ? block : block.sublist(0, k));
                  left -= k;
                  await res.flush();
                }
              } catch (_) {}
            }
            break;
          case '/live/fast.ts':
            await sendTs(res, 1.0);
            break;
          case '/live/slow.ts':
            await sendTs(res, 0.5);
            break;
          case '/busy/__down':
            res.statusCode = 429;
            res.headers.set('retry-after', '3352');
            break;
          case '/live/gone.ts':
            res.statusCode = 403;
            break;
          case '/hls/master.m3u8':
            res.headers.contentType =
                ContentType('application', 'vnd.apple.mpegurl');
            res.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=900000\n'
                'low.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=4000000\nhigh.m3u8\n');
            break;
          case '/hls/high.m3u8':
            res.write('#EXTM3U\n#EXT-X-TARGETDURATION:1\n'
                '#EXT-X-MEDIA-SEQUENCE:7\n'
                '${[
              for (var i = 7; i < 12; i++) '#EXTINF:1.0,\ns$i.ts\n'
            ].join()}'
                '#EXT-X-ENDLIST\n');
            break;
          default:
            if (req.uri.path.startsWith('/hls/s')) {
              // 1 s of a 2 Mbit/s stream.
              res.add(Uint8List(250000));
            } else {
              res.statusCode = 404;
            }
        }
        try {
          await res.close();
        } catch (_) {}
      });
    });

    tearDown(() => server.close(force: true));

    SpeedTest make() => SpeedTest(
        internetBase: base,
        downloadTime: const Duration(milliseconds: 1500),
        providerTime: const Duration(seconds: 3),
        connections: 2,
        downloadCap: 400 * 1000 * 1000);

    test('internet: ping and download', () async {
      final stages = <SpeedStage>{};
      final r = await make().internet(onProgress: (p) => stages.add(p.stage));
      expect(r, isNotNull);
      expect(r!.mbps, greaterThan(1));
      expect(r.pingMs, 1); // 0.7 ms from cfL4, shown as at least 1
      expect(stages, containsAll([SpeedStage.ping, SpeedStage.download]));
    });

    test('a channel that keeps up, with the player\'s User-Agent', () async {
      final r = await make().provider(live('$base/live/fast.ts'),
          headers: {'User-Agent': 'VesperTV/test'});
      printOnFailure(r.describe());
      expect(r.format, StreamFormat.ts);
      expect(seen['/live/fast.ts'], 'VesperTV/test');
      expect(r.needMbps, closeTo(2, 0.2));
      expect(r.steadyPace, closeTo(1, 0.15));
      expect(r.verdict, ProviderVerdict.keepsUp);
    });

    test('a channel that comes in at half speed', () async {
      final r =
          await make().provider(live('$base/live/slow.ts'), headers: const {});
      expect(r.pace, lessThan(0.85));
      expect(r.verdict, ProviderVerdict.tooSlow);
    });

    test('a refused channel', () async {
      final r =
          await make().provider(live('$base/live/gone.ts'), headers: const {});
      expect(r.failure, ProviderFailure.refused);
      expect(r.status, 403);
    });

    test('HLS: the best variant, its segments', () async {
      final r = await make()
          .provider(live('$base/hls/master.m3u8'), headers: const {});
      expect(r.format, StreamFormat.hls);
      expect(seen.keys, contains('/hls/high.m3u8'));
      expect(seen.keys, isNot(contains('/hls/low.m3u8')));
      expect(r.needMbps, closeTo(2, 0.01));
      expect(r.verdict, ProviderVerdict.keepsUp);
    });

    test('Cloudflare saying 429: no download, its wait kept', () async {
      final t = SpeedTest(
          internetBase: '$base/busy',
          downloadTime: const Duration(milliseconds: 800),
          connections: 2);
      final r = await t.internet();
      expect(r, isNull);
      expect(t.refused, (status: 429, retryAfterSec: 3352));
      expect(seen.keys.where((k) => k.startsWith('/busy')), ['/busy/__down']);
    });

    test('Stop ends a running test at once', () async {
      final t = make();
      final run = t.provider(live('$base/live/fast.ts'), headers: const {});
      await Future<void>.delayed(const Duration(milliseconds: 600));
      t.cancel();
      final r = await run.timeout(const Duration(seconds: 2));
      expect(r.failure, ProviderFailure.stopped);
    });
  });
}
