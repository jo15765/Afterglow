// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';
import '../utils/alpha_build.dart';
import '../utils/title_search.dart';
import 'playlist_manager.dart';

/// A link that plays one live channel, for other apps, remotes and
/// automations (Android; the manifest's `play` host):
///
/// - `vespertv://play?stream_id=123`: the provider's own stream id (Xtream);
/// - `vespertv://play?channel=TSN%201`: by name (M3U has no stream id);
/// - `&playlist=<name>` narrows either to one playlist.
///
/// Looked up for the viewer in use each time: a hidden, PIN-locked or another
/// profile's channel is never played. Channel > hold OK > Channel link shows
/// a channel's own.
class PlayLink {
  PlayLink._();

  static const host = 'play';

  /// The alpha build's links open the alpha build.
  static String get scheme => kAlphaBuild ? 'vespertv-alpha' : 'vespertv';

  /// [channel]'s link. [playlistName] is for a viewer with two or more
  /// playlists, where an id or a name can be in several.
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

  /// The first of [channels] (in their order) that [link] names; null when
  /// none does. A name matches as written first, then ignoring case, accents
  /// and punctuation.
  static Channel? find(Uri link, Iterable<Channel> channels,
      {required String Function(String playlistId) playlistName}) {
    final Map<String, String> p;
    try {
      p = link.queryParameters;
    } catch (_) {
      // A broken %-escape in a hand-written link.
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

  /// [find] among what the viewer in use may watch.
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
