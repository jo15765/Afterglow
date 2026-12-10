// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'music_models.dart';
import 'music_player.dart';

/// iPhone, iPad and Apple TV: V-Musik's song on the lock screen, Control
/// Center, AirPods, a car's buttons and Apple TV's Now Playing, with play /
/// pause, next, previous and the position bar sent back to [MusicPlayer]
/// (owner, 2026-12-06: V-Musik from the box "in their car or at the gym").
/// Swift side: `VesperNowPlaying` in ios/ and tvos/ Runner/AppDelegate.swift
/// (`vespertv/now_playing`, MPNowPlayingInfoCenter + MPRemoteCommandCenter).
/// Android has its own (MusicService.kt's media session).
///
/// Sent when the song, playing / paused or the length change, and when the
/// position moved away from where the lock screen counts it (a seek, a
/// slow start); in between iOS counts the time itself. One handler for the
/// app's life (NOTES.md §10: never `setMethodCallHandler(null)`).
class AppleNowPlaying {
  AppleNowPlaying._(this._player, this._channel, this._now);

  static AppleNowPlaying? _instance;

  /// Starts following [player] (once; later calls do nothing).
  static void attach(MusicPlayer player,
      {MethodChannel? channel, DateTime Function()? now}) {
    if (_instance != null) return;
    _instance = AppleNowPlaying._(
        player,
        channel ?? const MethodChannel('vespertv/now_playing'),
        now ?? DateTime.now)
      .._start();
  }

  /// Tests: forget the one attached.
  @visibleForTesting
  static void debugReset() => _instance = null;

  final MusicPlayer _player;
  final MethodChannel _channel;
  final DateTime Function() _now;

  String? _sentSong;
  bool? _sentPlaying;
  Duration? _sentDuration;
  Duration _sentPosition = Duration.zero;
  DateTime? _sentAt;

  void _start() {
    _channel.setMethodCallHandler(_onCall);
    _player.addListener(_changed);
    _player.tick.addListener(_changed);
    _changed();
  }

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'command':
        switch (call.arguments) {
          case 'play':
            await _player.play();
          case 'pause':
            await _player.pause();
          case 'toggle':
            await _player.toggle();
          case 'next':
            await _player.next();
          case 'previous':
            await _player.previous();
        }
      case 'seek':
        final seconds = call.arguments;
        if (seconds is num && seconds >= 0) {
          await _player.seek(Duration(milliseconds: (seconds * 1000).round()));
        }
    }
    return null;
  }

  void _changed() {
    final song = _player.yieldedToVideo ? null : _player.current;
    if (song == null) {
      if (_sentSong != null) {
        _sentSong = null;
        _sentPlaying = null;
        _sentAt = null;
        _invoke('clear');
      }
      return;
    }
    final playing = _player.playing;
    final duration = _player.duration ?? song.duration;
    final position = _player.position;
    final at = _sentAt;
    // Where the lock screen thinks the song is now.
    final counted = at == null
        ? _sentPosition
        : _sentPosition +
            (_sentPlaying == true ? _now().difference(at) : Duration.zero);
    if (song.videoId != _sentSong ||
        playing != _sentPlaying ||
        duration != _sentDuration ||
        (position - counted).abs() > const Duration(seconds: 2)) {
      _send(song, playing, duration, position);
    }
  }

  void _send(
      MusicTrack song, bool playing, Duration? duration, Duration position) {
    _sentSong = song.videoId;
    _sentPlaying = playing;
    _sentDuration = duration;
    _sentPosition = position;
    _sentAt = _now();
    _invoke('update', {
      'title': song.title,
      'artist': song.artistLine,
      if (song.album != null) 'album': song.album,
      if (duration != null) 'duration': duration.inMilliseconds / 1000,
      'position': position.inMilliseconds / 1000,
      'playing': playing,
      if (song.thumbnailAt(544) case final art?) 'art': art,
    });
  }

  void _invoke(String method, [Object? arguments]) {
    unawaited(_channel.invokeMethod<void>(method, arguments).catchError((_) {
      // No Swift side (tests, an old build): nothing shows.
    }));
  }
}
