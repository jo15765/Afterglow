// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'music_library.dart';
import 'music_models.dart';
import 'ytm_account.dart';
import 'music_server_catalog.dart';
import 'music_catalog.dart';

typedef MusicStation = ({MusicArtistRef artist, MusicTrack seed, int plays});

@immutable
class MusicHomeData {
  const MusicHomeData({
    this.quickPicks = const [],
    this.listenAgain = const [],
    this.forgotten = const [],
    this.stations = const [],
    this.youtube = const [],
    this.moods = const [],
    this.signedIn = false,
  });

  final List<MusicTrack> quickPicks;

  final List<MusicTrack> listenAgain;

  final List<MusicTrack> forgotten;
  final List<MusicStation> stations;

  final List<MusicShelf> youtube;

  final List<MusicCollection> moods;

  final bool signedIn;

  bool get organic =>
      quickPicks.isNotEmpty || listenAgain.isNotEmpty || forgotten.isNotEmpty;
}

class MusicHome {
  MusicHome({
    MusicCatalog? ytm,
    MusicLibrary? Function()? library,
    YtmSignIn? Function()? account,
    DateTime Function()? now,
    math.Random? random,
  })  : _given = ytm,
        _library = library ?? (() => MusicLibrary.instance),
        _account = account ?? (() => YtmAccounts.instance.active),
        _now = now ?? DateTime.now,
        _random = random ?? math.Random();

  static final instance = MusicHome();

  final MusicCatalog? _given;
  MusicCatalog get _ytm => _given ?? MusicCatalog.current;
  final MusicLibrary? Function() _library;
  final YtmSignIn? Function() _account;
  final DateTime Function() _now;
  final math.Random _random;

  final _radios = <String, ({DateTime at, List<MusicTrack> songs})>{};

  ({DateTime at, List<MusicShelf> shelves, String owner})? _youtube;
  ({DateTime at, List<MusicCollection> moods})? _moods;

  Future<MusicHomeData> load({bool refresh = false}) async {
    final account = _account();
    final music = _ytm;

    final owner = music is ServerMusicCatalog
        ? 'box:${music.base}|${music.token}'
        : account?.key ?? '';
    final youtube = _serviceHome(refresh, owner);
    final moods = _moodList();
    if (account != null || music is ServerMusicCatalog) {

      final shelves = await youtube;
      if ((account != null || music.signedIn) && shelves.isNotEmpty) {
        return MusicHomeData(
            youtube: shelves, moods: await moods, signedIn: true);
      }
    }
    final plays = _library()?.plays ?? const <MusicPlay>[];
    final picks = quickPicks(plays, refresh: refresh);
    return MusicHomeData(
      quickPicks: await picks,
      listenAgain: listenAgain(plays, _now()),
      forgotten: forgottenFavourites(plays, _now()),
      stations: stations(plays, _now()),
      youtube: await youtube,
      moods: await moods,
    );
  }

  Future<List<MusicShelf>> _serviceHome(bool refresh, String owner) async {
    final kept = _youtube?.owner == owner ? _youtube : null;

    final keep = owner.isEmpty || (owner.startsWith('box:') && !_ytm.signedIn)
        ? const Duration(hours: 1)
        : const Duration(minutes: 15);
    if (!refresh && kept != null && _now().difference(kept.at) < keep) {
      return kept.shelves;
    }
    try {
      final shelves = await _ytm.home();
      _youtube = (at: _now(), shelves: shelves, owner: owner);
      return shelves;
    } on MusicUnavailable {
      return kept?.shelves ?? const [];
    }
  }

  Future<List<MusicCollection>> _moodList() async {
    final kept = _moods;
    if (kept != null &&
        _now().difference(kept.at) < const Duration(hours: 12)) {
      return kept.moods;
    }
    try {
      final moods = await _ytm.moods();
      _moods = (at: _now(), moods: moods);
      return moods;
    } on MusicUnavailable {
      return kept?.moods ?? const [];
    }
  }

  Future<List<MusicTrack>> quickPicks(List<MusicPlay> plays,
      {bool refresh = false}) async {
    if (plays.isEmpty) return const [];
    final now = _now();
    final weights = recentWeights([
      for (final p in plays)
        if (now.difference(p.at) < const Duration(days: 60)) p
    ], now);
    if (weights.isEmpty) return const [];
    final ranked = weights.keys.toList()
      ..sort((a, b) => weights[b]!.compareTo(weights[a]!));
    final seeds = ranked.take(3).toList();
    if (ranked.length > 3) {
      final rest = ranked.sublist(3, math.min(ranked.length, 15));
      seeds.add(rest[_random.nextInt(rest.length)]);
    }
    final heard = {
      for (final p in plays)
        if (now.difference(p.at) < const Duration(days: 2)) p.track.videoId
    };
    final radios = await Future.wait([
      for (final id in seeds) _radioOf(id, refresh: refresh),
    ]);
    final out = <MusicTrack>[];
    final taken = {...seeds, ...heard};
    for (var round = 0; out.length < 20; round++) {
      var any = false;
      for (final radio in radios) {
        if (round >= radio.length) continue;
        any = true;
        final song = radio[round];
        if (taken.add(song.videoId)) out.add(song);
        if (out.length >= 20) break;
      }
      if (!any) break;
    }
    return out;
  }

  Future<List<MusicTrack>> radioFor(String videoId) => _radioOf(videoId);

  Future<List<MusicTrack>> _radioOf(String videoId,
      {bool refresh = false}) async {
    final kept = _radios[videoId];
    if (!refresh &&
        kept != null &&
        _now().difference(kept.at) < const Duration(hours: 3)) {
      return kept.songs;
    }
    try {
      final radio = await _ytm.radio(videoId);
      _radios[videoId] = (at: _now(), songs: radio.tracks);
      return radio.tracks;
    } on MusicUnavailable {
      return kept?.songs ?? const [];
    }
  }

  @visibleForTesting
  void debugReset() {
    _radios.clear();
    _youtube = null;
    _moods = null;
  }
}

List<MusicTrack> listenAgain(List<MusicPlay> plays, DateTime now,
    {int count = 12}) {
  final recent = [
    for (final p in plays)
      if (now.difference(p.at) < const Duration(days: 30)) p
  ];
  final weights = recentWeights(recent, now);
  final songs = {for (final p in recent) p.track.videoId: p.track};
  final ids = weights.keys.toList()
    ..sort((a, b) => weights[b]!.compareTo(weights[a]!));
  return [for (final id in ids.take(count)) songs[id]!];
}

List<MusicTrack> forgottenFavourites(List<MusicPlay> plays, DateTime now,
    {int count = 12}) {
  final counts = <String, int>{};
  final last = <String, DateTime>{};
  final songs = <String, MusicTrack>{};
  for (final p in plays) {
    final id = p.track.videoId;
    counts[id] = (counts[id] ?? 0) + 1;
    songs[id] = p.track;
    final seen = last[id];
    if (seen == null || p.at.isAfter(seen)) last[id] = p.at;
  }
  final ids = [
    for (final id in counts.keys)
      if (counts[id]! >= 3 &&
          now.difference(last[id]!) > const Duration(days: 21))
        id
  ]..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return [for (final id in ids.take(count)) songs[id]!];
}

List<MusicStation> stations(List<MusicPlay> plays, DateTime now,
    {int count = 8}) {
  final weight = <String, double>{};
  final artist = <String, MusicArtistRef>{};
  final songPlays = <String, Map<String, int>>{};
  final songs = <String, MusicTrack>{};
  final playsOf = <String, int>{};
  for (final p in plays) {
    final age =
        now.difference(p.at).inMinutes / const Duration(days: 30).inMinutes;
    final w = math.pow(0.5, math.max(0, age)).toDouble();
    for (final a in p.track.artists) {
      final id = a.id;
      if (id == null) continue;
      weight[id] = (weight[id] ?? 0) + w;
      artist[id] = a;
      playsOf[id] = (playsOf[id] ?? 0) + 1;
      final bySong = songPlays.putIfAbsent(id, () => {});
      bySong[p.track.videoId] = (bySong[p.track.videoId] ?? 0) + 1;
      songs[p.track.videoId] = p.track;
    }
  }
  final ids = weight.keys.toList()
    ..sort((a, b) => weight[b]!.compareTo(weight[a]!));
  return [
    for (final id in ids.take(count))
      (
        artist: artist[id]!,
        seed: songs[(songPlays[id]!.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .first
            .key]!,
        plays: playsOf[id]!,
      )
  ];
}
