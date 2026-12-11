import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'subtitle_tracks.dart';

class PlaybackSpeed extends ChangeNotifier {
  PlaybackSpeed._();

  static final instance = PlaybackSpeed._();

  static const normal = 1.0;
  static const choices = [0.75, normal, 1.25, 1.5, 2.0, 3.0];

  static bool offeredFor(Channel? channel) =>
      channel != null && !channel.isLive;

  static String label(double speed) =>
      speed == speed.roundToDouble() ? '${speed.round()}x' : '${speed}x';

  static final _catchupOfLive = RegExp('^${Channel.catchupPrefix}(.+)_\\d+\$');

  @visibleForTesting
  static String keyOf(Channel channel) {
    final raw = channel.rawId;
    if (Channel.isCatchupId(raw)) {
      final live = _catchupOfLive.firstMatch(raw)?.group(1) ?? raw;
      return 'catchup:${channel.playlistId}::$live';
    }
    if (raw.startsWith('xt_ep_') || raw.startsWith('arc_ep_')) {
      return 'show:${SubtitleTracks.seriesKeyOf(channel)}';
    }
    return 'title:${channel.id}';
  }

  String? _key;
  String? _id;
  double _speed = normal;

  double speedFor(Channel? channel) =>
      offeredFor(channel) && keyOf(channel!) == _key ? _speed : normal;

  double playing(Channel channel, {List<Channel>? queue}) {
    final key = keyOf(channel);
    final carries = key == _key ||
        (queue != null &&
            queue.any((c) => c.id == _id) &&
            queue.any((c) => c.id == channel.id));
    _key = key;
    _id = channel.id;
    if (!carries || !offeredFor(channel)) _set(normal);
    return _speed;
  }

  void pick(Channel channel, double speed) {
    if (!offeredFor(channel)) return;
    _key = keyOf(channel);
    _id = channel.id;
    _set(speed);
  }

  void closed() {
    if (!(_key?.startsWith('show:') ?? false)) reset();
  }

  void reset() {
    _key = null;
    _id = null;
    _set(normal);
  }

  void _set(double speed) {
    if (speed == _speed) return;
    _speed = speed;
    notifyListeners();
  }
}
