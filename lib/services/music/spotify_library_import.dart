// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../utils/title_search.dart';
import 'music_library.dart';
import 'music_lyrics.dart' show cleanSongTitle;
import 'music_models.dart';
import 'spotify_export.dart';
import 'spotify_import.dart';
import 'ytm_account.dart';
import 'music_catalog.dart';

/// What the viewer picked to bring over from Spotify's data download.
@immutable
class SpotifyImportChoices {
  const SpotifyImportChoices({
    this.liked = true,
    this.playlists = true,
    this.albums = true,
    this.artists = true,
    this.quickPicks = true,
    this.toAccount = false,
  });

  final bool liked;
  final bool playlists;
  final bool albums;
  final bool artists;

  /// Start V-Musik's Quick picks from the songs played most lately.
  final bool quickPicks;

  /// Also like the Liked Songs and make the playlists on the signed-in
  /// YouTube Music account (V-Musik settings), so the YouTube Music app has
  /// them too.
  final bool toAccount;
}

enum SpotifyImportStage { finding, saving, collections, account }

@immutable
class SpotifyImportResult {
  const SpotifyImportResult({
    required this.songs,
    required this.found,
    required this.missing,
    this.liked = 0,
    this.playlists = 0,
    this.saved = 0,
    this.plays = 0,
    this.accountLiked = 0,
    this.accountPlaylists = 0,
    this.stopped = false,
  });

  /// Songs looked up (each once) and how many YouTube Music has.
  final int songs;
  final int found;
  final List<SpotifySong> missing;
  final int liked;
  final int playlists;
  final int saved;
  final int plays;
  final int accountLiked;
  final int accountPlaylists;

  /// YouTube Music stopped answering part way: what was found is in, the
  /// rest can be tried again later (a second import adds only what's new).
  final bool stopped;
}

/// Spotify's data download into V-Musik (owner, 2026-12-05: "Build option
/// 1"): every song found on YouTube Music (each once, however many lists
/// hold it), then the library filled in one save: Liked Songs, the
/// playlists, saved albums and followed artists, the Quick picks' plays;
/// and on the signed-in account too when asked. Runs while the app does,
/// whichever screen is open (Library shows its progress).
///
/// Paced (2 lookups at a time, a pause between): thousands of searches in a
/// minute could make YouTube ask this connection to prove it isn't a bot,
/// which stops the music too.
class SpotifyLibraryImport extends ChangeNotifier {
  SpotifyLibraryImport({
    MusicCatalog? ytm,
    MusicLibrary? Function()? library,
    YtmSignIn? Function()? account,
    this.pace = const Duration(milliseconds: 350),
  })  : _ytm = ytm,
        _library = library ?? (() => MusicLibrary.instance),
        _account = account ?? (() => YtmAccounts.instance.active);

  static final instance = SpotifyLibraryImport();

  final MusicCatalog? _ytm;
  final MusicLibrary? Function() _library;
  final YtmSignIn? Function() _account;
  final Duration pace;

  MusicCatalog get _client => _ytm ?? MusicCatalog.current;

  bool running = false;
  SpotifyImportStage stage = SpotifyImportStage.finding;
  int done = 0;
  int total = 0;
  SpotifyImportResult? result;
  bool _cancelled = false;

  /// After this many lookups in a row without an answer, YouTube Music is
  /// taken as not answering (no connection, or it pushes back).
  static const _failuresToStop = 8;

  /// Stops: nothing is added (the library is written only at the end).
  void cancel() {
    if (running) _cancelled = true;
  }

  /// Null when one already runs, or when stopped with [cancel].
  Future<SpotifyImportResult?> run(
      SpotifyExport export, SpotifyImportChoices choices) async {
    if (running) return null;
    final library = _library();
    if (library == null) throw StateError('V-Musik library not ready');
    running = true;
    _cancelled = false;
    result = null;
    notifyListeners();
    try {
      // Each song once, whatever lists hold it.
      final wanted = <String, SpotifySong>{};
      void want(SpotifySong s) =>
          wanted.putIfAbsent(SpotifyExport.keyOf(s), () => s);
      if (choices.liked) export.liked.forEach(want);
      if (choices.playlists) {
        for (final p in export.playlists) {
          p.songs.forEach(want);
        }
      }
      if (choices.quickPicks) {
        for (final e in export.played) {
          want(e.song);
        }
      }
      final found = <String, MusicTrack>{};
      var failures = 0;
      var stopped = false;
      final keys = wanted.keys.toList();
      _stage(SpotifyImportStage.finding, keys.length);
      var next = 0;
      Future<void> worker() async {
        while (next < keys.length && !_cancelled && !stopped) {
          final key = keys[next++];
          final song = wanted[key]!;
          try {
            final query =
                '${cleanSongTitle(song.title)} ${song.artists.take(2).join(' ')}';
            final match = bestMatch(song, await _client.searchSongs(query));
            if (match != null) found[key] = match;
            failures = 0;
          } on MusicUnavailable {
            if (++failures >= _failuresToStop) stopped = true;
          }
          _tick();
          if (pace > Duration.zero) await Future<void>.delayed(pace);
        }
      }

      await Future.wait([worker(), worker()]);
      if (_cancelled) return null;

      // Saved albums and followed artists: one search each.
      final saved = <MusicCollection>[];
      if (!stopped && (choices.albums || choices.artists)) {
        final albums = choices.albums
            ? export.albums
            : const <({String title, String artist})>[];
        final artists = choices.artists ? export.artists : const <String>[];
        _stage(SpotifyImportStage.collections, albums.length + artists.length);
        failures = 0;
        for (final a in albums) {
          if (_cancelled || stopped) break;
          try {
            final hit =
                pickAlbum(a, await _client.search('${a.title} ${a.artist}'));
            if (hit != null) saved.add(hit);
            failures = 0;
          } on MusicUnavailable {
            if (++failures >= _failuresToStop) stopped = true;
          }
          _tick();
          if (pace > Duration.zero) await Future<void>.delayed(pace);
        }
        for (final name in artists) {
          if (_cancelled || stopped) break;
          try {
            final hit = pickArtist(name, await _client.search(name));
            if (hit != null) saved.add(hit);
            failures = 0;
          } on MusicUnavailable {
            if (++failures >= _failuresToStop) stopped = true;
          }
          _tick();
          if (pace > Duration.zero) await Future<void>.delayed(pace);
        }
        if (_cancelled) return null;
      }

      _stage(SpotifyImportStage.saving, 1);
      MusicTrack? of(SpotifySong s) => found[SpotifyExport.keyOf(s)];
      final liked = choices.liked
          ? [
              for (final s in export.liked)
                if (of(s) case final t?) t
            ]
          : <MusicTrack>[];
      final lists = choices.playlists
          ? [
              for (final p in export.playlists)
                (
                  name: p.name,
                  songs: [
                    for (final s in p.songs)
                      if (of(s) case final t?) t
                  ]
                )
            ]
          : <({String name, List<MusicTrack> songs})>[];
      final counts = await library.importLibrary(
          liked: liked, playlists: lists, saved: saved);
      var plays = 0;
      if (choices.quickPicks) {
        final list = [
          for (final e in export.played)
            if (of(e.song) case final t?)
              for (final at in e.at) (track: t, at: at)
        ];
        await library.importPlays(list);
        plays = list.length;
      }

      // The YouTube Music account too, when asked and signed in.
      var accountLiked = 0, accountPlaylists = 0;
      if (choices.toAccount && _account() != null && !stopped) {
        final made = [
          for (final p in lists)
            if (p.songs.isNotEmpty) p
        ];
        _stage(SpotifyImportStage.account, liked.length + made.length);
        failures = 0;
        for (final t in liked) {
          if (_cancelled || stopped) break;
          try {
            await _client.rate(t.videoId, like: true);
            accountLiked++;
            failures = 0;
          } on MusicUnavailable {
            if (++failures >= _failuresToStop) stopped = true;
          }
          _tick();
          if (pace > Duration.zero) await Future<void>.delayed(pace);
        }
        for (final p in made) {
          if (_cancelled || stopped) break;
          try {
            final id = await _client.createPlaylist(
                p.name, [for (final t in p.songs) t.videoId],
                description: 'Spotify');
            if (id != null) accountPlaylists++;
            failures = 0;
          } on MusicUnavailable {
            if (++failures >= _failuresToStop) stopped = true;
          }
          _tick();
          if (pace > Duration.zero) await Future<void>.delayed(pace);
        }
      }

      final done = SpotifyImportResult(
        songs: keys.length,
        found: found.length,
        missing: [
          for (final k in keys)
            if (!found.containsKey(k)) wanted[k]!
        ],
        liked: counts.liked,
        playlists: counts.playlists,
        saved: counts.saved,
        plays: plays,
        accountLiked: accountLiked,
        accountPlaylists: accountPlaylists,
        stopped: stopped,
      );
      result = done;
      debugPrint('Music: Spotify library import: ${done.found} of '
          '${done.songs} songs, ${done.playlists} playlists, ${done.saved} '
          'saved, ${done.plays} plays${stopped ? ' (stopped: no answer)' : ''}');
      return done;
    } finally {
      running = false;
      _cancelled = false;
      notifyListeners();
    }
  }

  void _stage(SpotifyImportStage s, int count) {
    stage = s;
    done = 0;
    total = count;
    notifyListeners();
  }

  void _tick() {
    done++;
    notifyListeners();
  }
}

/// The album [a] among a search's albums: same title (folded, or one holding
/// the other) by one of its artists; else an exactly named one.
@visibleForTesting
MusicCollection? pickAlbum(
    ({String title, String artist}) a, MusicSearchResults results) {
  final title = _fold(a.title);
  final artist = TitleSearch.fold(a.artist);
  final albums = [
    if (results.top case MusicCollection c
        when c.kind == MusicCollectionKind.album)
      c,
    ...results.albums,
  ];
  MusicCollection? exact;
  for (final c in albums) {
    final t = _fold(c.title);
    final sameTitle = t == title ||
        (t.isNotEmpty && (t.contains(title) || title.contains(t)));
    if (!sameTitle) continue;
    final by = TitleSearch.fold(c.subtitle ?? '');
    if (artist.isNotEmpty && by.contains(artist)) return c;
    if (t == title) exact ??= c;
  }
  return exact;
}

/// The artist named [name] among a search's answers.
@visibleForTesting
MusicCollection? pickArtist(String name, MusicSearchResults results) {
  final want = _fold(name);
  for (final c in [
    if (results.top case MusicCollection c
        when c.kind == MusicCollectionKind.artist)
      c,
    ...results.artists,
  ]) {
    if (_fold(c.title) == want) return c;
  }
  return null;
}

String _fold(String s) =>
    TitleSearch.fold(s).replaceAll(RegExp(r'[^a-z0-9]'), '');
