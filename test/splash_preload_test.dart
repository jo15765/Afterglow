import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/startup_jobs.dart';
import 'package:nox_iptv/services/startup_quiet.dart';

/// The splash's length is fixed by what it does itself: it never waits for
/// the guide's first read (20 s on a Fire Stick, LOG-XDMFCK).
void main() {
  tearDown(StartupJobs.reset);

  testWidgets('a guide that never answers holds the pre-load 30 s, not more',
      (tester) async {
    var preloaded = false;
    // Returns nothing: there is nothing for the splash to wait on.
    StartupJobs.preloadBehindUi(
        guide: () => Completer<void>().future,
        preload: () async => preloaded = true);
    StartupQuiet.end();
    await tester.pump(const Duration(seconds: 2));
    expect(preloaded, isFalse);
    await tester.pump(const Duration(seconds: 30));
    expect(preloaded, isTrue);
  });

  test('nothing on the splash awaits the guide', () {
    final main = File('lib/main.dart').readAsStringSync();
    String between(String from, String to) {
      final start = main.indexOf(from);
      final end = main.indexOf(to, start + from.length);
      expect(start, isNonNegative, reason: from);
      expect(end, isNonNegative, reason: to);
      return main.substring(start, end);
    }

    final splash = between("PerfDiagnostics.mark('playlistInit')",
        "PerfDiagnostics.mark('splashEnd')");
    final preload = between('Future<void> _preloadCatalogs(',
        'static const _categorySettleTimeout');
    for (final code in [splash, preload]) {
      expect(code, isNot(contains('await _epgService')));
      expect(code, isNot(contains('_epgService.init()')));
    }
  });
}
