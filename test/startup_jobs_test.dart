import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/startup_jobs.dart';

void main() {
  tearDown(StartupJobs.reset);

  testWidgets('jobs take turns in the order asked', (tester) async {
    final log = <String>[];
    final first = Completer<void>();
    unawaited(StartupJobs.run('a', () {
      log.add('a');
      return first.future;
    }));
    unawaited(StartupJobs.run('b', () async => log.add('b')));
    await tester.pump(const Duration(seconds: 5));
    expect(log, ['a']);
    first.complete();
    await tester.pump();
    expect(log, ['a', 'b']);
    expect(StartupJobs.ran, hasLength(2));
  });

  testWidgets('a failing job and one that never ends hold nothing back',
      (tester) async {
    final log = <String>[];
    unawaited(StartupJobs.run('bad', () async => throw StateError('no')));
    unawaited(StartupJobs.run('stuck', () => Completer<void>().future));
    unawaited(StartupJobs.run('next', () async => log.add('next')));
    await tester.pump();
    expect(log, isEmpty);
    await tester.pump(StartupJobs.maxTurn);
    expect(log, ['next']);
  });

  testWidgets('no job starts while the remote is being used', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    StartupJobs.begin();
    final log = <String>[];
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    unawaited(StartupJobs.run('job', () async => log.add('job')));
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 1));
    expect(log, isEmpty, reason: 'a second press starts the rest again');
    await tester.pump(StartupJobs.remoteIdle);
    expect(log, ['job']);
    StartupJobs.reset();
  });

  testWidgets('a remote that never rests delays a job 20 s at most',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    StartupJobs.begin();
    final log = <String>[];
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    unawaited(StartupJobs.run('job', () async => log.add('job')));
    for (var i = 0; i < 19; i++) {
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    expect(log, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(log, ['job']);
    StartupJobs.reset();
  });

  testWidgets('the launch settles after 3 minutes, behind the waiting jobs',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(StartupJobs.launching, isFalse);
    StartupJobs.begin();
    expect(StartupJobs.launching, isTrue);
    await tester.pump(StartupJobs.settleAfter - const Duration(seconds: 10));
    final job = Completer<void>();
    unawaited(StartupJobs.run('late', () => job.future));
    await tester.pump(const Duration(seconds: 20));
    expect(StartupJobs.launching, isTrue);
    job.complete();
    await tester.pump();
    expect(StartupJobs.settled.value, isTrue);
    expect(StartupJobs.launching, isFalse);
    StartupJobs.reset();
  });
}
