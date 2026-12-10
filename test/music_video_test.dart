import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/screens/music/music_now_playing.dart';
import 'package:nox_iptv/screens/music/music_video_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/music_video.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/music/ytm_parser.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/youtube_streams.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik: watching a song's music video (owner, 2026-12-05). YouTube
/// Music's answers are real ones (2026-12-05, scrubbed: test/fixtures/music);
/// the Song / Video pair shape is put on real rows (signed-out answers never
/// carry one, signed-in ones couldn't be recorded).
void main() {
  Object? fixture(String name) =>
      jsonDecode(File('test/fixtures/music/$name').readAsStringSync());

  MusicTrack song(String id, String title, String artist,
          {String? artistId, int seconds = 200, String? video}) =>
      MusicTrack(
          videoId: id,
          title: title,
          artists: [MusicArtistRef(artist, artistId)],
          duration: Duration(seconds: seconds),
          musicVideoId: video);

  MusicTrack clip(String id, String title, String artist,
          {String? artistId, int seconds = 210}) =>
      MusicTrack(
          videoId: id,
          title: title,
          artists: [MusicArtistRef(artist, artistId)],
          duration: Duration(seconds: seconds),
          isVideo: true);

  tearDown(() {
    YtmClient.kidsProfile = () => false;
    MusicVideos.instance = MusicVideos();
  });

  group('YouTube Music pairs a song with its video (signed in)', () {
    test('each song once, its video on it, a video its own', () {
      final radio = parseRadio(fixture('next_radio_paired.json'));
      expect(radio.paired, isTrue);
      expect(radio.tracks.map((t) => t.videoId),
          ['J7p4bzqLvCw', 'XXYlFuWEuKI', 'v6HFc5I0hr8', 'CXNv4_wQjKQ']);
      final first = radio.tracks.first;
      expect(first.title, 'Blinding Lights');
      expect(first.isVideo, isFalse);
      expect(first.musicVideoId, '4NRXx6U8ABQ');
      expect(first.watchVideoId, '4NRXx6U8ABQ');
      // A video in the queue: its pair is its song, nothing more to watch,
      // and that song isn't listed as one of its own.
      final video = radio.tracks[1];
      expect(video.isVideo, isTrue);
      expect(video.musicVideoId, isNull);
      expect(video.watchVideoId, 'XXYlFuWEuKI');
      expect(radio.tracks[2].watchVideoId, isNull);
      expect(radio.continuation, isNotNull);
    });

    test('a signed-out radio has no pairs', () {
      final radio = parseRadio(fixture('next_radio.json'));
      expect(radio.paired, isFalse);
      expect(radio.tracks, hasLength(50));
      expect(radio.tracks.every((t) => t.musicVideoId == null), isTrue);
    });

    test('the saved queue keeps a song\'s video; a video stays watchable', () {
      final saved = MusicTrack.fromJson(jsonDecode(jsonEncode(song(
              'J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd',
              video: '4NRXx6U8ABQ')
          .toJson())))!;
      expect(saved.musicVideoId, '4NRXx6U8ABQ');
      final video = MusicTrack.fromJson(jsonDecode(jsonEncode(
          clip('XXYlFuWEuKI', 'Save Your Tears', 'The Weeknd').toJson())))!;
      expect(video.watchVideoId, 'XXYlFuWEuKI');
      // A save from before (no video) reads as before.
      expect(MusicTrack.fromJson({'v': 'abcdefghijk', 't': 'x'})!.watchVideoId,
          isNull);
    });
  });

  group('signed out: the video found by search', () {
    final searches = fixture('videos_search.json')! as Map;
    List<MusicTrack> videos(String key) => parseSearch(searches[key]).videos;

    test('the official video by the artist, its notes left out', () {
      expect(
          bestMusicVideo(
                  song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd',
                      seconds: 202),
                  videos('blinding'))
              ?.videoId,
          '4NRXx6U8ABQ');
      // "(Digital Remaster)" is the video's own note.
      expect(
          bestMusicVideo(
                  song('BSTsnWoslP4', 'Bohemian Rhapsody', 'Queen',
                      seconds: 355),
                  videos('bohemian'))
              ?.videoId,
          'fJ9rUzIMcZQ');
      expect(
          bestMusicVideo(song('OsfAnsMY21M', 'Levitating', 'Dua Lipa'),
                  videos('levitating'))
              ?.videoId,
          'TUVcZfQe-Kw');
    });

    test('another recording, another artist or a lyric upload is not it', () {
      final hello = song('aaaaaaaaaaa', 'Levitating', 'Dua Lipa');
      expect(
          bestMusicVideo(hello, [
            clip('live0000000', 'Levitating (Live From Mexico)', 'Dua Lipa'),
            clip('cover000000', 'Levitating', 'Some Cover Band'),
            clip('lyrics00000', 'Dua Lipa - Levitating (Lyrics)', 'Lyric Hub'),
            clip('remix000000', 'Levitating (Remix)', 'Dua Lipa'),
            clip('concert0000', 'Levitating', 'Dua Lipa', seconds: 3600),
            song('songonly000', 'Levitating', 'Dua Lipa'),
          ]),
          isNull);
      // "Artist - Title (Official Music Video)" is the same title.
      expect(
          bestMusicVideo(hello, [
            clip('official000', 'Dua Lipa - Levitating (Official Music Video)',
                'Dua Lipa'),
          ])?.videoId,
          'official000');
      // The artist's own page names no artist on its cards.
      expect(
          bestMusicVideo(
                  hello, [clip('page0000000', 'Levitating', '36M views')],
                  ownPage: true)
              ?.videoId,
          'page0000000');
    });

    test('titles compared without notes, in any script', () {
      expect(musicTitleKey('Get Lucky (Official Audio) (feat. Pharrell)', []),
          musicTitleKey('Get Lucky (feat. Pharrell Williams)', []));
      expect(musicTitleKey('Song [4K]', []), musicTitleKey('Song', []));
      expect(musicTitleKey('Song (Official Live Video)', []),
          isNot(musicTitleKey('Song', [])));
      expect(musicTitleKey("Love Story (Taylor's Version)", []),
          isNot(musicTitleKey('Love Story (Official Video)', [])));
      // A radio edit is the same recording.
      expect(musicTitleKey('Song (Radio Edit)', []),
          musicTitleKey('Song (Official Music Video)', []));
      // Greek, Ukrainian...: letters of any script count.
      expect(musicTitleKey('Πες μου (Official Video)', []), isNotEmpty);
      expect(musicTitleKey('Πες μου (Official Video)', []),
          musicTitleKey('ΠΕΣ ΜΟΥ', []));
    });
  });

  group('MusicVideos.find', () {
    test('signed in: the song\'s radio pairs it, nothing searched', () async {
      final ytm = _VideoYtm(
          signedIn: true, radio: parseRadio(fixture('next_radio_paired.json')));
      final videos = MusicVideos(ytm: ytm);
      final blinding = song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd');
      expect(await videos.find(blinding), '4NRXx6U8ABQ');
      expect(ytm.asked, ['radio J7p4bzqLvCw']);
      // A paired answer without a pair for this song: it has none.
      expect(await videos.find(song('v6HFc5I0hr8', 'Ghost', 'The Weeknd')),
          isNull);
      expect(ytm.asked, ['radio J7p4bzqLvCw', 'radio v6HFc5I0hr8']);
    });

    test('signed out: the Videos search, then the artist page', () async {
      final searches = fixture('videos_search.json')! as Map;
      final ytm = _VideoYtm(
          search: parseSearch(searches['blinding']),
          page: parsePage(
              fixture('artist_videos.json'), 'UClYV6hHlupm_S_ObS1W-DYw'));
      final videos = MusicVideos(ytm: ytm);
      final blinding = song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd',
          artistId: 'UClYV6hHlupm_S_ObS1W-DYw');
      expect(await videos.find(blinding), '4NRXx6U8ABQ');
      expect(ytm.asked, ['search Blinding Lights The Weeknd']);
      // The search missing it (its answers vary): the artist page's Videos
      // row, not its live performances.
      ytm.searchAnswer = parseSearch(searches['levitating']);
      final tears = song('RmYCOm4ehKs', 'Save Your Tears', 'The Weeknd',
          artistId: 'UClYV6hHlupm_S_ObS1W-DYw');
      expect(await videos.find(tears), 'XXYlFuWEuKI');
      expect(ytm.asked.skip(1), [
        'search Save Your Tears The Weeknd',
        'page UClYV6hHlupm_S_ObS1W-DYw'
      ]);
    });

    test('asked once per song; known afterwards', () async {
      final ytm = _VideoYtm();
      final videos = MusicVideos(ytm: ytm);
      final ghost = song('v6HFc5I0hr8', 'Ghost', 'The Weeknd');
      expect(videos.settled(ghost), isFalse);
      final both = await Future.wait([videos.find(ghost), videos.find(ghost)]);
      expect(both, [null, null]);
      expect(await videos.find(ghost), isNull);
      expect(ytm.asked, ['search Ghost The Weeknd']);
      expect(videos.settled(ghost), isTrue);
    });

    test('YouTube Music not answering is asked again next time', () async {
      final ytm = _VideoYtm()..fail = true;
      final videos = MusicVideos(ytm: ytm);
      final ghost = song('v6HFc5I0hr8', 'Ghost', 'The Weeknd');
      expect(await videos.find(ghost), isNull);
      expect(videos.settled(ghost), isFalse);
      ytm.fail = false;
      expect(await videos.find(ghost), isNull);
      expect(ytm.asked, hasLength(2));
    });

    test('a music video is its own; kids profiles never get one', () async {
      final ytm = _VideoYtm();
      final videos = MusicVideos(ytm: ytm);
      final tears = clip('XXYlFuWEuKI', 'Save Your Tears', 'The Weeknd');
      expect(videos.known(tears), 'XXYlFuWEuKI');
      expect(await videos.find(tears), 'XXYlFuWEuKI');
      YtmClient.kidsProfile = () => true;
      expect(videos.known(tears), isNull);
      expect(await videos.find(song('v6HFc5I0hr8', 'Ghost', 'The Weeknd')),
          isNull);
      expect(ytm.asked, isEmpty);
    });
  });

  group('the song carries on after its video', () {
    MusicVideoResult watched(int at, int length, {bool ended = false}) =>
        MusicVideoResult(
            position: Duration(seconds: at),
            duration: Duration(seconds: length),
            ended: ended);

    test('from the video\'s place when they are about as long', () {
      Duration point(MusicVideoResult? video) => musicResumePoint(
          songAt: const Duration(seconds: 50),
          songLength: const Duration(seconds: 200),
          video: video);
      expect(point(watched(120, 207)), const Duration(seconds: 120));
      // To the end: the song's last second, then the queue goes on.
      expect(
          point(watched(207, 207, ended: true)), const Duration(seconds: 199));
      // A longer video (an intro, a story): where the song was.
      expect(point(watched(120, 262)), const Duration(seconds: 50));
      // YouTube's web player doesn't say.
      expect(point(const MusicVideoResult()), const Duration(seconds: 50));
      expect(point(null), const Duration(seconds: 50));
    });

    testWidgets('the music pauses, then plays on from the mapped place',
        (tester) async {
      final run = await _Run.start(tester);
      MusicVideos.instance = MusicVideos(ytm: _VideoYtm());
      String? opened;
      await watchMusicVideo(run.context, run.song, player: run.player,
          show: (context, videoId, song) async {
        opened = videoId;
        // While the video plays, the music is paused.
        expect(run.player.playWhenReady, isFalse);
        expect(run.engine.calls.last, 'pause');
        return watched(120, 205);
      });
      expect(opened, '4NRXx6U8ABQ');
      expect(run.engine.calls.skip(run.engine.calls.indexOf('pause')),
          ['pause', 'seek 120', 'play']);
      run.player.debugReset();
    });

    testWidgets('a much longer video: the song carries on where it was',
        (tester) async {
      final run = await _Run.start(tester);
      await watchMusicVideo(run.context, run.song,
          player: run.player, show: (_, __, ___) async => watched(200, 300));
      expect(run.engine.calls.skip(run.engine.calls.indexOf('pause')),
          ['pause', 'play']);
      expect(run.player.position, const Duration(seconds: 50));
      run.player.debugReset();
    });

    testWidgets('paused music stays paused; another song\'s video leaves it',
        (tester) async {
      final run = await _Run.start(tester, playing: false);
      await watchMusicVideo(run.context, run.song,
          player: run.player, show: (_, __, ___) async => watched(120, 205));
      // Moved to the video's place, not started.
      expect(run.engine.calls.last, 'seek 120');
      expect(run.player.playWhenReady, isFalse);
      run.player.debugReset();

      final other = await _Run.start(tester);
      final tears = song('RmYCOm4ehKs', 'Save Your Tears', 'The Weeknd',
          video: 'XXYlFuWEuKI');
      await watchMusicVideo(other.context, tears,
          player: other.player, show: (_, __, ___) async => watched(120, 205));
      expect(other.engine.calls.skip(other.engine.calls.indexOf('pause')),
          ['pause', 'play']);
      other.player.debugReset();
    });

    testWidgets('kids profiles: no video, the music untouched', (tester) async {
      final run = await _Run.start(tester);
      YtmClient.kidsProfile = () => true;
      var shown = false;
      await watchMusicVideo(run.context, run.song, player: run.player,
          show: (_, __, ___) async {
        shown = true;
        return null;
      });
      expect(shown, isFalse);
      expect(run.engine.calls, isNot(contains('pause')));
      run.player.debugReset();
    });
  });

  group('Now playing\'s Video button', () {
    Future<void> nowPlaying(WidgetTester tester, MusicTrack current) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      MusicLibrary.instance = MusicLibrary(storage);
      MusicPlayer.storageHook = storage;
      await storage.setMusicQueue(jsonEncode({
        'songs': [current.toJson()],
        'index': 0,
        'positionMs': 0,
      }));
      MusicPlayer.instance.restore();
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      await tester.pumpWidget(ChangeNotifierProvider.value(
          value: prefs, child: const MaterialApp(home: MusicNowPlaying())));
      await tester.pump();
    }

    tearDown(() {
      MusicLibrary.instance = null;
      MusicPlayer.storageHook = null;
      MusicPlayer.instance.debugReset();
    });

    final button = find.byKey(const ValueKey('music-video-button'));

    testWidgets('shown for a song with a video', (tester) async {
      MusicVideos.instance = MusicVideos(ytm: _VideoYtm());
      await nowPlaying(
          tester,
          song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd',
              video: '4NRXx6U8ABQ'));
      expect(button, findsOneWidget);
      expect(find.text('Video'), findsOneWidget);
    });

    testWidgets('looked up once, shown when found, kept on the queue',
        (tester) async {
      final searches = fixture('videos_search.json')! as Map;
      final ytm = _VideoYtm(search: parseSearch(searches['blinding']));
      MusicVideos.instance = MusicVideos(ytm: ytm);
      await nowPlaying(
          tester, song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd'));
      await tester.pump();
      expect(button, findsOneWidget);
      expect(ytm.asked, ['search Blinding Lights The Weeknd']);
      expect(MusicPlayer.instance.current?.musicVideoId, '4NRXx6U8ABQ');
      // The queue's save (2 s later) carries it.
      await tester.pump(const Duration(seconds: 3));
      final saved = jsonDecode(MusicPlayer.storageHook!.getMusicQueue()!);
      expect((saved['songs'] as List).first['mv'], '4NRXx6U8ABQ');
    });

    testWidgets('hidden without a video', (tester) async {
      final ytm = _VideoYtm();
      MusicVideos.instance = MusicVideos(ytm: ytm);
      await nowPlaying(tester, song('v6HFc5I0hr8', 'Ghost', 'The Weeknd'));
      await tester.pump();
      expect(ytm.asked, ['search Ghost The Weeknd']);
      expect(button, findsNothing);
    });

    testWidgets('hidden for kids profiles', (tester) async {
      YtmClient.kidsProfile = () => true;
      MusicVideos.instance = MusicVideos(ytm: _VideoYtm());
      await nowPlaying(
          tester,
          song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd',
              video: '4NRXx6U8ABQ'));
      expect(button, findsNothing);
    });
  });

  group('the video page', () {
    Future<Future<MusicVideoResult?>> open(WidgetTester tester,
        {required _FakeVideo video, YouTubeTrailerStream? stream}) async {
      late BuildContext context;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        context = c;
        return const SizedBox();
      })));
      final result = Navigator.of(context).push<MusicVideoResult>(
          MaterialPageRoute(
              builder: (_) => MusicVideoScreen(
                  videoId: '4NRXx6U8ABQ',
                  song: song('J7p4bzqLvCw', 'Blinding Lights', 'The Weeknd'),
                  stream: (_) async => stream,
                  maker: video.make)));
      // Not pumpAndSettle: the spinner and the bar's clock keep drawing
      // while the page is open.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      return result;
    }

    final file = YouTubeTrailerStream(
        hls: Uri.parse('https://manifest.example/hls/index.m3u8'));

    testWidgets('the remote: OK pauses, Left / Right skip, Back says where',
        (tester) async {
      final video = _FakeVideo();
      final result = await open(tester, video: video, stream: file);
      expect(video.uri, file.hls);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      video.onPlaying!();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(video.calls, ['toggle', 'toggle', 'seek 10', 'seek -10']);
      video.at = const Duration(seconds: 42);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final closed = await result;
      expect(closed?.position, const Duration(seconds: 42));
      expect(closed?.duration, const Duration(seconds: 263));
      expect(closed?.ended, isFalse);
      expect(video.calls.last, 'pause');
    });

    testWidgets('closes by itself at the end', (tester) async {
      final video = _FakeVideo();
      final result = await open(tester, video: video, stream: file);
      video.onPlaying!();
      await tester.pump();
      video.at = const Duration(seconds: 263);
      video.onFinished!();
      await tester.pumpAndSettle();
      final closed = await result;
      expect(closed?.ended, isTrue);
      expect(closed?.position, const Duration(seconds: 263));
    });

    testWidgets('no file: YouTube\'s own player, then it gives up',
        (tester) async {
      final video = _FakeVideo()..at = null;
      final result = await open(tester, video: video);
      expect(
          video.uri.toString(), 'https://www.youtube.com/watch?v=4NRXx6U8ABQ');
      // YouTube's web player ends before any picture: an error.
      video.onFinished!();
      await tester.pumpAndSettle();
      final closed = await result;
      expect(closed?.position, isNull);
      expect(TopNotice.current.value?.text, "Couldn't play the video.");
    });
  });
}

/// A player with a fake engine, playing (or paused on) one song at 50 s,
/// and a context to open pages from.
class _Run {
  _Run(this.player, this.engine, this.context, this.song);

  final MusicPlayer player;
  final _Engine engine;
  final BuildContext context;
  final MusicTrack song;

  static Future<_Run> start(WidgetTester tester, {bool playing = true}) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      context = c;
      return const SizedBox();
    })));
    final engine = _Engine();
    final clock = DateTime(2026, 12, 5, 20);
    final player = MusicPlayer(
        engine: () => engine,
        ytm: _VideoYtm(),
        library: () => null,
        storage: () => null,
        now: () => clock);
    const song = MusicTrack(
        videoId: 'J7p4bzqLvCw',
        title: 'Blinding Lights',
        artists: [MusicArtistRef('The Weeknd')],
        duration: Duration(seconds: 200),
        musicVideoId: '4NRXx6U8ABQ');
    await player.playList([song]);
    engine.emit('tick',
        position: const Duration(seconds: 50), playing: playing);
    return _Run(player, engine, context, song);
  }
}

/// Mirrors what [MusicPlayer] asks of its engine.
class _Engine implements MusicEngine {
  final calls = <String>[];
  final _events = StreamController<MusicEngineEvent>.broadcast(sync: true);
  var _songs = <MusicTrack>[];
  var _index = -1;

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  void emit(String kind,
          {Duration position = Duration.zero, bool playing = true}) =>
      _events.add(MusicEngineEvent(
          kind: kind,
          index: _index,
          id: _songs[_index].videoId,
          playing: playing,
          playWhenReady: playing,
          position: position,
          duration: const Duration(seconds: 200)));

  @override
  Future<void> setQueue(List<MusicTrack> songs, int index,
      {Duration position = Duration.zero, bool play = true}) async {
    _songs = List.of(songs);
    _index = index;
    calls.add('setQueue');
  }

  @override
  Future<void> insert(int index, List<MusicTrack> songs) async =>
      calls.add('insert');
  @override
  Future<void> remove(int from, int to) async => calls.add('remove');
  @override
  Future<void> move(int from, int to) async => calls.add('move');
  @override
  Future<void> skipTo(int index, {Duration position = Duration.zero}) async =>
      calls.add('skipTo $index');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek ${position.inSeconds}');
  @override
  Future<void> retry() async => calls.add('retry');
  @override
  Future<void> setRepeat(MusicRepeat mode) async => calls.add('repeat');
  @override
  Future<void> setLevelling(bool on) async => calls.add('levelling');
  @override
  Future<void> setPauseAtEnd(bool on) async => calls.add('pauseAtEnd');
  @override
  Future<void> stop() async => calls.add('stop');
}

/// YouTube Music's answers for the video lookup, and what was asked.
class _VideoYtm extends YtmClient {
  _VideoYtm(
      {bool signedIn = false,
      MusicRadio? radio,
      MusicSearchResults? search,
      MusicPage? page})
      : _signedIn = signedIn,
        radioAnswer = radio ?? const MusicRadio([]),
        searchAnswer = search ?? const MusicSearchResults(),
        pageAnswer = page,
        super(
            client: MockClient((_) async => http.Response('', 500)),
            signIn: () => null,
            kids: () => false);

  final bool _signedIn;
  MusicRadio radioAnswer;
  MusicSearchResults searchAnswer;
  MusicPage? pageAnswer;
  bool fail = false;
  final asked = <String>[];

  @override
  bool get signedIn => _signedIn;

  @override
  Future<MusicRadio> radio(String videoId,
      {String? playlistId, String? params}) async {
    asked.add('radio $videoId');
    if (fail) throw const MusicUnavailable('test');
    return radioAnswer;
  }

  @override
  Future<MusicSearchResults> searchFiltered(String query, String params) async {
    asked.add('search $query');
    expect(params, MusicVideos.videosFilter);
    if (fail) throw const MusicUnavailable('test');
    return searchAnswer;
  }

  @override
  Future<MusicPage> page(String id, {String? params}) async {
    asked.add('page $id');
    if (fail) throw const MusicUnavailable('test');
    return pageAnswer ?? MusicPage(id: id, title: '');
  }
}

/// The video page's player: records what the page asks of it.
class _FakeVideo implements MusicVideoControls {
  Uri? uri;
  VoidCallback? onPlaying, onFinished, onFailed;
  final calls = <String>[];
  Duration? at = const Duration(seconds: 10);
  bool isPlaying = true;

  MusicVideoView make(Uri uri,
      {required VoidCallback onPlaying,
      required VoidCallback onFinished,
      required VoidCallback onFailed}) {
    this.uri = uri;
    this.onPlaying = onPlaying;
    this.onFinished = onFinished;
    this.onFailed = onFailed;
    return (view: const ColoredBox(color: Colors.black), controls: this);
  }

  @override
  Duration? get position => at;
  @override
  Duration? get duration => const Duration(seconds: 263);
  @override
  bool? get playing => isPlaying;
  @override
  Future<void> togglePlay() async => calls.add('toggle');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seekBy(Duration delta) async =>
      calls.add('seek ${delta.inSeconds}');
  @override
  Future<void> seekTo(Duration to) async => calls.add('to ${to.inSeconds}');
}
