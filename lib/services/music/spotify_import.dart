// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../utils/title_search.dart';
import 'music_lyrics.dart' show cleanSongTitle;
import 'music_models.dart';
import 'music_catalog.dart';

/// A song as Spotify lists it.
typedef SpotifySong = ({String title, List<String> artists, Duration? length});

/// A Spotify playlist or album read from its public page.
@immutable
class SpotifyList {
  const SpotifyList(
      {required this.kind,
      required this.id,
      required this.name,
      required this.songs});

  /// 'playlist' or 'album'.
  final String kind;
  final String id;
  final String name;
  final List<SpotifySong> songs;

  String get link => 'https://open.spotify.com/$kind/$id';
}

/// The import's answer: the playlist made and the songs not found.
typedef SpotifyImport = ({
  String name,
  List<MusicTrack> found,
  List<SpotifySong> missing
});

class SpotifyUnavailable implements Exception {
  const SpotifyUnavailable(this.why);
  final String why;
  @override
  String toString() => 'SpotifyUnavailable($why)';
}

/// "Import from Spotify" (owner: Spotify import only, no Spotify account):
/// a public playlist's / album's songs are read from Spotify's embed page
/// (what a website shows for it; no sign-in, no key) and each is found on
/// YouTube Music, which plays it.
class SpotifyImporter {
  SpotifyImporter({http.Client? client, MusicCatalog? ytm})
      : _client = client ?? http.Client(),
        _given = ytm;

  final http.Client _client;
  final MusicCatalog? _given;
  MusicCatalog get _ytm => _given ?? MusicCatalog.current;

  /// A Spotify link ("open.spotify.com/playlist/...", "spotify:album:...",
  /// with any "intl-xx" or "?si=" around it) as kind + id.
  static ({String kind, String id})? parseLink(String text) {
    final m = RegExp(
            r'(?:open\.spotify\.com/(?:intl-[a-z-]+/)?|spotify:)(playlist|album)[/:]([A-Za-z0-9]{10,40})')
        .firstMatch(text.trim());
    if (m == null) return null;
    return (kind: m.group(1)!, id: m.group(2)!);
  }

  Future<SpotifyList> read(String kind, String id) async {
    final http.Response response;
    try {
      response = await _client
          .get(Uri.https('open.spotify.com', '/embed/$kind/$id'), headers: {
        'user-agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 '
            'Safari/537.36',
        'accept-language': 'en',
      }).timeout(const Duration(seconds: 15));
    } catch (e) {
      throw SpotifyUnavailable('${e.runtimeType}');
    }
    if (response.statusCode == 404) {
      throw const SpotifyUnavailable('not found (private?)');
    }
    if (response.statusCode != 200) {
      throw SpotifyUnavailable('HTTP ${response.statusCode}');
    }
    final list =
        parseSpotifyEmbed(utf8.decode(response.bodyBytes), kind: kind, id: id);
    if (list == null || list.songs.isEmpty) {
      throw const SpotifyUnavailable('no songs on the page');
    }
    return list;
  }

  /// Every song found on YouTube Music (4 lookups at a time); [progress]
  /// gets (done, total).
  Future<SpotifyImport> match(SpotifyList list,
      {void Function(int done, int total)? progress}) async {
    final found = List<MusicTrack?>.filled(list.songs.length, null);
    var next = 0, done = 0;
    Future<void> worker() async {
      while (next < list.songs.length) {
        final i = next++;
        final song = list.songs[i];
        try {
          final query =
              '${cleanSongTitle(song.title)} ${song.artists.take(2).join(' ')}';
          final results = await _ytm.searchSongs(query);
          found[i] = bestMatch(song, results);
        } on MusicUnavailable {
          // Left out; counted as missing.
        }
        done++;
        progress?.call(done, list.songs.length);
      }
    }

    await Future.wait([for (var w = 0; w < 4; w++) worker()]);
    final seen = <String>{};
    return (
      name: list.name,
      found: [
        for (final t in found)
          if (t != null && seen.add(t.videoId)) t
      ],
      missing: [
        for (final (i, s) in list.songs.indexed)
          if (found[i] == null) s
      ],
    );
  }
}

/// The song list of Spotify's embed page (its `__NEXT_DATA__`).
@visibleForTesting
SpotifyList? parseSpotifyEmbed(String html,
    {required String kind, required String id}) {
  final m = RegExp(
          r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
          dotAll: true)
      .firstMatch(html);
  if (m == null) return null;
  final Object? data;
  try {
    data = jsonDecode(m.group(1)!);
  } catch (_) {
    return null;
  }
  Object? at(Object? o, List<String> path) {
    for (final p in path) {
      if (o is! Map) return null;
      o = o[p];
    }
    return o;
  }

  final entity = at(data, ['props', 'pageProps', 'state', 'data', 'entity']);
  if (entity is! Map) return null;
  final songs = <SpotifySong>[];
  for (final t in (entity['trackList'] as List?) ?? const []) {
    if (t is! Map) continue;
    final title = '${t['title'] ?? ''}'.trim();
    if (title.isEmpty) continue;
    final ms = t['duration'];
    songs.add((
      title: title,
      artists: [
        for (final a in '${t['subtitle'] ?? ''}'.split(RegExp(r',[\s ]*')))
          if (a.trim().isNotEmpty) a.trim()
      ],
      length: ms is num ? Duration(milliseconds: ms.toInt()) : null,
    ));
  }
  return SpotifyList(
      kind: kind,
      id: id,
      name: '${entity['name'] ?? entity['title'] ?? 'Spotify'}'.trim(),
      songs: songs);
}

/// The YouTube Music song that is [song]: same title (cleaned, folded) and
/// one of its artists, about the same length. Another artist's song of that
/// title (a cover) only when it's YouTube Music's first answer and its length
/// is within 2 s (artists named differently on the two services). Also the
/// whole-library import's (spotify_library_import.dart).
MusicTrack? bestMatch(SpotifySong song, List<MusicTrack> results) {
  String fold(String s) =>
      TitleSearch.fold(cleanSongTitle(s)).replaceAll(RegExp(r'[^a-z0-9]'), '');
  final title = fold(song.title);
  final artists = {for (final a in song.artists) TitleSearch.fold(a)};
  int score(MusicTrack t, int place) {
    var points = 0;
    final candidate = fold(t.title);
    final exact = candidate == title;
    if (exact) {
      points += 4;
    } else if (candidate.isNotEmpty &&
        (candidate.contains(title) || title.contains(candidate))) {
      points += 2;
    } else {
      return -1;
    }
    final a = song.length, b = t.duration;
    final off = a == null || b == null ? null : (a - b).abs();
    if (off != null) {
      if (off <= const Duration(seconds: 3)) {
        points += 2;
      } else if (off > const Duration(seconds: 20)) {
        points -= 3;
      }
    }
    final sameArtist =
        t.artists.any((x) => artists.contains(TitleSearch.fold(x.name)));
    // One of its artists outweighs any length or title detail.
    if (sameArtist) return points + 10;
    final likely =
        place == 0 && exact && off != null && off <= const Duration(seconds: 2);
    return likely ? 4 : -1;
  }

  MusicTrack? best;
  var bestScore = 3; // a title match alone isn't enough
  for (final (place, t) in results.take(8).indexed) {
    final s = score(t, place);
    if (s > bestScore) {
      best = t;
      bestScore = s;
    }
  }
  return best;
}
