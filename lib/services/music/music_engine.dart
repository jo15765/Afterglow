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

/// What the player did: a song change, playing / paused, an error, a tick.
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

  /// "song", "playing", "state", "tick", "error", "stopped", "open"...
  final String kind;
  final int index;
  final String? id;
  final bool playing;

  /// Playing or waiting to (buffering): the viewer pressed Play.
  final bool playWhenReady;
  final bool buffering;

  /// The queue ran out (repeat off).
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

/// Plays V-Musik's queue: Android's media session (MusicService.kt) or mpv
/// on computers. [MusicPlayer] owns the queue; the engine mirrors it with
/// the same operations, so both keep the same indexes.
abstract class MusicEngine {
  Stream<MusicEngineEvent> get events;

  Future<void> setQueue(List<MusicTrack> songs, int index,
      {Duration position = Duration.zero, bool play = true});
  Future<void> insert(int index, List<MusicTrack> songs);

  /// Removes [from] (inclusive) to [to] (exclusive); never the playing song.
  Future<void> remove(int from, int to);
  Future<void> move(int from, int to);
  Future<void> skipTo(int index, {Duration position = Duration.zero});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// Opens the playing song again (its address asked again) after an error.
  Future<void> retry();
  Future<void> setRepeat(MusicRepeat mode);
  Future<void> setLevelling(bool on);

  /// Pause when the playing song ends (sleep timer: "End of this song").
  Future<void> setPauseAtEnd(bool on);
  Future<void> stop();
}

/// A song's sound for an engine: YouTube's audio-only HLS (all platforms).
typedef MusicResolver = Future<MusicAudioStream?> Function(String videoId);

/// What the platform's player holds and does now: a Dart taking V-Musik
/// over while it plays (Android Auto started it from V-Musik's own Dart,
/// or the app opened / closed meanwhile: MusicCar.kt).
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

  /// Its queue (what the player keeps of each song: id, title, artist,
  /// album, cover).
  final List<MusicTrack> songs;
  final int index;
  final Duration position;
  final Duration? duration;
  final bool playing;
  final bool playWhenReady;
  final bool buffering;
  final MusicRepeat repeat;

  /// MusicService.queueState (MusicLink `queue`); null without a queue.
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

/// An engine whose player can be playing before this Dart started.
abstract class MusicNativeQueue {
  /// What the player holds and does now; null when it holds nothing.
  Future<MusicNativeState?> nativeQueue();
}

/// Android: MusicService (a media session with its own ExoPlayer) through
/// `vespertv/music`. The service asks for each song's address when it opens
/// it ([MusicResolver]), on its loading thread. The sound settings
/// ([MusicSoundTarget]) go to MusicLink.kt, which keeps them for a service
/// started later: the equalizer is an audio processor in the service's
/// player (MusicEqualizer.kt), the output its preferred audio device.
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

  /// Audio quality > Data saver: read when each song opens.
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
        // Not an engine event: the queue never hears of devices.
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
      // No player on this device.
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

/// Computers: one mpv player (media_kit) for the songs, apart from the video
/// players. mpv plays one song at a time: this engine keeps the list and
/// opens the next one when a song ends (looked up ahead while it plays).
///
/// The sound settings ([MusicSoundTarget]): the equalizer is mpv's `af`, a
/// chain of FFmpeg's peaking `equalizer` (the filters Android uses; media_kit's
/// Windows libmpv has that one, but no `volume` or limiter filter), so the
/// preamp goes into mpv's volume, lowered by the curve's highest boost: the
/// equalizer alone never pushes a song past full scale. The output is mpv's
/// `audio-device`, used only while that device is in mpv's list (a device
/// that isn't there leaves mpv without sound).
class MpvMusicEngine implements MusicEngine, MusicSoundTarget {
  MpvMusicEngine({MusicResolver? resolve, bool Function()? saver})
      : _resolve = resolve ?? resolveMusicAudio,
        _saver = saver ?? (() => MusicSound.instance.dataSaver);

  final MusicResolver _resolve;

  /// Audio quality > Data saver: read when each song opens.
  final bool Function() _saver;
  final _events = StreamController<MusicEngineEvent>.broadcast();
  Player? _player;

  /// The new player's sound settings are on (before its first song).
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

  /// The equalizer's `af` ([eqFilter]), the one the player has, and the
  /// preamp + headroom as a gain on mpv's volume.
  String _af = '';
  String? _afOn;
  Timer? _afTimer;
  double _eqGain = 1;

  /// Output > the picked device's mpv name; null = mpv's auto.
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
      // Devices coming and going: the list for V-Musik settings, and the
      // picked one used again when it's back.
      ..add(p.stream.audioDevices.listen((devices) {
        _outputs.add(outputsFrom(devices, _device));
        unawaited(_applyDevice(p));
      }));
    _player = p;
    _ready = _prepare(p);
    return p;
  }

  /// A new player: room above mpv's volume 130 for the preamp, the
  /// equalizer, the picked output.
  Future<void> _prepare(Player p) async {
    final native = p.platform;
    if (native is NativePlayer) {
      try {
        // Apple: the music owns the sound (Apple TV's mpv mixes with other
        // apps by default, and a mixing app never becomes Now Playing).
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

  /// mpv cubes its volume (gain = (volume / 100)³), so a gain of g is
  /// 100 × ∛g: the song's levelling times the equalizer's [_eqGain].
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

  /// mpv's `af` for the equalizer: FFmpeg's peaking `equalizer` for each band
  /// that isn't flat (one octave wide, like Android's), '' when it's off or
  /// flat (no filter at all).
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

  /// The outputs of mpv's list a viewer picks between: mpv lists each device
  /// once per audio driver it has (wasapi, openal, sdl...), so only the
  /// system's own driver's are kept; "auto" is Automatic.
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
    // A new `af` rebuilds mpv's filters: while a band is dragged, at most a
    // few times a second, the newest curve last.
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
      // mpv fills its list a moment after the player starts.
      try {
        devices = await p.stream.audioDevices.first
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    return outputsFrom(devices, _device);
  }

  /// mpv reports its list on its own ([outputsChanged]).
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
    // The cubic volume (was 100 × gain: levelling turned songs down three
    // times as many dB as YouTube asks).
    await mpv.setVolume(_volume());
    await mpv.open(
        Media(audio.playlistFor(saver: _saver()).toString(),
            start: position > Duration.zero ? position : null),
        play: play);
    _emit('state');
    // The next song's address while this one plays.
    if (index + 1 < _songs.length) {
      unawaited(_resolve(_songs[index + 1].videoId));
    }
  }

  Future<void> _songEnded() async {
    if (_pauseAtEnd) {
      // The next song waits, paused at its start (as ExoPlayer does).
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
      // The playing song itself: MusicPlayer never asks for that.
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
    // The next player gets the equalizer when it's made (_prepare).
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
