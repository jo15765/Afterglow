import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/youtube_streams.dart';

/// V-Musik's songs play YouTube's audio-only HLS rendition (the single
/// audio files stop after ~1 MB without YouTube's own token, 2026-12-04).
/// Fixtures: a real Vision Pro player answer + master playlist, scrubbed.
void main() {
  const id = '4D7u5KF7SP8';
  final playerAnswer =
      File('test/fixtures/music/player_visionos.json').readAsStringSync();
  final master = File('test/fixtures/music/hls_master.m3u8').readAsStringSync();
  final serviceWorker = ")]}'\n${jsonEncode([
        [
          'a',
          null,
          [
            [
              [for (var i = 0; i < 13; i++) i, 'CgtWaXNpdG9yMTIz']
            ],
            'not-used'
          ]
        ]
      ])}";

  ({YouTubeStreams service, List<http.Request> asked}) make(
      {String? status, int masterStatus = 200, DateTime Function()? now}) {
    final asked = <http.Request>[];
    final service = YouTubeStreams(
        now: now,
        client: MockClient((req) async {
          asked.add(req);
          if (req.url.path == '/sw.js_data') {
            return http.Response(serviceWorker, 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            expect(req.headers['x-youtube-client-name'], '101',
                reason: 'only the Vision Pro client has the HLS pieces');
            if (status != null) {
              return http.Response(
                  jsonEncode({
                    'playabilityStatus': {
                      'status': status,
                      'reason': "Sign in to confirm you're not a bot"
                    }
                  }),
                  200);
            }
            return http.Response(playerAnswer, 200);
          }
          if (req.url.host == 'manifest.googlevideo.test') {
            return http.Response(master, masterStatus);
          }
          return http.Response('', 404);
        }));
    return (service: service, asked: asked);
  }

  test('the 128k audio-only rendition, levelled to -14 LKFS', () async {
    final t = make();
    final audio = await t.service.resolveAudio(id);
    expect(audio, isNotNull);
    expect(audio!.playlist.toString(), contains('/itag/234/'));
    // -14 - (-10.86) = -3.14 dB: about 70 % volume.
    expect(audio.gainDb, closeTo(-3.14, 0.001));
    expect(audio.volume, closeTo(0.697, 0.002));
    expect(audio.duration, const Duration(seconds: 370));
    // Kept: a second lookup asks nobody.
    final before = t.asked.length;
    expect(await t.service.resolveAudio(id), same(audio));
    expect(t.asked.length, before);
  });

  test('YouTube links last 6 h: asked again 15 min before they run out',
      () async {
    var now = DateTime(2026, 12, 4, 20);
    final t = make(now: () => now);
    final first = await t.service.resolveAudio(id);
    // expiresInSeconds 21540 - 900.
    expect(first!.until,
        DateTime(2026, 12, 4, 20).add(const Duration(seconds: 20640)));
    now = first.until.add(const Duration(seconds: 1));
    final second = await t.service.resolveAudio(id);
    expect(second, isNot(same(first)));
  });

  test("bot check: no song, and lookups pause", () async {
    final t = make(status: 'LOGIN_REQUIRED');
    expect(await t.service.resolveAudio(id), isNull);
    expect(t.service.botCheck, isTrue);
    expect(t.service.takeBotNotice(), isTrue);
    final asked = t.asked.length;
    expect(await t.service.resolveAudio('AbCdEfGhI12'), isNull);
    expect(t.asked.length, asked, reason: 'paused while the block lasts');
  });

  test('no master playlist = no song, retried after a while', () async {
    final t = make(masterStatus: 403);
    expect(await t.service.resolveAudio(id), isNull);
    expect(t.service.botCheck, isFalse);
    final asked = t.asked.length;
    expect(await t.service.resolveAudio(id), isNull);
    expect(t.asked.length, asked, reason: '"none" is kept 2 minutes');
    t.service.forgetAudio(id);
    await t.service.resolveAudio(id);
    expect(t.asked.length, greaterThan(asked));
  });

  test('rendition choice and loudness rules', () {
    final base = Uri.parse('https://m.test/master.m3u8');
    const only233 = '#EXTM3U\n'
        '#EXT-X-MEDIA:URI="a/233.m3u8",TYPE=AUDIO,GROUP-ID="233"\n';
    expect(audioRenditionOf(only233, base)!.playlist.toString(),
        'https://m.test/a/233.m3u8');
    expect(audioRenditionOf('#EXTM3U\n#EXT-X-STREAM-INF:X=1\nv.m3u8\n', base),
        isNull);
    // Quiet songs are never turned up.
    expect(loudnessGainDb({'perceptualLoudnessDb': -20}), 0);
    expect(loudnessGainDb(null, fallbackLoudness: -8), -6);
    expect(loudnessGainDb(null), 0);
  });
}
