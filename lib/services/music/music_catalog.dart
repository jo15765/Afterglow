// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import '../../utils/app_store.dart';
import '../youtube_streams.dart';
import 'music_models.dart';
import 'music_player.dart';
import 'music_server_catalog.dart';
import 'ytm_client.dart';

class MusicUnavailable implements Exception {
  const MusicUnavailable(this.why);

  final String why;

  @override
  String toString() => 'MusicUnavailable($why)';
}

abstract class MusicCatalog {

  static MusicCatalog get current {
    if (kAppStoreBinary || !MusicPlayer.supported) {
      return ServerMusicCatalog.active ?? none;
    }
    return debugOverride ?? YtmClient.instance;
  }

  static MusicCatalog? debugOverride;

  static bool get available =>
      MusicPlayer.supported || ServerMusicCatalog.active != null;

  static const MusicCatalog none = _NoMusic();

  bool get signedIn;

  Future<MusicSearchResults> search(String query);

  Future<MusicSearchResults> searchFiltered(String query, String params);

  Future<List<MusicTrack>> searchSongs(String query);

  Future<({List<String> words, List<Object> items})> suggestions(String input);

  Future<List<MusicShelf>> home();

  Future<List<MusicShelf>> charts();

  Future<List<MusicShelf>> newReleases();

  Future<List<MusicCollection>> moods();

  Future<MusicPage> page(String id, {String? params});

  Future<({List<MusicTrack> tracks, String? continuation})> more(
      String continuation,
      {MusicPage? page});

  Future<MusicRadio> radio(String videoId,
      {String? playlistId, String? params});

  Future<MusicRadio> radioMore(String continuation, {String? playlistId});

  Future<({String text, String? source})?> lyrics(String videoId);

  Future<List<Object>> library(String browseId, {int pages = 3});

  Future<void> rate(String videoId, {required bool like});

  Future<String?> createPlaylist(String title, List<String> videoIds,
      {String description = ''});

  Future<void> addToPlaylist(String playlistId, List<String> videoIds);

  Future<void> addToHistory(String videoId);
}

Future<MusicAudioStream?> resolveMusicAudio(String videoId) {
  if (kAppStoreBinary || !MusicPlayer.supported) {
    return ServerMusicCatalog.active?.audio(videoId) ?? Future.value();
  }
  return YouTubeStreams.instance.resolveAudio(videoId);
}

void forgetMusicAudio(String videoId) {
  if (kAppStoreBinary || !MusicPlayer.supported) {
    ServerMusicCatalog.active?.forgetAudio(videoId);
    return;
  }
  YouTubeStreams.instance.forgetAudio(videoId);
}

class _NoMusic implements MusicCatalog {
  const _NoMusic();

  static Never _none() => throw const MusicUnavailable('no music server');

  @override
  bool get signedIn => false;

  @override
  Future<MusicSearchResults> search(String query) async => _none();

  @override
  Future<MusicSearchResults> searchFiltered(
          String query, String params) async =>
      _none();

  @override
  Future<List<MusicTrack>> searchSongs(String query) async => _none();

  @override
  Future<({List<String> words, List<Object> items})> suggestions(
          String input) async =>
      _none();

  @override
  Future<List<MusicShelf>> home() async => _none();

  @override
  Future<List<MusicShelf>> charts() async => _none();

  @override
  Future<List<MusicShelf>> newReleases() async => _none();

  @override
  Future<List<MusicCollection>> moods() async => _none();

  @override
  Future<MusicPage> page(String id, {String? params}) async => _none();

  @override
  Future<({List<MusicTrack> tracks, String? continuation})> more(
          String continuation,
          {MusicPage? page}) async =>
      _none();

  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) async =>
      _none();

  @override
  Future<MusicRadio> radioMore(String continuation,
          {String? playlistId}) async =>
      _none();

  @override
  Future<({String text, String? source})?> lyrics(String videoId) async => null;

  @override
  Future<List<Object>> library(String browseId, {int pages = 3}) async =>
      const [];

  @override
  Future<void> rate(String videoId, {required bool like}) async {}

  @override
  Future<String?> createPlaylist(String title, List<String> videoIds,
          {String description = ''}) async =>
      null;

  @override
  Future<void> addToPlaylist(String playlistId, List<String> videoIds) async {}

  @override
  Future<void> addToHistory(String videoId) async {}
}
