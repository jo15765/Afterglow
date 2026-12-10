// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'music_models.dart';
import 'music_catalog.dart';

/// One timed line of a song's lyrics.
typedef LyricLine = ({Duration at, String text});

/// A song's lyrics: timed lines (they follow the song) or plain text.
@immutable
class MusicLyrics {
  const MusicLyrics({this.lines = const [], this.plain, this.source});

  final List<LyricLine> lines;
  final String? plain;

  /// "LRCLIB", "Source: LyricFind"...
  final String? source;

  bool get timed => lines.isNotEmpty;

  /// The line being sung at [position] (-1 before the first).
  int lineAt(Duration position) {
    var lo = 0, hi = lines.length - 1, found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].at <= position) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }
}

/// `[mm:ss.xx]text` lines (several stamps on a line repeat it), sorted.
@visibleForTesting
List<LyricLine> parseLrc(String lrc) {
  final out = <LyricLine>[];
  final stamp = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
  for (final raw in const LineSplitter().convert(lrc)) {
    final stamps = stamp.allMatches(raw).toList();
    if (stamps.isEmpty) continue;
    final text = raw.substring(stamps.last.end).trim();
    for (final m in stamps) {
      final fraction = m.group(3) ?? '0';
      final ms = int.parse(fraction.padRight(3, '0').substring(0, 3));
      out.add((
        at: Duration(
            minutes: int.parse(m.group(1)!),
            seconds: int.parse(m.group(2)!),
            milliseconds: ms),
        text: text,
      ));
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// Lyrics for V-Musik: timed ones from LRCLIB (free, open, no key), else
/// YouTube Music's own (plain). Kept for the run.
class MusicLyricsService {
  MusicLyricsService({http.Client? client, MusicCatalog? ytm})
      : _client = client ?? http.Client(),
        _given = ytm;

  static final instance = MusicLyricsService();

  final http.Client _client;
  final MusicCatalog? _given;
  MusicCatalog get _ytm => _given ?? MusicCatalog.current;
  final _kept = <String, MusicLyrics?>{};
  final _pending = <String, Future<MusicLyrics?>>{};

  Future<MusicLyrics?> lyricsFor(MusicTrack song) {
    if (_kept.containsKey(song.videoId)) {
      return Future.value(_kept[song.videoId]);
    }
    return _pending.putIfAbsent(song.videoId, () async {
      MusicLyrics? found;
      // "No lyrics" is kept for the run only when the lookups answered: a
      // lookup that failed (no network, a timeout, an error page) is asked
      // again next time (alpha 1195 review).
      var failed = false;
      try {
        found = await _lrclib(song);
      } catch (e) {
        failed = true;
        debugPrint('Music: LRCLIB failed for ${song.videoId}: $e');
      }
      if (found == null) {
        try {
          final own = await _ytm.lyrics(song.videoId);
          if (own != null) {
            found = MusicLyrics(plain: own.text, source: own.source);
          }
        } catch (e) {
          failed = true;
          debugPrint('Music: lyrics failed for ${song.videoId}: $e');
        }
      }
      if (found == null && failed) return null;
      if (_kept.length > 100) _kept.remove(_kept.keys.first);
      _kept[song.videoId] = found;
      return found;
    }).whenComplete(() => _pending.remove(song.videoId));
  }

  /// LRCLIB's exact match (artist, title, album, length ±2 s), else its
  /// search's first timed answer of about the same length.
  Future<MusicLyrics?> _lrclib(MusicTrack song) async {
    final artist = song.artists.firstOrNull?.name;
    if (artist == null || song.title.isEmpty) return null;
    final title = cleanSongTitle(song.title);
    final seconds = song.duration?.inSeconds;
    // LRCLIB asks apps to say who they are.
    const headers = {
      'user-agent': 'AfterglowTV (fork of AfterglowTV, https://github.com/NoXqc/AfterglowTV)'
    };
    final exact = await _client
        .get(
            Uri.https('lrclib.net', '/api/get', {
              'artist_name': artist,
              'track_name': title,
              if (song.album != null) 'album_name': song.album!,
              if (seconds != null) 'duration': '$seconds',
            }),
            headers: headers)
        .timeout(const Duration(seconds: 8));
    if (exact.statusCode == 200) {
      final got = _fromLrclib(jsonDecode(utf8.decode(exact.bodyBytes)));
      if (got != null) return got;
    }
    final search = await _client
        .get(
            Uri.https('lrclib.net', '/api/search',
                {'track_name': title, 'artist_name': artist}),
            headers: headers)
        .timeout(const Duration(seconds: 8));
    // An error page isn't "no lyrics" ([lyricsFor] asks again next time).
    if (search.statusCode != 200) {
      throw http.ClientException('LRCLIB search HTTP ${search.statusCode}');
    }
    final list = jsonDecode(utf8.decode(search.bodyBytes));
    if (list is! List) return null;
    for (final item in list) {
      if (item is! Map) continue;
      final length = item['duration'];
      if (seconds != null && length is num && (length - seconds).abs() > 3) {
        continue;
      }
      final got = _fromLrclib(item);
      if (got != null && got.timed) return got;
    }
    return null;
  }

  MusicLyrics? _fromLrclib(Object? json) {
    if (json is! Map) return null;
    if (json['instrumental'] == true) return null;
    final synced = json['syncedLyrics'];
    if (synced is String && synced.trim().isNotEmpty) {
      final lines = parseLrc(synced);
      if (lines.isNotEmpty) return MusicLyrics(lines: lines, source: 'LRCLIB');
    }
    final plain = json['plainLyrics'];
    if (plain is String && plain.trim().isNotEmpty) {
      return MusicLyrics(plain: plain.trim(), source: 'LRCLIB');
    }
    return null;
  }
}

/// A title as lyric sites name it: "(feat. ...)", "- Remastered 2011",
/// "(Radio Edit)" and the like left out.
String cleanSongTitle(String title) => title
    .replaceAll(
        RegExp(
            r'\s*[\(\[](feat\.?|ft\.?|with|remaster|radio edit|official|explicit|clean)[^\)\]]*[\)\]]',
            caseSensitive: false),
        '')
    .replaceAll(
        RegExp(r'\s+-\s+(\d{4}\s+)?remaster(ed)?.*$', caseSensitive: false), '')
    .trim();
