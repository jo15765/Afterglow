import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class EspnBackoffException implements Exception {
  EspnBackoffException(this.until, {this.status});
  final DateTime until;

  final int? status;

  bool get refused => status == 403;

  @override
  String toString() => refused
      ? 'ESPN refused this connection (HTTP 403), paused until $until'
      : 'ESPN asked us to slow down, paused until $until';
}

class EspnBackoff {
  EspnBackoff({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const firstWait = Duration(seconds: 90);
  static const minWait = Duration(seconds: 30);
  static const maxWait = Duration(minutes: 15);

  final DateTime Function() _now;
  DateTime? _until;
  int _strikes = 0;
  int? _status;
  bool _probe = false;

  void probeIfRefused() {
    if (blocked && _status == 403) _probe = true;
  }

  bool get blocked {
    final until = _until;
    return until != null && _now().isBefore(until);
  }

  DateTime? get blockedUntil => blocked ? _until : null;

  static bool isSlowDown(int status) => status == 429 || status == 403;

  Future<http.Response> get(http.Client client, Uri url,
      {Duration timeout = const Duration(seconds: 15)}) async {
    final until = _until;
    if (until != null && _now().isBefore(until)) {
      if (!_probe) throw EspnBackoffException(until, status: _status);
      _probe = false;
      debugPrint('SportsService: ESPN refused this connection earlier; '
          'trying once again');
    }
    final response = await client.get(url).timeout(timeout);
    if (isSlowDown(response.statusCode)) {
      throw EspnBackoffException(_note(response), status: _status);
    }
    if (response.statusCode == 200) {
      _strikes = 0;

      _until = null;
      _status = null;
    }
    return response;
  }

  DateTime _note(http.Response response) {
    final already = blocked;
    if (!already) _strikes++;
    _status = response.statusCode;
    final header = int.tryParse(response.headers['retry-after'] ?? '');
    final Duration wait;
    if (header != null) {
      wait =
          Duration(seconds: header.clamp(minWait.inSeconds, maxWait.inSeconds));
    } else {
      wait = Duration(
          seconds: math.min(maxWait.inSeconds,
              firstWait.inSeconds * (1 << math.min(_strikes - 1, 4))));
    }
    var until = _now().add(wait);
    final current = _until;
    if (already && current != null && current.isAfter(until)) until = current;
    _until = until;
    debugPrint('SportsService: ESPN asked us to slow down '
        '(HTTP ${response.statusCode}), pausing ESPN requests for '
        '${wait.inSeconds} s (strike $_strikes)');
    return until;
  }
}
