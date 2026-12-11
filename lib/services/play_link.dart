// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';
import '../utils/alpha_build.dart';
import '../utils/title_search.dart';
import 'playlist_manager.dart';

class PlayLink {
  PlayLink._();

  static const host = 'play';

  static String get scheme => kAlphaBuild ? 'vespertv-alpha' : 'vespertv';

  static String of(Channel channel, {String? playlistName}) {
    final id = channel.streamId?.trim() ?? '';
    return [
      '$scheme://$host?',
      if (id.isNotEmpty)
        'stream_id=${Uri.encodeComponent(id)}'
      else
        'channel=${Uri.encodeComponent(channel.name.trim())}',
      if (playlistName != null && playlistName.trim().isNotEmpty)
        '&playlist=${Uri.encodeComponent(playlistName.trim())}',
    ].join();
  }

  static Channel? find(Uri link, Iterable<Channel> channels,
      {required String Function(String playlistId) playlistName}) {
    final Map<String, String> p;
    try {
      p = link.queryParameters;
    } catch (_) {

      return null;
    }
    final playlist = p['playlist']?.trim().toLowerCase() ?? '';
    final names = <String, String>{};
    bool inPlaylist(Channel c) =>
        playlist.isEmpty ||
        (names[c.playlistId] ??=
                playlistName(c.playlistId).trim().toLowerCase()) ==
            playlist;

    final id = p['stream_id']?.trim() ?? '';
    if (id.isNotEmpty) {
      for (final c in channels) {
        if ((c.streamId == id || c.rawId == 'xt_live_$id') && inPlaylist(c)) {
          return c;
        }
      }
      return null;
    }
    final name = p['channel']?.trim() ?? '';
    if (name.isEmpty) return null;
    final folded = TitleSearch.fold(name);
    Channel? loose;
    for (final c in channels) {
      if (!inPlaylist(c)) continue;
      if (c.name.trim() == name) return c;
      if (loose == null &&
          folded.isNotEmpty &&
          TitleSearch.fold(c.name) == folded) {
        loose = c;
      }
    }
    return loose;
  }

  static Future<Channel?> resolve(Uri link, PlaylistManager playlist) async {
    await playlist.ensureLiveChannelsLoaded();
    return find(
        link,
        playlist
            .visibleChannels(category: 'tv')
            .where((c) => !playlist.isChannelUnderLock(c)),
        playlistName: playlist.playlistNameFor);
  }
}
