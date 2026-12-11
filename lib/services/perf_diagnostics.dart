import 'dart:async';
import 'dart:io' show ProcessInfo;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

class PerfDiagnostics {
  PerfDiagnostics._();

  static int notifies = 0;
  static int homeBuilds = 0;

  static final Map<String, (int, int)> _parts = {};

  static T timedPart<T>(String label, T Function() run) {
    final sw = Stopwatch()..start();
    final out = run();
    part(label, sw.elapsedMicroseconds);
    return out;
  }

  static void part(String label, int us) {
    final (max, total) = _parts[label] ?? (0, 0);
    _parts[label] = (us > max ? us : max, total + us);
  }

  static int hubBuilds = 0;

  static int hubRowBuilds = 0;

  static Timer? _tick;
  static final Stopwatch _clock = Stopwatch();
  static int _lastTickMs = 0;
  static int _stalls = 0;
  static int _maxStallMs = 0;
  static int _stallTotalMs = 0;
  static bool _lifecycleChanged = false;

  static const _tickMs = 200;
  static const _stallMs = 700;

  static const _jankMs = 33;
  static int _frames = 0;
  static int _jankFrames = 0;
  static int _rasterTotalMs = 0;
  static int _windowMaxRasterMs = 0;

  static void start(Map<String, Future<void> Function()> pings) {
    if (_tick != null) return;
    _clock.start();
    _lastTickMs = _clock.elapsedMilliseconds;

    AppLifecycleListener(onStateChange: (_) => _lifecycleChanged = true);

    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final t in timings) {
        final build = t.buildDuration.inMilliseconds;
        final raster = t.rasterDuration.inMilliseconds;
        if (build > _startupMaxBuildMs) _startupMaxBuildMs = build;
        if (build > _windowMaxBuildMs) _windowMaxBuildMs = build;
        if (_startupReport != null) {

          _startupFrames++;
          if (raster >= 50) _startupSlowRaster++;
          if (raster > _startupMaxRasterMs) _startupMaxRasterMs = raster;
        }
        if (build >= 500 || raster >= 500) {
          debugPrint('SlowFrame: build=${build}ms raster=${raster}ms');
        }
        _frames++;
        _rasterTotalMs += raster;
        if (raster > _windowMaxRasterMs) _windowMaxRasterMs = raster;
        if (build >= _jankMs || raster >= _jankMs) _jankFrames++;
      }
    });
    _tick = Timer.periodic(const Duration(milliseconds: _tickMs), (_) {
      final now = _clock.elapsedMilliseconds;
      final late = now - _lastTickMs - _tickMs;
      _lastTickMs = now;
      final state = WidgetsBinding.instance.lifecycleState;
      final away = _lifecycleChanged ||
          (state != null && state != AppLifecycleState.resumed);
      _lifecycleChanged = false;
      if (late >= _stallMs && !away) {
        _stalls++;
        _stallTotalMs += late;
        if (late > _maxStallMs) _maxStallMs = late;
      }
      _startupStallCheck(late, away);
    });
    Timer.periodic(const Duration(seconds: 10), (_) async {
      final stalls = _stalls, max = _maxStallMs, total = _stallTotalMs;
      final n = notifies, builds = homeBuilds, maxBuild = _windowMaxBuildMs;
      final hub = hubBuilds, hubRows = hubRowBuilds;
      hubBuilds = hubRowBuilds = 0;
      final jobs = {..._active, ..._windowJobs};
      _stalls = _maxStallMs = _stallTotalMs = notifies = homeBuilds = 0;
      _windowMaxBuildMs = 0;
      _windowJobs.clear();
      if (_jankFrames >= 5 || _frames >= 100) {

        debugPrint('Frames: n=$_frames slow=$_jankFrames '
            'maxBuild=${maxBuild}ms maxRaster=${_windowMaxRasterMs}ms '
            'avgRaster=${_rasterTotalMs ~/ _frames}ms homeBuilds=$builds'
            '${hub + hubRows > 0 ? ' hubBuilds=$hub hubRows=$hubRows' : ''}'
            '${_parts.isEmpty ? '' : ' parts(max/total ms): ${[
                for (final e in _parts.entries)
                  '${e.key}=${e.value.$1 ~/ 1000}/${e.value.$2 ~/ 1000}'
              ].join(' ')}'}');
      }
      _parts.clear();
      _frames = _jankFrames = _rasterTotalMs = _windowMaxRasterMs = 0;
      final waits = <String>[];
      for (final e in pings.entries) {
        final sw = Stopwatch()..start();
        try {
          await e.value().timeout(const Duration(seconds: 30));
          waits.add('${e.key}=${sw.elapsedMilliseconds}ms');
        } catch (_) {
          waits.add('${e.key}=>30s');
        }
      }
      final dbSlow = waits.any((w) {
        final ms = int.tryParse(w.split('=').last.replaceAll('ms', ''));
        return ms == null || ms >= 1000;
      });
      if (stalls == 0 && !dbSlow) return;

      debugPrint('MainStall: n=$stalls max=${max}ms total=${total}ms '
          'notifies=$n homeBuilds=$builds maxBuild=${maxBuild}ms '
          'jobs=[${jobs.join(', ')}] rss=${ProcessInfo.currentRss >> 20}MB '
          'dbWait ${waits.join(' ')}');
    });
  }

  static final Stopwatch _launch = Stopwatch();
  static final List<String> _marks = [];
  static final Set<String> _marked = {};
  static final List<String> _active = [];

  static List<String> get activeJobs => List.unmodifiable(_active);
  static int _startupMaxBuildMs = 0;
  static int _windowMaxBuildMs = 0;

  static final Set<String> _windowJobs = {};
  static int _startupStallLines = 0;
  static int _startupFrames = 0;
  static int _startupSlowRaster = 0;
  static int _startupMaxRasterMs = 0;
  static Timer? _startupReport;

  static const _startupWindow = Duration(seconds: 30);
  static const _startupStallMs = 250;
  static const _maxStartupStallLines = 40;

  static void markLaunch() {
    if (_launch.isRunning) return;
    _launch.start();
    _startupReport = Timer(_startupWindow, () {
      debugPrint('StartupTiming: ${_marks.join(' ')}');
      debugPrint('StartupFrames: n=$_startupFrames '
          'raster>=50ms=$_startupSlowRaster maxRaster=${_startupMaxRasterMs}ms');
      _startupReport = null;
    });
  }

  static int get sinceLaunchMs => _launch.elapsedMilliseconds;

  static void mark(String label) {
    if (!_launch.isRunning || !_marked.add(label)) return;
    _marks.add('$label=+${_launch.elapsedMilliseconds}ms');

    if (_startupReport != null) {
      debugPrint('StartupMark: $label +${_launch.elapsedMilliseconds}ms');
    }
  }

  static Future<T> task<T>(String label, Future<T> Function() body) async {
    _active.add(label);
    _windowJobs.add(label);
    try {
      return await body();
    } finally {
      _active.remove(label);
    }
  }

  static void _startupStallCheck(int late, bool away) {
    if (_startupReport == null ||
        away ||
        late < _startupStallMs ||
        _startupStallLines >= _maxStartupStallLines) {
      _startupMaxBuildMs = 0;
      return;
    }
    _startupStallLines++;
    debugPrint('StartupStall: +${_launch.elapsedMilliseconds}ms '
        'late=${late}ms maxBuild=${_startupMaxBuildMs}ms '
        'active=[${_active.join(', ')}]');
    _startupMaxBuildMs = 0;
  }

  static T timedSync<T>(String label, T Function() body) {
    final sw = Stopwatch()..start();
    try {
      return body();
    } finally {
      final ms = sw.elapsedMilliseconds;
      if (ms >= 200) debugPrint('SlowMain: $label ${ms}ms');
    }
  }

  static Future<T> timed<T>(String label, Future<T> Function() body) async {
    final sw = Stopwatch()..start();
    try {
      return await body();
    } finally {
      final ms = sw.elapsedMilliseconds;
      if (ms >= 500) debugPrint('SlowDb: $label ${ms}ms');
    }
  }
}

class TimedSubtree extends StatelessWidget {
  const TimedSubtree(this.label, {super.key, required this.child});
  final String label;
  final Widget child;

  @override
  StatelessElement createElement() => _TimedElement(this);

  @override
  Widget build(BuildContext context) => child;
}

class _TimedElement extends StatelessElement {
  _TimedElement(TimedSubtree super.widget);

  @override
  void performRebuild() {
    final sw = Stopwatch()..start();
    super.performRebuild();
    PerfDiagnostics.part(
        (widget as TimedSubtree).label, sw.elapsedMicroseconds);
  }
}
