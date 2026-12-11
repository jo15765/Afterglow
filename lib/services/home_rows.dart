import 'storage_service.dart';

enum HomeRowKind {
  games('games', "Today's games"),

  continueWatching('continue', 'Continue Watching'),

  hubContinue('hub_continue', 'Continue Watching · Media Hub'),
  watchList('watchlist', 'Watch list'),
  recentChannels('recent', 'Recent channels'),
  favourites('favourites', 'Favourite channels'),
  newMovies('new_movies', 'New movies'),
  newShows('new_shows', 'New TV shows'),

  collections('collections', 'Collections'),

  hubRows('hub_rows', 'Media Hub rows');

  const HomeRowKind(this.id, this.title);

  final String id;

  final String title;
}

class HomeRows {
  HomeRows(this.order, this.hidden);

  final List<HomeRowKind> order;
  final Set<HomeRowKind> hidden;

  List<HomeRowKind> get visible => [
        for (final k in order)
          if (!hidden.contains(k)) k
      ];

  static HomeRows parse(List<String>? saved) {
    final byId = {for (final k in HomeRowKind.values) k.id: k};
    final order = <HomeRowKind>[];
    final hidden = <HomeRowKind>{};
    for (final raw in saved ?? const <String>[]) {
      final off = raw.startsWith('-');
      final kind = byId[off ? raw.substring(1) : raw];
      if (kind == null || order.contains(kind)) continue;
      order.add(kind);
      if (off) hidden.add(kind);
    }
    for (final k in HomeRowKind.values) {
      if (order.contains(k)) continue;
      final cw = order.indexOf(HomeRowKind.continueWatching);
      final hc = order.indexOf(HomeRowKind.hubContinue);
      if (k == HomeRowKind.hubContinue && cw >= 0) {

        order.insert(cw + 1, k);
        if (hidden.contains(HomeRowKind.continueWatching)) hidden.add(k);
      } else if (k == HomeRowKind.watchList && cw >= 0) {

        order.insert((hc == cw + 1 ? hc : cw) + 1, k);
      } else if (k == HomeRowKind.hubRows &&
          order.contains(HomeRowKind.collections)) {

        order.insert(order.indexOf(HomeRowKind.collections) + 1, k);
      } else if (k == HomeRowKind.collections && cw >= 0) {

        final wl = order.indexOf(HomeRowKind.watchList);
        order.insert([cw, hc, wl].reduce((a, b) => a > b ? a : b) + 1, k);
      } else {
        order.add(k);
      }
    }
    return HomeRows(order, hidden);
  }

  List<String> get encoded =>
      [for (final k in order) hidden.contains(k) ? '-${k.id}' : k.id];

  static HomeRows load(StorageService storage) => parse(storage.getHomeRows());

  Future<void> save(StorageService storage) => storage.setHomeRows(encoded);

  void move(HomeRowKind kind, int by) {
    final shown = visible;
    final i = shown.indexOf(kind);
    final j = i + by;
    if (i < 0 || j < 0 || j >= shown.length) return;
    final other = shown[j];
    final a = order.indexOf(kind), b = order.indexOf(other);
    order[a] = other;
    order[b] = kind;
  }

  void setHidden(HomeRowKind kind, bool hide) =>
      hide ? hidden.add(kind) : hidden.remove(kind);
}
