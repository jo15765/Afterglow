class StreamMeter {

  static const keepMs = 70000;

  final _samples = <_Sample>[];

  double _integrated = 0;

  int? get totalBytes => _samples.isEmpty ? null : _samples.last.bytes;

  void reset() {
    _samples.clear();
    _integrated = 0;
  }

  void addBytes(int nowMs, int totalBytes,
      {int? bufferedMs, bool playing = false, double speed = 1}) {
    if (_samples.isNotEmpty) {
      final last = _samples.last;
      if (totalBytes < last.bytes) {
        reset();
      } else if (nowMs <= last.atMs) {
        return;
      }
    }
    _samples
      ..add(_Sample(nowMs, totalBytes, bufferedMs, playing, speed))
      ..removeWhere((s) => s.atMs < nowMs - keepMs);
  }

  void addSpeed(int nowMs, double bytesPerSecond,
      {int? bufferedMs, bool playing = false, double speed = 1}) {
    if (_samples.isNotEmpty) {
      final dt = nowMs - _samples.last.atMs;
      if (dt <= 0) return;

      _integrated += bytesPerSecond * (dt.clamp(0, 3000) / 1000);
    }
    addBytes(nowMs, _integrated.round(),
        bufferedMs: bufferedMs, playing: playing, speed: speed);
  }

  double? downloadBps({int seconds = 5}) {
    if (_samples.length < 2) return null;
    final last = _samples.last;
    var from = _samples.first;
    for (final s in _samples) {
      if (s.atMs > last.atMs - seconds * 1000) break;
      from = s;
    }
    if (identical(from, last)) from = _samples[_samples.length - 2];
    final ms = last.atMs - from.atMs;
    if (ms < 900) return null;
    return (last.bytes - from.bytes) * 8 * 1000 / ms;
  }

  int get spanMs =>
      _samples.length < 2 ? 0 : _samples.last.atMs - _samples.first.atMs;

  double? get mediaBps {
    var bits = 0.0, mediaMs = 0.0;
    for (var i = 1; i < _samples.length; i++) {
      final a = _samples[i - 1], b = _samples[i];
      if (!a.playing || !b.playing) continue;
      final ba = a.bufferedMs, bb = b.bufferedMs;
      if (ba == null || bb == null) continue;
      final played = (b.atMs - a.atMs) * b.speed;
      final gained = (bb - ba).toDouble();

      if (gained < -(played + 1000)) continue;
      bits += (b.bytes - a.bytes) * 8;
      mediaMs += played + gained;
    }
    if (mediaMs < 10000) return null;
    return bits * 1000 / mediaMs;
  }
}

class _Sample {
  const _Sample(
      this.atMs, this.bytes, this.bufferedMs, this.playing, this.speed);

  final int atMs;
  final int bytes;
  final int? bufferedMs;
  final bool playing;
  final double speed;
}

enum StreamNeedSource { file, declared, measured }

class StreamReading {
  const StreamReading({
    this.downloadBps,
    this.averageBps,
    this.meteredMs = 0,
    this.totalBytes,
    this.needBps,
    this.needSource,
    this.idle = false,
    this.connections,
    this.bufferedMs,
    this.video,
    this.audio,
    this.dropped,
    this.reconnects,
    this.rebuffers,
    this.rebufferMs,
  });

  final double? downloadBps;

  final double? averageBps;

  final int meteredMs;
  final int? totalBytes;
  final double? needBps;
  final StreamNeedSource? needSource;

  final bool idle;

  final int? connections;
  final int? bufferedMs;

  final String? video;
  final String? audio;
  final int? dropped;

  final int? reconnects;

  final int? rebuffers;
  final int? rebufferMs;

  bool get slow {
    final avg = averageBps, need = needBps;
    if (idle || avg == null || need == null || need <= 0) return false;
    return meteredMs >= 20000 && avg < need * 0.9;
  }
}
