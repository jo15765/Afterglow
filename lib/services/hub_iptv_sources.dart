import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import '../models/xtream_series.dart';
import '../utils/display_title.dart';
import 'archive_discovery_service.dart';
import 'playlist_manager.dart';
import 'playlist_user_agent.dart';

class HubIptvSources {
  HubIptvSources(this._playlists);

  final PlaylistManager _playlists;

  static const maxCopies = 8;

  static const maxShows = 4;

  Future<List<ArchiveStream>> streams(
      ArchiveMeta meta, ArchiveVideo? episode, bool Function() active) async {
    final query = cleanDisplayTitle(meta.name).trim();
    if (query.isEmpty) return const [];
    final ids = [for (final p in _playlists.shownProfiles) p.id];
    if (ids.isEmpty) return const [];
    final names = {for (final p in _playlists.profiles) p.id: p.name};
    final tmdb = tmdbOf(meta);
    final year = yearOf(meta.year);
    final key = ArchiveDiscoveryService.titleKey(meta.name);
    final copies = <Channel>[];
    if (meta.type == ArchiveType.movie) {
      final listed = {
        for (final id in ids) id: _playlists.listedVodCategories(id),
      };
      final rows = await _playlists.searchVisibleVod(query, ids, limit: 60);
      final turnedDown = <String, int>{};
      final sameTitle = <String>[];
      for (final c in rows) {
        final why = copyMismatch(
            key: key,
            tmdb: tmdb,
            year: year,
            copy: c,
            listed: listed[c.playlistId]);
        if (why == null) {
          copies.add(c);
        } else {
          turnedDown[why] = (turnedDown[why] ?? 0) + 1;
        }

        if ((why != 'other title' || startsLike(c.name, key)) &&
            sameTitle.length < 8) {
          sameTitle.add('${c.rawId} ${why ?? 'kept'} '
              '(title year ${_yearInName(c.name) ?? '-'}, '
              'date year ${c.knownYear ?? '-'})');
        }
      }

      debugPrint('HubIptvSources: movie ${rows.length} found, '
          '${copies.length} kept'
          '${turnedDown.isEmpty ? '' : ', turned down: ${turnedDown.entries.map((e) => '${e.value} ${e.key}').join(', ')}'}'
          '${tmdb == null ? ', no TMDB id' : ''}${year == null ? ', no year' : ''}');
      if (sameTitle.isNotEmpty) {
        debugPrint('HubIptvSources: same title: ${sameTitle.join('; ')}');
      }
    } else {
      if (episode == null) return const [];
      final rows = await _playlists.searchVisibleSeries(query, ids, limit: 60);
      final shows = <XtreamSeries>[
        for (final s in rows)
          if (matches(
              key: key,
              tmdb: tmdb,
              year: year,
              name: s.name,
              otherTmdb: s.tmdbId,
              otherYear: copyYear(s.name, s.knownYear)))
            s,
      ].take(maxShows);
      final found = await Future.wait([
        for (final show in shows)
          _playlists
              .loadSeriesEpisodes(show)
              .timeout(const Duration(seconds: 15))
              .then<Channel?>((r) {
            for (final c in r.episodes[episode.season] ?? const <Channel>[]) {
              final number = r.details?.episodes[c.id]?.episodeNumber ??
                  episodeInName(c.name);
              if (number == episode.episode) return c;
            }
            return null;
          }).catchError((Object e) {
            debugPrint(
                'HubIptvSources: ${show.playlistId} episodes failed: $e');
            return null;
          }),
      ]);
      copies.addAll(found.whereType<Channel>());
    }
    if (!active()) return const [];
    final seen = <String>{};
    return [
      for (final c in copies)
        if (c.url.isNotEmpty && seen.add(c.url))
          ArchiveStream(
            url: c.url,
            name: ['IPTV', ...qualityTagsOf(c.name)].join(' '),
            title: [
              c.name,
              if (names[c.playlistId] case final playlist?) playlist,
            ].join('\n'),

            requestHeaders: PlaylistUserAgent.instance.channelHeaders(c),
          ),
    ].take(maxCopies).toList();
  }

  static String? tmdbOf(ArchiveMeta meta) =>
      RegExp(r'^tmdb:(\d+)').firstMatch(meta.id)?.group(1);

  static int? yearOf(String? text) {
    final m = RegExp(r'(19|20)\d{2}').firstMatch(text ?? '');
    return m == null ? null : int.parse(m.group(0)!);
  }

  @visibleForTesting
  static int? episodeInName(String name) {
    final m =
        RegExp(r'(?:[Ss]\d{1,3}\s*[Ee]|\b\d{1,2}x)(\d{1,4})').firstMatch(name);
    return m == null ? null : int.parse(m.group(1)!);
  }

  @visibleForTesting
  static String? copyMismatch({
    required String key,
    required String? tmdb,
    required int? year,
    required Channel copy,
    required Set<String>? listed,
  }) {
    final why = mismatch(
        key: key,
        tmdb: tmdb,
        year: year,
        name: copy.name,
        otherTmdb: copy.tmdbId,
        otherYear: copyYear(copy.name, copy.knownYear));
    if (why != null) return why;
    if (listed != null && !listed.contains(copy.group)) {
      return 'unlisted category';
    }
    return null;
  }

  @visibleForTesting
  static int? copyYear(String name, int? known) => _yearInName(name) ?? known;

  static int? _yearInName(String name) {
    final m = RegExp(r'[(\[]((19|20)\d{2})[)\]]').firstMatch(name);
    return m == null ? null : int.parse(m.group(1)!);
  }

  @visibleForTesting
  static bool matches({
    required String key,
    required String? tmdb,
    required int? year,
    required String name,
    required String? otherTmdb,
    required int? otherYear,
  }) =>
      mismatch(
          key: key,
          tmdb: tmdb,
          year: year,
          name: name,
          otherTmdb: otherTmdb,
          otherYear: otherYear) ==
      null;

  @visibleForTesting
  static String? mismatch({
    required String key,
    required String? tmdb,
    required int? year,
    required String name,
    required String? otherTmdb,
    required int? otherYear,
  }) {
    final other = otherTmdb?.trim();
    if (tmdb != null && other != null && other.isNotEmpty) {
      return other == tmdb ? null : 'other TMDB id';
    }
    if (key.isEmpty) return 'other title';
    final theirs = ArchiveDiscoveryService.titleKey(name);
    var theirYear = otherYear;
    if (!_sameKey(theirs, key)) {

      final bare = year == null ? null : _trailingYear.firstMatch(theirs);
      if (bare == null || !_sameKey(bare.group(1)!, key)) {
        return 'other title';
      }
      theirYear = int.parse(bare.group(2)!);
    }
    return year == null || theirYear == null || (year - theirYear).abs() <= 1
        ? null
        : 'other year';
  }

  static bool _sameKey(String a, String b) =>
      a == b || a.replaceAll(' ', '') == b.replaceAll(' ', '');

  static final _trailingYear = RegExp(r'^(.+) ((?:19|20)\d{2})$');

  static bool startsLike(String name, String key) =>
      key.isNotEmpty &&
      ArchiveDiscoveryService.titleKey(name)
          .replaceAll(' ', '')
          .startsWith(key.replaceAll(' ', ''));
}
