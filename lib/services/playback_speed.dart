import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'subtitle_tracks.dart';

/// Playback speed for what isn't live (Jfrsn, Discord 2026-12-07: "Don't
/// want to sit through a 3 hour nfl game"): movies, episodes, recordings,
/// downloads, catch-up. Every player shares these rules; applying the speed
/// to its engine is the player's part.
///
/// One speed at a time, tied to what it was picked for: anything else that
/// plays starts at 1x. A show's next episode keeps it, and so does a
/// catch-up channel through its skips and programmes. Live TV (the Live
/// pause copy included) is never anything but 1x, and Multiview tiles never
/// ask. Not saved: a new run of the app starts at 1x.
class PlaybackSpeed extends ChangeNotifier {
  PlaybackSpeed._();

  static final instance = PlaybackSpeed._();

  static const normal = 1.0;
  static const choices = [0.75, normal, 1.25, 1.5, 2.0, 3.0];

  static bool offeredFor(Channel? channel) =>
      channel != null && !channel.isLive;

  /// "1x", "1.25x".
  static String label(double speed) =>
      speed == speed.roundToDouble() ? '${speed.round()}x' : '${speed}x';

  static final _catchupOfLive = RegExp('^${Channel.catchupPrefix}(.+)_\\d+\$');

  /// What a speed belongs to: a show's episodes share one, so does a
  /// catch-up channel; anything else is its own.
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

  /// The speed [channel] plays at.
  double speedFor(Channel? channel) =>
      offeredFor(channel) && keyOf(channel!) == _key ? _speed : normal;

  /// [channel] starts (every start, live ones too): the speed for it.
  /// [queue] holds the episodes that follow one another, for shows whose
  /// ids don't say so.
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

  /// The player closed: a show keeps its speed for its next episode,
  /// everything else starts again at 1x.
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
