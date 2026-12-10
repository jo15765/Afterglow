import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_now_playing_apple.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_player_test.dart' show FakeEngine, FakeYtm;

/// iPhone / Apple TV: V-Musik's song on the lock screen, AirPods and a
/// car's buttons (`vespertv/now_playing`; Swift VesperNowPlaying).
const _song = MusicTrack(
  videoId: 'abcdefghijk',
  title: 'First Song',
  artists: [MusicArtistRef('Some Artist')],
  album: 'An Album',
  duration: Duration(seconds: 200),
  thumbnail: 'https://img.example/a=w226-h226',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vespertv/now_playing');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late StorageService storage;
  late FakeEngine engine;
  late MusicPlayer player;
  late List<MethodCall> sent;
  var now = DateTime(2026, 12, 6, 20);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    engine = FakeEngine();
    now = DateTime(2026, 12, 6, 20);
    sent = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    MusicPlayer.stopVideo = () async {};
    final library = MusicLibrary(storage, now: () => now);
    player = MusicPlayer(
        engine: () => engine,
        ytm: FakeYtm(),
        library: () => library,
        storage: () => storage,
        now: () => now);
    AppleNowPlaying.debugReset();
    AppleNowPlaying.attach(player, now: () => now);
  });

  tearDown(() {
    player.debugReset();
    AppleNowPlaying.debugReset();
    MusicPlayer.stopVideo = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  Map last(String method) =>
      sent.lastWhere((c) => c.method == method).arguments as Map;

  test('a song shows with its cover, then playing / paused', () async {
    await player.playSong(_song);
    await pumpEventQueue();
    engine.emit('state', at: 0, id: _song.videoId);
    await pumpEventQueue();
    final shown = last('update');
    expect(shown['title'], 'First Song');
    expect(shown['artist'], 'Some Artist');
    expect(shown['album'], 'An Album');
    expect(shown['playing'], isTrue);
    expect(shown['art'], 'https://img.example/a=w544-h544');
    expect(shown['duration'], 200);

    final before = sent.length;
    engine.emit('state', at: 0, id: _song.videoId, playing: false);
    await pumpEventQueue();
    expect(sent.length, before + 1);
    expect(last('update')['playing'], isFalse);
  });

  test('time passing is counted by iOS; a seek is sent', () async {
    await player.playSong(_song);
    await pumpEventQueue();
    engine.emit('state',
        at: 0, id: _song.videoId, position: const Duration(seconds: 10));
    await pumpEventQueue();
    final before = sent.length;
    // Ten seconds later, ten seconds further: nothing new to say.
    now = now.add(const Duration(seconds: 10));
    engine.emit('state',
        at: 0, id: _song.videoId, position: const Duration(seconds: 20));
    await pumpEventQueue();
    expect(sent.length, before);
    // A jump to 2:00.
    engine.emit('state',
        at: 0, id: _song.videoId, position: const Duration(seconds: 120));
    await pumpEventQueue();
    expect(sent.length, before + 1);
    expect(last('update')['position'], 120);
  });

  test('the lock screen and AirPods control the music', () async {
    await player.playSong(_song);
    await pumpEventQueue();
    engine.calls.clear();
    Future<void> command(String method, Object? args) =>
        messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec()
                .encodeMethodCall(MethodCall(method, args)),
            (_) {});
    await command('command', 'pause');
    await command('seek', 42.5);
    await pumpEventQueue();
    expect(engine.calls, containsAllInOrder(['pause', 'seek 42']));
  });

  test('a video taking the sound clears the lock screen', () async {
    await player.playSong(_song);
    await pumpEventQueue();
    engine.emit('state', at: 0, id: _song.videoId);
    await pumpEventQueue();
    expect(sent.last.method, 'update');
    await player.pauseForVideo();
    await pumpEventQueue();
    expect(sent.last.method, 'clear');
    // Playing again brings it back.
    await player.play();
    await pumpEventQueue();
    expect(sent.last.method, 'update');
  });

  test('another profile (no song): the lock screen is cleared', () async {
    await player.playSong(_song);
    await pumpEventQueue();
    expect(sent.last.method, 'update');
    await player.switchViewer();
    await pumpEventQueue();
    expect(player.current, isNull);
    expect(sent.last.method, 'clear');
  });
}
