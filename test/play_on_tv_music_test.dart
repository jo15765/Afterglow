import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_music.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';

/// Play on TV for V-Musik: what the phone sends fits a message, an older TV
/// is never sent music, and the TV plays through its own V-Musik (a kids
/// profile only what it would show).
MusicTrack _song(String id, {bool video = false}) => MusicTrack(
    videoId: id,
    title: 'Title $id',
    artists: [const MusicArtistRef('Artist', 'UCartist')],
    album: 'An album name',
    albumId: 'MPREalbum',
    duration: const Duration(minutes: 3),
    thumbnail: 'https://lh3.googleusercontent.com/${'x' * 90}$id=w226-h226',
    isVideo: video);

class _Ytm extends YtmClient {
  _Ytm() : super(country: () => 'US', signIn: () => null);

  /// What this TV's own search shows (a kids profile's is smaller).
  var shown = <String>{};
  var album = <MusicTrack>[];
  MusicWatch? radioOfArtist = const MusicWatch('RDmix', videoId: 'seed');

  @override
  Future<List<MusicTrack>> searchSongs(String query) async => [
        for (final id in shown)
          if (query.startsWith('Title $id ')) _song(id)
      ];

  @override
  Future<MusicPage> page(String id, {String? params}) async {
    if (id == 'gone') throw const MusicUnavailable('404');
    return MusicPage(
        id: id, title: 'Page $id', tracks: album, radio: radioOfArtist);
  }

  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) async =>
      MusicRadio([_song('r1'), _song('r2')], playlistId: playlistId);

  @override
  Future<MusicRadio> radioMore(String continuation,
          {String? playlistId}) async =>
      const MusicRadio([]);
}

class _Engine implements MusicEngine {
  List<String> queue = [];
  int index = 0;
  Duration position = Duration.zero;

  @override
  Future<void> setQueue(List<MusicTrack> songs, int at,
      {Duration position = Duration.zero, bool play = true}) async {
    queue = [for (final s in songs) s.videoId];
    index = at;
    this.position = position;
  }

  @override
  Stream<MusicEngineEvent> get events => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  late _Ytm ytm;
  late _Engine engine;
  late MusicPlayer player;

  setUp(() {
    ytm = _Ytm();
    engine = _Engine();
    player = MusicPlayer(
        engine: () => engine,
        ytm: ytm,
        library: () => null,
        storage: () => null)
      ..autoplay = false;
  });

  /// The message as the TV reads it, then what the TV does with it.
  Future<PlayOnTvResult> tvPlays(PlayOnTvItem item,
      {bool kids = false, int? positionMs}) async {
    final sent = PlayOnTvMessage.fromJson(jsonDecode(jsonEncode(
        PlayOnTvMessage(item: item, fromName: 'Pixel', positionMs: positionMs)
            .toJson())))!;
    expect(sent.item.kind, PlayOnTvKind.music);
    final plan = await resolvePlayOnTvMusic(sent.item.music!,
        catalog: ytm, kids: kids, positionMs: sent.positionMs);
    await plan.play?.call(player);
    expect(plan.play != null, plan.result == PlayOnTvResult.playing);
    return plan.result;
  }

  test('a long queue is cut to one message, the playing song kept', () {
    final songs = [for (var i = 0; i < 400; i++) _song('s$i')];
    final item = PlayOnTvMusicItems.queue(songs, 200, 'Radio');
    final music = item.music!;
    final bytes = utf8.encode(jsonEncode(
        PlayOnTvMessage(item: item, fromName: 'Pixel 8', positionMs: 61000)
            .toJson()));
    // The relay takes 16 KB, sealing adds under 40 bytes.
    expect(bytes.length, lessThan(14000));
    expect(music.tracks[music.index].videoId, 's200');
    expect(item.name, 'Title s200');
    expect(music.tracks.length, greaterThan(60));
    // In the queue's order, the playing song with its cover.
    expect(
        music.tracks.map((t) => int.parse(t.videoId.substring(1))),
        orderedEquals(
            [for (var i = 200; i < 200 + music.tracks.length; i++) i]));
    expect(music.tracks[music.index].thumbnail, isNotNull);
    // A short queue goes whole, with everything.
    final short = PlayOnTvMusicItems.queue(songs.sublist(0, 20), 5, null);
    expect(short.music!.tracks, hasLength(20));
    expect(short.music!.index, 5);
    expect(short.music!.tracks.every((t) => t.thumbnail != null), isTrue);
  });

  test('a song plays with its radio; a queue where the phone was', () async {
    expect(await tvPlays(PlayOnTvMusicItems.song(_song('a'))),
        PlayOnTvResult.playing);
    expect(player.current!.videoId, 'a');
    // The radio fills in just after the song starts.
    await Future<void>.delayed(Duration.zero);
    expect(player.queue.map((t) => t.videoId), contains('r1'));

    final queue = [_song('a'), _song('b'), _song('c')];
    expect(
        await tvPlays(PlayOnTvMusicItems.queue(queue, 1, 'Road trip'),
            positionMs: 42000),
        PlayOnTvResult.playing);
    expect(engine.queue.take(3), ['a', 'b', 'c']);
    expect(engine.index, 1);
    expect(engine.position, const Duration(seconds: 42));
    expect(player.from, 'Road trip');
  });

  test('an album by its id; a Mix; the songs sent when the TV cannot open it',
      () async {
    ytm.album = [_song('x'), _song('y')];
    expect(
        await tvPlays(PlayOnTvMusicItems.page(
            album: true, id: 'MPREx', title: 'The album')),
        PlayOnTvResult.playing);
    expect(engine.queue, ['x', 'y']);
    expect(player.from, 'The album');

    expect(await tvPlays(PlayOnTvMusicItems.mix('UCa', 'Artist')),
        PlayOnTvResult.playing);
    expect(engine.queue.first, 'r1');

    // The phone account's private playlist.
    expect(
        await tvPlays(PlayOnTvMusicItems.page(
            album: false,
            id: 'gone',
            title: 'Mine',
            songs: [_song('p'), _song('q')])),
        PlayOnTvResult.playing);
    expect(engine.queue, ['p', 'q']);
    expect(
        await tvPlays(
            PlayOnTvMusicItems.page(album: false, id: 'gone', title: 'Mine')),
        PlayOnTvResult.failed);
  });

  test('kids profile: only what its own search shows, never a video', () async {
    // Not shown to a kids profile: refused, nothing plays.
    expect(await tvPlays(PlayOnTvMusicItems.song(_song('bad')), kids: true),
        PlayOnTvResult.refused);
    ytm.shown = {'ok', 'vid', 'next'};
    expect(
        await tvPlays(PlayOnTvMusicItems.song(_song('vid', video: true)),
            kids: true),
        PlayOnTvResult.refused);
    expect(player.current, isNull);

    // A queue keeps what it shows; the song the phone was on isn't one, so
    // the next starts from its beginning.
    expect(
        await tvPlays(
            PlayOnTvMusicItems.queue(
                [_song('ok'), _song('bad'), _song('next')], 1, null),
            kids: true,
            positionMs: 42000),
        PlayOnTvResult.playing);
    expect(engine.queue, ['next']);
    expect(engine.position, Duration.zero);

    // A private playlist's songs aren't taken on trust.
    expect(
        await tvPlays(
            PlayOnTvMusicItems.page(
                album: false, id: 'gone', title: 'Mine', songs: [_song('ok')]),
            kids: true),
        PlayOnTvResult.failed);
  });

  group('who gets music', () {
    final item = PlayOnTvMusicItems.song(_song('a'));
    late PlayOnTvReceiver tv;
    late List<PlayOnTvMessage> played;
    List<String>? features;
    late int udpPort;

    setUp(() async {
      HttpOverrides.global = null;
      played = [];
      features = [kPlayOnTvMusicFeature];
      final socket =
          await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      udpPort = socket.port;
      socket.close();
      tv = PlayOnTvReceiver(
        identity: () =>
            PlayOnTvIdentity.fromSeed('tv-id-1', List.filled(32, 7)),
        name: () => 'Living room',
        features: () => features,
        trust: _Trust(),
        syncAccess: () async => null,
        handler: (m, {required via}) async {
          played.add(m);
          return const PlayOnTvAnswer(PlayOnTvResult.playing);
        },
        askAllow: (_) async => true,
        appHeaders: const {},
        discoveryPort: udpPort,
        httpPort: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        log: (_) {},
      );
      await tv.start();
    });

    tearDown(() => tv.stop());

    PlayOnTvSender phone() => PlayOnTvSender(
          identity: () =>
              PlayOnTvIdentity.fromSeed('phone', List.filled(32, 9)),
          name: () => 'Pixel 8',
          syncAccess: () async => null,
          syncedDevices: () async => const [],
          appHeaders: const {},
          discoveryPort: udpPort,
          probeTargets: () async => [InternetAddress.loopbackIPv4],
          log: (_) {},
        );

    Future<PlayOnTvTv> find(PlayOnTvSender sender) async =>
        (await sender.discover(wait: const Duration(seconds: 1))).single;

    test('a TV that says music gets it', () async {
      final sender = phone();
      final target = await find(sender);
      expect(target.playsMusic, isTrue);
      expect((await sender.send(target, item)).result, PlayOnTvResult.playing);
      expect(played.single.item.music!.tracks.single.videoId, 'a');
    });

    test('an older TV (no list) is not sent it: update', () async {
      features = null;
      final sender = phone();
      final target = await find(sender);
      expect(target.playsMusic, isFalse);
      expect((await sender.send(target, item)).result, PlayOnTvResult.update);
      expect(played, isEmpty);
    });

    test('a TV without V-Musik is not sent it, whatever was listed before',
        () async {
      final sender = phone();
      final target = await find(sender);
      features = const [];
      expect((await sender.send(target, item)).result, PlayOnTvResult.nomusic);
      expect(played, isEmpty);
    });
  });

  test('a kind a TV does not know is refused whole (older TVs and music)', () {
    final json = PlayOnTvMessage(
            item: PlayOnTvMusicItems.song(_song('a')), fromName: 'Pixel')
        .toJson();
    // What an older build does with "music": no such kind, no message.
    (json['item'] as Map)['k'] = 'somethingNewer';
    expect(PlayOnTvMessage.fromJson(json), isNull);
    // A music item without its music is no message either.
    (json['item'] as Map)
      ..['k'] = 'music'
      ..remove('mu');
    expect(PlayOnTvMessage.fromJson(json), isNull);
  });
}

class _Trust implements PlayOnTvTrust {
  var list = <PlayOnTvAllowed>[];

  @override
  List<PlayOnTvAllowed> load() => list;

  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async => list = allowed;
}
