import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import '../models/sports.dart';
import 'epg_service.dart';
import 'multiview_sports.dart';
import 'playlist_manager.dart';
import 'sports_channel_library.dart';
import 'sports_channel_matcher.dart';
import 'sports_service.dart';
import 'storage_service.dart';

/// A game Sports Trak found on a live channel, with that game's sources
/// (best first, the playing channel among them).
///
/// One store for the full-screen players (Android's and the Apple TV /
/// iPhone / computers one): the side panel's This game tab opens on it at
/// once, and the Game stats option (Kal-el23, Discord, 2026-12-05: "access
/// the stats directly" while watching a game) shows while the channel
/// playing has one. Each channel's last lookup is kept, found or not, so
/// going back to a channel needs no new lookup and a channel with no game
/// isn't matched again on every press.
class PlayingGame {
  PlayingGame(this.channelId, this.game, this.sources, {DateTime? at})
      : at = at ?? DateTime.now();

  final String channelId;
  final SportsGame game;
  final List<ChannelMatch> sources;
  final DateTime at;

  /// Each channel's last lookup, the most recent last.
  static final Map<String, ({PlayingGame? found, DateTime at})> _checked = {};
  static const _kept = 16;
  static final Map<String, Future<void>> _running = {};

  /// Ticks when a channel's game appears, changes or goes away (a lookup
  /// that finds the same game again doesn't): the players show or hide
  /// their Game stats option.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  /// The game last found on [channelId], when that lookup is younger than
  /// [maxAge]; null when none was found or it wasn't looked up.
  static PlayingGame? on(String channelId,
      {Duration maxAge = const Duration(hours: 4)}) {
    final last = _checked[channelId];
    if (last == null || DateTime.now().difference(last.at) >= maxAge) {
      return null;
    }
    return last.found;
  }

  /// Saves a lookup of [channelId]: [found] ([gameOnChannel]'s answer) or
  /// none. Returns what [on] now gives for it.
  static PlayingGame? record(String channelId,
      ({SportsGame game, List<ChannelMatch> sources})? found) {
    final before = _checked.remove(channelId)?.found;
    final now = DateTime.now();
    final playing = found == null
        ? null
        : PlayingGame(channelId, found.game, found.sources, at: now);
    _checked[channelId] = (found: playing, at: now);
    while (_checked.length > _kept) {
      _checked.remove(_checked.keys.first);
    }
    String? key(SportsGame? g) =>
        g == null ? null : SportsChannelPicks.eventKey(g);
    if (key(found?.game) != key(before?.game)) changes.value++;
    return playing;
  }

  /// [channelId]'s game is no longer known (the side panel's Choose a
  /// different channel replaced its sources).
  static void forget(String channelId) {
    if (_checked.remove(channelId)?.found != null) changes.value++;
  }

  /// Looks up the game on live [channel] unless its last lookup (found or
  /// not) is younger than [maxAge]. One lookup per channel at a time; never
  /// throws (a failed lookup isn't saved, so the next call tries again).
  static Future<void> check(
    Channel channel, {
    required StorageService storage,
    required PlaylistManager playlist,
    required EpgService epg,
    Duration maxAge = const Duration(minutes: 1),
  }) {
    if (!channel.isLive) return Future<void>.value();
    final last = _checked[channel.id];
    if (last != null && DateTime.now().difference(last.at) < maxAge) {
      return Future<void>.value();
    }
    return _running[channel.id] ??= () async {
      try {
        final found =
            await find(channel, storage: storage, playlist: playlist, epg: epg);
        record(channel.id, found);
        debugPrint('PlayingGame: ${channel.name}: '
            '${found == null ? 'no game' : found.game.title}');
      } catch (e) {
        debugPrint('PlayingGame: ${channel.name}: lookup failed: $e');
      } finally {
        _running.remove(channel.id);
      }
    }();
  }

  /// Games a channel may be showing now: live, or starting within 30 min
  /// (the pre-game show).
  static List<SportsGame> nearby(Iterable<SportsGame> games, DateTime now) => [
        for (final g in games)
          if (g.state == GameState.live ||
              (g.state == GameState.pre &&
                  g.start.difference(now) < const Duration(minutes: 30)))
            g,
      ];

  /// The side panel's lookup for one channel: the [nearby] games of the
  /// viewer's leagues (none with Sports Trak off), matched like Sports
  /// Trak's cards (added sources merged), then [gameOnChannel]. The
  /// matcher is skipped when no game is near.
  static Future<({SportsGame game, List<ChannelMatch> sources})?> find(
    Channel channel, {
    required StorageService storage,
    required PlaylistManager playlist,
    required EpgService epg,
  }) async {
    final leagues = MultiviewSports.leagues(storage);
    if (leagues.isEmpty) return null;
    final now = DateTime.now();
    final games = await SportsService.instance.gamesForDay(leagues, now);
    final near = nearby(games, now);
    if (near.isEmpty) return null;
    final matcher = SportsChannelMatcher.shared(epg);
    await playlist.ensureLiveChannelsLoaded();
    final channels = playlist.sportsChannels();
    await matcher.prepare(channels, hidden: playlist.sportsHiddenChannels());
    final picks = SportsChannelPicks.load(storage);
    final matches = await matcher.matchDay(near, picks);
    SportsChannelLists(storage)
        .mergeAddedSources(near, matches, channels, picks);
    return gameOnChannel(channel, near, matches);
  }

  @visibleForTesting
  static void debugReset() {
    _checked.clear();
    _running.clear();
  }
}
