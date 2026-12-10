// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../utils/title_search.dart';
import 'music_models.dart';

/// Which of a search's videos to show (owner, 2026-12-05, a screenshot of
/// "old number sev": racy music videos by artists that had nothing to do
/// with the words typed). For a half-typed or vague search YouTube Music
/// pads its Videos section with popular music videos; Restricted Mode does
/// not drop those (they aren't age-restricted: checked against YouTube
/// Music the same day). A video stays when its title or artists share the
/// words typed: at least half of them (one for one or two words), each
/// word matching the start of a word ("sev" = "seven", the last word may
/// still be in the typing). Live versions and covers of the song stay.
class MusicSearchFilter {
  MusicSearchFilter(String query) : _words = _queryWords(query);

  final List<String> _words;

  /// Words that say nothing alone: "the" matched every "The ..." video.
  static const _common = {
    'a',
    'an',
    'and',
    'by',
    'da',
    'de',
    'del',
    'der',
    'des',
    'di',
    'die',
    'do',
    'du',
    'e',
    'el',
    'en',
    'et',
    'feat',
    'for',
    'ft',
    'i',
    'il',
    'in',
    'la',
    'le',
    'les',
    'lo',
    'los',
    'of',
    'on',
    'or',
    'the',
    'to',
    'un',
    'una',
    'und',
    'y',
  };

  static List<String> _queryWords(String query) {
    final words = _split(query);
    final telling = [
      for (final w in words)
        if (!_common.contains(w)) w
    ];
    // A search made only of such words ("the who" leaves "who"; "the"
    // alone): keep them.
    return telling.isEmpty ? words : telling;
  }

  static List<String> _split(String text) => [
        for (final w in TitleSearch.fold(text).split(' '))
          if (w.isNotEmpty) w
      ];

  /// Words that must match: one for one or two words, else half.
  int get _needed => _words.length <= 2 ? 1 : (_words.length + 1) ~/ 2;

  /// Whether [track] goes with the words typed.
  bool related(MusicTrack track) {
    if (_words.isEmpty) return true;
    final own = {
      ..._split(track.title),
      ..._split(track.artistLine),
      if (track.album case final album?) ..._split(album),
    };
    var hits = 0;
    for (final w in _words) {
      if (own.any((o) => o.startsWith(w)) && ++hits >= _needed) return true;
    }
    return false;
  }

  /// [videos] that go with the words typed, in YouTube Music's order.
  List<MusicTrack> videos(List<MusicTrack> videos) => [
        for (final v in videos)
          if (related(v)) v
      ];

  /// A suggestion's quick results: songs, albums, artists as they come; a
  /// video only when it goes with the words typed.
  List<Object> items(List<Object> items) => [
        for (final i in items)
          if (i is! MusicTrack || !i.isVideo || related(i)) i
      ];
}

/// Kids profiles ([YtmClient.kidsProfile]): no music video anywhere in
/// V-Musik (owner, 2026-12-05: "no Videos row at all", plus YouTube's
/// Restricted Mode). Songs, albums, artists and playlists stay.
class MusicKids {
  MusicKids._();

  static bool _keep(Object item) => item is! MusicTrack || !item.isVideo;

  static List<T> items<T extends Object>(List<T> items) => items.every(_keep)
      ? items
      : [
          for (final i in items)
            if (_keep(i)) i
        ];

  /// Shelves without their videos; a shelf left empty goes.
  static List<MusicShelf> shelves(List<MusicShelf> shelves) => [
        for (final s in shelves)
          if (items(s.items) case final kept when kept.isNotEmpty)
            identical(kept, s.items) ? s : MusicShelf(s.title, kept)
      ];

  /// YouTube Music's Videos filter chip (its search params: "EgWKAQIQAW..."
  /// = videos, "EgWKAQIIAW..." = songs, the same in every language).
  static bool isVideosChip(String params) => params.startsWith('EgWKAQIQAW');

  /// A search without its videos: no Videos row, no Videos chip, no video
  /// as the top result.
  static MusicSearchResults search(MusicSearchResults r) {
    final top = r.top;
    return MusicSearchResults(
      top: top is MusicTrack && top.isVideo ? null : top,
      topTracks: items(r.topTracks),
      songs: items(r.songs),
      albums: r.albums,
      artists: r.artists,
      playlists: r.playlists,
      filters: [
        for (final f in r.filters)
          if (!isVideosChip(f.params)) f
      ],
    );
  }

  /// A page (artist, album, playlist, mood) without its video shelves.
  static MusicPage page(MusicPage p) => MusicPage(
        id: p.id,
        title: p.title,
        kind: p.kind,
        subtitle: p.subtitle,
        artists: p.artists,
        details: p.details,
        description: p.description,
        thumbnail: p.thumbnail,
        tracks: p.tracks,
        shelves: shelves(p.shelves),
        continuation: p.continuation,
        radio: p.radio,
        allSongs: p.allSongs,
        banner: p.banner,
        subscribers: p.subscribers,
        audience: p.audience,
      );
}
