// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../models/archive_models.dart';
import '../../models/channel.dart';
import '../../models/xtream_series.dart';
import '../playlist_manager.dart';
import 'play_on_tv_protocol.dart';
import 'play_on_tv_resolve.dart' show playOnTvPlaylistRef;

/// What the phone sends for the things it shows ([PlayOnTvItem]).
class PlayOnTvItems {
  PlayOnTvItems._();

  /// A live channel, a movie or an episode; null for what a TV can't find
  /// in its own playlists (a recording, a catch-up programme, a Media Hub
  /// Live TV channel, a local file) or a Media Hub title this phone hasn't
  /// played ([hubMemory]).
  /// [show]: the Xtream show an episode belongs to (its page knows it).
  static PlayOnTvItem? channel(PlaylistManager playlist, Channel c,
      {int season = 0, int episode = 0, XtreamSeries? show}) {
    if (Channel.isArchiveId(c.rawId)) {
      final hub = hubMemory[c.id];
      if (hub == null) return null;
      return PlayOnTvItem(
          kind: PlayOnTvKind.hub,
          name: hub.name,
          showName: hub.episode > 0 ? hub.show : '',
          season: hub.ref.season,
          episode: hub.ref.episode,
          hub: hub.ref);
    }
    if (Channel.isHubLiveId(c.rawId) ||
        Channel.isRecordingId(c.rawId) ||
        Channel.isCatchupId(c.rawId) ||
        c.transientPlayback) {
      return null;
    }
    final profile =
        playlist.profiles.where((p) => p.id == c.playlistId).firstOrNull;
    if (profile == null) return null;
    final ref = playOnTvPlaylistRef(profile);
    if (c.isLive) {
      return PlayOnTvItem(
          kind: PlayOnTvKind.live,
          name: c.name,
          playlist: ref,
          rawId: c.rawId,
          group: c.group);
    }
    final isEpisode =
        c.rawId.startsWith('xt_ep_') || c.seriesId != null || show != null;
    if (!isEpisode) {
      return PlayOnTvItem(
          kind: PlayOnTvKind.movie,
          name: c.name,
          playlist: ref,
          rawId: c.rawId,
          group: c.group);
    }
    var s = season, e = episode;
    if (s <= 0 || e <= 0) {
      final m = RegExp(r'S(\d{1,3})\s*E(\d{1,4})', caseSensitive: false)
          .firstMatch(c.name);
      if (m != null) {
        s = int.parse(m.group(1)!);
        e = int.parse(m.group(2)!);
      }
    }
    return PlayOnTvItem(
        kind: PlayOnTvKind.episode,
        name: c.name,
        playlist: ref,
        rawId: c.rawId,
        group: c.group,
        seriesId: show?.seriesId ?? c.seriesId,
        showName: show?.name ?? c.seriesName ?? '',
        season: s,
        episode: e);
  }

  /// An Xtream show: the TV opens its page.
  static PlayOnTvItem? show(PlaylistManager playlist, XtreamSeries s) {
    final profile =
        playlist.profiles.where((p) => p.id == s.playlistId).firstOrNull;
    if (profile == null) return null;
    return PlayOnTvItem(
        kind: PlayOnTvKind.show,
        name: s.name,
        playlist: playOnTvPlaylistRef(profile),
        seriesId: s.seriesId);
  }

  /// A Media Hub movie, show (its page on the TV) or episode.
  static PlayOnTvItem hub(ArchiveSource source, ArchiveMeta meta,
      {ArchiveVideo? episode}) {
    final ref = _hubRef(source, meta, episode);
    return PlayOnTvItem(
        kind: PlayOnTvKind.hub,
        name: episode == null ? meta.name : episode.title,
        showName: episode == null ? '' : meta.name,
        season: episode?.season ?? 0,
        episode: episode?.episode ?? 0,
        hub: ref);
  }

  static PlayOnTvHubRef _hubRef(
      ArchiveSource source, ArchiveMeta meta, ArchiveVideo? episode) {
    const keep = {
      'id',
      'type',
      'name',
      'poster',
      'background',
      'imdb_id',
      'releaseInfo'
    };
    final json = meta.toJson();
    return PlayOnTvHubRef(
        source: PlayOnTvHubRef.sourceHash(source.manifestUrl),
        meta: {
          for (final e in json.entries)
            if (keep.contains(e.key)) e.key: e.value
        },
        videoId: episode?.id,
        season: episode?.season ?? 0,
        episode: episode?.episode ?? 0);
  }

  /// The Media Hub titles this phone played this run, by the player's
  /// channel id (`ArchiveService.channelFor`), with the queued episodes:
  /// the player's Play on TV names them from here.
  static final hubMemory =
      <String, ({PlayOnTvHubRef ref, String name, String show, int episode})>{};

  /// archive_playback.dart's playArchiveTitle: [channelId] plays [meta]
  /// ([episode]); [queue] = the show's other episodes by channel id.
  static void noteHub(ArchiveSource source, ArchiveMeta meta,
      {ArchiveVideo? episode,
      required String channelId,
      Map<String, ArchiveVideo> queue = const {}}) {
    void add(String id, ArchiveVideo? v) {
      hubMemory.remove(id);
      hubMemory[id] = (
        ref: _hubRef(source, meta, v),
        name: v == null ? meta.name : v.title,
        show: meta.name,
        episode: v?.episode ?? 0,
      );
    }

    add(channelId, episode);
    for (final e in queue.entries) {
      add(e.key, e.value);
    }
    while (hubMemory.length > 600) {
      hubMemory.remove(hubMemory.keys.first);
    }
  }
}
