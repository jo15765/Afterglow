// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import '../../utils/title_search.dart';
import 'music_lyrics.dart' show cleanSongTitle;
import 'spotify_import.dart';

/// What Spotify's own data download holds for V-Musik (owner, 2026-12-05:
/// "Build option 1"): Spotify > Account > Privacy > Download your data >
/// Account data, a ZIP Spotify emails. Read on the device: nothing goes to a
/// server, no Spotify sign-in.
///
/// Files read (names as Spotify writes them, any folder inside the ZIP):
/// `YourLibrary.json` (Liked Songs = `tracks`, saved `albums`, followed
/// `artists`), `Playlist1.json`, `Playlist2.json`... (every playlist made or
/// saved, with its songs), and the listening history
/// (`StreamingHistory_music_0.json`... in Account data,
/// `Streaming_History_Audio_*.json` in Extended streaming history).
@immutable
class SpotifyExport {
  const SpotifyExport({
    this.liked = const [],
    this.playlists = const [],
    this.albums = const [],
    this.artists = const [],
    this.played = const [],
  });

  /// Liked Songs, in the file's order.
  final List<SpotifySong> liked;
  final List<({String name, List<SpotifySong> songs})> playlists;

  /// Saved albums: title and artist.
  final List<({String title, String artist})> albums;

  /// Followed artists' names.
  final List<String> artists;

  /// The songs played most lately (listening history), with when: for
  /// V-Musik's Quick picks. Most played first.
  final List<({SpotifySong song, List<DateTime> at})> played;

  bool get isEmpty =>
      liked.isEmpty &&
      playlists.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      played.isEmpty;

  int get playlistSongs => playlists.fold(0, (n, p) => n + p.songs.length);

  /// A song's key: the same song in several lists is looked up once.
  static String keyOf(SpotifySong s) =>
      '${TitleSearch.fold(cleanSongTitle(s.title))}|'
      '${s.artists.isEmpty ? '' : TitleSearch.fold(s.artists.first)}';
}

/// Spotify's data download as a ZIP (the file its email links to), else
/// null when it isn't a ZIP.
SpotifyExport? readSpotifyZip(List<int> bytes) {
  // "PK": a ZIP (the decoder reads anything else as an empty archive).
  if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) return null;
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    return null;
  }
  final files = <String, List<int>>{};
  for (final entry in archive) {
    if (!entry.isFile) continue;
    final name = entry.name.split('/').last;
    if (!name.toLowerCase().endsWith('.json')) continue;
    files[name] = entry.content;
  }
  return readSpotifyFiles(files);
}

/// The JSON files of Spotify's data download (name -> bytes), any of them;
/// files it doesn't know are skipped.
SpotifyExport readSpotifyFiles(Map<String, List<int>> files, {DateTime? now}) {
  final liked = <SpotifySong>[];
  final playlists = <({String name, List<SpotifySong> songs})>[];
  final albums = <({String title, String artist})>[];
  final artists = <String>[];
  final plays = <({SpotifySong song, DateTime at, int ms})>[];

  Object? json(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }

  String text(Object? v) => v is String ? v.trim() : '';

  final names = files.keys.toList()..sort(_naturalOrder);
  for (final name in names) {
    final lower = name.toLowerCase();
    final data = json(files[name]!);
    if (data == null) continue;
    if (lower == 'yourlibrary.json' && data is Map) {
      for (final t in (data['tracks'] as List?) ?? const []) {
        if (t is! Map) continue;
        final title = text(t['track']);
        if (title.isEmpty) continue;
        liked.add(
            (title: title, artists: _artists(text(t['artist'])), length: null));
      }
      for (final a in (data['albums'] as List?) ?? const []) {
        if (a is! Map) continue;
        final title = text(a['album']);
        if (title.isNotEmpty) {
          albums.add((title: title, artist: text(a['artist'])));
        }
      }
      for (final a in (data['artists'] as List?) ?? const []) {
        final n = a is Map ? text(a['name']) : text(a);
        if (n.isNotEmpty) artists.add(n);
      }
    } else if (lower.startsWith('playlist') && data is Map) {
      for (final p in (data['playlists'] as List?) ?? const []) {
        if (p is! Map) continue;
        final songs = <SpotifySong>[];
        for (final item in (p['items'] as List?) ?? const []) {
          if (item is! Map) continue;
          final t = item['track'];
          if (t is! Map) continue; // podcast episodes, local files
          final title = text(t['trackName']);
          if (title.isEmpty) continue;
          songs.add((
            title: title,
            artists: _artists(text(t['artistName'])),
            length: null
          ));
        }
        final listName = text(p['name']);
        if (songs.isNotEmpty) {
          playlists.add(
              (name: listName.isEmpty ? 'Spotify' : listName, songs: songs));
        }
      }
    } else if ((lower.startsWith('streaminghistory') ||
            lower.startsWith('streaming_history_audio')) &&
        data is List) {
      for (final e in data) {
        if (e is! Map) continue;
        // Account data: endTime / artistName / trackName / msPlayed.
        // Extended history: ts / master_metadata_* / ms_played.
        final title = text(e['trackName'] ?? e['master_metadata_track_name']);
        final artist =
            text(e['artistName'] ?? e['master_metadata_album_artist_name']);
        final ms = e['msPlayed'] ?? e['ms_played'];
        final when = _time(text(e['endTime'] ?? e['ts']));
        if (title.isEmpty || artist.isEmpty || ms is! num || when == null) {
          continue;
        }
        plays.add((
          song: (title: title, artists: [artist], length: null),
          at: when,
          ms: ms.toInt()
        ));
      }
    }
  }
  return SpotifyExport(
    liked: liked,
    playlists: playlists,
    albums: albums,
    artists: artists,
    played: topPlayed(plays, now: now),
  );
}

/// Songs played 30 s or more in the 90 days before the newest play, most
/// played first ([limit] of them), each with its latest play times (10 at
/// most): V-Musik's Quick picks weigh plays by how recent they are.
@visibleForTesting
List<({SpotifySong song, List<DateTime> at})> topPlayed(
    List<({SpotifySong song, DateTime at, int ms})> plays,
    {int limit = 40,
    DateTime? now}) {
  if (plays.isEmpty) return const [];
  final newest = plays.map((p) => p.at).reduce((a, b) => a.isAfter(b) ? a : b);
  final from = newest.subtract(const Duration(days: 90));
  final byKey = <String, ({SpotifySong song, List<DateTime> at})>{};
  for (final p in plays) {
    if (p.ms < 30000 || p.at.isBefore(from)) continue;
    if (now != null && p.at.isAfter(now)) continue;
    final key = SpotifyExport.keyOf(p.song);
    (byKey[key] ??= (song: p.song, at: <DateTime>[])).at.add(p.at);
  }
  final ranked = byKey.values.toList()
    ..sort((a, b) => b.at.length.compareTo(a.at.length));
  return [
    for (final e in ranked.take(limit))
      (
        song: e.song,
        at: (e.at..sort((a, b) => b.compareTo(a))).take(10).toList()
      )
  ];
}

/// "Artist A, Artist B" is how some lists name several artists.
List<String> _artists(String text) => [
      for (final a in text.split(RegExp(r',\s+')))
        if (a.trim().isNotEmpty) a.trim()
    ];

/// "2024-05-01 12:34" (Account data, UTC) or "2023-05-01T12:34:56Z".
DateTime? _time(String text) {
  if (text.isEmpty) return null;
  final iso = text.contains('T') ? text : '${text.replaceFirst(' ', 'T')}Z';
  return DateTime.tryParse(iso)?.toUtc();
}

/// Playlist2 after Playlist1, Playlist10 after Playlist9.
int _naturalOrder(String a, String b) {
  final na = RegExp(r'(\d+)').firstMatch(a);
  final nb = RegExp(r'(\d+)').firstMatch(b);
  final pa = na == null ? a : a.substring(0, na.start);
  final pb = nb == null ? b : b.substring(0, nb.start);
  if (pa == pb && na != null && nb != null) {
    return int.parse(na.group(1)!).compareTo(int.parse(nb.group(1)!));
  }
  return a.compareTo(b);
}
