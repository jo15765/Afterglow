import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

typedef MpvPropertyRead = Future<String> Function(String name);

typedef MpvFreezeTarget = ({
  String key,
  String label,
  bool playing,
  bool buffering
});

class MpvFreezeGuard {
  MpvFreezeGuard({
    required this.target,
    required this.read,
    required this.nudge,
    required this.reload,
    this.noData,
    DateTime Function()? clock,
    void Function(String line)? log,
    this.interval = const Duration(seconds: 1),
    this.stuckFor = 3,
    this.starvedFor = 10,
    this.starvedBytes = 2 * 1024 * 1024,
    this.noDataFor = 8,
    this.noDataBytes = 256 * 1024,
    this.maxReloads = 2,
    this.reloadWindow = const Duration(minutes: 5),
    this.reportEvery = 10,
  })  : _clock = clock ?? DateTime.now,
        _log = log ?? ((line) => debugPrint(line));

  final MpvFreezeTarget? Function() target;

  final MpvPropertyRead read;

  final Future<void> Function() nudge;

  final Future<void> Function() reload;

  final void Function(String why)? noData;

  final DateTime Function() _clock;
  final void Function(String line) _log;
  final Duration interval;

  final int stuckFor;

  final int starvedFor;

  final int starvedBytes;

  final int noDataFor;

  final int noDataBytes;
  final int maxReloads;
  final Duration reloadWindow;

  final int reportEvery;

  Timer? _timer;
  String? _key;
  String _label = '';
  DateTime? _since;
  double? _lastPos;
  bool _hadPicture = false;
  int _stuck = 0;
  int _step = 0;
  int _starved = 0;
  int? _starvedFrom;
  bool _busy = false;
  final List<DateTime> _reloads = [];

  DateTime? _lastLineAt;
  final Set<String> _noted = {};
  final Set<String> _saidThisFreeze = {};
  DateTime? _stuckSince;
  double? _audioAtStuck;
  int _polls = 0;
  int _nudges = 0;
  int _reloadsDone = 0;
  _Report? _lastReport;

  bool get running => _timer != null;

  void start() {
    _timer ??= Timer.periodic(interval, (_) => unawaited(tick()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _restart(null, why: 'stopped');
  }

  void _restart(String? key, {required String why}) {
    if (_key != null) {
      _say(
          'LiveFreeze: stopped watching "$_label" after '
          '${_secondsSince(_since)} s ($why; $_nudges Pause/Play, '
          '$_reloadsDone reload(s))',
          force: true);
    }
    _key = key;
    _since = key == null ? null : _clock();
    _lastPos = null;
    _hadPicture = false;
    _stuck = 0;
    _step = 0;
    _starved = 0;
    _starvedFrom = null;
    _noted.clear();
    _saidThisFreeze.clear();
    _stuckSince = null;
    _audioAtStuck = null;
    _polls = 0;
    _nudges = 0;
    _reloadsDone = 0;
    _lastReport = null;
    _lastLineAt = null;
  }

  bool _say(String line, {bool force = false}) {
    final now = _clock();
    final last = _lastLineAt;
    if (!force && last != null && now.difference(last) < interval) {
      return false;
    }
    _lastLineAt = now;
    _log(line);
    return true;
  }

  void _sayOnce(String id, String line) {
    if (_saidThisFreeze.contains(id)) return;
    if (_say(line)) _saidThisFreeze.add(id);
  }

  void _note(String name, String what) {
    final id = '$name $what';
    if (_noted.contains(id)) return;
    if (_say('LiveFreeze: mpv $name $what on "$_label" '
        '(noted once per stream)')) {
      _noted.add(id);
    }
  }

  Future<String> _get(String name) async {
    String value;
    try {
      value = (await read(name)).trim();
    } catch (e) {
      _note(name, 'read failed (${e.runtimeType})');
      return '';
    }
    if (value.isEmpty) _note(name, 'empty');
    return value;
  }

  Future<double?> _num(String name) async => double.tryParse(await _get(name));

  Future<bool?> _flag(String name) async => switch (await _get(name)) {
        'yes' => true,
        'no' => false,
        _ => null,
      };

  Future<({int? fwBytes, bool? underrun, int? inputRate})> _cacheState() async {
    final text = await _get('demuxer-cache-state');
    if (text.isEmpty) return (fwBytes: null, underrun: null, inputRate: null);
    try {
      final map = jsonDecode(text);
      if (map is! Map) throw const FormatException();
      return (
        fwBytes: (map['fw-bytes'] as num?)?.toInt(),
        underrun: map['underrun'] as bool?,
        inputRate: (map['raw-input-rate'] as num?)?.toInt(),
      );
    } catch (_) {
      _note('demuxer-cache-state', 'unreadable');
      return (fwBytes: null, underrun: null, inputRate: null);
    }
  }

  Future<bool> _reload(String why, String values) async {
    final now = _clock();
    _reloads.removeWhere((at) => now.difference(at) > reloadWindow);
    if (_reloads.length >= maxReloads) {
      _say(
          'LiveFreeze: $why on "$_label", $maxReloads reloads in '
          '${reloadWindow.inMinutes} min already, leaving it ($values)',
          force: true);
      return false;
    }
    _reloads.add(now);
    _reloadsDone++;
    _say(
        'LiveFreeze: $why on "$_label", reloading '
        '(reload ${_reloads.length} of $maxReloads in '
        '${reloadWindow.inMinutes} min; $values)',
        force: true);
    await reload();
    _lastPos = null;
    return true;
  }

  @visibleForTesting
  Future<void> tick() async {
    if (_busy) return;
    final t = target();
    if (t == null) {
      if (_key != null) {
        _restart(null, why: 'reconnecting, stopped or in the background');
      }
      return;
    }
    if (t.key != _key) {
      _restart(t.key, why: 'the stream was opened again');
      _label = t.label;
      _say('LiveFreeze: watching "$_label" (mpv time-pos every '
          '${interval.inMilliseconds} ms; Pause/Play after ${stuckFor}s '
          'stuck, reload after ${stuckFor * 2}s, at most $maxReloads per '
          '${reloadWindow.inMinutes} min)');
    }
    _busy = true;
    try {
      await _check(t);
    } finally {
      _busy = false;
    }
  }

  Future<void> _check(MpvFreezeTarget t) async {
    _polls++;
    final pos = await _num('time-pos');
    if (target()?.key != _key) return;
    if (!t.playing) {
      _stuck = 0;
      _starved = 0;
      _stuckSince = null;
      await _maybeReport(t, pos);
      return;
    }
    final last = _lastPos;
    _lastPos = pos;

    if (pos == null || last == null) {
      _stuck = 0;
      _starved = 0;
      await _maybeReport(t, pos);
      return;
    }
    if (pos != last) {
      if (!_hadPicture) {
        final h = (await _num('video-params/h'))?.toInt() ?? 0;
        if (h > 0) {
          _hadPicture = true;
          _say('LiveFreeze: first picture on "$_label" after '
              '${_secondsSince(_since)} s (h=$h)');
        }
      }
      final stuckSince = _stuckSince;
      if (stuckSince != null && (_step > 0 || _saidThisFreeze.isNotEmpty)) {
        _say('LiveFreeze: picture moving again on "$_label" after '
            '${_secondsSince(stuckSince)} s stuck'
            '${_step == 1 ? ' (Pause/Play helped)' : ''}');
      }
      _stuck = 0;
      _step = 0;
      _starved = 0;
      _stuckSince = null;
      _audioAtStuck = null;
      _saidThisFreeze.clear();
      await _maybeReport(t, pos);
      return;
    }

    if (_stuckSince == null) {
      _stuckSince = _clock().subtract(interval);
      _audioAtStuck = await _num('audio-pts');
    }
    final h = (await _num('video-params/h'))?.toInt() ?? 0;
    final cached = await _num('demuxer-cache-duration') ?? 0;
    final pausedForCache = await _flag('paused-for-cache');
    final coreIdle = await _flag('core-idle');
    String state() => 'pos=${_f(pos)} cache=${_f(cached)}s '
        'pausedForCache=${_yn(pausedForCache)} coreIdle=${_yn(coreIdle)} '
        'buffering=${_yn(t.buffering)} h=$h';

    if (_hadPicture && cached < 1) {
      final cache = await _cacheState();
      final fw = cache.fwBytes;
      if (fw != null) {
        if (_starved++ == 0) {
          _starvedFrom = fw;
          _sayOnce(
              'starved',
              'LiveFreeze: no new picture on "$_label" with under 1 s '
                  'cached, counting what arrives (${state()} '
                  'fw=${fw ~/ 1024}KB underrun=${_yn(cache.underrun)})');
        }
        final arrived = math.max(0, fw - (_starvedFrom ?? fw));
        final stopped = noData;
        if (stopped != null && _starved >= noDataFor && arrived < noDataBytes) {
          _starved = 0;
          final why = 'no picture for ${noDataFor}s, ${arrived ~/ 1024} KB '
              'arrived (the stream stopped coming)';
          _say('LiveFreeze: $why on "$_label": reconnecting (${state()})');
          stopped(why);
          return;
        }
        if (_starved >= starvedFor) {
          _starved = 0;
          if (arrived >= starvedBytes && _step < 2) {
            _step = await _reload(
                    'no picture for ${starvedFor}s while '
                        '${arrived ~/ 1024} KB arrived (player stuck waiting)',
                    '${state()} underrun=${_yn(cache.underrun)}')
                ? 2
                : 3;
            return;
          }
          _say('LiveFreeze: no picture for ${starvedFor}s on "$_label", '
              '${arrived ~/ 1024} KB arrived: left to the reconnect '
              '(${state()})');
        }
      } else {
        _starved = 0;
      }
    } else {
      _starved = 0;
    }

    if (t.buffering || pausedForCache == true || coreIdle == true) {
      _stuck = 0;
      _sayOnce(
          'waiting',
          'LiveFreeze: no new picture on "$_label" while mpv waits for '
              'data or restarts: left to the reconnect (${state()})');
      await _maybeReport(t, pos);
      return;
    }
    if (!_hadPicture || h <= 0 || cached < 1) {
      _stuck = 0;
      final why = !_hadPicture
          ? 'no picture yet'
          : h <= 0
              ? 'no video track'
              : 'under 1 s cached';
      _sayOnce('gate',
          'LiveFreeze: no new picture on "$_label", not acting: $why (${state()})');
      await _maybeReport(t, pos);
      return;
    }
    final fps = await _num('estimated-vf-fps');
    if (fps != null && fps > 0 && fps < 1) {
      _stuck = 0;
      _sayOnce(
          'slow',
          'LiveFreeze: no new picture on "$_label", a ${_f(fps)} fps '
              'picture (a still image): not acting (${state()})');
      await _maybeReport(t, pos);
      return;
    }
    if (++_stuck < stuckFor) {
      await _maybeReport(t, pos);
      return;
    }
    _stuck = 0;
    final audio = await _num('audio-pts');
    final drops = await _get('frame-drop-count');
    final cache = await _cacheState();
    final before = _audioAtStuck;
    final sound = audio == null || before == null
        ? 'sound ?'
        : audio != before
            ? 'sound moved ${_f(audio - before)}s'
            : 'sound stopped too';
    final values = '${state()} fps=${fps == null ? '?' : _f(fps)} $sound '
        'drops=${drops.isEmpty ? '?' : drops} '
        'fw=${cache.fwBytes == null ? '?' : '${cache.fwBytes! ~/ 1024}KB'} '
        'underrun=${_yn(cache.underrun)}';
    if (_step == 0) {
      _step = 1;
      _nudges++;
      _say(
          'LiveFreeze: picture stuck ${_secondsSince(_stuckSince)}s on '
          '"$_label", ${_f(cached)} s cached, Pause/Play ($values)',
          force: true);
      await nudge();
    } else if (_step == 1) {
      _step = await _reload('still stuck after Pause/Play', values) ? 2 : 3;
    } else {

      _sayOnce(
          'done',
          'LiveFreeze: still stuck on "$_label" after '
              '${_step == 2 ? 'the reload' : 'the reload limit'}, waiting for '
              'it to move ($values)');
    }
  }

  Future<void> _maybeReport(MpvFreezeTarget t, double? pos) async {
    if (_polls % reportEvery != 0) return;
    final efn = await _num('estimated-frame-number');
    final drops = await _num('frame-drop-count');
    final decoderDrops = await _num('decoder-frame-drop-count');
    final audio = await _num('audio-pts');
    final cached = await _num('demuxer-cache-duration');
    final pausedForCache = await _flag('paused-for-cache');
    final coreIdle = await _flag('core-idle');
    final h = (await _num('video-params/h'))?.toInt();
    final fps = await _num('estimated-vf-fps');

    final speed = await _num('cache-speed');
    final now = _Report(pos, efn, drops, decoderDrops, audio);
    final was = _lastReport;
    _lastReport = now;
    String delta(double? a, double? b, {bool whole = false}) {
      if (a == null) return '?';
      if (b == null) return whole ? '${a.round()}' : _f(a);
      final d = a - b;
      return whole ? '+${d.round()}' : '${d >= 0 ? '+' : ''}${_f(d)}';
    }

    final line = 'LiveFreeze: watch "$_label" pos=${delta(pos, was?.pos)}s '
        'frames=${delta(efn, was?.frames, whole: true)} '
        'drops=${delta(drops, was?.drops, whole: true)}/'
        '${delta(decoderDrops, was?.decoderDrops, whole: true)} '
        'sound=${delta(audio, was?.audio)}s '
        'cache=${cached == null ? '?' : _f(cached)}s '
        'in=${speed == null ? '?' : (speed * 8 / 1e6).toStringAsFixed(1)}Mbit/s '
        'pausedForCache=${_yn(pausedForCache)} coreIdle=${_yn(coreIdle)} '
        'playing=${_yn(t.playing)} buffering=${_yn(t.buffering)} '
        'h=${h ?? '?'} fps=${fps == null ? '?' : _f(fps)} '
        'picture=${_hadPicture ? 'yes' : 'not yet'}';
    _say(line, force: true);
  }

  String _secondsSince(DateTime? at) => at == null
      ? '?'
      : (_clock().difference(at).inMilliseconds / 1000).toStringAsFixed(1);

  static String _f(double v) => v.toStringAsFixed(1);
  static String _yn(bool? v) => v == null ? '?' : (v ? 'yes' : 'no');
}

class _Report {
  const _Report(
      this.pos, this.frames, this.drops, this.decoderDrops, this.audio);
  final double? pos;
  final double? frames;
  final double? drops;
  final double? decoderDrops;
  final double? audio;
}
