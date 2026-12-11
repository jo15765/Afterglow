import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import 'subtitle_tracks.dart';
import 'vod_buffering.dart';

class VodStallLog {
  VodStallLog(this._current, {int? Function()? connections})
      : _connections = connections ?? (() => null);

  static const _stats = MethodChannel('vespertv/stats');

  final VideoPlayerHdrController? Function() _current;

  final int? Function() _connections;
  final _tracker = VodStallTracker();
  Timer? _timer;
  int? _readAheadAsked;

  void start() {

    if (kIsWeb || !Platform.isAndroid) return;
    _timer ??= Timer.periodic(VodStallTracker.every, (_) => _poll());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  static int? readAheadPlan(
      {required double fileMbps, required bool behind, required int? allowed}) {
    final big = fileMbps >= VodStallTracker.readAheadMbps;
    if (big) return (allowed ?? 3).clamp(1, 3);
    if (!behind || allowed == null || allowed < 2) return null;
    return allowed.clamp(2, 3);
  }

  Future<void> _readAhead(int id) async {
    final mbps = _tracker.fileMbps;
    if (mbps == null || _readAheadAsked == id) return;
    final big = mbps >= VodStallTracker.readAheadMbps;
    if (!big && !_tracker.downloadBehind) return;
    _readAheadAsked = id;
    if (!VodBuffering.readAhead) {
      debugPrint('VodBuffer: read-ahead off (Settings)');
      return;
    }
    final allowed = _connections();
    final most = readAheadPlan(fileMbps: mbps, behind: true, allowed: allowed);
    if (most == null) {
      debugPrint('VodBuffer: download slower than the file; read-ahead not '
          'used: ${allowed == null ? 'the connection limit of the source is unknown' : 'the subscription allows 1 connection'}');
      return;
    }
    final r = await _stats.invokeMapMethod<Object?, Object?>('setReadAhead', {
      'playerId': id,
      'on': true,
      'fileMbps': mbps,
      'maxConnections': most,
    });
    debugPrint(r?['on'] == true
        ? 'VodBuffer: read-ahead on${big ? '' : ' (download slower than the file)'}, '
            'up to $most connection${most == 1 ? '' : 's'}, ${r?['windowMb']} MB in memory'
        : 'VodBuffer: read-ahead not used: ${r?['reason'] ?? '?'}');
  }

  Future<void> _poll() async {
    final c = _current();
    if (c == null || !c.value.isInitialized) return;
    final id = SubtitleTracks.playerIdOf(c);
    try {
      final m = await _stats
          .invokeMapMethod<Object?, Object?>('getStats', {'playerId': id});
      if (m == null) return;
      final v = c.value;
      for (final line in _tracker.add(id, m,
          duration: v.duration, position: v.position, playing: v.isPlaying)) {
        debugPrint(line);
      }
      await _readAhead(id);
    } on MissingPluginException {
      dispose();
    } on PlatformException {

    }
  }
}

class VodStallTracker {
  static const every = Duration(seconds: 5);

  static const readAheadMbps = 40.0;

  double? get fileMbps => _fileMbps;

  bool get downloadBehind => _behind;
  bool _behind = false;

  int? _player;
  final _samples = <(int, int)>[];
  int _stalls = 0;
  int _seekWaits = 0;
  int _underruns = 0;
  int _loadErrors = 0;
  int _dropped = 0;
  int _polls = 0;
  bool _headerDone = false;
  double? _fileMbps;
  int _lastUnderrunLineMs = -1 << 40;
  int _lastDropLineMs = -1 << 40;
  String? _readAheadNote;

  List<String> add(int player, Map<Object?, Object?> m,
      {required Duration duration,
      Duration position = Duration.zero,
      bool playing = true}) {
    int n(String key) => (m[key] as num?)?.toInt() ?? 0;
    final now = n('nowMs');
    final lines = <String>[];
    if (player != _player) {

      _player = player;
      _samples.clear();
      _stalls = _seekWaits = _underruns = _loadErrors = _dropped = 0;
      _polls = 0;
      _headerDone = false;
      _fileMbps = null;
      _readAheadNote = null;
      _behind = false;
    }
    _polls++;
    _samples
      ..add((now, n('bytes')))
      ..removeWhere((s) => s.$1 < now - 70000);
    final buffered = _secs(n('bufferedMs'));

    final fileMbps = _fileMbps;
    final conns = n('readAheadConnections');
    final stored = m['readAheadOn'] == true && fileMbps != null && fileMbps > 0
        ? ' + ${_clock(Duration(seconds: (n('readAheadMb') * 8.388608 / fileMbps).round()))} read ahead'
            '${conns > 1 ? ' ($conns connections)' : ''}'
        : '';
    final note = m['readAheadNote'] as String?;
    if (note != null && note != _readAheadNote) {
      lines.add('VodBuffer: read-ahead $note');
    }
    _readAheadNote = note;

    final size = n('fileSizeBytes');
    if (!_headerDone &&
        ((size > 0 && duration > Duration.zero) || _polls >= 3)) {
      _headerDone = true;
      final cap = n('vodBufferMb') > 0
          ? 'buffer cap ${n('vodBufferMb')} MB (movies, heap ${n('heapMb')} MB)'
          : m['smallRam'] == true
              ? 'buffer cap 64 MB (under 2.5 GB RAM)'
              : 'buffer cap media3 default (~140 MB)';
      if (size > 0 && duration > Duration.zero) {
        _fileMbps = size * 8 / duration.inMilliseconds / 1000;
        lines.add('VodBuffer: file ${_mbps(_fileMbps)} Mbit/s average '
            '(${(size / 1e9).toStringAsFixed(1)} GB, ${_clock(duration)}); $cap');
      } else {
        lines.add('VodBuffer: file size unknown; $cap');
      }
    }

    final r10 = _rate(now, 10), r60 = _rate(now, 60);
    final fileRate = _fileMbps;
    if (playing &&
        fileRate != null &&
        _polls >= 4 &&
        n('bufferedMs') < 8000 &&
        r10 != null &&
        r10 < fileRate * 0.9 &&
        (r60 == null || r60 < fileRate * 0.95)) {
      _behind = true;
    }
    final speed = 'download ${_mbps(r10)} Mbit/s last 10 s, '
        '${_mbps(r60)} last 60 s, file ${_mbps(_fileMbps)}';

    final stalls = n('stalls');
    if (stalls > _stalls) {
      final ahead = n('lastStallAheadMs');
      final file = _fileMbps;
      final why = ahead > 3000
          ? 'froze with video buffered: decoder or audio, not the network'
          : r60 != null && file != null && r60 < file * 0.95
              ? 'download slower than the file: source or network'
              : file != null
                  ? 'download kept up on average: a peak or a slow reconnect'
                  : null;
      if (why != null && why.startsWith('download slower')) _behind = true;
      lines.add(
          'VodBuffer: freeze ${stalls - _stalls > 1 ? '+${stalls - _stalls} ' : ''}'
          '(#$stalls, ${_secs(n('lastStallMs'))} s) at ${_clock(Duration(milliseconds: n('lastStallPosMs')))}, '
          '${_secs(ahead)} s buffered when it began$stored; $speed${why == null ? '' : ' -> $why'}');
      _stalls = stalls;
    }

    final seekWaits = n('seekWaits');
    if (seekWaits > _seekWaits) {
      final wait = n('lastSeekWaitMs');
      if (wait >= 2000) {
        lines.add('VodBuffer: seek took ${_secs(wait)} s to play; $speed');
      }
      _seekWaits = seekWaits;
    }

    final loadErrors = n('loadErrors');
    if (loadErrors > _loadErrors) {
      lines.add('VodBuffer: load error (#$loadErrors, retried) '
          '${m['lastLoadError'] ?? ''}; buffer $buffered s');
      _loadErrors = loadErrors;
    }

    final underruns = n('underruns');
    if (underruns > _underruns && now - _lastUnderrunLineMs >= 30000) {
      lines.add('VodBuffer: audio ran dry +${underruns - _underruns} '
          '(total $underruns); buffer $buffered s');
      _underruns = underruns;
      _lastUnderrunLineMs = now;
    }

    final dropped = n('dropped');
    if (dropped - _dropped > 12 && now - _lastDropLineMs >= 30000) {
      lines.add('VodBuffer: ${dropped - _dropped} frames dropped since the '
          'last check (decoder behind); buffer $buffered s');
      _lastDropLineMs = now;
    }
    _dropped = dropped;

    if (playing && _polls % 60 == 0) {
      lines.add(
          'VodBuffer: at ${_clock(position)}, $speed, buffer $buffered s$stored, '
          'freezes $stalls, seek waits $seekWaits, dropped $dropped, '
          'audio ran dry $underruns, load errors $loadErrors');
    }
    return lines;
  }

  double? _rate(int now, int seconds) {
    if (_samples.length < 2) return null;
    final last = _samples.last;
    var from = _samples.first;
    for (final s in _samples) {
      if (s.$1 > now - seconds * 1000 + 1000) break;
      from = s;
    }
    final ms = last.$1 - from.$1;
    if (ms <= 0) return null;
    return (last.$2 - from.$2) * 8 / ms / 1000;
  }

  static String _mbps(double? v) =>
      v == null ? '?' : v.toStringAsFixed(v < 10 ? 1 : 0);

  static String _secs(int ms) => (ms / 1000).toStringAsFixed(1);

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }
}
