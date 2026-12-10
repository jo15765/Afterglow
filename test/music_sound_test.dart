import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:media_kit/media_kit.dart' show AudioDevice;
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/music_sound.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/youtube_streams.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records what [MusicSound] sends to the player.
class FakeSoundTarget implements MusicSoundTarget {
  final calls = <String>[];
  List<MusicOutput>? list = const [];
  final changes = StreamController<List<MusicOutput>>.broadcast(sync: true);
  ({bool on, List<double> bands, double preamp})? eq;

  @override
  Future<void> setEqualizer(
      {required bool on,
      required List<double> bands,
      required double preamp}) async {
    eq = (on: on, bands: List.of(bands), preamp: preamp);
    calls.add('eq $on ${bands.join(',')} $preamp');
  }

  @override
  Future<void> setOutput(String? id) async => calls.add('output $id');

  @override
  Future<List<MusicOutput>?> outputs() async {
    calls.add('outputs');
    return list;
  }

  @override
  Future<void> watchOutputs(bool on) async => calls.add('watch $on');

  @override
  Stream<List<MusicOutput>> get outputsChanged => changes.stream;
}

const _speaker = MusicOutput(
    id: 'speaker|Pixel', kind: 'speaker', name: 'Pixel', inUse: true);
const _buds =
    MusicOutput(id: 'bluetooth|AA:BB', kind: 'bluetooth', name: 'WH-1000XM5');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late FakeSoundTarget target;

  MusicSound make({StorageService? from}) => MusicSound(
      storage: () => from ?? storage,
      target: () => target,
      supported: () => true,
      saveDelay: Duration.zero);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    target = FakeSoundTarget();
  });

  group('presets', () {
    test("the music app's fifteen, in its order, each a different curve", () {
      final names = [for (final p in MusicEqPreset.builtIns) p.name];
      expect(names, [
        'Flat',
        'Bass boost',
        'Bass reducer',
        'Treble boost',
        'Treble reducer',
        'Vocal',
        'Spoken word',
        'Loudness',
        'Rock',
        'Pop',
        'Hip-hop',
        'Electronic',
        'Classical',
        'Jazz',
        'Acoustic',
      ]);
      final ids = {for (final p in MusicEqPreset.builtIns) p.id};
      expect(ids.length, 15);
      for (final p in MusicEqPreset.builtIns) {
        expect(p.bands.length, 10, reason: p.name);
        for (final b in p.bands) {
          expect(b.abs(), lessThanOrEqualTo(MusicSound.maxDb), reason: p.name);
          expect(b * 2, (b * 2).roundToDouble(),
              reason: '${p.name}: reachable in half dB steps');
        }
        final same =
            MusicEqPreset.builtIns.where((o) => o != p && o.matches(p.bands));
        expect(same, isEmpty, reason: p.name);
      }
    });

    test('picking one shows it chosen; moving a band makes it Custom', () {
      final sound = make();
      expect(sound.eqOn, isFalse);
      expect(sound.eqSummary, 'Turned off');
      final bass = MusicEqPreset.builtIns[1];
      sound.applyPreset(bass);
      expect(sound.eqOn, isTrue, reason: 'a preset turns it on');
      expect(sound.bands, bass.bands);
      expect(sound.matchingPreset?.id, 'bass_boost');
      expect(sound.eqSummary, 'Bass boost');
      sound.nudgeBand(4, 1);
      expect(sound.bands[4], 1.5);
      expect(sound.matchingPreset, isNull);
      expect(sound.eqSummary, 'Custom');
      sound.nudgeBand(4, -1);
      expect(sound.eqSummary, 'Bass boost', reason: 'back on its curve');
      sound.resetToFlat();
      expect(sound.bands.every((b) => b == 0), isTrue);
      expect(sound.preamp, 0);
      expect(sound.eqSummary, 'Flat');
      sound.setEqOn(false);
      expect(sound.eqSummary, 'Turned off');
    });

    test('bands stay within ±12 dB in half dB steps; moving one turns it on',
        () {
      final sound = make();
      sound.setBand(0, 30);
      expect(sound.bands[0], 12);
      expect(sound.eqOn, isTrue);
      sound.setBand(9, -13.3);
      expect(sound.bands[9], -12);
      sound.setBand(5, 2.3);
      expect(sound.bands[5], 2.5);
      sound.setPreamp(double.nan);
      expect(sound.preamp, 0);
      sound.nudgePreamp(-3);
      expect(sound.preamp, -1.5);
      sound.setBand(42, 3); // no such band
      expect(sound.bands.length, 10);
    });

    test(
        "the viewer's own: saved, chosen over an equal built-in, replaced "
        'by name, deleted', () {
      final sound = make();
      sound.applyPreset(MusicEqPreset.builtIns[8]); // Rock
      final mine = sound.savePreset('  Car  ')!;
      expect(mine.name, 'Car');
      expect(sound.presets.last.id, mine.id);
      expect(sound.matchingPreset?.id, mine.id,
          reason: 'the last one picked or saved wins a tie');
      expect(sound.savePreset('   '), isNull);

      sound.nudgeBand(0, -2);
      final again = sound.savePreset('car')!;
      expect(again.id, mine.id, reason: 'the same name replaces it');
      expect(sound.savedPresets.length, 1);
      expect(sound.savedPresets.single.bands[0], 4);

      sound.deletePreset(MusicEqPreset.builtIns.first);
      expect(sound.presets.length, 16, reason: 'built-ins stay');
      sound.deletePreset(again);
      expect(sound.savedPresets, isEmpty);
      expect(sound.matchingPreset, isNull);
    });
  });

  group('kept on this device', () {
    test('saved under one key for every profile, read back by a new start',
        () async {
      final sound = make();
      sound.applyPreset(MusicEqPreset.builtIns[9]); // Pop
      sound.setPreamp(-3);
      sound.savePreset('Night');
      await sound.setOutput(_buds);
      sound.setQuality(MusicQuality.saver);
      await sound.saveNow();

      final raw = storage.getMusicSound();
      expect(raw, isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('vesper_music_sound'), raw,
          reason: 'one key for the device, not one per profile');

      final next = make();
      expect(next.eqOn, isTrue);
      expect(next.bands, MusicEqPreset.builtIns[9].bands);
      expect(next.preamp, -3);
      expect(next.savedPresets.single.name, 'Night');
      expect(next.matchingPreset?.name, 'Night');
      expect(next.outputId, _buds.id);
      expect(next.chosenOutput?.label, 'WH-1000XM5');
      expect(next.quality, MusicQuality.saver);
      expect(next.dataSaver, isTrue);
    });

    test('never synced or transferred; a backup keeps it', () async {
      final sound = make();
      sound.setBand(0, 6);
      await sound.saveNow();
      expect(storage.exportForTransfer().keys,
          isNot(contains('vesper_music_sound')));
      expect(
          storage.exportForSync().keys, isNot(contains('vesper_music_sound')));
      expect(storage.exportForBackup().keys, contains('vesper_music_sound'));
    });

    test('a broken stored value starts flat', () async {
      SharedPreferences.setMockInitialValues({
        'vesper_music_sound': '{"on":true,"bands":["x",99,null],"preamp":"y"'
      });
      final s = StorageService();
      await s.init();
      final sound = make(from: s);
      expect(sound.eqOn, isFalse);
      expect(sound.bands, List<double>.filled(10, 0));

      SharedPreferences.setMockInitialValues({
        'vesper_music_sound': jsonEncode({
          'on': true,
          'bands': ['x', 99, null],
          'presets': [
            {'id': 'user-1', 'name': ''},
            {
              'id': 'user-2',
              'name': 'Ok',
              'bands': [1]
            },
          ],
        })
      });
      final s2 = StorageService();
      await s2.init();
      final sound2 = make(from: s2);
      expect(sound2.bands.take(3), [0, 12, 0]);
      expect(sound2.savedPresets.single.name, 'Ok');
    });
  });

  group('to the player', () {
    test('loaded settings go to the player, then every change', () async {
      SharedPreferences.setMockInitialValues({
        'vesper_music_sound': jsonEncode({
          'on': true,
          'bands': [3, 0, 0, 0, 0, 0, 0, 0, 0, 0],
          'preamp': -2,
          'output': {'id': 'hdmi|TV', 'name': 'TV', 'kind': 'hdmi'},
        })
      });
      final s = StorageService();
      await s.init();
      final sound = make(from: s);
      sound.load();
      await pumpEventQueue();
      expect(target.calls, [
        'eq true 3.0,0.0,0.0,0.0,0.0,0.0,0.0,0.0,0.0,0.0 -2.0',
        'output hdmi|TV'
      ]);
      target.calls.clear();
      sound.setBand(1, 4);
      sound.setEqOn(false);
      await pumpEventQueue();
      expect(target.calls.length, 2);
      expect(target.eq?.on, isFalse);
      expect(target.eq?.bands[1], 4, reason: 'off keeps the curve');
    });

    test('outputs: asked while something listens, followed as they change',
        () async {
      final sound = make();
      target.list = [_speaker, _buds];
      sound.load();
      await pumpEventQueue();
      expect(sound.outputs, isEmpty, reason: 'nothing asked at load');
      expect(target.calls, isNot(contains('outputs')));
      void listener() {}
      sound.addListener(listener);
      await pumpEventQueue();
      expect(target.calls, containsAllInOrder(['watch true', 'outputs']));
      expect(sound.outputs.length, 2);
      expect(sound.outputSummary, startsWith('Automatic · '));
      expect(sound.outputInUse?.id, _speaker.id);

      await sound.setOutput(_buds);
      expect(target.calls.last, 'output ${_buds.id}');
      expect(sound.outputSummary, 'WH-1000XM5');
      expect(sound.outputInUse?.id, _buds.id);

      // The headphones go away: the choice is kept, the system plays.
      target.changes.add([_speaker]);
      expect(sound.outputConnected, isFalse);
      expect(sound.outputSummary, 'WH-1000XM5 · Not connected');
      target.changes.add([_speaker, _buds]);
      expect(sound.outputSummary, 'WH-1000XM5');

      sound.removeListener(listener);
      await pumpEventQueue();
      expect(target.calls.last, 'watch false');
      target.changes.add([]);
      expect(sound.outputs.length, 2, reason: 'not followed any more');

      await sound.setOutput(null);
      expect(target.calls, contains('output null'));
      expect(sound.outputId, isNull);
    });

    test('a picked output is not "not connected" before any list came',
        () async {
      expect(make().outputSummary, 'Automatic');
      SharedPreferences.setMockInitialValues({
        'vesper_music_sound': jsonEncode({
          'output': {'id': 'usb|DAC', 'name': 'DAC', 'kind': 'usb'}
        })
      });
      final s = StorageService();
      await s.init();
      final sound = make(from: s);
      expect(sound.outputConnected, isTrue);
      expect(sound.outputSummary, 'DAC');
    });

    test('MusicPlayer sends the sound with every queue', () async {
      final engine = _SoundEngine();
      final player = MusicPlayer(
          engine: () => engine,
          ytm: YtmClient(
              client: MockClient((_) async => http.Response('', 500))),
          storage: () => null);
      MusicPlayer.stopVideo = () async {};
      addTearDown(() {
        player.debugReset();
        MusicPlayer.stopVideo = null;
      });
      await player
          .playSong(const MusicTrack(videoId: 'abcdefghijk', title: 'A'));
      await pumpEventQueue();
      final at = engine.calls.indexOf('setQueue');
      expect(at, greaterThanOrEqualTo(0));
      expect(engine.calls.skip(at), containsAllInOrder(['eq', 'output']));
      expect(player.soundTarget, same(engine));
    });
  });

  group('the curve', () {
    test("each band reaches its gain at its centre (Android's maths)", () {
      for (var k = 0; k < 10; k++) {
        final bands = List<double>.filled(10, 0)..[k] = 6;
        expect(MusicSound.responseDb(bands, musicEqBands[k].toDouble()),
            closeTo(6, 0.02),
            reason: '${musicEqBands[k]} Hz');
      }
      expect(MusicSound.responseDb(List.filled(10, 0), 1000, preamp: -3), -3);
      expect(MusicSound.peakDb(List.filled(10, 0)), 0);
      expect(MusicSound.peakDb(MusicEqPreset.builtIns[2].bands), 0,
          reason: 'cuts only: no boost');
      final bass = MusicSound.peakDb(MusicEqPreset.builtIns[1].bands);
      expect(bass, inInclusiveRange(5.5, 8),
          reason: 'neighbouring bands add up a little');
    });

    test('labels', () {
      expect(musicEqBands.map(musicEqBandLabel).toList(),
          ['31', '62', '125', '250', '500', '1k', '2k', '4k', '8k', '16k']);
      expect(musicDbLabel(3.5), '+3.5 dB');
      expect(musicDbLabel(0), '0 dB');
      expect(musicDbLabel(-6, unit: false), '−6');
    });

    test('output names a viewer understands', () {
      // A 1080p TV is 960 x 540 logical: not a phone for all that.
      DeviceTypeService.television = true;
      addTearDown(() => DeviceTypeService.television = false);
      const speaker =
          MusicOutput(id: 'speaker|X', kind: 'speaker', name: 'sdk_atv');
      expect(speaker.label, 'Built-in speaker');
      expect(speaker.detail, isNull, reason: "the device's model says nothing");
      const tv = MusicOutput(id: 'hdmi|SONY TV', kind: 'hdmi', name: 'SONY TV');
      expect(tv.label, 'HDMI');
      expect(tv.detail, 'SONY TV');
      const buds =
          MusicOutput(id: 'bluetooth|A', kind: 'bluetooth', name: 'Buds Pro');
      expect(buds.label, 'Buds Pro');
      expect(buds.detail, 'Bluetooth');
      expect(const MusicOutput(id: 'usb|', kind: 'usb').label, 'USB audio');
      expect(const MusicOutput(id: 'wired|h', kind: 'wired').label,
          'Wired headphones');
    });
  });

  group('computers (mpv)', () {
    test("the equalizer is FFmpeg's peaking filters; off or flat = no filter",
        () {
      expect(MpvMusicEngine.eqFilter(on: false, bands: [6, 0, 0]), '');
      expect(MpvMusicEngine.eqFilter(on: true, bands: List.filled(10, 0)), '');
      expect(
          MpvMusicEngine.eqFilter(
              on: true, bands: [5.5, 0, 0, 0, 0, -2, 0, 0, 0, 12]),
          'lavfi=[equalizer=f=31:t=q:w=1.41:g=5.5,'
          'equalizer=f=1000:t=q:w=1.41:g=-2.0,'
          'equalizer=f=16000:t=q:w=1.41:g=12.0]');
    });

    test("outputs: the system driver's devices, auto as Automatic", () {
      final list = MpvMusicEngine.outputsFrom(const [
        AudioDevice('auto', 'Autoselect device'),
        AudioDevice('wasapi/{a}', 'Speakers (Realtek(R) Audio)'),
        AudioDevice('wasapi/{b}', 'Headphones (USB DAC)'),
        AudioDevice('openal/Speakers', 'Speakers'),
      ], 'wasapi/{b}');
      expect(list.map((o) => o.id), ['wasapi/{a}', 'wasapi/{b}']);
      expect(list.map((o) => o.label),
          ['Speakers (Realtek(R) Audio)', 'Headphones (USB DAC)']);
      expect(list.last.inUse, isTrue);
      final linux = MpvMusicEngine.outputsFrom(const [
        AudioDevice('auto', ''),
        AudioDevice('alsa/default', 'Default'),
        AudioDevice('pulse/alsa_output.usb', 'USB Audio'),
      ], null);
      expect(linux.map((o) => o.id), ['pulse/alsa_output.usb']);
    });
  });

  group('Android', () {
    const channel = MethodChannel('vespertv/music');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<Object?> fromKotlin(String method, Object? args) async {
      final reply = Completer<Object?>();
      await messenger.handlePlatformMessage(
          'vespertv/music',
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall(method, args)),
          (data) => reply.complete(data == null
              ? null
              : const StandardMethodCodec().decodeEnvelope(data)));
      return reply.future;
    }

    test('Data saver picks the smaller rendition when a song opens', () async {
      var saver = false;
      final stream = MusicAudioStream(
          playlist: Uri.parse('https://m.test/itag/234/i.m3u8'),
          saverPlaylist: Uri.parse('https://m.test/itag/233/i.m3u8'),
          until: DateTime(2030));
      AndroidMusicEngine(resolve: (_) async => stream, saver: () => saver);
      var answer = await fromKotlin('resolve', 'abcdefghijk') as Map;
      expect(answer['url'], contains('/itag/234/'));
      saver = true;
      answer = await fromKotlin('resolve', 'abcdefghijk') as Map;
      expect(answer['url'], contains('/itag/233/'));
    });

    test('sound settings and outputs over the channel', () async {
      final sent = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent.add(call);
        if (call.method == 'outputs') {
          return [
            {'id': 'speaker|P', 'kind': 'speaker', 'name': 'P', 'inUse': true},
            {'id': 'nope'}, // unreadable: left out
          ];
        }
        return null;
      });
      final engine = AndroidMusicEngine(resolve: (_) async => null);
      await engine.setEqualizer(on: true, bands: [1, 2], preamp: -1);
      await engine.setOutput('usb|DAC');
      await engine.watchOutputs(true);
      final list = await engine.outputs();
      expect(sent.map((c) => c.method),
          ['equalizer', 'output', 'watchOutputs', 'outputs']);
      expect(sent.first.arguments, {
        'on': true,
        'bands': [1.0, 2.0],
        'preamp': -1.0
      });
      expect(list!.single.id, 'speaker|P');
      expect(list.single.inUse, isTrue);

      // Devices coming and going reach outputsChanged, never the queue.
      final heard = <List<MusicOutput>>[];
      final events = <MusicEngineEvent>[];
      final a = engine.outputsChanged.listen(heard.add);
      final b = engine.events.listen(events.add);
      await fromKotlin('outputs', [
        {'id': 'bluetooth|X', 'kind': 'bluetooth', 'name': 'Buds'}
      ]);
      await pumpEventQueue();
      expect(heard.single.single.label, 'Buds');
      expect(events, isEmpty);
      await a.cancel();
      await b.cancel();
    });
  });

  group('Data saver rendition', () {
    final master =
        File('test/fixtures/music/hls_master.m3u8').readAsStringSync();
    final base = Uri.parse('https://manifest.googlevideo.test/master.m3u8');

    test('233 (HE-AAC) when listed, nothing otherwise', () {
      expect(audioSaverRenditionOf(master, base).toString(),
          contains('/itag/233/'));
      expect(audioRenditionOf(master, base)!.playlist.toString(),
          contains('/itag/234/'),
          reason: 'High stays the 128k rendition');
      expect(
          audioSaverRenditionOf(
              '#EXTM3U\n#EXT-X-MEDIA:URI="a/234.m3u8",TYPE=AUDIO,GROUP-ID="234"\n',
              base),
          isNull);
    });

    test('a lookup keeps both; the setting picks one when the song opens',
        () async {
      final player =
          File('test/fixtures/music/player_visionos.json').readAsStringSync();
      final service = YouTubeStreams(client: MockClient((req) async {
        if (req.url.path == '/youtubei/v1/player') {
          return http.Response(player, 200);
        }
        if (req.url.host == 'manifest.googlevideo.test') {
          return http.Response(master, 200);
        }
        return http.Response('', 404);
      }));
      final audio = await service.resolveAudio('4D7u5KF7SP8');
      expect(audio, isNotNull);
      expect(audio!.playlist.toString(), contains('/itag/234/'));
      expect(audio.saverPlaylist.toString(), contains('/itag/233/'));
      expect(audio.playlistFor(saver: true).toString(), contains('/itag/233/'));
      expect(audio.playlistFor(saver: false), audio.playlist);
      final only = MusicAudioStream(
          playlist: Uri.parse('https://m.test/234'), until: DateTime(2030));
      expect(only.playlistFor(saver: true), only.playlist,
          reason: 'no smaller one listed: the song plays anyway');
    });
  });
}

/// A player engine with sound settings, recording the order of calls.
class _SoundEngine implements MusicEngine, MusicSoundTarget {
  final calls = <String>[];
  final _events = StreamController<MusicEngineEvent>.broadcast();

  @override
  Stream<MusicEngineEvent> get events => _events.stream;
  @override
  Future<void> setQueue(List<MusicTrack> songs, int index,
          {Duration position = Duration.zero, bool play = true}) async =>
      calls.add('setQueue');
  @override
  Future<void> insert(int index, List<MusicTrack> songs) async =>
      calls.add('insert');
  @override
  Future<void> remove(int from, int to) async => calls.add('remove');
  @override
  Future<void> move(int from, int to) async => calls.add('move');
  @override
  Future<void> skipTo(int index, {Duration position = Duration.zero}) async =>
      calls.add('skipTo');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(Duration position) async => calls.add('seek');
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
  @override
  Future<void> setEqualizer(
          {required bool on,
          required List<double> bands,
          required double preamp}) async =>
      calls.add('eq');
  @override
  Future<void> setOutput(String? id) async => calls.add('output');
  @override
  Future<List<MusicOutput>?> outputs() async => const [];
  @override
  Future<void> watchOutputs(bool on) async {}
  @override
  Stream<List<MusicOutput>> get outputsChanged => const Stream.empty();
}
