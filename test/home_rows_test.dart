import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/home_rows.dart';

void main() {
  test('a new viewer gets every row in the default order', () {
    final rows = HomeRows.parse(null);

    expect(rows.visible, [
      HomeRowKind.games,
      HomeRowKind.continueWatching,
      HomeRowKind.hubContinue,
      HomeRowKind.watchList,
      HomeRowKind.collections,
      HomeRowKind.hubRows,
      HomeRowKind.recentChannels,
      HomeRowKind.favourites,
      HomeRowKind.newMovies,
      HomeRowKind.newShows,
    ]);
    expect(rows.hidden, isEmpty);
  });

  test('saved order and hidden rows round-trip; unknown ids are dropped', () {
    final rows = HomeRows.parse(['favourites', '-games', 'bogus', 'recent']);
    expect(rows.order.take(3), [
      HomeRowKind.favourites,
      HomeRowKind.games,
      HomeRowKind.recentChannels
    ]);
    expect(rows.hidden, {HomeRowKind.games});

    expect(rows.visible, contains(HomeRowKind.newShows));
    final continueAt = rows.order.indexOf(HomeRowKind.continueWatching);

    expect(rows.order[continueAt + 1], HomeRowKind.hubContinue);
    expect(rows.order[continueAt + 2], HomeRowKind.watchList);
    expect(rows.order[continueAt + 3], HomeRowKind.collections);

    expect(rows.order[continueAt + 4], HomeRowKind.hubRows);
    expect(HomeRows.parse(rows.encoded).encoded, rows.encoded);
  });

  test('moving skips hidden rows and stops at the ends', () {
    final rows = HomeRows.parse([
      'games',
      '-continue',
      '-new_episodes',
      '-watchlist',
      '-collections',
      '-hub_rows',
      'recent',
      'favourites',
      'new_movies',
      'new_shows'
    ]);
    rows.move(HomeRowKind.recentChannels, -1);
    expect(rows.visible.first, HomeRowKind.recentChannels);
    rows.move(HomeRowKind.recentChannels, -1);
    expect(rows.visible.first, HomeRowKind.recentChannels);
    rows.move(HomeRowKind.newShows, 1);
    expect(rows.visible.last, HomeRowKind.newShows);
    expect(rows.hidden, {
      HomeRowKind.continueWatching,

      HomeRowKind.hubContinue,
      HomeRowKind.watchList,
      HomeRowKind.collections,
      HomeRowKind.hubRows
    });
  });

  test('the old New episodes row is dropped (a NEW tag on Continue Watching)',
      () {
    final rows = HomeRows.parse(
        ['games', 'continue', 'new_episodes', '-watchlist', 'recent']);
    expect(rows.encoded, isNot(contains('new_episodes')));
    expect(rows.order.take(4), [
      HomeRowKind.games,
      HomeRowKind.continueWatching,
      HomeRowKind.hubContinue,
      HomeRowKind.watchList,
    ]);
    expect(rows.order, contains(HomeRowKind.recentChannels));
    expect(rows.hidden, {HomeRowKind.watchList});
  });

  group('Media Hub Continue Watching (its own row, 2026-12-06)', () {
    test('comes in right under Continue Watching, wherever it was moved', () {
      final rows = HomeRows.parse([
        'games',
        'recent',
        'favourites',
        'continue',
        'watchlist',
        'collections',
        'hub_rows',
        'new_movies',
        'new_shows',
      ]);
      final at = rows.order.indexOf(HomeRowKind.continueWatching);
      expect(rows.order[at + 1], HomeRowKind.hubContinue);
      expect(rows.order[at + 2], HomeRowKind.watchList);
      expect(rows.hidden, isEmpty);

      rows.setHidden(HomeRowKind.hubContinue, true);
      final back = HomeRows.parse(rows.encoded);
      expect(back.hidden, {HomeRowKind.hubContinue});
      expect(back.visible, contains(HomeRowKind.continueWatching));
      expect(back.encoded, rows.encoded);
    });

    test('hidden when Continue Watching was hidden (it showed these too)', () {
      final rows = HomeRows.parse(['-continue', 'watchlist', 'recent']);
      expect(rows.order.take(3), [
        HomeRowKind.continueWatching,
        HomeRowKind.hubContinue,
        HomeRowKind.watchList,
      ]);
      expect(rows.hidden,
          containsAll([HomeRowKind.continueWatching, HomeRowKind.hubContinue]));

      rows.setHidden(HomeRowKind.hubContinue, false);
      final back = HomeRows.parse(rows.encoded);
      expect(back.visible, contains(HomeRowKind.hubContinue));
      expect(back.hidden, contains(HomeRowKind.continueWatching));
    });

    test('a saved list already holding it keeps its place', () {
      final rows = HomeRows.parse(
          ['hub_continue', 'games', 'continue', 'watchlist', '-recent']);
      expect(rows.order.first, HomeRowKind.hubContinue);
      expect(rows.order.indexOf(HomeRowKind.continueWatching), 2);
      expect(rows.hidden, {HomeRowKind.recentChannels});
    });
  });
}
