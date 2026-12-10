import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/music/ytm_parser.dart';

/// V-Musik reads YouTube Music's own answers (real ones, 2026-12-04,
/// scrubbed: test/fixtures/music).
void main() {
  Object? fixture(String name) =>
      jsonDecode(File('test/fixtures/music/$name').readAsStringSync());

  test('song search: title, every artist with its page, album, length', () {
    final songs = parseSongRows(fixture('search_songs.json'));
    expect(songs.length, greaterThanOrEqualTo(15));
    final first = songs.first;
    expect(first.videoId, '4D7u5KF7SP8');
    expect(first.title, 'Get Lucky (feat. Pharrell Williams and Nile Rodgers)');
    expect(first.artists.map((a) => a.name),
        ['Daft Punk', 'Pharrell Williams', 'Nile Rodgers']);
    expect(first.artists.first.id, 'UCRr1xG_2WIDs18a6cIiCxeA');
    expect(first.album, 'Random Access Memories');
    expect(first.albumId, 'MPREb_K8qWMWVqXGi');
    expect(first.duration, const Duration(minutes: 6, seconds: 10));
    expect(first.thumbnail, startsWith('https://'));
    expect(first.thumbnailAt(400), contains('=w400-h400'));
    expect(first.artistLine, 'Daft Punk, Pharrell Williams, Nile Rodgers');
    expect(songs.map((s) => s.videoId).toSet().length, songs.length);
  });

  test('radio: 50 songs in order, each once, the seed first', () {
    final queue = parseQueue(fixture('next_radio.json'));
    expect(queue.length, 50);
    expect(queue.first.videoId, '4D7u5KF7SP8');
    expect(queue[1].title, 'One More Time (Radio Edit)');
    expect(queue[1].artists.map((a) => a.name), ['Daft Punk']);
    expect(queue[1].duration, const Duration(minutes: 5, seconds: 21));
    expect(queue.every((t) => t.videoId.length == 11), isTrue);
  });

  test('home and charts: titled shelves of cards', () {
    final home = parseShelves(fixture('FEmusic_home.json'));
    expect(home.map((s) => s.title), contains('New & trending songs'));
    final cards = home.expand((s) => s.items).toList();
    expect(cards, isNotEmpty);
    expect(cards.whereType<MusicCollection>().every((c) => c.id.isNotEmpty),
        isTrue);
    final playlist = cards
        .whereType<MusicCollection>()
        .firstWhere((c) => c.kind == MusicCollectionKind.playlist);
    expect(playlist.id, startsWith('VL'));
    expect(playlist.thumbnail, startsWith('https://'));

    final charts = parseShelves(fixture('FEmusic_charts.json'));
    final artists = charts.firstWhere((s) => s.title == 'Top artists');
    expect(artists.items, isNotEmpty);
    final artist = artists.items.whereType<MusicCollection>().first;
    expect(artist.kind, MusicCollectionKind.artist);
    expect(artist.id, startsWith('UC'));
    expect(artist.title, isNotEmpty);
  });

  test('moods and genres', () {
    final moods = parseMoods(fixture('FEmusic_moods_and_genres.json'));
    expect(moods.length, greaterThan(20));
    expect(moods.map((m) => m.title), contains('Chill'));
    expect(moods.every((m) => m.kind == MusicCollectionKind.mood), isTrue);
    expect(moods.first.params, isNotNull);
  });

  test('a song survives saving', () {
    final song = parseSongRows(fixture('search_songs.json')).first;
    final back = MusicTrack.fromJson(jsonDecode(jsonEncode(song.toJson())))!;
    expect(back, song);
    expect(back.artists.map((a) => a.id), song.artists.map((a) => a.id));
    expect(back.duration, song.duration);
    expect(back.album, song.album);
  });

  group('pages', pages);

  test('clock lengths', () {
    expect(clockDuration('6:10'), const Duration(minutes: 6, seconds: 10));
    expect(clockDuration('1:02:03'),
        const Duration(hours: 1, minutes: 2, seconds: 3));
    expect(clockDuration('1.9B plays'), isNull);
  });
}

void pages() {
  Object? fixture(String name) =>
      jsonDecode(File('test/fixtures/music/$name').readAsStringSync());

  test('album page: header, artist, songs filled from the page', () {
    final page = parsePage(fixture('album.json'), 'MPREb_K8qWMWVqXGi');
    expect(page.kind, MusicCollectionKind.album);
    expect(page.title, 'Random Access Memories');
    expect(page.subtitle, contains('2013'));
    expect(page.artists.single.name, 'Daft Punk');
    expect(page.artists.single.id, 'UCRr1xG_2WIDs18a6cIiCxeA');
    expect(page.details, contains('13'));
    expect(page.description, startsWith('Random Access Memories'));
    expect(page.thumbnail, contains('=w544-h544'));
    expect(page.tracks.length, greaterThanOrEqualTo(10));
    final first = page.tracks.first;
    expect(first.title, 'Give Life Back to Music');
    expect(first.videoId, 'IluRBvnYMoY');
    expect(first.duration, const Duration(minutes: 4, seconds: 36));
    expect(first.album, 'Random Access Memories');
    expect(first.albumId, 'MPREb_K8qWMWVqXGi');
    expect(first.thumbnail, page.thumbnail);
    expect(first.artists.single.name, 'Daft Punk');
  });

  test('playlist page: songs with their own pictures + more to load', () {
    final page = parsePage(fixture('playlist.json'),
        'VLRDCLAK5uy_l89zYQU9PSZuDhZlE0JwHlWOWN1u--mxg');
    expect(page.kind, MusicCollectionKind.playlist);
    expect(page.title, 'Hits of 2026');
    expect(page.tracks.length, 12);
    expect(page.tracks.first.title, 'Dai Dai');
    expect(page.tracks.first.artists.map((a) => a.name), isNotEmpty);
    expect(page.tracks.first.thumbnail, startsWith('https://'));
    expect(page.tracks.first.duration, const Duration(minutes: 4, seconds: 1));
    // 100 songs and no more: the section list's own token loads "Related
    // playlists", never taken for songs.
    expect(page.continuation, isNull);
  });

  test('artist page: top songs, albums and similar artists, radio', () {
    final page = parsePage(fixture('artist.json'), 'UCRr1xG_2WIDs18a6cIiCxeA');
    expect(page.kind, MusicCollectionKind.artist);
    expect(page.title, 'Daft Punk');
    expect(page.description, contains('French electronic'));
    expect(page.tracks, isNotEmpty);
    expect(page.allSongs?.id, startsWith('VL'));
    expect(page.radio?.playlistId, startsWith('RDEM'));
    expect(page.banner, contains('w1080'), reason: 'the wide photo, biggest');
    expect(page.subscribers, '7.23M subscribers');
    expect(page.audience, '67.1M monthly audience');
    expect(page.radio?.videoId, isNotNull);
    final titles = page.shelves.map((s) => s.title).toList();
    expect(titles, containsAll(['Albums', 'Fans might also like']));
    final albums = page.shelves.firstWhere((s) => s.title == 'Albums');
    expect(albums.items.whereType<MusicCollection>().first.kind,
        MusicCollectionKind.album);
    final similar =
        page.shelves.firstWhere((s) => s.title == 'Fans might also like');
    expect(similar.items.whereType<MusicCollection>().first.kind,
        MusicCollectionKind.artist);
  });

  test('mood page: its playlists', () {
    final page = parsePage(
        fixture('mood_chill.json'), 'FEmusic_moods_and_genres_category');
    expect(page.title, 'Chill');
    expect(page.shelves, isNotEmpty);
    expect(page.shelves.first.items.whereType<MusicCollection>(), isNotEmpty);
  });

  test('mixed search: the top result, songs and each kind apart', () {
    final found = parseSearch(fixture('search_all.json'));
    final top = found.top as MusicCollection;
    expect(top.kind, MusicCollectionKind.artist);
    expect(top.title, 'Daft Punk');
    expect(top.subtitle, isNot(startsWith('Artist')));
    expect(found.topTracks.map((t) => t.title),
        ['The Game of Love', 'Da Funk', 'Voyager']);
    expect(found.topTracks.first.duration,
        const Duration(minutes: 5, seconds: 23));
    // "Song" is the row's kind, never the artist.
    expect(found.topTracks.first.artists, isEmpty);
    expect(found.albums.map((a) => a.title), contains('Discovery'));
    expect(found.albums.first.subtitle, startsWith('Daft Punk'));
    expect(found.playlists.single.title, 'Presenting Daft Punk');
    expect(found.artists.single.title, 'The Weeknd');
    // YouTube Music's own chips, in its language, with their params.
    expect(found.filters.map((f) => f.label),
        containsAll(['Songs', 'Videos', 'Albums', 'Artists']));
    expect(found.filters.every((f) => f.params.isNotEmpty), isTrue);
    final veridis =
        found.songs.firstWhere((s) => s.title.startsWith('Veridis'));
    expect(veridis.artists.single.name, 'Daft Punk');
  });

  test('the songs filter search reads the same rows', () {
    final found = parseSearch(fixture('search_songs.json'));
    expect(found.songs.length, greaterThanOrEqualTo(15));
    expect(found.songs.first.artists.first.name, 'Daft Punk');
  });

  test('suggestions: words and quick results', () {
    final s = parseSuggestions(fixture('suggestions.json'));
    expect(s.words.first, 'daft punk');
    expect(s.words, contains('daft punk around the world'));
    expect(s.items.whereType<MusicCollection>().first.title, 'Daft Punk');
    final song = s.items.whereType<MusicTrack>().first;
    expect(song.title, 'Harder, Better, Faster, Stronger');
    expect(song.artists.single.name, 'Daft Punk');
  });

  test('radio: its id, the token for more and the lyrics page', () {
    final radio = parseRadio(fixture('next_radio.json'));
    expect(radio.tracks.length, 50);
    expect(radio.playlistId, 'RDAMVM4D7u5KF7SP8');
    expect(radio.continuation, isNotNull);
    expect(lyricsBrowseIdOf(fixture('next_radio.json')), startsWith('MPLY'));
  });

  // Alpha 1195 review (V8): a field that changed type made a parser cast
  // throw a TypeError, which no caller caught (a spinner for good).
  test("an answer the parsers can't read is MusicUnavailable", () async {
    const changed = {
      'sectionListRenderer': {'contents': 'not a list any more'}
    };
    expect(() => parseShelves(changed), throwsA(isA<TypeError>()),
        reason: 'the parser itself still trips on it');
    final ytm = YtmClient(
        client:
            MockClient((_) async => http.Response(jsonEncode(changed), 200)),
        country: () => 'US');
    await expectLater(
        ytm.home(),
        throwsA(
            isA<MusicUnavailable>().having((e) => e.why, 'why', 'unreadable')));
    await expectLater(ytm.radio('abcdefghijk'), completes,
        reason: 'a radio answer without songs is just empty');
  });
}
