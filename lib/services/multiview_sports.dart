import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import '../models/sports.dart';
import 'epg_service.dart';
import 'playlist_manager.dart';
import 'sports_channel_matcher.dart';
import 'sports_follows.dart';
import 'sports_service.dart';
import 'storage_service.dart';

/// A game being played right now and every channel found for it, best
/// first (your pick, then event channels, the guide, the network).
typedef LiveGameChannel = ({SportsGame game, List<ChannelMatch> matches});

extension LiveGameChannelBest on LiveGameChannel {
  Channel get channel => matches.first.channel;
}

/// The Multiview channel picker's two sports shortcuts (most Multiview
/// viewers watch sports — owner, 2026-10-19):
/// - "Live now": games playing right now in the viewer's Sports Trak
///   leagues (+ followed teams' leagues), each with every matched channel
///   — the same matching as Sports Trak and the player side panel (the
///   first suggestion isn't always the best, owner 2026-10-19, so the
///   picker lets the viewer choose, and remembers it via [rememberPick]);
/// - "Sports": every channel whose group or name looks like sports.
class MultiviewSports {
  MultiviewSports._();

  /// Whole-word sports terms in a group or channel name ("NHL | Events",
  /// "USA | SPORTS", "ESPN 2", "TSN 1", "DAZN 1"…). Words only: "f1" must
  /// not match "HDF1".
  static final _sportsWords = RegExp(
      r'\b(sports?|deportes?|esportes?|espn\w*|tsn\d*|sportsnet|dazn|bein|'
      r'eurosport|supersport|nfl|nba|nhl|mlb|mls|ncaa|ufc|wwe|pfl|bkfc|ppv|f1|'
      r'formula 1|nascar|indycar|motogp|golf|tennis|boxing|hockey|soccer|'
      r'football|futbol|basketball|baseball|cricket|rugby|racing|redzone)\b',
      caseSensitive: false);

  static bool isSports(Channel c) =>
      _sportsWords.hasMatch(c.group) || _sportsWords.hasMatch(c.name);

  /// Live games with at least one matched channel, earliest start first.
  /// Games with no channel in the viewer's playlists are left out.
  static Future<List<LiveGameChannel>> liveGames({
    required StorageService storage,
    required PlaylistManager playlist,
    required EpgService epg,
  }) =>
      _games(storage: storage, playlist: playlist, epg: epg, liveOnly: true);

  /// Today's games in the viewer's leagues for the Home page: live first,
  /// then upcoming, then final; a game with no channel is kept (empty
  /// matches — Home opens Sports Trak for it).
  ///
  /// [match] false: the games alone, no channels (Home shows its cards from
  /// the scores feed at once, then again with channels: matching waits for
  /// the whole live list, ~11 s after a cold start on the owner's
  /// 26,718-channel playlist).
  static Future<List<LiveGameChannel>> todaysGames({
    required StorageService storage,
    required PlaylistManager playlist,
    required EpgService epg,
    bool match = true,
  }) async {
    final all = await _games(
        storage: storage,
        playlist: playlist,
        epg: epg,
        liveOnly: false,
        match: match);
    final now = DateTime.now();
    for (final g in all) {
      if (g.game.state != GameState.post) _lastUnfinished[g.game.id] = now;
    }
    return sortTodaysGames(
        all
            .where((g) => !isExpired(g.game, now, _lastUnfinished[g.game.id]))
            .toList(),
        follows: SportsFollows.load(storage),
        favoriteLeagueId: storage.getSportsFavoriteLeague());
  }

  /// Tests: stands in for the scores feed and the channel match.
  @visibleForTesting
  static Future<List<LiveGameChannel>> Function(bool match)? debugGames;

  /// Last time each game was seen live or upcoming this session.
  static final Map<String, DateTime> _lastUnfinished = {};

  /// Home's Today's games drops a final 60 min after it ended (owner). The
  /// feeds give no end time: it ended at the later of a typical length for
  /// its sport and when it was last seen still running, so overtime keeps it.
  @visibleForTesting
  static bool isExpired(
      SportsGame game, DateTime now, DateTime? lastUnfinished) {
    if (game.state != GameState.post) return false;
    final sport = game.league.espnPath.split('/').first;
    final typical = switch (sport) {
      'soccer' => const Duration(hours: 2),
      'basketball' => const Duration(minutes: 150),
      'hockey' => const Duration(minutes: 165),
      'baseball' => const Duration(minutes: 195),
      'football' => const Duration(minutes: 210),
      'rugby' || 'rugby-league' => const Duration(minutes: 120),
      // A T20 innings pair; the feeds carry no longer formats.
      'cricket' => const Duration(hours: 4),
      _ => const Duration(hours: 3),
    };
    var ended = game.start.add(typical);
    if (lastUnfinished != null && lastUnfinished.isAfter(ended)) {
      ended = lastUnfinished;
    }
    return now.difference(ended) > const Duration(minutes: 60);
  }

  /// Home's Today's games order (owner): My Teams' games always first,
  /// then the starred league (League manager's favourite), then the rest;
  /// within each, live, then upcoming, then final, by start time. The TV
  /// launcher's live row uses it too.
  static List<LiveGameChannel> sortTodaysGames(List<LiveGameChannel> games,
      {required SportsFollows follows, String? favoriteLeagueId}) {
    int tier(SportsGame g) => follows.involves(g)
        ? 0
        : g.league.id == favoriteLeagueId
            ? 1
            : 2;
    int rank(GameState s) => switch (s) {
          GameState.live => 0,
          GameState.pre => 1,
          _ => 2,
        };
    return [...games]..sort((a, b) {
        final t = tier(a.game).compareTo(tier(b.game));
        if (t != 0) return t;
        final r = rank(a.game.state).compareTo(rank(b.game.state));
        return r != 0 ? r : a.game.start.compareTo(b.game.start);
      });
  }

  /// The viewer's Sports Trak leagues + their followed teams' leagues.
  static List<SportsLeague> leagues(StorageService storage) {
    // Sports Trak off: no games anywhere (Home row, launcher, Multiview).
    if (storage.getSportsOff()) return const [];
    final follows = SportsFollows.load(storage);
    return <String, SportsLeague>{
      for (final l in savedSportsLeagues(storage)) l.id: l,
      for (final t in follows.teams)
        if (sportsLeagueById(t.leagueId) case final l?) l.id: l,
    }.values.toList();
  }

  /// When the next game in [leagues] starts today (the TV launcher's live row
  /// checks again then). One already due but not started yet counts: its
  /// start is in the past.
  static Future<DateTime?> nextStart(StorageService storage) async {
    final list = leagues(storage);
    if (list.isEmpty) return null;
    final games =
        await SportsService.instance.gamesForDay(list, DateTime.now());
    DateTime? next;
    for (final g in games) {
      if (g.state != GameState.pre) continue;
      if (next == null || g.start.isBefore(next)) next = g.start;
    }
    return next;
  }

  static Future<List<LiveGameChannel>> _games({
    required StorageService storage,
    required PlaylistManager playlist,
    required EpgService epg,
    required bool liveOnly,
    bool match = true,
  }) async {
    final fake = debugGames;
    if (fake != null) return fake(match);
    final list = leagues(storage);
    if (list.isEmpty) return const [];
    final games = (await SportsService.instance
            .gamesForDay(list, DateTime.now()))
        .where((g) => !liveOnly || g.state == GameState.live)
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    if (games.isEmpty) return const [];
    if (!match) {
      return [
        for (final g in games) (game: g, matches: const <ChannelMatch>[])
      ];
    }
    final matcher = SportsChannelMatcher.shared(epg);
    await playlist.ensureLiveChannelsLoaded();
    await matcher.prepare(playlist.sportsChannels(),
        hidden: playlist.sportsHiddenChannels());
    final matches =
        await matcher.matchDay(games, SportsChannelPicks.load(storage));
    return [
      for (final g in games)
        if (matches[SportsChannelPicks.eventKey(g)] case final m?
            when m.isNotEmpty)
          (game: g, matches: m)
        else if (!liveOnly)
          (game: g, matches: const <ChannelMatch>[]),
    ];
  }

  /// The viewer chose [channel] for [game]: saved as that game's pick, so
  /// Sports Trak, the player side panel and this picker list it first.
  static Future<void> rememberPick(
      StorageService storage, SportsGame game, Channel channel) async {
    final picks = SportsChannelPicks.load(storage);
    if (picks.channelIdFor(game) == channel.id) return;
    await picks.pickForGame(game, channel.id);
  }

  /// [live] narrowed to [query] (game title or any of its channels' names).
  static List<LiveGameChannel> search(
      List<LiveGameChannel> live, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return live;
    return [
      for (final l in live)
        if (l.game.title.toLowerCase().contains(q) ||
            l.matches.any((m) => m.channel.name.toLowerCase().contains(q)))
          l,
    ];
  }

  /// "Avalanche at Flyers · 2nd 12:10" (golf/racing: the event's title) —
  /// no score, so Sports Trak's hide-scores setting is never crossed.
  static String label(SportsGame g) {
    final status = g.statusText.trim();
    return status.isEmpty ? g.title : '${g.title} · $status';
  }
}
