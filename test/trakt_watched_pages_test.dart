import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/tracker_api.dart';

/// Trakt since 2026-07-03 (trakt-api discussion #775): `/sync/watched/*`
/// answer page 1 of up to 100 items unless a page is asked for, and shows
/// list their seasons only with `extended=progress`. VesperTV asked for
/// neither, so no episode was ever marked watched from Trakt and an account
/// with 100+ films lost the rest (cillfog, Discord, 2026-11-30).
void main() {
  const login = TrackerLogin(kind: TrackerKind.trakt, accessToken: 'TA');

  Map<String, Object?> show(int n) => {
        'show': {
          'title': 'Show $n',
          'ids': {'imdb': 'tt${1000 + n}', 'tmdb': n}
        },
      };

  Map<String, Object?> movie(int n) => {
        'movie': {
          'title': 'Film $n',
          'ids': {'imdb': 'tt${5000 + n}', 'tmdb': 9000 + n}
        }
      };

  /// Trakt as it is now: [movies] films, served [applied] per page (Trakt
  /// may apply less than the 250 asked), page count in the header.
  http.Client trakt(List<Uri> asked,
      {int movies = 250, int applied = 100, bool countHeader = true}) {
    return MockClient((req) async {
      asked.add(req.url);
      final q = req.url.queryParameters;
      final page = int.tryParse(q['page'] ?? '') ?? 1;
      Object body;
      var pages = 1;
      switch (req.url.path) {
        case '/sync/watched/shows':
          final all = [
            for (var n = 1; n <= 3; n++)
              {
                ...show(n),
                // Seasons only with extended=progress (the new default
                // leaves them out).
                if (q['extended'] == 'progress')
                  'seasons': [
                    {
                      'number': 1,
                      'episodes': [
                        {'number': 1},
                        {'number': n + 1}
                      ]
                    }
                  ]
              }
          ];
          // Two shows per page here: the progress mode pages smaller.
          pages = 2;
          body = all.skip((page - 1) * 2).take(2).toList();
        case '/sync/watched/movies':
          final all = [for (var n = 1; n <= movies; n++) movie(n)];
          pages = (movies / applied).ceil();
          body = all.skip((page - 1) * applied).take(applied).toList();
        case '/sync/playback':
          body = page == 1
              ? [
                  {
                    'progress': 40.0,
                    'paused_at': '2026-11-29T20:00:00Z',
                    'type': 'movie',
                    'movie': {
                      'title': 'Paused',
                      'year': 2025,
                      'ids': {'imdb': 'tt7777', 'tmdb': 77}
                    }
                  }
                ]
              : <Object>[];
          pages = 1;
        default:
          return http.Response('not found', 404);
      }
      return http.Response(jsonEncode(body), 200, headers: {
        'content-type': 'application/json',
        if (countHeader) 'x-pagination-page-count': '$pages',
      });
    });
  }

  test('shows are asked with extended=progress, so their episodes come back',
      () async {
    final asked = <Uri>[];
    final h = await TrackerApi(client: trakt(asked)).fetchHistory(login);
    final showCalls =
        asked.where((u) => u.path == '/sync/watched/shows').toList();
    expect(showCalls.first.queryParameters['extended'], 'progress');
    expect(showCalls.map((u) => u.queryParameters['page']), ['1', '2']);
    expect(h.episodeWatched(['imdb:tt1001'], 1, 2), isTrue);
    expect(h.episodeWatched(['tmdb:3'], 1, 4), isTrue,
        reason: 'the third show is on page 2');
  });

  test('every page of films, as many as Trakt says there are', () async {
    final asked = <Uri>[];
    final h = await TrackerApi(client: trakt(asked)).fetchHistory(login);
    final movieCalls =
        asked.where((u) => u.path == '/sync/watched/movies').toList();
    expect(movieCalls, hasLength(3));
    expect(movieCalls.first.queryParameters['limit'], '250');
    expect(h.movieWatched(['tmdb:9001']), isTrue);
    expect(h.movieWatched(['imdb:tt5250']), isTrue,
        reason: 'the 250th film is on page 3 at 100 a page');
    expect(h.movies.length, 500, reason: '250 films x imdb + tmdb keys');
    expect(h.paused.single.title, 'Paused');
  });

  test('no page count: stops on an empty page', () async {
    final asked = <Uri>[];
    final h =
        await TrackerApi(client: trakt(asked, movies: 120, countHeader: false))
            .fetchHistory(login);
    expect(h.movieWatched(['tmdb:9120']), isTrue);
    expect(asked.where((u) => u.path == '/sync/watched/movies'), hasLength(3),
        reason: '100 + 20 + the empty page');
  });

  test('a page that repeats one already read ends the list', () async {
    // Trakt has answered an out-of-range page with old data (June 2026).
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      final body = req.url.path == '/sync/watched/movies'
          ? [movie(1), movie(2)]
          : <Object>[];
      return http.Response(jsonEncode(body), 200);
    });
    final h = await TrackerApi(client: client).fetchHistory(login);
    expect(h.movieWatched(['tmdb:9002']), isTrue);
    expect(asked.where((u) => u.path == '/sync/watched/movies'), hasLength(2));
  });

  test('Simkl is unchanged: one request per list, no Trakt paging', () async {
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      return http.Response(
          jsonEncode(req.url.path.endsWith('playback') ? [] : {}), 200);
    });
    await TrackerApi(client: client).fetchHistory(
        const TrackerLogin(kind: TrackerKind.simkl, accessToken: 'SA'));
    expect(asked, hasLength(3));
    expect(asked.any((u) => u.queryParameters.containsKey('page')), isFalse);
  });

  test('the paused film keeps its type', () async {
    final h = await TrackerApi(client: trakt([])).fetchHistory(login);
    expect(h.paused.single.type, ArchiveType.movie);
  });
}
