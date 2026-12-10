// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'music_library.dart';
import 'music_models.dart';
import 'music_player.dart';
import 'ytm_account.dart';
import 'music_server_catalog.dart';
import 'music_catalog.dart';

/// The signed-in account's own YouTube Music library, for V-Musik's Library:
/// its playlists (Liked Music among them), saved albums and followed
/// artists. Kept 10 minutes per sign-in.
class YtmLibrary extends ChangeNotifier {
  YtmLibrary({
    MusicCatalog? ytm,
    YtmSignIn? Function()? account,
    DateTime Function()? now,
  })  : _ytm = ytm,
        _account = account ?? (() => YtmAccounts.instance.active),
        _now = now ?? DateTime.now;

  static final instance = YtmLibrary();

  final MusicCatalog? _ytm;
  final YtmSignIn? Function() _account;
  final DateTime Function() _now;

  List<MusicCollection> playlists = const [];
  List<MusicCollection> albums = const [];
  List<MusicCollection> artists = const [];
  bool loading = false;

  /// A list YouTube Music didn't give (the others still show).
  bool failed = false;

  String? _owner;
  DateTime? _at;

  MusicCatalog get _client => _ytm ?? MusicCatalog.current;

  bool get isEmpty => playlists.isEmpty && albums.isEmpty && artists.isEmpty;

  /// Whose library: the signed-in account here, or on Apple the box's
  /// profile when it is signed in (its address and this login).
  String? _ownerKey() {
    final account = _account();
    if (account != null) return account.key;
    final client = _client;
    if (client is ServerMusicCatalog && client.signedIn) {
      return 'box:${client.base}|${client.token}';
    }
    return null;
  }

  Future<void> load({bool refresh = false}) async {
    final owner = _ownerKey();
    if (owner == null) {
      if (_owner != null || !isEmpty) {
        _clear();
        notifyListeners();
      }
      return;
    }
    final at = _at;
    final fresh = _owner == owner &&
        at != null &&
        _now().difference(at) < const Duration(minutes: 10);
    if ((fresh && !refresh) || loading) return;
    if (_owner != owner) _clear();
    loading = true;
    failed = false;
    notifyListeners();
    Future<List<MusicCollection>> list(
        String browseId, MusicCollectionKind kind) async {
      try {
        return [
          for (final item in await _client.library(browseId))
            // "Episodes for later" (podcasts) isn't music.
            if (item is MusicCollection &&
                item.kind == kind &&
                item.id != 'VLSE')
              item
        ];
      } on MusicUnavailable {
        failed = true;
        return const [];
      }
    }

    final lists = await Future.wait([
      list('FEmusic_liked_playlists', MusicCollectionKind.playlist),
      list('FEmusic_liked_albums', MusicCollectionKind.album),
      list('FEmusic_library_corpus_artists', MusicCollectionKind.artist),
    ]);
    loading = false;
    // Another sign-in (or none) while it loaded: its own load comes next.
    if (_ownerKey() != owner) {
      notifyListeners();
      return;
    }
    playlists = lists[0];
    albums = lists[1];
    artists = lists[2];
    _owner = owner;
    _at = _now();
    notifyListeners();
  }

  void _clear() {
    playlists = const [];
    albums = const [];
    artists = const [];
    _owner = null;
    _at = null;
  }
}

/// The app root's wiring of the YouTube Music sign-in (main.dart): the
/// profile in use, a song liked in V-Musik liked on the account too, a
/// counted play in the account's history (when the viewer leaves it on).
void wireYouTubeMusicAccount(String Function() viewer) {
  YtmAccounts.instance.viewer = viewer;
  unawaited(YtmAccounts.instance.load());
  MusicLibrary.onLiked = (track, liked) {
    if (YtmAccounts.instance.active == null) return;
    unawaited(_quietly(
        'like', () => MusicCatalog.current.rate(track.videoId, like: liked)));
  };
  MusicPlayer.onPlayCounted = (song) {
    if (YtmAccounts.instance.active?.history != true) return;
    unawaited(_quietly(
        'history', () => MusicCatalog.current.addToHistory(song.videoId)));
  };
}

Future<void> _quietly(String what, Future<void> Function() run) async {
  try {
    await run();
  } catch (e) {
    debugPrint('Music: account $what not sent ($e)');
  }
}
