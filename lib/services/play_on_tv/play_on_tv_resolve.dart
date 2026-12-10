// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../models/channel.dart';
import '../../models/playlist_profile.dart';
import '../../models/xtream_series.dart';
import '../../utils/title_search.dart';
import '../sync_merge.dart' show syncPlaylistAccount;
import 'play_on_tv_protocol.dart';

/// What the TV can look things up in (the app's: PlaylistManager in
/// play_on_tv_host.dart; tests: lists). Everything here is what the active
/// viewer may see: a playlist off for the profile, a hidden group or
/// channel is not found.
abstract interface class PlayOnTvCatalog {
  /// The playlists shown to the active viewer.
  List<PlaylistProfile> get playlists;

  /// Visible live channels.
  Future<List<Channel>> live();

  /// Visible movies / M3U episodes held in memory ('vod' / 'series').
  List<Channel> onDemand(String category);

  /// A movie by its composite id in the catalog (Xtream, M3U), visible.
  Future<Channel?> movie(String id);
  Future<List<Channel>> moviesNamed(String name);

  /// An Xtream show by its composite id, visible.
  Future<XtreamSeries?> show(String id);
  Future<List<XtreamSeries>> showsNamed(String name);

  /// [show]'s episodes, seasons in order.
  Future<PlayOnTvEpisodes> episodes(XtreamSeries show);
}

/// A show's episodes as its page plays them: the queue, each one's season
/// and number.
class PlayOnTvEpisodes {
  const PlayOnTvEpisodes(this.all, this.seasonOf, this.numberOf);
  final List<Channel> all;
  final Map<String, int> seasonOf, numberOf;
}

/// What a message resolved to on this TV.
sealed class PlayOnTvTarget {
  const PlayOnTvTarget();
}

/// A live channel or a movie: full screen.
class PlayOnTvChannel extends PlayOnTvTarget {
  const PlayOnTvChannel(this.channel);
  final Channel channel;
}

/// An episode, with its show's episodes as the queue (Next episode).
class PlayOnTvEpisode extends PlayOnTvTarget {
  const PlayOnTvEpisode(this.episode, this.episodes);
  final Channel episode;
  final PlayOnTvEpisodes episodes;
}

/// A show: its page (the viewer picks the episode).
class PlayOnTvShowPage extends PlayOnTvTarget {
  const PlayOnTvShowPage(this.show);
  final XtreamSeries show;
}

/// Names compared the way people read them: case, accents, extra spaces.
bool samePlayOnTvName(String a, String b) {
  String f(String s) =>
      TitleSearch.fold(s.trim()).replaceAll(RegExp(r'\s+'), ' ');
  return a.trim().isNotEmpty && f(a) == f(b);
}

/// [PlayOnTvPlaylistRef.account] of [p].
String playOnTvAccountOf(PlaylistProfile p) =>
    PlayOnTvPlaylistRef.accountHash(syncPlaylistAccount(p.toJson()));

/// The phone's [ref] as a [PlayOnTvPlaylistRef].
PlayOnTvPlaylistRef playOnTvPlaylistRef(PlaylistProfile p) =>
    PlayOnTvPlaylistRef(account: playOnTvAccountOf(p), id: p.id, name: p.name);

/// This TV's playlists that are the phone's [ref], best first: the same
/// provider account (ids differ per device), else the same id (a playlist
/// that came through the sync), else the same name.
List<String> playOnTvPlaylists(
    PlayOnTvPlaylistRef? ref, List<PlaylistProfile> playlists) {
  if (ref == null) return const [];
  final out = <String>[];
  void add(String id) {
    if (!out.contains(id)) out.add(id);
  }

  if (ref.account.isNotEmpty) {
    for (final p in playlists) {
      if (playOnTvAccountOf(p) == ref.account) add(p.id);
    }
  }
  for (final p in playlists) {
    if (p.id == ref.id) add(p.id);
  }
  for (final p in playlists) {
    if (ref.name.isNotEmpty && samePlayOnTvName(p.name, ref.name)) add(p.id);
  }
  return out;
}

/// Finds [item] on this TV. Order: the matching playlist's raw id (when the
/// name agrees, or nothing better), then the same name in the matching
/// playlist, then the same name anywhere (another provider). Null = not on
/// this TV. Media Hub titles are found by play_on_tv_host.dart.
Future<PlayOnTvTarget?> resolvePlayOnTv(
    PlayOnTvItem item, PlayOnTvCatalog catalog) async {
  final playlists = playOnTvPlaylists(item.playlist, catalog.playlists);
  switch (item.kind) {
    case PlayOnTvKind.live:
      final c = _pick(item, await catalog.live(), playlists);
      return c == null ? null : PlayOnTvChannel(c);
    case PlayOnTvKind.movie:
      for (final p in playlists) {
        if (item.rawId.isEmpty) break;
        // The same provider's id is the same movie, whatever its name here.
        final c = await catalog.movie('$p::${item.rawId}');
        if (c != null) return PlayOnTvChannel(c);
      }
      final inMemory = _pick(item, catalog.onDemand('vod'), playlists) ??
          // An M3U show's episode sent without its show (a page of its own).
          _pick(item, catalog.onDemand('series'), playlists, byName: false);
      if (inMemory != null) return PlayOnTvChannel(inMemory);
      final named = _pick(item, await catalog.moviesNamed(item.name), playlists,
          byId: false);
      return named == null ? null : PlayOnTvChannel(named);
    case PlayOnTvKind.episode:
      // An M3U show's episode is a channel of the TV Shows tab.
      final m3u =
          _pick(item, catalog.onDemand('series'), playlists, byName: false);
      if (m3u != null) return PlayOnTvChannel(m3u);
      final show = await _show(item, catalog, playlists);
      if (show == null) return null;
      final episodes = await catalog.episodes(show);
      Channel? found;
      if (item.rawId.isNotEmpty) {
        found = episodes.all.where((e) => e.rawId == item.rawId).firstOrNull;
      }
      if (found == null && item.season > 0 && item.episode > 0) {
        found = episodes.all
            .where((e) =>
                episodes.seasonOf[e.id] == item.season &&
                episodes.numberOf[e.id] == item.episode)
            .firstOrNull;
      }
      return found == null ? null : PlayOnTvEpisode(found, episodes);
    case PlayOnTvKind.show:
      final show = await _show(item, catalog, playlists);
      return show == null ? null : PlayOnTvShowPage(show);
    case PlayOnTvKind.hub:
    // V-Musik's: play_on_tv_music.dart.
    case PlayOnTvKind.music:
      return null;
  }
}

Future<XtreamSeries?> _show(
    PlayOnTvItem item, PlayOnTvCatalog catalog, List<String> playlists) async {
  final showName = item.kind == PlayOnTvKind.show ? item.name : item.showName;
  if (item.seriesId != null) {
    for (final p in playlists) {
      final s = await catalog.show('$p::series_${item.seriesId}');
      if (s != null) return s;
    }
  }
  if (showName.isEmpty) return null;
  final named = (await catalog.showsNamed(showName))
      .where((s) => samePlayOnTvName(s.name, showName))
      .toList();
  for (final p in playlists) {
    final mine = named.where((s) => s.playlistId == p).firstOrNull;
    if (mine != null) return mine;
  }
  return named.firstOrNull;
}

/// The channel of [candidates] that is [item]: in the matching playlists by
/// raw id (a renamed copy still counts when it's the only one), then by name
/// there, then by name in any playlist.
Channel? _pick(
    PlayOnTvItem item, List<Channel> candidates, List<String> playlists,
    {bool byId = true, bool byName = true}) {
  if (byId && item.rawId.isNotEmpty) {
    for (final p in playlists) {
      final hits = candidates
          .where((c) => c.playlistId == p && c.rawId == item.rawId)
          .toList();
      if (hits.isEmpty) continue;
      return hits
              .where((c) => samePlayOnTvName(c.name, item.name))
              .firstOrNull ??
          hits.first;
    }
  }
  if (!byName) return null;
  for (final p in playlists) {
    final hit = candidates
        .where((c) => c.playlistId == p && samePlayOnTvName(c.name, item.name))
        .firstOrNull;
    if (hit != null) return hit;
  }
  return candidates
      .where((c) => samePlayOnTvName(c.name, item.name))
      .firstOrNull;
}
