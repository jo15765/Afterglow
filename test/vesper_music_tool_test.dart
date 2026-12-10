import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The AI apps' V-Musik tool (owner, 2026-12-05: "create a XYZ playlist with
/// # songs. And someone could even add artists names as references or
/// specifications"): the AI's own picks first, reference artists fill the
/// rest from their songs and YouTube Music's radio of them, one song never
/// twice.
class _Host implements VesperHost {
  bool answer = true;
  final questions = <String>[];
  @override
  Future<bool> confirm(String question, Map<String, Object?> args) async {
    var s = question;
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    questions.add(s);
    return answer;
  }

  @override
  Future<void> playChannel(Channel channel) async {}
  @override
  Future<void> openSeries(XtreamSeries series) async {}
  @override
  Future<bool> openSection(String section, {String? query}) async => true;
  @override
  void showMessage(String text) {}
}

class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

MusicTrack _song(String id, String title, String artist,
        {bool video = false}) =>
    MusicTrack(
        videoId: id,
        title: title,
        artists: [MusicArtistRef(artist)],
        isVideo: video);

final _dkw = _song('dkw', "Don't Know Why", 'Norah Jones');
final _dkwRemaster =
    _song('dkw2', "Don't Know Why - Remastered 2022", 'Norah Jones');
final _cawmVersion =
    _song('cawm2', "Come Away With Me (Norah's Version)", 'Norah Jones');
final _cawm = _song('cawm', 'Come Away With Me', 'Norah Jones');
final _sunrise = _song('sun', 'Sunrise', 'Norah Jones');
final _turn = _song('turn', 'Turn Me On', 'Norah Jones');
final _nightingale = _song('night', 'Nightingale', 'Norah Jones');
final _holocene = _song('holo', 'Holocene', 'Bon Iver');
final _madeleine =
    _song('mad', 'Dance Me to the End of Love', 'Madeleine Peyroux');
final _gardot = _song('gardot', "Baby I'm a Fool", 'Melody Gardot');
final _feist = _song('feist', 'The Limit to Your Love', 'Feist');
final _mushaboom = _song('musha', 'Mushaboom', 'Feist');
final _lykke = _song('lykke', 'I Follow Rivers', 'Lykke Li');
final _liveVideo = _song('vid', 'Live in Montreal', 'Norah Jones', video: true);

const _norah = MusicCollection(
    id: 'UCnorah', kind: MusicCollectionKind.artist, title: 'Norah Jones');
const _feistArtist = MusicCollection(
    id: 'UCfeist', kind: MusicCollectionKind.artist, title: 'Feist');
const _beatles = MusicCollection(
    id: 'UCbeatles', kind: MusicCollectionKind.artist, title: 'The Beatles');
const _cawmAlbum = MusicCollection(
    id: 'MPREcawm',
    kind: MusicCollectionKind.album,
    title: 'Come Away With Me (Deluxe Edition)',
    subtitle: 'Album • Norah Jones • 2002');
const _homeAlbum = MusicCollection(
    id: 'MPREhome',
    kind: MusicCollectionKind.album,
    title: 'Feels Like Home',
    subtitle: 'Album • Norah Jones • 2004');
// The same title by another artist, ranked first by the search.
const _otherHome = MusicCollection(
    id: 'MPREother',
    kind: MusicCollectionKind.album,
    title: 'Feels Like Home',
    subtitle: 'Album • Someone Else • 2010');

class _FakeYtm extends YtmClient {
  _FakeYtm() : super(country: () => 'US', signIn: () => null);

  @override
  Future<List<MusicTrack>> searchSongs(String query) async {
    if (query.contains('Holocene')) return [_holocene];
    if (query.contains("Don't Know Why")) return [_dkw];
    if (query.contains('Come Away With Me')) return [_cawm];
    return const [];
  }

  @override
  Future<MusicSearchResults> search(String query) async => switch (query) {
        _ when query.contains('Feels Like Home') =>
          const MusicSearchResults(albums: [_otherHome, _homeAlbum]),
        _ when query.contains('Come Away With Me') =>
          const MusicSearchResults(top: _cawmAlbum, albums: [_cawmAlbum]),
        'Beatles' => const MusicSearchResults(artists: [_beatles]),
        // YouTube Music's top card is the artist; its songs come without
        // their artist's name.
        'Norah Jones' => MusicSearchResults(top: _norah, topTracks: const [
            MusicTrack(videoId: 'little', title: 'Little Room')
          ], artists: const [
            _norah
          ], songs: [
            _dkw,
            _liveVideo
          ]),
        'Feist' => const MusicSearchResults(artists: [_feistArtist]),
        _ => const MusicSearchResults(),
      };

  @override
  Future<MusicPage> page(String id, {String? params}) async => switch (id) {
        'UCnorah' => MusicPage(
            id: id,
            title: 'Norah Jones',
            kind: MusicCollectionKind.artist,
            tracks: [_dkw, _cawm, _sunrise],
            radio: const MusicWatch('RDnorah', videoId: 'dkw'),
            allSongs: const MusicCollection(
                id: 'VLnorah',
                kind: MusicCollectionKind.playlist,
                title: 'Songs')),
        'UCfeist' => MusicPage(
            id: id,
            title: 'Feist',
            kind: MusicCollectionKind.artist,
            tracks: [_feist, _mushaboom],
            radio: const MusicWatch('RDfeist', videoId: 'feist')),
        'VLnorah' => MusicPage(
            id: id,
            title: 'Songs',
            tracks: [_dkw, _cawm, _sunrise, _turn, _nightingale]),
        _ => throw const MusicUnavailable('no page'),
      };

  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) async =>
      switch (videoId) {
        'dkw' => MusicRadio([_dkwRemaster, _cawmVersion, _madeleine, _gardot]),
        'feist' => MusicRadio([_lykke, _feist]),
        _ => const MusicRadio([]),
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late VesperToolbox box;
  late _Host host;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_music_');
    addTearDown(() => temp.delete(recursive: true));
    storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    final manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    final prefs = AppPreferences(storage);
    await prefs.init();
    host = _Host();
    box = VesperToolbox(
      playlist: manager,
      playback: PlaybackService(storage, manager),
      epg: EpgService(storage),
      storage: storage,
      prefs: prefs,
      host: host,
    );
    MusicLibrary.instance = MusicLibrary(storage);
    debugMusicToolYtm = _FakeYtm();
  });

  tearDown(() {
    MusicLibrary.instance = null;
    debugMusicToolYtm = null;
    YtmClient.kidsProfile = () => false;
  });

  List<String> idsOf(String playlistId) =>
      [for (final t in MusicLibrary.instance!.tracksOf(playlistId)) t.videoId];

  test(
      'a playlist from the AI\'s picks, filled up by reference artists, '
      'one song never twice', () async {
    final r = await box.call(
        'music',
        {
          'action': 'create_playlist',
          'name': 'Chill evening',
          'count': 8,
          'songs': [
            "Norah Jones - Don't Know Why",
            'Come Away With Me - Norah Jones', // the other way round
            'Bon Iver - Holocene',
            'Nobody - Made Up Song',
          ],
          'artists': ['Norah Jones', 'Feist'],
        },
        caller: VesperCaller.remoteApp);
    expect(r['created'], 'Chill evening', reason: '$r');
    expect(r['not_found'], ['Nobody - Made Up Song']);
    final list = MusicLibrary.instance!.playlists.single;
    expect(idsOf(list.id), [
      // The AI's picks, in order.
      'dkw', 'cawm', 'holo',
      // Then each artist in turn: Norah's own two are in already; the
      // remaster of Don't Know Why and Come Away With Me's "(Norah's
      // Version)" are the same songs.
      'feist', 'musha', 'lykke', 'mad', 'gardot',
    ]);
    expect(host.questions, [
      'An AI app wants to make the V-Musik playlist "Chill evening" with 8 '
          'songs.'
    ]);
    expect(box.lookup(r['ref'] as String), isA<MusicPlaylist>());
  });

  test('only_artists: only those artists\' own songs', () async {
    final r = await box.call('music', {
      'action': 'create_playlist',
      'name': 'Only Norah',
      'count': 4,
      'artists': ['Norah Jones'],
      'only_artists': true,
    });
    expect(r['songs'], hasLength(4), reason: '$r');
    final list = MusicLibrary.instance!.playlists.single;
    expect(idsOf(list.id), ['dkw', 'cawm', 'sun', 'turn']);
    expect(host.questions, isEmpty,
        reason: 'Vesper on the TV itself asks no one');
  });

  test('add_to_playlist by name leaves out what is in it already', () async {
    await MusicLibrary.instance!.createPlaylist('Mix', songs: [_dkw]);
    final r = await box.call('music', {
      'action': 'add_to_playlist',
      'name': 'mix',
      'songs': ["Norah Jones - Don't Know Why", 'Bon Iver - Holocene'],
    });
    expect(r['added'], ['Bon Iver - Holocene'], reason: '$r');
    expect(r['songs_now'], 2);
    expect(idsOf(MusicLibrary.instance!.playlists.single.id), ['dkw', 'holo']);
  });

  test('no on the TV saves nothing; missing songs and artists say so',
      () async {
    host.answer = false;
    final no = await box.call(
        'music',
        {
          'action': 'create_playlist',
          'name': 'Nope',
          'artists': ['Feist'],
        },
        caller: VesperCaller.remoteApp);
    expect(no['error'], contains('said no'));
    expect(MusicLibrary.instance!.playlists, isEmpty);

    final empty =
        await box.call('music', {'action': 'create_playlist', 'name': 'Empty'});
    expect(empty['error'], contains('vesper_help'));
    final unknown = await box.call('music', {
      'action': 'create_playlist',
      'name': 'X',
      'artists': ['Zzz Nobody']
    });
    expect(unknown['error'], contains('No song found'));
  });

  test('search gives refs; a kids profile never sees music videos', () async {
    final r =
        await box.call('music', {'action': 'search', 'query': 'Norah Jones'});
    final artists = (r['artists'] as List).cast<Map>();
    expect(artists.single['title'], 'Norah Jones');
    expect(box.lookup(artists.single['ref'] as String), same(_norah));
    expect((r['top'] as Map)['title'], 'Norah Jones');
    final songs = (r['songs'] as List).cast<Map>();
    expect(songs.map((s) => s['title']),
        ['Little Room', "Don't Know Why", 'Live in Montreal']);
    expect(songs.first['artists'], 'Norah Jones',
        reason: "the top card's songs are named after its artist");
    expect(box.lookup(songs[1]['ref'] as String), same(_dkw));

    YtmClient.kidsProfile = () => true;
    final kids =
        await box.call('music', {'action': 'search', 'query': 'Norah Jones'});
    expect((kids['songs'] as List).map((s) => (s as Map)['title']),
        ['Little Room', "Don't Know Why"]);
  });

  test('like a song from search; playlists lists them with refs', () async {
    final found = await box.call(
        'music', {'action': 'search', 'query': 'Norah Jones', 'kind': 'songs'});
    expect(found['note'], 'No song found.',
        reason: 'the fake song search knows no artist name alone');
    final r =
        await box.call('music', {'action': 'search', 'query': 'Norah Jones'});
    final ref = (r['songs'] as List)
        .cast<Map>()
        .firstWhere((s) => s['title'] == "Don't Know Why")['ref'] as String;
    final liked = await box.call('music', {'action': 'like', 'ref': ref});
    expect(liked['liked'], isTrue, reason: '$liked');
    expect(MusicLibrary.instance!.isLiked('dkw'), isTrue);

    await MusicLibrary.instance!.createPlaylist('Mix', songs: [_dkw, _cawm]);
    final lists = await box.call('music', {'action': 'playlists'});
    expect(lists['liked_songs'], 1);
    final mix = (lists['playlists'] as List).cast<Map>().single;
    expect(mix['name'], 'Mix');
    expect(mix['songs'], 2);
    expect(box.lookup(mix['ref'] as String), isA<MusicPlaylist>());
  });

  test('nothing playing: the buttons say so; unknown actions list them',
      () async {
    final next = await box.call('music', {'action': 'next'});
    expect(next['error'], contains('Nothing is playing'));
    final now = await box.call('music', {'action': 'now_playing'});
    expect(now['state'], 'stopped');
    final bad = await box.call('music', {'action': 'dance'});
    expect(bad['error'], contains('create_playlist'));
  });

  test('the manual teaches the music tool', () {
    expect(vesperTools.any((t) => t.name == 'music'), isTrue);
    final manual = vesperHelpTopics['music']!;
    for (final word in [
      'create_playlist',
      'add_to_playlist',
      'artists',
      'only_artists',
      'now_playing',
      'save',
      'unsave',
      'saved',
    ]) {
      expect(manual, contains(word));
    }
    expect(vesperHelpTopics['overview'], contains('- music:'));
  });

  // Discord, 2026-12-06: an AI filling the Library's Albums and Artists from
  // a viewer's backup "in one go".
  group('saved albums and artists', () {
    List<String> savedIds() =>
        [for (final c in MusicLibrary.instance!.saved) c.id];

    test(
        'save from a backup: one question, the new ones on top in order, '
        'the rest named', () async {
      await MusicLibrary.instance!.setSaved(_feistArtist, true);
      final r = await box.call(
          'music',
          {
            'action': 'save',
            'albums': [
              'Norah Jones - Come Away With Me',
              'Feels Like Home - Norah Jones', // the other way round
              'Nobody - No Album',
            ],
            'artists': ['Beatles', 'Feist', 'Nobody Known'],
          },
          caller: VesperCaller.remoteApp);
      expect(
          r['saved'],
          [
            'album: Come Away With Me (Deluxe Edition) (Album • Norah Jones • 2002)',
            // Not the same title by Someone Else, though it came first.
            'album: Feels Like Home (Album • Norah Jones • 2004)',
            // "The" left out of the name.
            'artist: The Beatles',
          ],
          reason: '$r');
      expect(r['already_saved'], ['artist: Feist']);
      expect(r['not_found'], ['Nobody - No Album', 'Nobody Known']);
      expect(r['library_now'], 4);
      expect(host.questions, [
        'An AI app wants to save 3 albums and artists to your V-Musik library.'
      ]);
      expect(savedIds(), ['MPREcawm', 'MPREhome', 'UCbeatles', 'UCfeist']);
    });

    test('an album by someone else is never saved for the one asked', () async {
      final r = await box.call('music', {
        'action': 'save',
        'albums': ['Someone Famous - Feels Like Home'],
      });
      expect(r['saved'], isEmpty);
      expect(r['not_found'], ['Someone Famous - Feels Like Home']);
      expect(r['note'], 'Nothing new to save.');
      expect(savedIds(), isEmpty);
    });

    test('a no on the TV saves nothing; refs save too; 101 at once is refused',
        () async {
      host.answer = false;
      final no = await box.call(
          'music',
          {
            'action': 'save',
            'artists': ['Beatles']
          },
          caller: VesperCaller.remoteApp);
      expect(no['error'], contains('said no'));
      expect(savedIds(), isEmpty);

      host.answer = true;
      final found =
          await box.call('music', {'action': 'search', 'query': 'Norah Jones'});
      final norahRef = (found['top'] as Map)['ref'] as String;
      final byRef =
          await box.call('music', {'action': 'save', 'ref': norahRef});
      expect(byRef['saved'], ['artist: Norah Jones']);

      final song = await box.call('music', {
        'action': 'save',
        'refs': [((found['songs'] as List).first as Map)['ref']],
      });
      expect(song['error'], contains('not an album / artist ref'));

      final many = await box.call('music', {
        'action': 'save',
        'artists': [for (var i = 0; i < 101; i++) 'Artist $i'],
      });
      expect(many['error'], contains('another call'));
      expect(savedIds(), ['UCnorah']);
    });

    test('saved lists them with refs; unsave by name and by ref', () async {
      await MusicLibrary.instance!
          .setSavedMany([_cawmAlbum, _homeAlbum, _norah, _feistArtist], true);
      final all = await box.call('music', {'action': 'saved'});
      expect(all['counts'], {'albums': 2, 'artists': 2, 'playlists': 0});
      final artists = (all['artists'] as List).cast<Map>();
      expect([for (final a in artists) a['title']], ['Norah Jones', 'Feist']);
      final albumsOnly =
          await box.call('music', {'action': 'saved', 'kind': 'albums'});
      expect(albumsOnly.containsKey('artists'), isFalse);
      expect((albumsOnly['albums'] as List).length, 2);

      final feistRef = artists.last['ref'];
      final r = await box.call(
          'music',
          {
            'action': 'unsave',
            'refs': [feistRef],
            'albums': ['Norah Jones - Feels Like Home', 'Nobody - Nothing'],
            'artists': ['norah jones'],
          },
          caller: VesperCaller.remoteApp);
      expect(r['removed'], [
        'artist: Feist',
        'album: Feels Like Home (Album • Norah Jones • 2004)',
        'artist: Norah Jones',
      ]);
      expect(r['not_found'], ['Nobody - Nothing']);
      expect(host.questions, [
        'An AI app wants to remove 3 albums and artists from your V-Musik '
            'library.'
      ]);
      expect(savedIds(), ['MPREcawm']);

      final none = await box.call('music', {
        'action': 'unsave',
        'artists': ['Feist']
      });
      expect(none['removed'], isEmpty);
      expect(none['note'], contains('saved lists'));
    });
  });
}
