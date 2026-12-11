// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../l10n/l10n.dart';
import '../../utils/app_store.dart';
import '../../utils/desktop_platform.dart';
import '../storage_service.dart';
import '../youtube_streams.dart';
import 'music_catalog.dart';
import 'music_engine.dart';
import 'music_library.dart';
import 'music_models.dart';
import 'music_sound.dart';

class MusicPlayer extends ChangeNotifier {
  MusicPlayer({
    MusicEngine Function()? engine,
    MusicCatalog? ytm,
    MusicLibrary? Function()? library,
    StorageService? Function()? storage,
    DateTime Function()? now,
    math.Random? random,
  })  : _makeEngine = engine ?? _platformEngine,
        _given = ytm,
        _library = library ?? (() => MusicLibrary.instance),
        _storage = storage ?? (() => MusicPlayer.storageHook),
        _now = now ?? DateTime.now,
        _random = random ?? math.Random();

  static final instance = MusicPlayer();

  static bool get supported =>
      !kAppStoreBinary && !appStoreBuild && (Platform.isAndroid || isDesktop);

  static bool get serverOnly => !supported && Platform.isIOS;

  static MusicEngine _platformEngine() {
    if (Platform.isAndroid) return AndroidMusicEngine();
    return MpvMusicEngine();
  }

  static StorageService? storageHook;

  static Future<void> Function()? stopVideo;

  static void Function()? openNowPlaying;

  static void Function(String message)? notice;

  static Future<void> Function(bool on)? screenAwake = _screenAwake;

  static Future<void> _screenAwake(bool on) =>
      on ? WakelockPlus.enable() : WakelockPlus.disable();

  static Future<bool> Function()? carKeepsMusic;

  final MusicEngine Function() _makeEngine;
  final MusicCatalog? _given;
  MusicCatalog get _ytm => _given ?? MusicCatalog.current;
  final MusicLibrary? Function() _library;
  final StorageService? Function() _storage;
  final DateTime Function() _now;
  final math.Random _random;

  MusicEngine? _engine;
  StreamSubscription<MusicEngineEvent>? _events;

  bool _engineHasQueue = false;

  MusicEngine get _eng {
    final existing = _engine;
    if (existing != null) return existing;
    final e = _makeEngine();
    _events = e.events.listen(_onEvent);
    return _engine = e;
  }

  MusicSoundTarget? get soundTarget {
    final e = _eng;
    return e is MusicSoundTarget ? e as MusicSoundTarget : null;
  }

  var _queue = <MusicTrack>[];
  var _index = -1;

  String? from;

  bool playing = false;
  bool buffering = false;

  bool playWhenReady = false;

  bool _screenOn = false;
  Duration _position = Duration.zero;
  DateTime _positionAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? duration;
  MusicRepeat repeat = MusicRepeat.off;
  bool shuffle = false;
  List<MusicTrack>? _unshuffled;

  String? _radioToken;
  String? _radioPlaylist;
  bool _extending = false;

  final tick = ValueNotifier<int>(0);

  List<MusicTrack> get queue => List.unmodifiable(_queue);
  int get index => _index;
  MusicTrack? get current =>
      _index >= 0 && _index < _queue.length ? _queue[_index] : null;
  bool get active => _queue.isNotEmpty;

  Duration get position {
    if (!playing) return _position;
    final moved = _position + _now().difference(_positionAt);
    final d = duration;
    return d != null && moved > d ? d : moved;
  }

  Future<void> playSong(MusicTrack song, {String? from}) =>
      _start([song], 0, from: from ?? tr('Radio'), radioSeed: song);

  Future<void> playList(List<MusicTrack> songs,
      {int start = 0,
      String? from,
      bool shuffled = false,
      Duration position = Duration.zero}) async {
    if (songs.isEmpty) return;
    var list = List.of(songs);
    var at = start.clamp(0, list.length - 1);
    if (shuffled) {

      if (start > 0) {
        final first = list.removeAt(at);
        list.shuffle(_random);
        list.insert(0, first);
      } else {
        list.shuffle(_random);
      }
      at = 0;
    }
    await _start(list, at, from: from, position: position);
    if (shuffled) {
      shuffle = true;
      _unshuffled = List.of(songs);
      notifyListeners();
    }
  }

  Future<void> playRadio(MusicWatch watch, {String? from}) async {
    final seed = watch.videoId;
    if (seed == null) return;
    final MusicRadio radio;
    try {
      radio = await _ytm.radio(seed,
          playlistId: watch.playlistId, params: watch.params);
    } on MusicUnavailable {
      notice?.call(kAppStoreBinary
          ? tr("The V-Musik server didn't answer. Try again.")
          : tr("YouTube Music didn't answer. Try again."));
      return;
    }
    if (radio.tracks.isEmpty) return;
    await _start(radio.tracks, 0, from: from ?? tr('Radio'));
    _radioToken = radio.continuation;
    _radioPlaylist = radio.playlistId ?? watch.playlistId;
  }

  Future<void> _start(List<MusicTrack> songs, int index,
      {String? from,
      MusicTrack? radioSeed,
      Duration position = Duration.zero}) async {
    await stopVideo?.call();
    _queue = List.of(songs);
    _index = index;
    this.from = from;
    shuffle = false;
    _unshuffled = null;
    _radioToken = null;
    _radioPlaylist = null;
    _failures.clear();
    _skippedInRow = 0;
    _counted = null;
    _position = position;
    _positionAt = _now();
    duration = current?.duration;
    playWhenReady = true;
    buffering = true;
    notifyListeners();
    await _eng.setQueue(_queue, _index, position: position);
    _engineHasQueue = true;
    await _sendEngineSettings();
    if (radioSeed != null) {
      unawaited(_addRadio(radioSeed));
    } else {
      unawaited(_maybeExtend());
    }
    _saveSoon();
  }

  Future<void> _addRadio(MusicTrack seed) async {
    if (_extending) return;
    _extending = true;
    try {
      final radio = await _ytm.radio(seed.videoId);
      if (!_queue.contains(seed)) return;

      final self = radio.tracks.where((t) => t == seed).firstOrNull;
      if (self?.musicVideoId case final video?) {
        noteMusicVideo(seed.videoId, video);
      }
      _radioToken = radio.continuation;
      _radioPlaylist = radio.playlistId;
      await _append(radio.tracks);
    } on MusicUnavailable {

    } finally {
      _extending = false;
    }
  }

  Future<void> _maybeExtend() async {
    if (_extending || _queue.isEmpty || _index < _queue.length - 3) return;
    if (repeat != MusicRepeat.off) return;
    final token = _radioToken;
    if (token == null && !autoplay) return;
    _extending = true;
    try {
      final MusicRadio more = token != null
          ? await _ytm.radioMore(token, playlistId: _radioPlaylist)
          : await _ytm.radio(_queue.last.videoId);
      _radioToken = more.continuation;
      _radioPlaylist ??= more.playlistId;
      await _append(more.tracks);
    } on MusicUnavailable {

    } finally {
      _extending = false;
    }
  }

  Future<void> _append(List<MusicTrack> songs) async {
    final have = {for (final t in _queue) t.videoId};
    final fresh = [
      for (final t in songs)
        if (have.add(t.videoId)) t
    ];
    if (fresh.isEmpty) return;
    final at = _queue.length;
    _queue.addAll(fresh);
    if (_engineHasQueue) await _eng.insert(at, fresh);
    notifyListeners();
  }

  Future<void> playNext(MusicTrack song) async {
    if (!active) return playSong(song);
    final existing = _queue.indexOf(song);
    if (existing == _index) return;
    if (existing >= 0) await removeAt(existing);
    final at = _index + 1;
    _queue.insert(at, song);
    if (_engineHasQueue) await _eng.insert(at, [song]);
    notifyListeners();
    _saveSoon();
  }

  Future<void> addToQueue(MusicTrack song) async {
    if (!active) return playSong(song);
    if (_queue.contains(song)) return;
    await _append([song]);
    _saveSoon();
  }

  void noteMusicVideo(String songId, String videoId) {
    var changed = false;
    for (final list in [
      _queue,
      if (_unshuffled case final before?) before,
    ]) {
      for (var i = 0; i < list.length; i++) {
        final t = list[i];
        if (t.videoId != songId || t.isVideo || t.musicVideoId == videoId) {
          continue;
        }
        list[i] = t.withMusicVideo(videoId);
        changed = true;
      }
    }
    if (changed) _saveSoon();
  }

  Future<void> play() async {
    if (!active) return;
    yieldedToVideo = false;
    if (!_engineHasQueue) {
      await stopVideo?.call();
      playWhenReady = true;
      buffering = true;
      notifyListeners();
      await _holdScreen();
      await _eng.setQueue(_queue, _index, position: _position);
      _engineHasQueue = true;
      await _sendEngineSettings();
      return;
    }
    await stopVideo?.call();
    playWhenReady = true;
    notifyListeners();
    await _holdScreen();
    await _eng.play();
  }

  Future<void> _sendEngineSettings() async {
    await _eng.setRepeat(repeat);
    await _eng.setLevelling(levelling);
    await _eng.setPauseAtEnd(sleepAfterSong);
    final sound = soundTarget;
    if (sound != null) await MusicSound.instance.applyTo(sound);
  }

  Future<void> pause() async {
    playWhenReady = false;
    _position = position;
    _positionAt = _now();
    playing = false;
    notifyListeners();
    await _holdScreen();
    if (_engineHasQueue) await _eng.pause();
    _saveSoon();
  }

  Future<void> toggle() => playWhenReady ? pause() : play();

  Future<void> seek(Duration to) async {
    _position = to < Duration.zero ? Duration.zero : to;
    _positionAt = _now();
    tick.value++;
    if (_engineHasQueue) await _eng.seek(_position);
  }

  Future<void> skipTo(int i) async {
    if (i < 0 || i >= _queue.length) return;
    if (!_engineHasQueue) {
      _index = i;
      _position = Duration.zero;
      return play();
    }
    await stopVideo?.call();
    _index = i;
    _counted = null;
    _position = Duration.zero;
    _positionAt = _now();
    duration = current?.duration;
    playWhenReady = true;
    notifyListeners();
    await _eng.skipTo(i);
    unawaited(_maybeExtend());
  }

  Future<void> next() async {
    if (_index + 1 < _queue.length) return skipTo(_index + 1);
    if (repeat == MusicRepeat.all && _queue.isNotEmpty) return skipTo(0);
    await _maybeExtend();
    if (_index + 1 < _queue.length) return skipTo(_index + 1);
  }

  Future<void> previous() async {
    if (position > const Duration(seconds: 3) || _index <= 0) {
      return seek(Duration.zero);
    }
    return skipTo(_index - 1);
  }

  Future<void> setRepeat(MusicRepeat mode) async {
    repeat = mode;
    notifyListeners();
    if (_engineHasQueue) await _eng.setRepeat(mode);
    if (mode == MusicRepeat.off) unawaited(_maybeExtend());
  }

  Future<void> cycleRepeat() => setRepeat(switch (repeat) {
        MusicRepeat.off => MusicRepeat.all,
        MusicRepeat.all => MusicRepeat.one,
        MusicRepeat.one => MusicRepeat.off,
      });

  Future<void> setShuffle(bool on) async {
    if (on == shuffle || current == null) return;
    final playingSong = current!;
    final List<MusicTrack> order;
    if (on) {
      _unshuffled = List.of(_queue);
      final rest = [..._queue]..removeAt(_index);
      rest.shuffle(_random);
      order = [playingSong, ...rest];
    } else {
      final before = _unshuffled ?? _queue;
      final known = {for (final t in before) t.videoId};
      order = [
        ...before.where((t) => _queue.contains(t)),
        ..._queue.where((t) => !known.contains(t.videoId)),
      ];
      _unshuffled = null;
    }
    shuffle = on;
    await _reorder(order);
  }

  Future<void> _reorder(List<MusicTrack> order) async {
    final playingSong = current!;
    final at = order.indexOf(playingSong);
    if (_engineHasQueue) {

      if (_index + 1 < _queue.length) {
        await _eng.remove(_index + 1, _queue.length);
      }
      if (_index > 0) await _eng.remove(0, _index);
      if (at > 0) await _eng.insert(0, order.sublist(0, at));
      if (at + 1 < order.length) {
        await _eng.insert(at + 1, order.sublist(at + 1));
      }
    }
    _queue = order;
    _index = at;
    notifyListeners();
    _saveSoon();
  }

  Future<void> removeAt(int i) async {
    if (i < 0 || i >= _queue.length || i == _index) return;
    _queue.removeAt(i);
    if (i < _index) _index--;
    if (_engineHasQueue) await _eng.remove(i, i + 1);
    notifyListeners();
    _saveSoon();
  }

  Future<void> moveItem(int from, int to) async {
    if (from < 0 || from >= _queue.length || to < 0 || to >= _queue.length) {
      return;
    }
    if (from == to) return;
    final song = _queue.removeAt(from);
    _queue.insert(to, song);
    if (_index == from) {
      _index = to;
    } else if (from < _index && to >= _index) {
      _index--;
    } else if (from > _index && to <= _index) {
      _index++;
    }
    if (_engineHasQueue) await _eng.move(from, to);
    notifyListeners();
    _saveSoon();
  }

  Future<void> stop() async {
    _position = position;
    playing = false;
    playWhenReady = false;
    buffering = false;
    notifyListeners();
    await _holdScreen();
    if (_engineHasQueue) {
      _engineHasQueue = false;
      await _eng.stop();
    }
    _saveSoon();
  }

  Future<void> stopBecauseAppLeft() async {
    if (await (carKeepsMusic?.call() ?? Future.value(false))) {
      debugPrint('Music: the app left, a car keeps V-Musik playing');
      return;
    }
    if (!playing && !playWhenReady) return;
    debugPrint('Music: the app left the screen, music stops');
    await stop();
  }

  Future<void> holdScreen() => _holdScreen();

  Future<void> _holdScreen() async {
    final on = playing || playWhenReady;
    if (_screenOn == on) return;
    _screenOn = on;
    final set = screenAwake;
    if (set == null) return;
    try {
      await set(on);
    } catch (e) {
      debugPrint('Music: screen saver lock failed ($e)');
    }
  }

  Future<void> pauseForVideo() async {
    if (!playWhenReady) return;
    await pause();
    yieldedToVideo = true;
    notifyListeners();
  }

  bool yieldedToVideo = false;

  Timer? _sleep;

  DateTime? sleepAt;

  bool sleepAfterSong = false;

  Future<void> setSleep(Duration? after) async {
    _sleep?.cancel();
    _sleep = null;
    sleepAt = null;
    if (sleepAfterSong) {
      sleepAfterSong = false;
      if (_engineHasQueue) await _eng.setPauseAtEnd(false);
    }
    if (after != null) {
      sleepAt = _now().add(after);
      _sleep = Timer(after, () {
        sleepAt = null;
        _sleep = null;
        unawaited(pause());
      });
    }
    notifyListeners();
  }

  Future<void> setSleepAfterSong() async {
    await setSleep(null);
    sleepAfterSong = true;
    notifyListeners();
    if (_engineHasQueue) await _eng.setPauseAtEnd(true);
  }

  bool autoplay = true;

  bool levelling = true;

  bool mergeBars = false;

  void setMergeBars(bool on) {
    if (mergeBars == on) return;
    mergeBars = on;
    notifyListeners();
    _saveSettings();
  }

  Future<void> setLevelling(bool on) async {
    levelling = on;
    notifyListeners();
    _saveSettings();
    if (_engineHasQueue) await _eng.setLevelling(on);
  }

  void setAutoplay(bool on) {
    autoplay = on;
    notifyListeners();
    _saveSettings();
    if (on) unawaited(_maybeExtend());
  }

  void _saveSettings() {
    unawaited(_storage()?.setMusicSettings(jsonEncode({
      'autoplay': autoplay,
      'levelling': levelling,
      if (mergeBars) 'mergeBars': true,
    })));
  }

  final _failures = <String, int>{};

  String? _counted;

  void _onEvent(MusicEngineEvent e) {
    switch (e.kind) {
      case 'open':
        openNowPlaying?.call();
        return;
      case 'stopped':
        _engineHasQueue = false;
        playing = false;
        playWhenReady = false;
        buffering = false;
        notifyListeners();
        unawaited(_holdScreen());
        return;
      case 'ready':
        return;
    }

    var at = -1;
    final id = e.id;
    if (id != null) {
      at = e.index >= 0 &&
              e.index < _queue.length &&
              _queue[e.index].videoId == id
          ? e.index
          : _queue.indexWhere((t) => t.videoId == id);
    }
    final songChanged = at >= 0 && (at != _index || e.kind == 'song');
    if (at >= 0) _index = at;
    final wasPlaying = playing;
    playing = e.playing;
    buffering = e.buffering && e.playWhenReady;
    playWhenReady = e.playWhenReady && !e.ended;
    _position = e.position;
    _positionAt = _now();
    duration = e.duration ?? current?.duration;
    if (songChanged) {
      _counted = null;
      unawaited(_maybeExtend());
      _saveSoon();
    }
    if (sleepAfterSong && !e.playWhenReady && e.kind != 'tick') {

      sleepAfterSong = false;
      unawaited(_eng.setPauseAtEnd(false));
    }
    if (e.kind == 'error') {
      unawaited(_failed(e));
    } else if (playing) {
      _failures.remove(current?.videoId);
      _skippedInRow = 0;
    }
    _countPlay();
    tick.value++;
    if (songChanged || wasPlaying != playing || e.kind != 'tick' || e.ended) {
      notifyListeners();
    }
    unawaited(_holdScreen());

    if (e.kind == 'tick' && _now().difference(_savedAt).inSeconds >= 30) {
      unawaited(saveNow());
    }
  }

  void _countPlay() {
    final song = current;
    if (song == null || !playing || _counted == song.videoId) return;
    final d = duration;
    final enough = _position >= const Duration(seconds: 30) ||
        (d != null && d > Duration.zero && _position * 2 >= d);
    if (!enough) return;
    _counted = song.videoId;
    unawaited(_library()?.notePlay(song));
    onPlayCounted?.call(song);
  }

  static void Function(MusicTrack song)? onPlayCounted;

  Future<void> _failed(MusicEngineEvent e) async {
    final song = current;
    if (song == null) return;
    debugPrint('Music: ${song.videoId} failed: ${e.error}');
    if (!kAppStoreBinary &&
        MusicPlayer.supported &&
        YouTubeStreams.instance.botCheck) {
      await pause();
      notice?.call(tr(
          "The music service is refusing this network: it asks to confirm you're not a bot. Try another network, like your phone's hotspot or a VPN. Already on a VPN? Try another server."));
      return;
    }
    final tries = _failures[song.videoId] ?? 0;
    _failures[song.videoId] = tries + 1;
    if (tries == 0) {

      forgetMusicAudio(song.videoId);
      await _eng.retry();
      return;
    }

    _skippedInRow++;
    if (_skippedInRow >= maxSkipsInRow) {
      _skippedInRow = 0;
      await pause();
      notice?.call(tr(
          "3 songs in a row couldn't play, so the music is paused. Check the connection, then press Play."));
      return;
    }
    notice?.call(tr("Couldn't play {title}.", {'title': song.title}));
    if (_index + 1 < _queue.length) {
      await skipTo(_index + 1);
    } else {
      await pause();
    }
  }

  @visibleForTesting
  static const maxSkipsInRow = 3;

  int _skippedInRow = 0;

  DateTime _savedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _saveTimer;

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), saveNow);
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    _savedAt = _now();
    final storage = _storage();
    if (storage == null) return;
    if (_queue.isEmpty) {

      if (!_restored) return;
      return storage.setMusicQueue(null);
    }
    final start = math.max(0, _index - 50);
    final end = math.min(_queue.length, start + 200);
    await storage.setMusicQueue(jsonEncode({
      'songs': [for (final t in _queue.sublist(start, end)) t.toJson()],
      'index': _index - start,
      'positionMs': position.inMilliseconds,
      if (from != null) 'from': from,
      'repeat': repeat.name,
      if (_radioToken != null) 'radio': _radioToken,
      if (_radioPlaylist != null) 'radioPlaylist': _radioPlaylist,
    }));
  }

  bool _restored = false;

  void restore() {
    if (_restored) return;
    _restored = true;
    final storage = _storage();
    if (storage == null) return;

    autoplay = true;
    levelling = true;
    mergeBars = false;
    try {
      final settings = storage.getMusicSettings();
      if (settings != null) {
        final json = jsonDecode(settings);
        if (json is Map) {
          autoplay = json['autoplay'] != false;
          levelling = json['levelling'] != false;
          mergeBars = json['mergeBars'] == true;
        }
      }
    } catch (_) {}
    if (active) return;
    try {
      final raw = storage.getMusicQueue();
      if (raw == null) return;
      final json = jsonDecode(raw);
      if (json is! Map) return;
      final songs = [
        for (final t in (json['songs'] as List?) ?? const [])
          if (MusicTrack.fromJson(t) case final song?) song
      ];
      if (songs.isEmpty) return;
      _queue = songs;
      _index =
          ((json['index'] as num?)?.toInt() ?? 0).clamp(0, songs.length - 1);
      _position =
          Duration(milliseconds: (json['positionMs'] as num?)?.toInt() ?? 0);
      _positionAt = _now();
      duration = current?.duration;
      from = json['from'] as String?;
      repeat = MusicRepeat.values
              .where((r) => r.name == json['repeat'])
              .firstOrNull ??
          MusicRepeat.off;
      _radioToken = json['radio'] as String?;
      _radioPlaylist = json['radioPlaylist'] as String?;
      _engineHasQueue = false;
      notifyListeners();
    } catch (_) {}
  }

  Future<bool> adoptNative() async {
    final engine = _eng;
    if (engine is! MusicNativeQueue) return false;
    final native = await (engine as MusicNativeQueue).nativeQueue();
    if (native == null || native.songs.isEmpty) return false;
    restore();
    final saved = {for (final t in _queue) t.videoId: t};
    final playingId = native.songs[native.index].videoId;
    if (!saved.containsKey(playingId)) {

      _radioToken = null;
      _radioPlaylist = null;
      from = null;
    }
    _queue = [for (final s in native.songs) saved[s.videoId] ?? s];
    _index = native.index;
    shuffle = false;
    _unshuffled = null;
    _failures.clear();
    _skippedInRow = 0;
    _counted = null;
    playing = native.playing;
    playWhenReady = native.playWhenReady;
    buffering = native.buffering;
    unawaited(_holdScreen());
    _position = native.position;
    _positionAt = _now();
    duration = native.duration ?? current?.duration;
    repeat = native.repeat;
    _engineHasQueue = true;
    debugPrint('Music: took over the playing queue (${_queue.length} songs, '
        'at ${_index + 1}, ${playing ? 'playing' : 'paused'})');
    notifyListeners();
    unawaited(_maybeExtend());
    return true;
  }

  Future<void> switchViewer() async {
    await stop();
    _saveTimer?.cancel();
    _saveTimer = null;
    _queue = [];
    _index = -1;
    from = null;
    _restored = false;
    notifyListeners();
  }

  @visibleForTesting
  bool get debugSavePending => _saveTimer?.isActive ?? false;

  @visibleForTesting
  static void debugResetScreen() {
    screenAwake = _screenAwake;
    carKeepsMusic = null;
  }

  @visibleForTesting
  void debugReset() {
    _saveTimer?.cancel();
    _saveTimer = null;
    unawaited(_events?.cancel());
    _events = null;
    _engine = null;
    _queue = [];
    _index = -1;
    _engineHasQueue = false;
    final screenWasOn = _screenOn;
    _screenOn = false;
    playing = playWhenReady = buffering = false;
    _restored = false;
    if (screenWasOn) {
      final set = screenAwake;
      if (set != null) unawaited(set(false).catchError((Object _) {}));
    }
  }
}
