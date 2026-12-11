// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../utils/title_search.dart';
import 'music_models.dart';

class MusicSearchFilter {
  MusicSearchFilter(String query) : _words = _queryWords(query);

  final List<String> _words;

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

    return telling.isEmpty ? words : telling;
  }

  static List<String> _split(String text) => [
        for (final w in TitleSearch.fold(text).split(' '))
          if (w.isNotEmpty) w
      ];

  int get _needed => _words.length <= 2 ? 1 : (_words.length + 1) ~/ 2;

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

  List<MusicTrack> videos(List<MusicTrack> videos) => [
        for (final v in videos)
          if (related(v)) v
      ];

  List<Object> items(List<Object> items) => [
        for (final i in items)
          if (i is! MusicTrack || !i.isVideo || related(i)) i
      ];
}

class MusicKids {
  MusicKids._();

  static bool _keep(Object item) => item is! MusicTrack || !item.isVideo;

  static List<T> items<T extends Object>(List<T> items) => items.every(_keep)
      ? items
      : [
          for (final i in items)
            if (_keep(i)) i
        ];

  static List<MusicShelf> shelves(List<MusicShelf> shelves) => [
        for (final s in shelves)
          if (items(s.items) case final kept when kept.isNotEmpty)
            identical(kept, s.items) ? s : MusicShelf(s.title, kept)
      ];

  static bool isVideosChip(String params) => params.startsWith('EgWKAQIQAW');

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
