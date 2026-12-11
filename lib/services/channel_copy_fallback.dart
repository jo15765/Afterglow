import '../models/channel.dart';
import '../utils/channel_name_matching.dart';

class ChannelCopyFallback {
  String? _channelId;
  DateTime _startedAt = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<String> _tried = {};

  static final Map<String, int> _failures = {};

  static const _window = Duration(minutes: 2);

  static void recordFailure(String url) {
    if (url.isEmpty) return;
    _failures[url] = (_failures[url] ?? 0) + 1;
    if (_failures.length > 500) _failures.remove(_failures.keys.first);
  }

  static int failuresOf(String url) => _failures[url] ?? 0;

  static final _qualityWord = RegExp(
      r'(?<![\w+])(8K|4K|UHD|FHD|1080P|HD|720P|SD)(?![\w+])',
      caseSensitive: false);

  static int qualityRank(String name) {
    var rank = -1;
    for (final m in _qualityWord.allMatches(name)) {
      final r = switch (m[1]!.toUpperCase()) {
        '8K' => 6,
        '4K' || 'UHD' => 5,
        'FHD' || '1080P' => 4,
        'HD' || '720P' => 3,
        _ => 1,
      };
      if (r > rank) rank = r;
      if (rank == 6) break;
    }
    return rank < 0 ? 2 : rank;
  }

  static List<Channel> copiesOf(Channel channel, Iterable<Channel> pool,
      {int Function(Channel)? rank}) {

    final key = channelCopyKey(channel.name);
    if (key.isEmpty) return const [];
    final score = rank ?? (Channel c) => qualityRank(c.sourceName);

    final probe = channelCopyProbe(key);
    final copies = [
      for (final c in pool)
        if (c.id != channel.id &&
            c.url != channel.url &&
            c.url.isNotEmpty &&
            channelCopyMayMatch(c.name, probe) &&
            channelCopyKey(c.name) == key)
          c
    ];
    int value(Channel c) => score(c) * 10 - failuresOf(c.url).clamp(0, 9);
    copies.sort((a, b) => value(b).compareTo(value(a)));
    return copies;
  }

  Channel? next(Channel channel, List<Channel> candidates, {DateTime? now}) {
    if (!channel.isLive || channel.transientPlayback) return null;
    final at = now ?? DateTime.now();
    if (_channelId != channel.id || at.difference(_startedAt) > _window) {
      _channelId = channel.id;
      _startedAt = at;
      _tried.clear();
    }
    _tried.add(channel.url);
    recordFailure(channel.url);
    for (final c in candidates) {
      if (_tried.add(c.url)) return c;
    }
    return null;
  }
}
