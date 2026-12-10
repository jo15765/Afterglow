// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import '../../l10n/l10n.dart';
import '../music/music_catalog.dart';
import '../music/music_models.dart';
import '../music/music_player.dart';
import '../music/music_search_filter.dart' show MusicKids;
import 'play_on_tv_protocol.dart';

// Play on TV for V-Musik (owner, 2026-12-07: "Adding this to vMusik would
// be nice too, lots easier for people to search on their phone"): what the
// phone sends, and what the TV does with it through its own V-Musik.

/// What the phone sends for the things V-Musik shows.
class PlayOnTvMusicItems {
  PlayOnTvMusicItems._();

  static PlayOnTvItem _item(String name, PlayOnTvMusic music) =>
      PlayOnTvItem(kind: PlayOnTvKind.music, name: name, music: music);

  /// A song: the TV plays it, then its radio.
  static PlayOnTvItem song(MusicTrack song) => _item(
      song.title,
      PlayOnTvMusic(
          type: PlayOnTvMusicType.song,
          tracks: PlayOnTvMusic.fit([song], 0).tracks));

  /// Now playing: the queue from [index] on (send the position with it).
  static PlayOnTvItem queue(List<MusicTrack> queue, int index, String? from) {
    final fitted = PlayOnTvMusic.fit(queue, index);
    return _item(
        fitted.tracks[fitted.index].title,
        PlayOnTvMusic(
            type: PlayOnTvMusicType.queue,
            title: from ?? '',
            tracks: fitted.tracks,
            index: fitted.index));
  }

  /// Liked songs, History or one of the viewer's playlists: the songs
  /// themselves (the TV may not have the list).
  static PlayOnTvItem list(String title, List<MusicTrack> songs) => _item(
      title,
      PlayOnTvMusic(
          type: PlayOnTvMusicType.list,
          title: title,
          tracks: PlayOnTvMusic.fit(songs, 0).tracks));

  /// An album or a YouTube Music playlist: its id, with the songs on screen
  /// for one only the phone's account can open.
  static PlayOnTvItem page(
          {required bool album,
          required String id,
          String? params,
          required String title,
          List<MusicTrack> songs = const []}) =>
      _item(
          title,
          PlayOnTvMusic(
              type:
                  album ? PlayOnTvMusicType.album : PlayOnTvMusicType.playlist,
              title: title,
              id: id,
              params: params,
              tracks: PlayOnTvMusic.fit(songs, 0, budget: 8000).tracks));

  /// An artist's Mix.
  static PlayOnTvItem mix(String id, String name) => _item(
      name, PlayOnTvMusic(type: PlayOnTvMusicType.mix, title: name, id: id));
}

/// What the TV does with it: [play] starts it, or null and [result] says
/// why not.
typedef PlayOnTvMusicPlan = ({
  PlayOnTvResult result,
  Future<void> Function(MusicPlayer player)? play,
});

/// The most songs of a queue a kids profile's TV checks one by one.
const kPlayOnTvKidsChecked = 20;

/// Finds what [music] names through this TV's own V-Musik ([catalog]),
/// before anything on screen moves. [kids] = the TV's profile is a kids
/// profile: only what its own V-Musik would show it plays (no music videos,
/// YouTube's Restricted Mode, [MusicKids]).
Future<PlayOnTvMusicPlan> resolvePlayOnTvMusic(PlayOnTvMusic music,
    {required MusicCatalog catalog,
    required bool kids,
    int? positionMs}) async {
  const missing = (result: PlayOnTvResult.missing, play: null);
  const refused = (result: PlayOnTvResult.refused, play: null);
  const failed = (result: PlayOnTvResult.failed, play: null);
  PlayOnTvMusicPlan playing(Future<void> Function(MusicPlayer player) play) =>
      (result: PlayOnTvResult.playing, play: play);
  final title = music.title.isEmpty ? null : music.title;

  try {
    switch (music.type) {
      case PlayOnTvMusicType.song:
        var song = music.tracks.first;
        if (kids) {
          final own = await _forKids(catalog, song);
          if (own == null) return refused;
          song = own;
        }
        return playing((p) => p.playSong(song));
      case PlayOnTvMusicType.queue:
      case PlayOnTvMusicType.list:
        var songs = music.tracks;
        var start = music.index;
        var position = Duration(milliseconds: math.max(0, positionMs ?? 0));
        if (kids) {
          final wanted = songs[start];
          final window = songs.sublist(
              start, math.min(songs.length, start + kPlayOnTvKidsChecked));
          songs = [];
          // Four lookups at a time: the phone waits for the answer.
          for (var i = 0; i < window.length; i += 4) {
            final found = await Future.wait(
                [for (final t in window.skip(i).take(4)) _forKids(catalog, t)]);
            songs.addAll(found.nonNulls);
          }
          if (songs.isEmpty) return refused;
          start = 0;
          if (songs.first.videoId != wanted.videoId) position = Duration.zero;
        }
        return playing((p) =>
            p.playList(songs, start: start, from: title, position: position));
      case PlayOnTvMusicType.album:
      case PlayOnTvMusicType.playlist:
        List<MusicTrack> songs;
        try {
          songs = (await catalog.page(music.id, params: music.params)).tracks;
        } on MusicUnavailable {
          if (kids || music.tracks.isEmpty) return failed;
          songs = const [];
        }
        if (kids) {
          songs = MusicKids.items(songs);
          if (songs.isEmpty) return refused;
        } else if (songs.isEmpty) {
          songs = music.tracks;
        }
        if (songs.isEmpty) return missing;
        return playing((p) => p.playList(songs, from: title));
      case PlayOnTvMusicType.mix:
        final page = await catalog.page(music.id);
        final name = tr('{name} mix', {'name': title ?? page.title});
        final radio = page.radio;
        if (radio != null && radio.videoId != null) {
          return playing((p) => p.playRadio(radio, from: name));
        }
        final songs = kids ? MusicKids.items(page.tracks) : page.tracks;
        if (songs.isEmpty) return kids ? refused : missing;
        return playing((p) => p.playSong(songs.first, from: name));
    }
  } on MusicUnavailable {
    return failed;
  }
}

/// [song] as this TV's own search shows it to a kids profile (its Songs
/// results, asked in Restricted Mode), or null: a video, or a song it
/// wouldn't show.
Future<MusicTrack?> _forKids(MusicCatalog catalog, MusicTrack song) async {
  if (song.isVideo || song.musicVideoId == song.videoId) return null;
  final found =
      await catalog.searchSongs('${song.title} ${song.artistLine}'.trim());
  return found
      .where((t) => t.videoId == song.videoId && !t.isVideo)
      .firstOrNull;
}
