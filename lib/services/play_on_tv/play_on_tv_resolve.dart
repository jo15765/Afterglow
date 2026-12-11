// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../models/channel.dart';
import '../../models/playlist_profile.dart';
import '../../models/xtream_series.dart';
import '../../utils/title_search.dart';
import '../sync_merge.dart' show syncPlaylistAccount;
import 'play_on_tv_protocol.dart';

abstract interface class PlayOnTvCatalog {

  List<PlaylistProfile> get playlists;

  Future<List<Channel>> live();

  List<Channel> onDemand(String category);

  Future<Channel?> movie(String id);
  Future<List<Channel>> moviesNamed(String name);

  Future<XtreamSeries?> show(String id);
  Future<List<XtreamSeries>> showsNamed(String name);

  Future<PlayOnTvEpisodes> episodes(XtreamSeries show);
}

class PlayOnTvEpisodes {
  const PlayOnTvEpisodes(this.all, this.seasonOf, this.numberOf);
  final List<Channel> all;
  final Map<String, int> seasonOf, numberOf;
}

sealed class PlayOnTvTarget {
  const PlayOnTvTarget();
}

class PlayOnTvChannel extends PlayOnTvTarget {
  const PlayOnTvChannel(this.channel);
  final Channel channel;
}

class PlayOnTvEpisode extends PlayOnTvTarget {
  const PlayOnTvEpisode(this.episode, this.episodes);
  final Channel episode;
  final PlayOnTvEpisodes episodes;
}

class PlayOnTvShowPage extends PlayOnTvTarget {
  const PlayOnTvShowPage(this.show);
  final XtreamSeries show;
}

bool samePlayOnTvName(String a, String b) {
  String f(String s) =>
      TitleSearch.fold(s.trim()).replaceAll(RegExp(r'\s+'), ' ');
  return a.trim().isNotEmpty && f(a) == f(b);
}

String playOnTvAccountOf(PlaylistProfile p) =>
    PlayOnTvPlaylistRef.accountHash(syncPlaylistAccount(p.toJson()));

PlayOnTvPlaylistRef playOnTvPlaylistRef(PlaylistProfile p) =>
    PlayOnTvPlaylistRef(account: playOnTvAccountOf(p), id: p.id, name: p.name);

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

        final c = await catalog.movie('$p::${item.rawId}');
        if (c != null) return PlayOnTvChannel(c);
      }
      final inMemory = _pick(item, catalog.onDemand('vod'), playlists) ??

          _pick(item, catalog.onDemand('series'), playlists, byName: false);
      if (inMemory != null) return PlayOnTvChannel(inMemory);
      final named = _pick(item, await catalog.moviesNamed(item.name), playlists,
          byId: false);
      return named == null ? null : PlayOnTvChannel(named);
    case PlayOnTvKind.episode:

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
