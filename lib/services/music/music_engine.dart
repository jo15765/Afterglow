// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../youtube_streams.dart';
import 'music_catalog.dart';
import 'music_models.dart';
import 'music_sound.dart';

enum MusicRepeat { off, all, one }

@immutable
class MusicEngineEvent {
  const MusicEngineEvent({
    required this.kind,
    this.index = -1,
    this.id,
    this.playing = false,
    this.playWhenReady = false,
    this.buffering = false,
    this.ended = false,
    this.position = Duration.zero,
    this.duration,
    this.error,
  });

  final String kind;
  final int index;
  final String? id;
  final bool playing;

  final bool playWhenReady;
  final bool buffering;

  final bool ended;
  final Duration position;
  final Duration? duration;
  final String? error;

  static MusicEngineEvent fromAndroid(Map raw) {
    int? ms(Object? v) => v is num ? v.toInt() : null;
    final state = ms(raw['state']) ?? 1;
    final duration = ms(raw['durationMs']);
    return MusicEngineEvent(
      kind: '${raw['kind'] ?? 'state'}',
      index: ms(raw['index']) ?? -1,
      id: raw['id'] as String?,
      playing: raw['playing'] == true,
      playWhenReady: raw['playWhenReady'] == true,
      buffering: state == 2,
      ended: state == 4,
      position: Duration(milliseconds: math.max(0, ms(raw['positionMs']) ?? 0)),
      duration: duration == null || duration <= 0
          ? null
          : Duration(milliseconds: duration),
      error: raw['error'] as String?,
    );
  }
}

abstract class MusicEngine {
  Stream<MusicEngineEvent> get events;

  Future<void> setQueue(List<MusicTrack> songs, int index,
      {Duration position = Duration.zero, bool play = true});
  Future<void> insert(int index, List<MusicTrack> songs);

  Future<void> remove(int from, int to);
  Future<void> move(int from, int to);
  Future<void> skipTo(int index, {Duration position = Duration.zero});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  Future<void> retry();
  Future<void> setRepeat(MusicRepeat mode);
  Future<void> setLevelling(bool on);

  Future<void> setPauseAtEnd(bool on);
  Future<void> stop();
}

typedef MusicResolver = Future<MusicAudioStream?> Function(String videoId);

@immutable
class MusicNativeState {
  const MusicNativeState({
    required this.songs,
    required this.index,
    this.position = Duration.zero,
    this.duration,
    this.playing = false,
    this.playWhenReady = false,
    this.buffering = false,
    this.repeat = MusicRepeat.off,
  });

  final List<MusicTrack> songs;
  final int index;
  final Duration position;
  final Duration? duration;
  final bool playing;
  final bool playWhenReady;
  final bool buffering;
  final MusicRepeat repeat;

  static MusicNativeState? fromAndroid(Object? raw) {
    if (raw is! Map) return null;
    final songs = <MusicTrack>[];
    for (final s in (raw['songs'] as List?) ?? const []) {
      if (s is! Map || s['id'] is! String) continue;
      final artist = s['artist'] as String?;
      songs.add(MusicTrack(
        videoId: s['id'] as String,
        title: (s['title'] as String?) ?? '',
        artists: artist == null || artist.isEmpty
            ? const []
            : [MusicArtistRef(artist)],
        album: s['album'] as String?,
        thumbnail: s['art'] as String?,
      ));
    }
    if (songs.isEmpty) return null;
    final at = MusicEngineEvent.fromAndroid(raw);
    return MusicNativeState(
      songs: songs,
      index: at.index.clamp(0, songs.length - 1),
      position: at.position,
      duration: at.duration,
      playing: at.playing,
      playWhenReady: at.playWhenReady && !at.ended,
      buffering: at.buffering && at.playWhenReady,
      repeat: switch (raw['repeat']) {
        2 => MusicRepeat.all,
        1 => MusicRepeat.one,
        _ => MusicRepeat.off,
      },
    );
  }
}

abstract class MusicNativeQueue {

  Future<MusicNativeState?> nativeQueue();
}

class AndroidMusicEngine
    implements MusicEngine, MusicSoundTarget, MusicNativeQueue {
  AndroidMusicEngine(
      {MusicResolver? resolve, MethodChannel? channel, bool Function()? saver})
      : _resolve = resolve ?? resolveMusicAudio,
        _channel = channel ?? const MethodChannel('vespertv/music'),
        _saver = saver ?? (() => MusicSound.instance.dataSaver) {
    _channel.setMethodCallHandler(_onCall);
  }

  final MusicResolver _resolve;
  final MethodChannel _channel;

  final bool Function() _saver;
  final _events = StreamController<MusicEngineEvent>.broadcast();
  final _outputs = StreamController<List<MusicOutput>>.broadcast();

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'resolve':
        final id = '${call.arguments}';
        final audio = await _resolve(id);
        if (audio == null) return null;
        return {
          'url': audio.playlistFor(saver: _saver()).toString(),
          'volume': audio.volume,
        };
      case 'event':
        if (call.arguments is Map) {
          _events.add(MusicEngineEvent.fromAndroid(call.arguments as Map));
        }
        return null;
      case 'outputs':

        _outputs.add(MusicOutput.listFrom(call.arguments));
        return null;
    }
    return null;
  }

  @override
  Future<void> setEqualizer(
          {required bool on,
          required List<double> bands,
          required double preamp}) =>
      _call('equalizer', {'on': on, 'bands': bands, 'preamp': preamp});

  @override
  Future<void> setOutput(String? id) => _call('output', {'id': id});

  @override
  Future<List<MusicOutput>?> outputs() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('outputs');
      return raw == null ? null : MusicOutput.listFrom(raw);
    } on PlatformException catch (e) {
      debugPrint('Music: outputs failed: ${e.message}');
    } on MissingPluginException {
      debugPrint('Music: no player on this device (outputs)');
    }
    return null;
  }

  @override
  Future<void> watchOutputs(bool on) => _call('watchOutputs', {'on': on});

  @override
  Future<MusicNativeState?> nativeQueue() async {
    try {
      return MusicNativeState.fromAndroid(
          await _channel.invokeMethod<Object?>('queue'));
    } on PlatformException catch (e) {
      debugPrint('Music: queue failed: ${e.message}');
    } on MissingPluginException {

    }
    return null;
  }

  @override
  Stream<List<MusicOutput>> get outputsChanged => _outputs.stream;

  static Map<String, Object?> _song(MusicTrack t) => {
        'id': t.videoId,
        'title': t.title,
        'artist': t.artistLine,
        'album': t.album,
        'art': t.thumbnailAt(544),
      };

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      debugPrint('Music: $method failed: ${e.message}');
    } on MissingPluginException {
      debugPrint('Music: no player on this device ($method)');
    }
  }

  @override
  Future<void> setQueue(List<MusicTrack> songs, int index,
          {Duration position = Duration.zero, bool play = true}) =>
      _call('setQueue', {
        'songs': [for (final s in songs) _song(s)],
        'index': index,
        'positionMs': position.inMilliseconds,
        'play': play,
      });

  @override
  Future<void> insert(int index, List<MusicTrack> songs) => _call('insert', {
        'index': index,
        'songs': [for (final s in songs) _song(s)],
      });

  @override
  Future<void> remove(int from, int to) =>
      _call('remove', {'from': from, 'to': to});

  @override
  Future<void> move(int from, int to) =>
      _call('move', {'from': from, 'to': to});

  @override
  Future<void> skipTo(int index, {Duration position = Duration.zero}) =>
      _call('skipTo', {'index': index, 'positionMs': position.inMilliseconds});

  @override
  Future<void> play() => _call('play');

  @override
  Future<void> pause() => _call('pause');

  @override
  Future<void> seek(Duration position) =>
      _call('seek', {'positionMs': position.inMilliseconds});

  @override
  Future<void> retry() => _call('retry');

  @override
  Future<void> setRepeat(MusicRepeat mode) =>
      _call('repeat', {'mode': mode.name});

  @override
  Future<void> setLevelling(bool on) => _call('levelling', {'on': on});

  @override
  Future<void> setPauseAtEnd(bool on) => _call('pauseAtEnd', {'on': on});

  @override
  Future<void> stop() => _call('stop');
}

class MpvMusicEngine implements MusicEngine, MusicSoundTarget {
  MpvMusicEngine({MusicResolver? resolve, bool Function()? saver})
      : _resolve = resolve ?? resolveMusicAudio,
        _saver = saver ?? (() => MusicSound.instance.dataSaver);

  final MusicResolver _resolve;

  final bool Function() _saver;
  final _events = StreamController<MusicEngineEvent>.broadcast();
  Player? _player;

  Future<void> _ready = Future.value();
  final _subs = <StreamSubscription<Object?>>[];
  var _songs = <MusicTrack>[];
  var _index = -1;
  var _repeat = MusicRepeat.off;
  var _levelling = true;
  var _pauseAtEnd = false;
  double _gain = 1;
  var _playWhenReady = false;
  var _ended = false;
  int _opening = 0;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  String _af = '';
  String? _afOn;
  Timer? _afTimer;
  double _eqGain = 1;

  String? _device;
  final _outputs = StreamController<List<MusicOutput>>.broadcast();

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  Player get _mpv {
    final existing = _player;
    if (existing != null) return existing;
    final p =
        Player(configuration: const PlayerConfiguration(title: 'V-Musik'));
    _subs
      ..add(p.stream.playing.listen((_) => _emit('playing')))
      ..add(p.stream.buffering.listen((_) => _emit('state')))
      ..add(p.stream.completed.listen((done) {
        if (done) unawaited(_songEnded());
      }))
      ..add(p.stream.position.listen((_) {
        final now = DateTime.now();
        if (now.difference(_lastTick) < const Duration(seconds: 1)) return;
        _lastTick = now;
        _emit('tick');
      }))
      ..add(p.stream.error.listen((e) => _emit('error', error: e)))

      ..add(p.stream.audioDevices.listen((devices) {
        _outputs.add(outputsFrom(devices, _device));
        unawaited(_applyDevice(p));
      }));
    _player = p;
    _ready = _prepare(p);
    return p;
  }

  Future<void> _prepare(Player p) async {
    final native = p.platform;
    if (native is NativePlayer) {
      try {

        if (Platform.isIOS) await native.setProperty('audio-exclusive', 'yes');
        await native.setProperty('volume-max', '200');
        _afOn = _af;
        await native.setProperty('af', _af);
      } catch (e) {
        debugPrint('Music: mpv sound settings failed: $e');
      }
    }
    await _applyDevice(p);
  }

  double _volume() {
    final gain = (_levelling ? _gain : 1.0) * _eqGain;
    return 100 * math.pow(gain, 1 / 3).toDouble();
  }

  Future<void> _applyAf() async {
    final native = _player?.platform;
    if (native is! NativePlayer || _afOn == _af) return;
    _afOn = _af;
    try {
      await native.setProperty('af', _af);
    } catch (e) {
      debugPrint('Music: mpv equalizer failed: $e');
    }
  }

  Future<void> _applyDevice(Player p) async {
    final want = _device;
    final there =
        want != null && p.state.audioDevices.any((d) => d.name == want);
    final name = there ? want : 'auto';
    if (p.state.audioDevice.name == name) return;
    try {
      await p
          .setAudioDevice(there ? AudioDevice(want, '') : AudioDevice.auto());
    } catch (e) {
      debugPrint('Music: mpv output failed: $e');
    }
  }

  @visibleForTesting
  static String eqFilter({required bool on, required List<double> bands}) {
    if (!on) return '';
    final parts = [
      for (var i = 0; i < bands.length && i < musicEqBands.length; i++)
        if (bands[i].abs() >= 0.05)
          'equalizer=f=${musicEqBands[i]}:t=q:w=${MusicSound.q}'
              ':g=${bands[i].toStringAsFixed(1)}',
    ];
    return parts.isEmpty ? '' : 'lavfi=[${parts.join(',')}]';
  }

  @visibleForTesting
  static List<MusicOutput> outputsFrom(
      List<AudioDevice> devices, String? chosen) {
    String driverOf(String name) =>
        name.contains('/') ? name.substring(0, name.indexOf('/')) : name;
    final named = [
      for (final d in devices)
        if (d.name != 'auto' && d.name.contains('/')) d
    ];
    const preferred = ['pipewire', 'pulse', 'wasapi', 'coreaudio', 'alsa'];
    final driver = preferred.firstWhere(
        (p) => named.any((d) => driverOf(d.name) == p),
        orElse: () => named.isEmpty ? '' : driverOf(named.first.name));
    return [
      for (final d in named)
        if (driverOf(d.name) == driver)
          MusicOutput(
              id: d.name,
              kind: 'device',
              name: d.description.isEmpty ? d.name : d.description,
              inUse: d.name == chosen),
    ];
  }

  @override
  Future<void> setEqualizer(
      {required bool on,
      required List<double> bands,
      required double preamp}) async {
    final clean = MusicSound.cleanBands(bands);
    _af = eqFilter(on: on, bands: clean);
    _eqGain = on
        ? math
            .pow(10, (preamp - MusicSound.peakDb(clean)) / 20)
            .toDouble()
            .clamp(0.05, 4.0)
        : 1.0;
    await _player?.setVolume(_volume());

    if (_afTimer?.isActive ?? false) return;
    _afTimer = Timer(const Duration(milliseconds: 150), () {
      unawaited(_applyAf());
    });
  }

  @override
  Future<void> setOutput(String? id) async {
    _device = id;
    final p = _player;
    if (p != null) await _applyDevice(p);
  }

  @override
  Future<List<MusicOutput>?> outputs() async {
    final p = _mpv;
    await _ready;
    var devices = p.state.audioDevices;
    if (devices.length <= 1) {

      try {
        devices = await p.stream.audioDevices.first
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    return outputsFrom(devices, _device);
  }

  @override
  Future<void> watchOutputs(bool on) async {}

  @override
  Stream<List<MusicOutput>> get outputsChanged => _outputs.stream;

  void _emit(String kind, {String? error}) {
    final p = _player;
    _events.add(MusicEngineEvent(
      kind: kind,
      index: _index,
      id: _index >= 0 && _index < _songs.length ? _songs[_index].videoId : null,
      playing: p?.state.playing ?? false,
      playWhenReady: _playWhenReady,
      buffering: p?.state.buffering ?? false,
      ended: _ended,
      position: p?.state.position ?? Duration.zero,
      duration: (p?.state.duration ?? Duration.zero) > Duration.zero
          ? p!.state.duration
          : null,
      error: error,
    ));
  }

  Future<void> _open(int index,
      {Duration position = Duration.zero, bool play = true}) async {
    if (index < 0 || index >= _songs.length) return;
    final ticket = ++_opening;
    _index = index;
    _ended = false;
    _playWhenReady = play;
    _emit('song');
    final song = _songs[index];
    final audio = await _resolve(song.videoId);
    if (ticket != _opening) return;
    if (audio == null) {
      _emit('error', error: 'no address for ${song.videoId}');
      return;
    }
    _gain = audio.volume;
    final mpv = _mpv;
    await _ready;
    if (ticket != _opening) return;

    await mpv.setVolume(_volume());
    await mpv.open(
        Media(audio.playlistFor(saver: _saver()).toString(),
            start: position > Duration.zero ? position : null),
        play: play);
    _emit('state');

    if (index + 1 < _songs.length) {
      unawaited(_resolve(_songs[index + 1].videoId));
    }
  }

  Future<void> _songEnded() async {
    if (_pauseAtEnd) {

      _pauseAtEnd = false;
      final next = _repeat == MusicRepeat.one
          ? _index
          : _index + 1 < _songs.length
              ? _index + 1
              : 0;
      await _open(next, play: false);
      return;
    }
    switch (_repeat) {
      case MusicRepeat.one:
        await _open(_index);
      case MusicRepeat.all:
        await _open(_index + 1 < _songs.length ? _index + 1 : 0);
      case MusicRepeat.off:
        if (_index + 1 < _songs.length) {
          await _open(_index + 1);
        } else {
          _ended = true;
          _playWhenReady = false;
          _emit('state');
        }
    }
  }

  @override
  Future<void> setQueue(List<MusicTrack> songs, int index,
      {Duration position = Duration.zero, bool play = true}) async {
    _songs = List.of(songs);
    await _open(index, position: position, play: play);
  }

  @override
  Future<void> insert(int index, List<MusicTrack> songs) async {
    final at = index.clamp(0, _songs.length);
    _songs.insertAll(at, songs);
    if (at <= _index) _index += songs.length;
  }

  @override
  Future<void> remove(int from, int to) async {
    final end = math.min(to, _songs.length);
    if (from >= end) return;
    _songs.removeRange(from, end);
    if (_index >= end) {
      _index -= end - from;
    } else if (_index >= from) {

      _index = from.clamp(0, math.max(0, _songs.length - 1));
    }
  }

  @override
  Future<void> move(int from, int to) async {
    if (from < 0 || from >= _songs.length || to < 0 || to >= _songs.length) {
      return;
    }
    final song = _songs.removeAt(from);
    _songs.insert(to, song);
    if (_index == from) {
      _index = to;
    } else if (from < _index && to >= _index) {
      _index--;
    } else if (from > _index && to <= _index) {
      _index++;
    }
  }

  @override
  Future<void> skipTo(int index, {Duration position = Duration.zero}) =>
      _open(index, position: position);

  @override
  Future<void> play() async {
    _playWhenReady = true;
    if (_ended) return _open(_index);
    await _player?.play();
  }

  @override
  Future<void> pause() async {
    _playWhenReady = false;
    await _player?.pause();
  }

  @override
  Future<void> seek(Duration position) async => _player?.seek(position);

  @override
  Future<void> retry() =>
      _open(_index, position: _player?.state.position ?? Duration.zero);

  @override
  Future<void> setRepeat(MusicRepeat mode) async => _repeat = mode;

  @override
  Future<void> setPauseAtEnd(bool on) async => _pauseAtEnd = on;

  @override
  Future<void> setLevelling(bool on) async {
    _levelling = on;
    await _player?.setVolume(_volume());
  }

  @override
  Future<void> stop() async {
    _opening++;
    _playWhenReady = false;
    final p = _player;
    _player = null;

    _afOn = null;
    _afTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await p?.dispose();
    _events.add(const MusicEngineEvent(kind: 'stopped'));
  }
}
