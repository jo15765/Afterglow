import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/m3u_parser.dart';

/// A movie / series group NAME doesn't take live channels out of Live TV
/// (Dwayne, Discord 2026-12-06, LOG-YJRPX8: Group Management listed live
/// groups like "UK| APPLE TV+ SERIES RAW" under TV Shows; the load said
/// "shows 71 (71 episodes)").
const _list = '#EXTM3U\n'
    // Dwayne's shape: an Xtream panel's live links in groups named like
    // series / shows / movies.
    '#EXTINF:-1 tvg-id="atv1" group-title="UK| APPLE TV+ SERIES RAW",UK| SEVERANCE 24/7\n'
    'http://panel.example:8080/user/pass/1001\n'
    '#EXTINF:-1 tvg-id="bbc1" group-title="UK| BBC IPLAYER SERIES RAW",UK| EASTENDERS 24/7\n'
    'http://panel.example:8080/live/user/pass/1002.ts\n'
    '#EXTINF:-1 group-title="UK| REALITY SHOW TV RAW",UK| LOVE ISLAND 24/7\n'
    'http://panel.example:8080/live/user/pass/1003.m3u8\n'
    '#EXTINF:-1 group-title="UK| SKY MOVIES",UK| SKY CINEMA PREMIERE\n'
    'http://panel.example:8080/user/pass/1004\n'
    // iptv-org style: a FAST "Movies" group of live HLS channels.
    '#EXTINF:-1 group-title="Movies",Pluto Action Movies\n'
    'https://fast.example/channels/action/master.m3u8?token=x\n'
    // Real on-demand entries stay where they were.
    '#EXTINF:-1 group-title="EN Movies",Heat (1995)\n'
    'https://cdn.example/films/heat.mp4\n'
    '#EXTINF:-1 group-title="TV Shows",Some Show S01E02\n'
    'https://cdn.example/shows/some-show-s01e02.mkv\n'
    '#EXTINF:-1 group-title="UK| SERIES",Another Show S02 E03\n'
    'http://panel.example:8080/series/user/pass/2001.mkv\n'
    '#EXTINF:-1 group-title="VOD",A Film Without Extension\n'
    'http://panel.example:8080/movie/user/pass/3001\n'
    '#EXTINF:-1 group-title="Series HLS",Third Show 1x04\n'
    'https://vod.example/third-show/1x04/index.m3u8\n'
    '#EXTINF:-1 group-title="Movies",Server Film\n'
    'http://media.example:8096/Videos/abc123/stream?static=true\n'
    // A live group stays live.
    '#EXTINF:-1 group-title="UK| NEWS",BBC News\n'
    'http://panel.example:8080/user/pass/4001\n';

void main() {
  final entries = M3uParser.parse(_list, playlistId: 'p');
  Map<String, bool> liveByName() => {for (final c in entries) c.name: c.isLive};

  test('live links in movie / series groups are live channels', () {
    final live = liveByName();
    expect(live['UK| SEVERANCE 24/7'], isTrue);
    expect(live['UK| EASTENDERS 24/7'], isTrue);
    expect(live['UK| LOVE ISLAND 24/7'], isTrue);
    expect(live['UK| SKY CINEMA PREMIERE'], isTrue);
    expect(live['Pluto Action Movies'], isTrue);
    expect(live['BBC News'], isTrue);
  });

  test('files, Xtream on-demand links and episodes stay on demand', () {
    final live = liveByName();
    expect(live['Heat (1995)'], isFalse);
    expect(live['Some Show S01E02'], isFalse);
    expect(live['Another Show S02 E03'], isFalse);
    expect(live['A Film Without Extension'], isFalse);
    expect(live['Third Show 1x04'], isFalse);
    expect(live['Server Film'], isFalse);
  });

  test('the tabs and Group Management lists follow the same rule', () {
    final list = M3uList(entries);
    expect(list.groupsOf['tv']!.keys, [
      'UK| APPLE TV+ SERIES RAW',
      'UK| BBC IPLAYER SERIES RAW',
      'UK| REALITY SHOW TV RAW',
      'UK| SKY MOVIES',
      'Movies',
      'UK| NEWS',
    ]);
    expect(list.groupsOf['vod']!.keys, ['EN Movies', 'VOD', 'Movies']);
    expect(list.groupsOf['series']!.keys,
        ['TV Shows', 'UK| SERIES', 'Series HLS']);
    // Every entry lands on the tab its own flag says.
    for (final c in entries) {
      expect(list.byTab['tv']!.contains(c), c.isLive, reason: c.name);
    }
  });

  test('a cache written before keeps the same answer', () {
    for (final c in entries) {
      expect(M3uParser.withCatalogType(c).isLive, c.isLive, reason: c.name);
    }
  });

  test('onDemandLink reads the path, not the query or the host', () {
    expect(M3uParser.onDemandLink('https://a.example/x/film.MKV?t=1'), isTrue);
    expect(
        M3uParser.onDemandLink('https://a.example/live.m3u8?f=a.mp4'), isFalse);
    expect(M3uParser.onDemandLink('https://a.example/stream.ts'), isFalse);
    expect(M3uParser.onDemandLink('http://host.example'), isFalse);
    expect(M3uParser.onDemandLink('http://h.example/u/p/123'), isFalse);
  });

  test('liveLink: live stream shapes only', () {
    expect(M3uParser.liveLink('http://h.example:8080/u/p/123'), isTrue);
    expect(M3uParser.liveLink('http://h.example/live/u/p/9.ts'), isTrue);
    expect(M3uParser.liveLink('https://f.example/a/master.m3u8?x=1'), isTrue);
    expect(M3uParser.liveLink('http://d.example/proxy/ts/stream/abc'), isTrue);
    // Extension-less links that say nothing stay with their group.
    expect(M3uParser.liveLink('https://example.test/film'), isFalse);
    expect(M3uParser.liveLink('https://cdn.example/play/abc/def/ghi'), isFalse);
    expect(M3uParser.liveLink('http://h.example'), isFalse);
  });

  test('an extension-less link in a movie group stays a film', () {
    final films = M3uParser.parse(
        '#EXTM3U\n'
        '#EXTINF:-1 group-title="Movies",Film\n'
        'https://example.test/film\n',
        playlistId: 'p');
    expect(films.single.isLive, isFalse);
  });
}
