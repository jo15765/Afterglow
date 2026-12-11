import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import 'subtitle_tracks.dart';

class LiveReconnectLog {
  LiveReconnectLog(this._current);

  static const _stats = MethodChannel('vespertv/stats');

  final VideoPlayerHdrController? Function() _current;
  Timer? _timer;
  int? _playerId;
  int _seen = 0;
  String? _lastNote;
  int _stallsSeen = 0;
  int _splicesSeen = 0;
  int _jumpsSeen = 0;
  bool? _slow;
  int _polls = 0;

  void start() {

    if (kIsWeb || !Platform.isAndroid) return;
    _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => _poll());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  void _logBuffer(Map<Object?, Object?> m) {
    final buffered = ((m['bufferedMs'] as num?)?.toInt() ?? 0) / 1000;
    final stalls = (m['stalls'] as num?)?.toInt() ?? 0;
    final slow = m['cushionSlow'] == true;
    final gradual = m['gradual'] == true;
    final speed = (m['speed'] as num?)?.toDouble() ?? 1;
    final state = 'buffer ${buffered.toStringAsFixed(1)} s, '
        'speed ${speed.toStringAsFixed(2)}, freezes $stalls'
        '${gradual ? ', gradual' : ''}';
    if (stalls < _stallsSeen) _stallsSeen = 0;
    if (stalls > _stallsSeen) {
      final last = ((m['lastStallMs'] as num?)?.toInt() ?? 0) / 1000;
      debugPrint('LiveBuffer: freeze ${last.toStringAsFixed(1)} s '
          '(+${stalls - _stallsSeen} since last check); $state');
      _stallsSeen = stalls;
    }
    if (gradual && slow != _slow && (_slow != null || slow)) {
      debugPrint(slow
          ? 'LiveBuffer: reserve low, building at 96 %; $state'
          : 'LiveBuffer: reserve ok, normal speed; $state');
    }
    _slow = slow;
    if (++_polls % 6 == 0) debugPrint('LiveBuffer: $state');
  }

  void _logSplices(Map<Object?, Object?> m) {
    final splices = (m['tsSplices'] as num?)?.toInt() ?? 0;
    final jumps = (m['tsJumps'] as num?)?.toInt() ?? 0;
    if (splices < _splicesSeen || jumps < _jumpsSeen) {
      _splicesSeen = 0;
      _jumpsSeen = 0;
    }
    if (splices == _splicesSeen && jumps == _jumpsSeen) return;
    debugPrint('TsSplice: $splices source switch(es), $jumps time jump(s) '
        'smoothed over on this stream');
    _splicesSeen = splices;
    _jumpsSeen = jumps;
  }

  Future<void> _poll() async {
    final c = _current();
    if (c == null || !c.value.isInitialized) return;
    final id = SubtitleTracks.playerIdOf(c);
    try {
      final m = await _stats
          .invokeMapMethod<Object?, Object?>('getStats', {'playerId': id});
      final count = (m?['reconnects'] as num?)?.toInt();
      if (count == null) return;
      if (id != _playerId || count < _seen) {
        _playerId = id;
        _seen = 0;
        _stallsSeen = 0;
        _slow = null;
        _splicesSeen = 0;
        _jumpsSeen = 0;
      }
      _logSplices(m!);
      _logBuffer(m);

      final note = m['lastReconnect'] as String?;
      if (count > _seen || (note != null && note != _lastNote)) {
        debugPrint('LiveReconnect: $count on this stream, last $note');
        _seen = count;
        _lastNote = note;
      }
    } on MissingPluginException {
      dispose();
    } on PlatformException {

    }
  }
}
