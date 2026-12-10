// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/music_server_catalog.dart';
import 'package:nox_iptv/services/music/music_wire.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_music.dart';
import 'package:nox_iptv/utils/app_store.dart';

/// Play on TV for V-Musik on Apple (Julius, 2026-12-07): an iPhone sends
/// music and an Apple TV takes it while a V-Musik server is added in Media
/// Hub; the Apple TV plays it through that server.
MusicTrack _song(String id) => MusicTrack(
    videoId: id,
    title: 'Title $id',
    artists: [const MusicArtistRef('Artist', 'UCartist')],
    duration: const Duration(minutes: 3));

class _Engine implements MusicEngine {
  List<String> queue = [];
  int index = 0;

  @override
  Future<void> setQueue(List<MusicTrack> songs, int at,
      {Duration position = Duration.zero, bool play = true}) async {
    queue = [for (final s in songs) s.videoId];
    index = at;
  }

  @override
  Stream<MusicEngineEvent> get events => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  setUp(() => debugAppStoreBuild = true); // an iPhone / Apple TV
  tearDown(() {
    debugAppStoreBuild = null;
    ServerMusicCatalog.use(null);
  });

  /// The box: an album page and a radio.
  final asked = <String>[];
  ServerMusicCatalog box() => ServerMusicCatalog(
        base: 'http://10.0.0.64:8097',
        token: 't',
        client: MockClient((request) async {
          final call = request.url.pathSegments.last;
          asked.add(call);
          final Object body = switch (call) {
            'page' => MusicWire.page(MusicPage(
                id: request.url.queryParameters['id']!,
                title: 'Album',
                tracks: [_song('a1'), _song('a2'), _song('a3')])),
            'radio' => MusicWire.radio(MusicRadio([_song('r1')])),
            _ => {'v': 2},
          };
          return http.Response(jsonEncode(body), 200);
        }),
      );

  test('music only while a V-Musik server is added, never with its tab hidden',
      () {
    expect(MusicPlayer.supported, isFalse);
    ServerMusicCatalog.use(null);
    expect(playOnTvMusicHere(), isFalse,
        reason: 'no V-Musik on this iPhone yet: no Play on TV for music');
    ServerMusicCatalog.use(box());
    expect(playOnTvMusicHere(), isTrue);
    expect(playOnTvMusicHere(hidden: true), isFalse);
  });

  test('the Apple TV plays an album sent from a phone through its server',
      () async {
    final server = box();
    final engine = _Engine();
    final player = MusicPlayer(
        engine: () => engine,
        ytm: server,
        library: () => null,
        storage: () => null)
      ..autoplay = false;
    final sent = PlayOnTvMessage.fromJson(jsonDecode(jsonEncode(PlayOnTvMessage(
            item: PlayOnTvMusicItems.page(
                album: true, id: 'MPREalbum', title: 'Album'),
            fromName: 'iPhone')
        .toJson())))!;
    final plan = await resolvePlayOnTvMusic(sent.item.music!,
        catalog: server, kids: false);
    expect(plan.result, PlayOnTvResult.playing);
    await plan.play!(player);
    expect(engine.queue, ['a1', 'a2', 'a3']);
    expect(asked, contains('page'));
  });
}
