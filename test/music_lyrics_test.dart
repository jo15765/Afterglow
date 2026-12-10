import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/music/music_lyrics.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';

/// Lyrics: "no lyrics" is kept for the run only when the services answered
/// (alpha 1195 review: after both lookups failed, offline, the song never
/// asked again).
void main() {
  const song = MusicTrack(
      videoId: 'abcdefghijk',
      title: 'A Song',
      artists: [MusicArtistRef('Artist', 'UCartist')],
      duration: Duration(seconds: 200));

  ({MusicLyricsService service, List<String> asked}) make(
      {required bool online}) {
    final asked = <String>[];
    Future<http.Response> answer(http.Request req) async {
      asked.add(req.url.host);
      if (!online) throw http.ClientException('offline', req.url);
      if (req.url.host == 'lrclib.net') {
        return req.url.path == '/api/get'
            ? http.Response('{"code":404}', 404)
            : http.Response('[]', 200);
      }
      // YouTube Music: a song page with no lyrics tab.
      return http.Response(jsonEncode({'contents': {}}), 200);
    }

    final client = MockClient(answer);
    return (
      service: MusicLyricsService(
          client: client, ytm: YtmClient(client: client, country: () => 'US')),
      asked: asked,
    );
  }

  test('both lookups failed: nothing kept, asked again next time', () async {
    final m = make(online: false);
    expect(await m.service.lyricsFor(song), isNull);
    final first = m.asked.length;
    expect(first, greaterThan(0));
    expect(await m.service.lyricsFor(song), isNull);
    expect(m.asked.length, greaterThan(first), reason: 'asked again');
  });

  test('both answered "none": kept, not asked again', () async {
    final m = make(online: true);
    expect(await m.service.lyricsFor(song), isNull);
    final first = m.asked.length;
    expect(m.asked.toSet(), {'lrclib.net', 'music.youtube.com'});
    expect(await m.service.lyricsFor(song), isNull);
    expect(m.asked.length, first, reason: 'kept for the run');
  });
}
