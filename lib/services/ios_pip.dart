import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/channel.dart';
import '../utils/desktop_platform.dart';

class IosPip {
  static const _channel = MethodChannel('vespertv/pip');
  static bool _listening = false;

  static void Function(bool restore, double position)? onStopped;

  static bool get available => Platform.isIOS && !isAppleTv;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'stopped') return;
      final args = (call.arguments as Map?) ?? const {};
      onStopped?.call(
          args['restore'] == true, (args['position'] as num?)?.toDouble() ?? 0);
    });
  }

  static Future<String?> start({
    required String url,
    required bool live,
    double position = 0,
    Map<String, String> headers = const {},
  }) async {
    _listen();
    try {
      return await _channel.invokeMethod<String>('start', {
        'url': url,
        'live': live,
        'position': position,
        'headers': headers,
      });
    } on PlatformException catch (e) {
      return 'platform: ${e.code}';
    } on MissingPluginException {
      return 'missing-plugin';
    }
  }

  static Future<double> stop() async {
    try {
      return (await _channel.invokeMethod<num>('stop'))?.toDouble() ?? 0;
    } on PlatformException {
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }

  static String? urlFor(Channel channel) =>
      linkFor(channel.url, live: channel.isLive && !channel.transientPlayback);

  @visibleForTesting
  static String? linkFor(String url, {required bool live}) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return null;
    final path = uri.path.toLowerCase();
    if (live) {
      if (path.endsWith('.m3u8')) return url;
      final segments =
          uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
      if (path.endsWith('.ts')) {

        if (segments.length == 4 && segments.first == 'live') {
          return uri
              .replace(
                  path: '${uri.path.substring(0, uri.path.length - 3)}.m3u8')
              .toString();
        }
        return null;
      }

      if (segments.length == 3 && int.tryParse(segments.last) != null) {
        return uri.replace(pathSegments: [
          'live',
          ...segments.take(2),
          '${segments.last}.m3u8'
        ]).toString();
      }
      return url;
    }
    const unplayable = ['.mkv', '.avi', '.webm', '.ts', '.flv', '.wmv'];
    if (unplayable.any(path.endsWith)) return null;
    return url;
  }
}
