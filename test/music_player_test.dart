import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

MusicTrack song(String id, {int seconds = 200}) => MusicTrack(
    videoId: id.padRight(11, '_'),
    title: 'Song $id',
    artists: const [MusicArtistRef('Artist', 'UCartist')],
    duration: Duration(seconds: seconds));

/// Mirrors the queue like the real engines and records every call.
class FakeEngine implements MusicEngine {
  final calls = <String>[];
  final _events = StreamController<MusicEngineEvent>.broadcast(sync: true);
  var songs = <MusicTrack>[];
  var index = -1;

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  void emit(String kind,
          {int? at,
          String? id,
          bool playing = true,
          Duration position = Duration.zero,
          String? error}) =>
      _events.add(MusicEngineEvent(
          kind: kind,
          index: at ?? index,
          id: id ?? (index >= 0 ? songs[at ?? index].videoId : null),
          playing: playing,
          playWhenReady: playing,
          position: position,
          duration: const Duration(seconds: 200),
          error: error));

  @override
  Future<void> setQueue(List<MusicTrack> s, int i,
      {Duration position = Duration.zero, bool play = true}) async {
    songs = List.of(s);
    index = i;
    calls.add('setQueue ${s.length} $i ${position.inSeconds}');
  }

  @override
  Future<void> insert(int i, List<MusicTrack> s) async {
    songs.insertAll(i, s);
    if (i <= index) index += s.length;
    calls.add('insert $i ${s.length}');
  }

  @override
  Future<void> remove(int from, int to) async {
    songs.removeRange(from, to);
    if (index >= to) index -= to - from;
    calls.add('remove $from $to');
  }

  @override
  Future<void> move(int from, int to) async {
    songs.insert(to, songs.removeAt(from));
    calls.add('move $from $to');
  }

  @override
  Future<void> skipTo(int i, {Duration position = Duration.zero}) async {
    index = i;
    calls.add('skipTo $i');
  }

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(Duration p) async => calls.add('seek ${p.inSeconds}');
  @override
  Future<void> retry() async => calls.add('retry');
  @override
  Future<void> setRepeat(MusicRepeat m) async => calls.add('repeat ${m.name}');
  @override
  Future<void> setLevelling(bool on) async => calls.add('levelling $on');
  @override
  Future<void> setPauseAtEnd(bool on) async => calls.add('pauseAtEnd $on');
  @override
  Future<void> stop() async => calls.add('stop');
}

class FakeYtm extends YtmClient {
  FakeYtm() : super(client: MockClient((_) async => http.Response('', 500)));

  final asked = <String>[];
  int _more = 0;

  @override
  Future<MusicRadio> radio(String videoId,
      {String? playlistId, String? params}) async {
    asked.add('radio ${videoId.substring(0, 2)}');
    return MusicRadio([
      song(videoId.substring(0, 2)),
      for (var i = 0; i < 5; i++) song('r$i')
    ], continuation: 'more', playlistId: 'RDAMVM$videoId');
  }

  @override
  Future<MusicRadio> radioMore(String continuation,
      {String? playlistId}) async {
    asked.add('more $continuation');
    _more++;
    return MusicRadio([for (var i = 0; i < 3; i++) song('m$_more$i')],
        continuation: 'more$_more');
  }
}

void main() {
  late FakeEngine engine;
  late FakeYtm ytm;
  late StorageService storage;
  late MusicLibrary library;
  late MusicPlayer player;
  var now = DateTime(2026, 12, 4, 22);
  var videoStopped = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    now = DateTime(2026, 12, 4, 22);
    library = MusicLibrary(storage, now: () => now);
    engine = FakeEngine();
    ytm = FakeYtm();
    videoStopped = 0;
    MusicPlayer.stopVideo = () async => videoStopped++;
    MusicPlayer.screenAwake = (_) async {};
    MusicPlayer.carKeepsMusic = null;
    player = MusicPlayer(
        engine: () => engine,
        ytm: ytm,
        library: () => library,
        storage: () => storage,
        now: () => now);
  });

  tearDown(() {
    // A save timer left running would write into the next test's storage.
    player.debugReset();
    MusicPlayer.stopVideo = null;
    MusicPlayer.notice = null;
    MusicPlayer.debugResetScreen();
  });

  Future<void> settle() => pumpEventQueue();

  test('the screen stays awake while music plays, and can sleep when it stops',
      () async {
    final held = <bool>[];
    MusicPlayer.screenAwake = (on) async => held.add(on);
    await player.playSong(song('a'));
    expect(held, [true]);
    engine.emit('playing');
    await settle();
    expect(held, [true], reason: 'already held once it starts playing');
    await player.pause();
    expect(held, [true, false]);
    await player.play();
    expect(held.last, isTrue);
    await player.stop();
    expect(held.last, isFalse);
  });

  test('leaving the app stops the music; a connected car keeps it', () async {
    await player.playSong(song('a'));
    await settle();
    MusicPlayer.carKeepsMusic = () async => true;
    await player.stopBecauseAppLeft();
    expect(player.playWhenReady, isTrue);
    expect(engine.calls, isNot(contains('stop')));
    MusicPlayer.carKeepsMusic = () async => false;
    await player.stopBecauseAppLeft();
    expect(player.playWhenReady, isFalse);
    expect(engine.calls, contains('stop'));
  });

  test('a song plays, then its radio fills the queue (seed once)', () async {
    await player.playSong(song('a'));
    await settle();
    expect(videoStopped, 1, reason: 'music stops the live channel');
    expect(engine.calls.first, 'setQueue 1 0 0');
    expect(ytm.asked, ['radio a_']);
    expect(player.queue.length, 6);
    expect(player.queue.first.videoId, song('a').videoId);
    expect(engine.calls, contains('insert 1 5'));
    expect(engine.songs.length, 6);
  });

  test('near the end the radio keeps going', () async {
    await player.playSong(song('a'));
    await settle();
    engine.index = 3;
    engine.emit('song');
    await settle();
    expect(ytm.asked, contains('more more'));
    expect(player.queue.length, 9);
    expect(
        engine.songs.map((s) => s.videoId), player.queue.map((s) => s.videoId));
  });

  test('an album that ends carries on with a radio (autoplay)', () async {
    await player.playList([song('x'), song('y'), song('z')], from: 'Album');
    await settle();
    expect(ytm.asked, ['radio z_'], reason: 'its last song');
    expect(player.queue.length, 3 + 5);

    final quiet = FakeYtm();
    final off =
        MusicPlayer(engine: FakeEngine.new, ytm: quiet, storage: () => storage);
    off.autoplay = false;
    await off.playList([song('x'), song('y'), song('z')]);
    await settle();
    expect(quiet.asked, isEmpty);
  });

  test('previous: back to the start, or (first 3 s) the song before', () async {
    await player.playList([song('x'), song('y'), song('z')]);
    await settle();
    engine.index = 1;
    engine.emit('song', position: const Duration(seconds: 10));
    await player.previous();
    expect(engine.calls.last, 'seek 0');
    engine.emit('tick', position: const Duration(seconds: 1));
    await player.previous();
    expect(engine.calls.last, 'skipTo 0');
  });

  test('shuffle keeps the song playing and restores the order', () async {
    await player
        .playList([for (final c in 'abcdef'.split('')) song(c)], start: 2);
    await settle();
    final before = player.queue.map((s) => s.videoId).toList();
    await player.setShuffle(true);
    expect(player.index, 0);
    expect(player.current!.videoId, song('c').videoId);
    expect(player.queue.map((s) => s.videoId).toSet(), before.toSet());
    expect(
        engine.songs.map((s) => s.videoId), player.queue.map((s) => s.videoId));
    await player.setShuffle(false);
    expect(player.queue.map((s) => s.videoId), before);
    expect(player.current!.videoId, song('c').videoId);
    expect(engine.songs.map((s) => s.videoId), before);
  });

  test('events name their song: a stale place is ignored', () async {
    await player.playList([song('x'), song('y'), song('z')]);
    await settle();
    engine.emit('tick', at: 2, id: song('y').videoId);
    expect(player.index, 1, reason: "y is at 1: the event's place was stale");
    engine.emit('tick', at: 0, id: 'gone_______');
    expect(player.index, 1, reason: 'a song not in the queue moves nothing');
  });

  test('a play counts once, after 30 s (and again on a new start)', () async {
    await player.playList([song('x'), song('y')]);
    await settle();
    engine.emit('tick', position: const Duration(seconds: 12));
    await settle();
    expect(library.plays, isEmpty);
    engine.emit('tick', position: const Duration(seconds: 31));
    engine.emit('tick', position: const Duration(seconds: 45));
    await settle();
    expect(library.plays.map((p) => p.track.videoId), [song('x').videoId]);
    engine.emit('song', position: Duration.zero); // repeat one: x again
    engine.emit('tick', position: const Duration(seconds: 40));
    await settle();
    expect(library.plays.length, 2);
  });

  test('a song that fails: asked again once, then skipped', () async {
    final notices = <String>[];
    MusicPlayer.notice = notices.add;
    await player.playList([song('x'), song('y')]);
    await settle();
    engine.emit('error', playing: false, error: 'HTTP 403');
    await settle();
    expect(engine.calls.last, 'retry');
    engine.emit('error', playing: false, error: 'HTTP 403');
    await settle();
    expect(notices.single, contains('Song x'));
    expect(engine.calls.last, 'skipTo 1');
  });

  test('the queue comes back paused, where it was', () async {
    await player.playList([song('x'), song('y'), song('z')], from: 'Album');
    await settle();
    engine.index = 1;
    engine.emit('song', position: const Duration(seconds: 42));
    await player.pause();
    await player.saveNow();

    final engine2 = FakeEngine();
    final again = MusicPlayer(
        engine: () => engine2,
        ytm: ytm,
        storage: () => storage,
        now: () => now);
    again.restore();
    expect(again.current!.videoId, song('y').videoId);
    expect(again.position, const Duration(seconds: 42));
    expect(again.from, 'Album');
    expect(again.playWhenReady, isFalse);
    expect(engine2.calls, isEmpty, reason: 'nothing plays by itself');
    await again.play();
    // The album + the radio autoplay added after it.
    expect(again.queue.length, player.queue.length);
    expect(engine2.calls.first, 'setQueue ${player.queue.length} 1 42');
  });

  test('while music plays, where it is gets saved every 30 s', () async {
    await player.playList([song('x'), song('y')]);
    await settle();
    await player.saveNow();
    for (var s = 1; s <= 45; s++) {
      now = now.add(const Duration(seconds: 1));
      engine.emit('tick', position: Duration(seconds: s));
    }
    await settle();
    final again = MusicPlayer(
        engine: FakeEngine.new,
        ytm: ytm,
        storage: () => storage,
        now: () => now);
    again.restore();
    expect(again.position.inSeconds, inInclusiveRange(30, 45),
        reason: 'no pause needed for it to be kept');
  });

  test('a live channel starting pauses the music', () async {
    await player.playSong(song('a'));
    await settle();
    engine.emit('playing');
    expect(player.playing, isTrue);
    await player.pauseForVideo();
    expect(engine.calls.last, 'pause');
    expect(player.playWhenReady, isFalse);
  });

  test('play next / add to queue / remove / move keep both lists equal',
      () async {
    await player.playList([song('x'), song('y'), song('z')]);
    await settle();
    final extra = engine.songs.length;
    await player.playNext(song('n'));
    expect(player.queue[1].videoId, song('n').videoId);
    await player.addToQueue(song('q'));
    expect(player.queue.last.videoId, song('q').videoId);
    await player.moveItem(1, 3);
    await player.removeAt(2);
    expect(player.queue.length, extra + 1);
    expect(
        engine.songs.map((s) => s.videoId), player.queue.map((s) => s.videoId));
  });

  // Alpha 1195 review (V3): stop()'s save, 2 s after a profile switch, wrote
  // the emptied queue under the profile just switched to.
  test("a profile switch keeps the new profile's saved queue", () async {
    await storage.setActiveViewerId('kid');
    await player.playList([song('k1'), song('k2')], from: 'Kid list');
    await settle();
    await player.saveNow();
    await storage.setActiveViewerId('main');
    await player.switchViewer();
    await storage.setActiveViewerId('kid');
    await player.switchViewer();
    expect(player.debugSavePending, isFalse,
        reason: "stop()'s save would land under the kid's key");
    // A save before V-Musik opens (a late tick) leaves it alone too.
    await player.saveNow();
    expect(storage.getMusicQueue(), isNotNull);
    player.restore();
    expect(player.from, 'Kid list');
    expect(player.current!.videoId, song('k1').videoId);
  });

  // Alpha 1195 review (V2): the engines start with levelling on; Off from
  // the saved settings was never sent.
  test('a new queue gets levelling, repeat and End of this song', () async {
    await storage
        .setMusicSettings(jsonEncode({'autoplay': true, 'levelling': false}));
    player.restore();
    expect(player.levelling, isFalse);
    await player.playSong(song('a'));
    await settle();
    expect(
        engine.calls,
        containsAllInOrder([
          'setQueue 1 0 0',
          'repeat off',
          'levelling false',
          'pauseAtEnd false'
        ]));

    // A restored queue's first Play sends them too.
    await player.pause();
    await player.saveNow();
    final engine2 = FakeEngine();
    final again = MusicPlayer(
        engine: () => engine2,
        ytm: ytm,
        storage: () => storage,
        now: () => now);
    again.restore();
    again.sleepAfterSong = true;
    await again.play();
    expect(engine2.calls.skip(1).take(3),
        ['repeat off', 'levelling false', 'pauseAtEnd true']);
  });

  Future<void> failTwice() async {
    engine.emit('error', playing: false, error: 'HTTP 403');
    await settle();
    engine.emit('error', playing: false, error: 'HTTP 403');
    await settle();
  }

  // Alpha 1195 review (V5): a network drop walked the whole queue.
  test('3 songs failing in a row pause the music', () async {
    final notices = <String>[];
    MusicPlayer.notice = notices.add;
    await player.playList([for (final c in 'vwxyz'.split('')) song(c)]);
    await settle();
    List<String> moves() => [
          for (final c in engine.calls)
            if (c.startsWith('skipTo') || c == 'pause') c
        ];
    await failTwice();
    await failTwice();
    expect(moves(), ['skipTo 1', 'skipTo 2']);
    await failTwice();
    expect(moves(), ['skipTo 1', 'skipTo 2', 'pause']);
    expect(player.playWhenReady, isFalse);
    expect(player.index, 2, reason: 'Play tries this song again');
    expect(notices, hasLength(3));
    expect(notices.last, contains('3 songs in a row'));
  });

  test('a song that plays resets the failures in a row', () async {
    final notices = <String>[];
    MusicPlayer.notice = notices.add;
    await player.playList([for (final c in 'vwxyz'.split('')) song(c)]);
    await settle();
    await failTwice();
    await failTwice();
    engine.emit('playing');
    await settle();
    await failTwice();
    expect(engine.calls.where((c) => c.startsWith('skipTo') || c == 'pause'),
        ['skipTo 1', 'skipTo 2', 'skipTo 3'],
        reason: 'only one in a row after x played');
    expect(notices.every((n) => n.contains("Couldn't play")), isTrue);
  });

  group('library', () {
    test('likes, playlists and saved pages, per profile', () async {
      await library.setLiked(song('a'), true);
      await library.setLiked(song('b'), true);
      expect(library.liked.map((t) => t.title), ['Song b', 'Song a']);
      final list = await library.createPlaylist('Road trip',
          songs: [song('a'), song('c'), song('a')]);
      expect(
          library.tracksOf(list.id).map((t) => t.title), ['Song a', 'Song c']);
      await library.addToPlaylist(list.id, [song('d'), song('c')]);
      await library.moveInPlaylist(list.id, 2, 0);
      expect(library.tracksOf(list.id).map((t) => t.title),
          ['Song d', 'Song a', 'Song c']);
      await library.setLiked(song('a'), false);
      expect(library.song(song('a').videoId), isNotNull,
          reason: 'still in a playlist');
      await library.deletePlaylist(list.id);
      expect(library.song(song('a').videoId), isNull);
      const album = MusicCollection(
          id: 'MPREb_1', kind: MusicCollectionKind.album, title: 'Album');
      await library.setSaved(album, true);
      expect(library.isSaved('MPREb_1'), isTrue);

      // Another profile has its own.
      await storage.setActiveViewerId('kid');
      expect(library.liked, isEmpty);
      expect(library.isSaved('MPREb_1'), isFalse);
      await storage.setActiveViewerId('main');
      expect(library.liked.single.title, 'Song b');
    });

    test('plays: newest first, capped, weighted by how recent', () async {
      for (var i = 0; i < 3; i++) {
        await library.notePlay(song('old'));
      }
      now = now.add(const Duration(days: 28));
      await library.notePlay(song('new'));
      expect(library.plays.first.track.videoId, song('new').videoId);
      final weights = recentWeights(library.plays, now);
      // Three plays four weeks ago (a quarter each) < one play today.
      expect(weights[song('old').videoId], closeTo(0.75, 0.01));
      expect(weights[song('new').videoId], closeTo(1, 0.01));
      await library.forgetPlays(song('old').videoId);
      expect(library.plays.length, 1);
    });
  });
}
