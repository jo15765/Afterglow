// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/spotify_export.dart';
import 'package:nox_iptv/services/music/spotify_file_server.dart';
import 'package:nox_iptv/services/music/spotify_library_import.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik > Import from Spotify > Your whole Spotify library (owner,
/// 2026-12-05: "Build option 1 and 2"): Spotify's data download read, every
/// song found on YouTube Music once, the library filled in one save.
List<int> _json(Object value) => utf8.encode(jsonEncode(value));

Map<String, List<int>> _files() => {
      'YourLibrary.json': _json({
        'tracks': [
          {'artist': 'Luke Combs', 'album': 'X', 'track': 'Beautiful Crazy'},
          {'artist': 'Nobody', 'album': 'Y', 'track': 'Lost Song'},
        ],
        'albums': [
          {'artist': 'Zach Bryan', 'album': 'American Heartbreak'}
        ],
        'artists': [
          {'name': 'Lainey Wilson'}
        ],
        'shows': [],
      }),
      'Playlist1.json': _json({
        'playlists': [
          {
            'name': 'Road trip',
            'items': [
              {
                'track': {
                  'trackName': 'Beautiful Crazy',
                  'artistName': 'Luke Combs',
                  'albumName': 'X'
                }
              },
              {
                'track': null,
                'episode': {'episodeName': 'A podcast'}
              },
              {
                'track': {
                  'trackName': 'Neon Moon',
                  'artistName': 'Brooks & Dunn',
                  'albumName': 'Z'
                }
              },
            ]
          }
        ]
      }),
      'StreamingHistory_music_0.json': _json([
        for (var i = 0; i < 3; i++)
          {
            'endTime': '2026-11-2$i 20:00',
            'artistName': 'Brooks & Dunn',
            'trackName': 'Neon Moon',
            'msPlayed': 200000
          },
        {
          'endTime': '2026-11-25 21:00',
          'artistName': 'Luke Combs',
          'trackName': 'Beautiful Crazy',
          'msPlayed': 5000 // skipped: under 30 s
        },
      ]),
      'Userdata.json': _json({'username': 'x'}),
    };

/// YouTube Music, as far as the import asks it.
class _FakeYtm extends YtmClient {
  _FakeYtm({this.failAll = false}) : super(country: () => 'US');

  final bool failAll;
  final asked = <String>[];

  static MusicTrack song(String id, String title, String artist) =>
      MusicTrack(videoId: id, title: title, artists: [MusicArtistRef(artist)]);

  @override
  Future<List<MusicTrack>> searchSongs(String query) async {
    asked.add(query);
    if (failAll) throw const MusicUnavailable('no answer');
    if (query.contains('Beautiful Crazy')) {
      return [song('bc', 'Beautiful Crazy', 'Luke Combs')];
    }
    if (query.contains('Neon Moon')) {
      return [song('nm', 'Neon Moon', 'Brooks & Dunn')];
    }
    return const [];
  }

  @override
  Future<MusicSearchResults> search(String query) async {
    asked.add('search:$query');
    if (query.contains('American Heartbreak')) {
      return const MusicSearchResults(albums: [
        MusicCollection(
            id: 'MPREb_ah',
            kind: MusicCollectionKind.album,
            title: 'American Heartbreak',
            subtitle: 'Album • Zach Bryan • 2022')
      ]);
    }
    if (query.contains('Lainey Wilson')) {
      return const MusicSearchResults(artists: [
        MusicCollection(
            id: 'UClw',
            kind: MusicCollectionKind.artist,
            title: 'Lainey Wilson')
      ]);
    }
    return const MusicSearchResults();
  }
}

Future<MusicLibrary> _library() async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  return MusicLibrary(storage);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the data download: library, playlists, history', () {
    final e = readSpotifyFiles(_files());
    expect(
        [for (final s in e.liked) s.title], ['Beautiful Crazy', 'Lost Song']);
    expect(e.playlists.single.name, 'Road trip');
    // The podcast episode is left out.
    expect([for (final s in e.playlists.single.songs) s.title],
        ['Beautiful Crazy', 'Neon Moon']);
    expect(e.albums.single.title, 'American Heartbreak');
    expect(e.artists, ['Lainey Wilson']);
    expect(e.played.single.song.title, 'Neon Moon');
    expect(e.played.single.at, hasLength(3));
    expect(e.played.single.at.first.isAfter(e.played.single.at.last), isTrue);
  });

  test('the ZIP Spotify emails, folders and all; not a ZIP = null', () {
    final archive = Archive();
    for (final f in _files().entries) {
      archive
          .addFile(ArchiveFile.bytes('Spotify Account Data/${f.key}', f.value));
    }
    final zip = ZipEncoder().encodeBytes(archive);
    final e = readSpotifyZip(zip);
    expect(e?.liked, hasLength(2));
    expect(e?.playlists, hasLength(1));
    expect(readSpotifyZip(utf8.encode('not a zip')), isNull);
    expect(
        readSpotifyUpload({'my_spotify_data.zip': zip})?.liked, hasLength(2));
    expect(readSpotifyUpload({'notes.txt': utf8.encode('x')}), isNull);
  });

  test('Extended streaming history counts too', () {
    final e = readSpotifyFiles({
      'Streaming_History_Audio_2026.json': _json([
        for (var i = 0; i < 2; i++)
          {
            'ts': '2026-11-2${i}T10:00:00Z',
            'master_metadata_track_name': 'Dandelion',
            'master_metadata_album_artist_name': 'Ella Langley',
            'ms_played': 180000
          }
      ])
    });
    expect(e.played.single.song.title, 'Dandelion');
    expect(e.played.single.at, hasLength(2));
  });

  test('import: each song once, library in one go, missing listed', () async {
    final library = await _library();
    var liked = 0;
    MusicLibrary.onLiked = (_, __) => liked++;
    addTearDown(() => MusicLibrary.onLiked = null);
    final ytm = _FakeYtm();
    final job = SpotifyLibraryImport(
        ytm: ytm,
        library: () => library,
        account: () => null,
        pace: Duration.zero);
    final r =
        await job.run(readSpotifyFiles(_files()), const SpotifyImportChoices());
    expect(r, isNotNull);
    // Beautiful Crazy is in Liked Songs and the playlist: asked once.
    expect(ytm.asked.where((q) => q.contains('Beautiful Crazy')), hasLength(1));
    expect(r!.songs, 3);
    expect(r.found, 2);
    expect([for (final s in r.missing) s.title], ['Lost Song']);
    expect([for (final t in library.liked) t.videoId], ['bc']);
    final list = library.playlists.single;
    expect(list.name, 'Road trip');
    expect(library.tracksOf(list.id).map((t) => t.videoId), ['bc', 'nm']);
    expect(library.saved.map((c) => c.id), containsAll(['MPREb_ah', 'UClw']));
    expect(library.plays.map((p) => p.track.videoId), everyElement('nm'));
    expect(r.plays, 3);
    // The account wasn't asked: the import's own likes never go there.
    expect(liked, 0);

    // A second import adds only what's new, the playlist replaced.
    final again = await job.run(readSpotifyFiles(_files()),
        const SpotifyImportChoices(quickPicks: false));
    expect(again!.liked, 0);
    expect(library.playlists, hasLength(1));
    expect(library.liked, hasLength(1));
  });

  test('two playlists with one name both stay, the same way each time',
      () async {
    final library = await _library();
    const song = MusicTrack(videoId: 'a', title: 'A');
    final lists = [
      (name: 'Mix', songs: [song]),
      (name: 'Mix', songs: [song]),
    ];
    await library.importLibrary(playlists: lists);
    expect(library.playlists.map((p) => p.name), ['Mix', 'Mix (2)']);
    await library.importLibrary(playlists: lists);
    expect(library.playlists.map((p) => p.name), ['Mix', 'Mix (2)']);
  });

  test('YouTube Music not answering: stops, keeps nothing it lacks', () async {
    final library = await _library();
    final job = SpotifyLibraryImport(
        ytm: _FakeYtm(failAll: true),
        library: () => library,
        account: () => null,
        pace: Duration.zero);
    final big = SpotifyExport(liked: [
      for (var i = 0; i < 30; i++)
        (title: 'Song $i', artists: ['A'], length: null)
    ]);
    final r = await job.run(big, const SpotifyImportChoices());
    expect(r!.stopped, isTrue);
    expect(r.found, 0);
    expect(library.liked, isEmpty);
    expect(job.running, isFalse);
  });

  test('Stop: nothing is added', () async {
    final library = await _library();
    final ytm = _FakeYtm();
    final job = SpotifyLibraryImport(
        ytm: ytm,
        library: () => library,
        account: () => null,
        pace: const Duration(milliseconds: 5));
    final run =
        job.run(readSpotifyFiles(_files()), const SpotifyImportChoices());
    job.cancel();
    expect(await run, isNull);
    expect(library.liked, isEmpty);
    expect(library.playlists, isEmpty);
  });

  test('albums and artists: the right one picked', () {
    const results = MusicSearchResults(albums: [
      MusicCollection(
          id: 'other',
          kind: MusicCollectionKind.album,
          title: 'American Heartbreak (Live)',
          subtitle: 'Album • Somebody'),
      MusicCollection(
          id: 'right',
          kind: MusicCollectionKind.album,
          title: 'American Heartbreak',
          subtitle: 'Album • Zach Bryan'),
    ]);
    expect(
        pickAlbum((title: 'American Heartbreak', artist: 'Zach Bryan'), results)
            ?.id,
        'right');
    expect(
        pickArtist(
            'Lainey Wilson',
            const MusicSearchResults(artists: [
              MusicCollection(
                  id: 'x',
                  kind: MusicCollectionKind.artist,
                  title: 'Lainey Wilson Tribute'),
              MusicCollection(
                  id: 'lw',
                  kind: MusicCollectionKind.artist,
                  title: 'Lainey Wilson'),
            ]))?.id,
        'lw');
  });

  test('a TV gets the ZIP from a phone over the Wi-Fi', () async {
    HttpOverrides.global = null; // the test binding fakes HTTP otherwise
    final server = SpotifyFileServer(
        tvName: 'Homatics',
        lanAddress: () async => InternetAddress('192.168.1.20'));
    final url = await server.start();
    addTearDown(server.stop);
    expect(url, startsWith('http://192.168.1.20:'));
    final port = Uri.parse(url!).port;
    final base = 'http://127.0.0.1:$port/s/${server.debugToken}';
    final page = await http.get(Uri.parse(base));
    expect(page.body, contains('type="file"'));
    expect(page.body, contains('Homatics'));

    // Not Spotify's: refused, still waiting.
    await http.post(Uri.parse('$base/file?name=notes.json'),
        body: utf8.encode('{"hello":1}'));
    expect((await http.post(Uri.parse('$base/done'))).statusCode, 422);

    final archive = Archive();
    for (final f in _files().entries) {
      archive.addFile(ArchiveFile.bytes(f.key, f.value));
    }
    final sent = await http.post(
        Uri.parse('$base/file?name=my_spotify_data.zip'),
        body: ZipEncoder().encodeBytes(archive));
    expect(sent.statusCode, 200);
    final done = await http.post(Uri.parse('$base/done'));
    expect(done.statusCode, 200);
    expect(jsonDecode(done.body), containsPair('liked', 2));
    expect((await server.result)?.playlists, hasLength(1));
  });
}
