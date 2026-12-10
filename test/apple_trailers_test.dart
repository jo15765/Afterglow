import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/apple_trailers.dart';

/// Apple TV's slideshow trailers (owner, 2026-12-01: "iTunes on Apple TV"):
/// Apple's own film previews from the iTunes Search API.
void main() {
  Map<String, Object?> film(String name, String date, {String? preview}) => {
        'kind': 'feature-movie',
        'trackName': name,
        'releaseDate': '${date}T08:00:00Z',
        'previewUrl': preview ??
            'https://video-ssl.itunes.apple.com/itunes-assets/x/$name.m4v',
      };

  group('pick', () {
    final results = [
      {
        'kind': 'tv-episode',
        'trackName': 'Gladiator II',
        'previewUrl': 'https://video-ssl.itunes.apple.com/ep.m4v',
      },
      film('Gladiator', '2000-05-05'),
      film('Gladiator II', '2024-11-22'),
    ];

    test('the film with the same title, not an episode or a near name', () {
      expect(
          AppleTrailers.pick(results, title: 'Gladiator II', year: 2024)
              .toString(),
          contains('Gladiator%20II.m4v'));
      expect(AppleTrailers.pick(results, title: 'gladiator  ii!').toString(),
          contains('Gladiator%20II.m4v'));
    });

    test('a year more than one off is another film', () {
      expect(
          AppleTrailers.pick(results, title: 'Gladiator', year: 1992), isNull);
      expect(AppleTrailers.pick(results, title: 'Gladiator', year: 2001),
          isNotNull);
    });

    // Owner on 1116: every film said "No trailer found".
    test("Apple's name with the year: The Odyssey (2026)", () {
      final odyssey = [
        film('The Odyssey: The Real Story', '2026-06-29'),
        film('The Odyssey (2026)', '2026-07-14',
            preview: 'https://a/odyssey.m4v'),
      ];
      expect(AppleTrailers.pick(odyssey, title: 'The Odyssey', year: 2026),
          Uri.parse('https://a/odyssey.m4v'));
      expect(
          AppleTrailers.pick(odyssey, title: 'The Odyssey', year: 1997), isNull,
          reason: 'the year still has to match');
    });

    test('only https previews', () {
      expect(
          AppleTrailers.pick(
              [film('Wicked', '2024-11-22', preview: 'http://a/b.m4v')],
              title: 'Wicked'),
          isNull);
    });
  });

  group('previewFor', () {
    late List<Uri> asked;
    setUp(() {
      asked = [];
      AppleTrailers.instance.clearForTest();
    });
    tearDown(() => AppleTrailers.clientFactory = http.Client.new);

    void answer(List<Map<String, Object?>> Function(String country) results) {
      AppleTrailers.clientFactory = () => MockClient((r) async {
            asked.add(r.url);
            final list = results(r.url.queryParameters['country']!);
            return http.Response(
                jsonEncode({'resultCount': list.length, 'results': list}), 200);
          });
    }

    test('asked once per title (remembered), the US when the country has none',
        () async {
      answer((country) =>
          country == 'US' ? [film('Some Film', '2025-03-01')] : const []);
      final first = await AppleTrailers.instance
          .previewFor(title: 'Some Film', year: 2025);
      expect(first.toString(), contains('Some%20Film.m4v'));
      final count = asked.length;
      expect(asked.last.queryParameters['country'], 'US');
      expect(asked.first.queryParameters, isNot(contains('media')),
          reason: 'media=movie answered nothing (checked 2026-12-01)');
      expect(asked.first.queryParameters['limit'], '50',
          reason: 'songs of the same name come first');
      await AppleTrailers.instance.previewFor(title: 'Some Film', year: 2025);
      expect(asked.length, count, reason: 'remembered');
    });

    test('no answer: null, never an error, asked again next time', () async {
      AppleTrailers.clientFactory = () => MockClient((r) async {
            asked.add(r.url);
            return http.Response('nope', 503);
          });
      expect(await AppleTrailers.instance.previewFor(title: 'X'), isNull);
      final first = asked.length;
      expect(await AppleTrailers.instance.previewFor(title: 'X'), isNull);
      expect(asked.length, greaterThan(first),
          reason: 'a miss is not remembered');
    });
  });
}
