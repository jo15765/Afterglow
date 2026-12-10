// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../utils/app_store.dart';
import 'music_models.dart';

/// V-Musik's models as JSON between a V-Musik server (the box,
/// lib/services/music_server/) and the app asking it ([ServerMusicCatalog]):
/// the same pages, shelves and songs on both sides. Short keys, as
/// [MusicTrack.toJson] has; unknown or broken entries are left out, never
/// thrown.
class MusicWire {
  MusicWire._();

  static Map<String, Object?> track(MusicTrack t) => {
        'v': t.videoId,
        't': t.title,
        if (_people(t.artists) case final a when a.isNotEmpty)
          'a': [for (final x in a) x.toJson()],
        if (t.album != null) 'al': t.album,
        if (t.albumId != null) 'ai': t.albumId,
        if (t.duration != null) 'd': t.duration!.inSeconds,
        if (t.thumbnail != null) 'th': t.thumbnail,
        if (t.isVideo) 'iv': true,
        if (t.musicVideoId != null) 'mv': t.musicVideoId,
      };

  static MusicTrack? trackFrom(Object? json) {
    if (json is! Map) return null;
    final id = json['v'];
    if (id is! String || id.isEmpty) return null;
    final seconds = json['d'];
    final video = json['mv'];
    return MusicTrack(
      videoId: id,
      title: _text(json['t']) ?? '',
      artists: _artists(json['a']),
      album: _text(json['al']),
      albumId: _text(json['ai']),
      duration: seconds is int ? Duration(seconds: seconds) : null,
      thumbnail: _text(json['th']),
      isVideo: json['iv'] == true,
      musicVideoId: video is String && video.isNotEmpty ? video : null,
    );
  }

  static List<MusicTrack> tracksFrom(Object? json) => [
        for (final t in json is List ? json : const [])
          if (trackFrom(t) case final track?) track,
      ];

  static List<Map<String, Object?>> tracks(Iterable<MusicTrack> list) =>
      [for (final t in list) track(t)];

  static Map<String, Object?> collection(MusicCollection c) => {
        'i': c.id,
        'k': c.kind.name,
        't': c.title,
        if (neutral(c.subtitle) case final s?) 's': s,
        if (c.thumbnail != null) 'th': c.thumbnail,
        if (c.params != null) 'p': c.params,
      };

  static MusicCollection? collectionFrom(Object? json) {
    if (json is! Map) return null;
    final id = json['i'];
    final kind = _kind(json['k']);
    if (id is! String || id.isEmpty || kind == null) return null;
    return MusicCollection(
      id: id,
      kind: kind,
      title: _text(json['t']) ?? '',
      subtitle: _text(json['s']),
      thumbnail: _text(json['th']),
      params: _text(json['p']),
    );
  }

  static List<MusicCollection> collectionsFrom(Object? json) => [
        for (final c in json is List ? json : const [])
          if (collectionFrom(c) case final card?) card,
      ];

  /// A shelf's, a suggestion's or a library's entry: a song or a card.
  static Map<String, Object?>? item(Object item) => switch (item) {
        MusicTrack t => {'_': 't', ...track(t)},
        MusicCollection c => {'_': 'c', ...collection(c)},
        _ => null,
      };

  static Object? itemFrom(Object? json) {
    if (json is! Map) return null;
    return switch (json['_']) {
      't' => trackFrom(json),
      'c' => collectionFrom(json),
      _ => null,
    };
  }

  static List<Map<String, Object?>> items(Iterable<Object> list) => [
        for (final i in list)
          if (item(i) case final entry?) entry,
      ];

  static List<Object> itemsFrom(Object? json) => [
        for (final i in json is List ? json : const [])
          if (itemFrom(i) case final entry?) entry,
      ];

  static Map<String, Object?> shelf(MusicShelf s) =>
      {'t': s.title, 'items': items(s.items)};

  static MusicShelf? shelfFrom(Object? json) {
    if (json is! Map) return null;
    return MusicShelf(_text(json['t']) ?? '', itemsFrom(json['items']));
  }

  static List<Map<String, Object?>> shelves(Iterable<MusicShelf> list) =>
      [for (final s in list) shelf(s)];

  static List<MusicShelf> shelvesFrom(Object? json) => [
        for (final s in json is List ? json : const [])
          if (shelfFrom(s) case final shelf?) shelf,
      ];

  static Map<String, Object?> watch(MusicWatch w) => {
        'pl': w.playlistId,
        if (w.videoId != null) 'v': w.videoId,
        if (w.params != null) 'p': w.params,
      };

  static MusicWatch? watchFrom(Object? json) {
    if (json is! Map) return null;
    final playlist = json['pl'];
    if (playlist is! String || playlist.isEmpty) return null;
    return MusicWatch(playlist,
        videoId: _text(json['v']), params: _text(json['p']));
  }

  static Map<String, Object?> page(MusicPage p) => {
        'i': p.id,
        't': p.title,
        if (p.kind != null) 'k': p.kind!.name,
        if (neutral(p.subtitle) case final s?) 's': s,
        if (_people(p.artists) case final a when a.isNotEmpty)
          'a': [for (final x in a) x.toJson()],
        if (neutral(p.details) case final d?) 'de': d,
        if (p.description != null) 'ds': p.description,
        if (p.thumbnail != null) 'th': p.thumbnail,
        if (p.tracks.isNotEmpty) 'tr': tracks(p.tracks),
        if (p.shelves.isNotEmpty) 'sh': shelves(p.shelves),
        if (p.continuation != null) 'c': p.continuation,
        if (p.radio != null) 'r': watch(p.radio!),
        if (p.allSongs != null) 'as': collection(p.allSongs!),
        if (p.banner != null) 'b': p.banner,
        if (p.subscribers != null) 'su': p.subscribers,
        if (p.audience != null) 'au': p.audience,
      };

  static MusicPage? pageFrom(Object? json) {
    if (json is! Map) return null;
    final id = json['i'];
    if (id is! String) return null;
    return MusicPage(
      id: id,
      title: _text(json['t']) ?? '',
      kind: _kind(json['k']),
      subtitle: _text(json['s']),
      artists: _artists(json['a']),
      details: _text(json['de']),
      description: _text(json['ds']),
      thumbnail: _text(json['th']),
      tracks: tracksFrom(json['tr']),
      shelves: shelvesFrom(json['sh']),
      continuation: _text(json['c']),
      radio: watchFrom(json['r']),
      allSongs: collectionFrom(json['as']),
      banner: _text(json['b']),
      subscribers: _text(json['su']),
      audience: _text(json['au']),
    );
  }

  static Map<String, Object?> search(MusicSearchResults r) => {
        if (r.top != null)
          if (item(r.top!) case final top?) 'top': top,
        if (r.topTracks.isNotEmpty) 'tt': tracks(r.topTracks),
        if (r.songs.isNotEmpty) 'so': tracks(r.songs),
        if (r.albums.isNotEmpty)
          'al': [for (final c in r.albums) collection(c)],
        if (r.artists.isNotEmpty)
          'ar': [for (final c in r.artists) collection(c)],
        if (r.playlists.isNotEmpty)
          'pl': [for (final c in r.playlists) collection(c)],
        if (r.videos.isNotEmpty) 'vi': tracks(r.videos),
        if (r.filters.isNotEmpty)
          'f': [
            for (final f in r.filters) {'l': f.label, 'p': f.params}
          ],
      };

  static MusicSearchResults searchFrom(Object? json) {
    if (json is! Map) return const MusicSearchResults();
    return MusicSearchResults(
      top: itemFrom(json['top']),
      topTracks: tracksFrom(json['tt']),
      songs: tracksFrom(json['so']),
      albums: collectionsFrom(json['al']),
      artists: collectionsFrom(json['ar']),
      playlists: collectionsFrom(json['pl']),
      videos: tracksFrom(json['vi']),
      filters: [
        for (final f in (json['f'] is List ? json['f'] as List : const []))
          if (f is Map && f['l'] is String && f['p'] is String)
            (label: f['l'] as String, params: f['p'] as String),
      ],
    );
  }

  static Map<String, Object?> radio(MusicRadio r) => {
        'tr': tracks(r.tracks),
        if (r.continuation != null) 'c': r.continuation,
        if (r.playlistId != null) 'pl': r.playlistId,
        if (r.paired) 'pa': true,
      };

  static MusicRadio radioFrom(Object? json) {
    if (json is! Map) return const MusicRadio([]);
    return MusicRadio(
      tracksFrom(json['tr']),
      continuation: _text(json['c']),
      playlistId: _text(json['pl']),
      paired: json['pa'] == true,
    );
  }

  static String? _text(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  /// A line of "·" / "•" parts without the music service's own name
  /// ("Playlist • YouTube Music • 50 songs" -> "Playlist • 50 songs"):
  /// Apple's V-Musik never names where the music comes from (owner,
  /// 2026-12-06: "We never mention YouTube"). Null when nothing is left.
  /// The box does it before sending (App Store builds never send).
  static String? neutral(String? line) {
    if (kAppStoreBinary) return line;
    if (line == null || line.isEmpty) return null;
    final parts = line.split(_dot);
    final kept = [
      for (final p in parts)
        if (!_isService(p.trim())) p.trim(),
    ]..removeWhere((p) => p.isEmpty);
    if (kept.length == parts.length) return line;
    if (kept.isEmpty) return null;
    final joint = line.contains(' • ') ? ' • ' : ' · ';
    return kept.join(joint);
  }

  static final _dot = RegExp(r'\s*[•·]\s*');

  static bool _isService(String part) {
    final p = part.toLowerCase();
    return p == 'youtube music' ||
        p == 'youtube' ||
        p == 'youtube music premium';
  }

  /// Artist entries without one named after the service.
  static List<MusicArtistRef> _people(List<MusicArtistRef> list) {
    if (kAppStoreBinary) return list;
    return list.any((a) => _isService(a.name.trim()))
        ? [
            for (final a in list)
              if (!_isService(a.name.trim())) a
          ]
        : list;
  }

  static List<MusicArtistRef> _artists(Object? json) => [
        for (final a in json is List ? json : const [])
          if (a is Map) MusicArtistRef.fromJson(a),
      ];

  static MusicCollectionKind? _kind(Object? name) {
    for (final k in MusicCollectionKind.values) {
      if (k.name == name) return k;
    }
    return null;
  }
}
