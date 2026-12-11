import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/channel.dart';
import 'subtitle_tracks.dart';

class VodBuffering {
  static const _stats = MethodChannel('vespertv/stats');

  static bool appliesTo(Channel channel) =>
      !channel.isLive && !channel.transientPlayback;

  static int liveBufferMs = 0;

  static bool readAhead = true;

  static Future<void> setLiveBufferDefault(int ms) async {
    liveBufferMs = ms;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _stats.invokeMethod<void>('setLiveBufferDefault', {'ms': ms});
    } on MissingPluginException {

    } on PlatformException catch (e) {
      debugPrint('LiveBuffer: configuration failed (${e.code})');
    }
  }

  static Future<void> configure(
      VideoPlayerHdrController controller, Channel channel) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final playerId = SubtitleTracks.playerIdOf(controller);
      await _stats.invokeMethod<void>('setOnDemandBuffering', {
        'playerId': playerId,
        'on': appliesTo(channel),
      });

      final live = channel.isLive && !channel.transientPlayback;
      if (live) {
        debugPrint('LiveBuffer: mode ${switch (liveBufferMs) {
          < 0 => 'gradual',
          0 => 'off',
          _ => '$liveBufferMs ms',
        }}');
      }
      await _stats.invokeMethod<void>('setLiveBuffer', {
        'playerId': playerId,
        'ms': live ? liveBufferMs : 0,
      });
    } on MissingPluginException {

    } on PlatformException catch (e) {
      debugPrint('VodBuffer: configuration failed (${e.code})');
    }
  }

  static Future<void> configureTile(
      VideoPlayerHdrController controller, Channel channel) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!channel.isLive || channel.transientPlayback) return;
    try {
      await _stats.invokeMethod<void>('setLiveBuffer', {
        'playerId': SubtitleTracks.playerIdOf(controller),
        'ms': -1,
      });
    } on MissingPluginException {

    } on PlatformException catch (e) {
      debugPrint('LiveBuffer: tile configuration failed (${e.code})');
    }
  }
}
