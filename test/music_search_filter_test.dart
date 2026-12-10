import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_search_filter.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';

MusicTrack video(String title, String artist, {String id = ''}) => MusicTrack(
    videoId: id.isEmpty ? title : id,
    title: title,
    artists: [MusicArtistRef(artist)],
    isVideo: true);

void main() {
  // What YouTube Music answered for "old number sev" (2026-12-05, signed
  // out): the owner's screenshot had the Alex Angel / Kochief ones.
  final answered = [
    video('Old Number Seven Night (Lyrics) @timlr_music', 'Tim Rutherford'),
    video('The Trespassers - Old Number Seven', 'webvideoremote'),
    video('TGCF animation (western AU) - Old Number Seven', 'Crimson Monsoon'),
    video('Make It Sweet (Official Video)', 'Old Dominion'),
    video('Seven Steps | featuring Noodle & Pals', 'Super Simple Songs'),
    video('Bass Hit', 'Kochief'),
    video('Lesbian Love', 'Alex Angel'),
    video('Big Strike', 'Alex Angel'),
    video('Sex Factor', 'Alex Angel'),
    video('House Again', 'Hudson Westbrook'),
  ];

  test('a half-typed search keeps only the videos that share its words', () {
    final kept = MusicSearchFilter('old number sev').videos(answered);
    expect(kept.map((v) => v.title), [
      'Old Number Seven Night (Lyrics) @timlr_music',
      'The Trespassers - Old Number Seven',
      'TGCF animation (western AU) - Old Number Seven',
    ]);
  });

  test('one or two words: one is enough; accents and case fold', () {
    final filter = MusicSearchFilter('beyonce');
    expect(filter.related(video('Halo', 'Beyoncé')), isTrue);
    expect(filter.related(video('Bass Hit', 'Kochief')), isFalse);
    expect(
        MusicSearchFilter('devil makes')
            .related(video('Old Number Seven', 'The Devil Makes Three')),
        isTrue);
  });

  test('words that say nothing alone are not counted', () {
    final filter = MusicSearchFilter('the weeknd');
    expect(filter.related(video('Blinding Lights', 'The Weeknd')), isTrue);
    expect(filter.related(video('The Way You Make Me Feel', 'Michael Jackson')),
        isFalse);
    // Only such words: kept as typed.
    expect(
        MusicSearchFilter('the').related(video('The Way', 'Someone')), isTrue);
  });

  test('suggestions: a video only when related, the rest as it came', () {
    const artist = MusicCollection(
        id: 'UC1', kind: MusicCollectionKind.artist, title: 'Alex Angel');
    const song =
        MusicTrack(videoId: 's', title: 'Bass Hit', artists: []); // a song
    final items = MusicSearchFilter('old number sev')
        .items([artist, song, answered[0], answered[6]]);
    expect(items, [artist, song, answered[0]]);
  });

  test('kids: no videos, no Videos chip, no video as the top result', () {
    final results = MusicSearchResults(
      top: answered[6],
      topTracks: [answered[1], const MusicTrack(videoId: 't', title: 'Song')],
      songs: const [MusicTrack(videoId: 'u', title: 'Old Number Seven')],
      videos: answered,
      filters: const [
        (label: 'Videos', params: 'EgWKAQIQAWoSEAQQAxAFEAkQChAQEBUQDhAR'),
        (label: 'Songs', params: 'EgWKAQIIAWoSEAQQAxAFEAkQChAQEBUQDhAR'),
      ],
    );
    final kids = MusicKids.search(results);
    expect(kids.top, isNull);
    expect(kids.topTracks.map((t) => t.videoId), ['t']);
    expect(kids.songs, hasLength(1));
    expect(kids.videos, isEmpty);
    expect(kids.filters.map((f) => f.label), ['Songs']);
  });

  test('kids: a shelf of videos goes, a mixed one keeps its songs', () {
    final shelves = MusicKids.shelves([
      MusicShelf('New music videos', [answered[3], answered[4]]),
      MusicShelf(
          'Mixed', [answered[5], const MusicTrack(videoId: 'a', title: 'A')]),
    ]);
    expect(shelves.map((s) => s.title), ['Mixed']);
    expect(shelves.single.items, hasLength(1));
  });

  group('YouTube Music requests', () {
    Future<Map> sent({required bool kids}) async {
      Map? body;
      final client = YtmClient(
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map;
          return http.Response('{}', 200);
        }),
        language: () => 'en',
        country: () => 'CA',
        signIn: () => null,
        renewed: (_, __) {},
        expired: (_) {},
        kids: () => kids,
      );
      await client.search('old number sev');
      return body!;
    }

    test("a kids profile's ask for Restricted Mode", () async {
      final body = await sent(kids: true);
      expect((body['context'] as Map)['user'], {'enableSafetyMode': true});
    });

    test("anyone else's don't", () async {
      final body = await sent(kids: false);
      expect((body['context'] as Map).containsKey('user'), isFalse);
    });
  });
}
