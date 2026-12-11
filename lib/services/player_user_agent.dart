import 'package:package_info_plus/package_info_plus.dart';
import 'package:video_player_android/video_player_android.dart'
    show AndroidVideoPlayer;

class PlayerUserAgent {
  PlayerUserAgent._();

  static const exoPlayerLib = '1.9.2';

  static String forVersion(String version) =>
      'AfterglowTV/$version (Linux; Android) ExoPlayerLib/$exoPlayerLib';

  static String get value => AndroidVideoPlayer.defaultUserAgent;

  static Future<void> init() async {
    var version = '';
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    AndroidVideoPlayer.defaultUserAgent = version.isEmpty
        ? 'AfterglowTV (Linux; Android) ExoPlayerLib/$exoPlayerLib'
        : forVersion(version);
  }
}
