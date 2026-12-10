// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/play_on_tv/play_on_tv_allow.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';
import 'package:nox_iptv/widgets/play_on_tv_sheet.dart';

/// A phone asking while the TV is still on its splash or on Who's watching?
/// (cillfog, test build, 2026-12-07): it counted as the viewer saying no, so
/// that phone was refused until VesperTV was closed (or 10 minutes passed).
void main() {
  group('the TV', () {
    const item = PlayOnTvItem(
        kind: PlayOnTvKind.live, name: 'TSN 1', rawId: 'xt_live_100');
    final secret = List<int>.generate(16, (i) => i * 3);

    late PlayOnTvReceiver tv;
    late bool ready;
    late List<String> asked, notices;
    late List<PlayOnTvMessage> played;
    late List<PlayOnTvAllowed> allowed;
    late Future<bool?> Function() answer;
    late int udpPort;
    PlayOnTvSyncAccess? tvAccess;

    Future<PlayOnTvSyncAccess> access(String device) async =>
        PlayOnTvSyncAccess(
            syncId: 'sync',
            token: 'token',
            deviceId: device,
            keys: await PlayOnTvSyncKeys.fromSecret(secret),
            relayRoot: null);

    Future<void> start({Duration? askTimeout}) async {
      HttpOverrides.global = null;
      ready = true;
      asked = [];
      notices = [];
      played = [];
      allowed = [];
      answer = () async => true;
      tvAccess = await access('tv-device-0001');
      final socket =
          await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      udpPort = socket.port;
      socket.close();
      tv = PlayOnTvReceiver(
        identity: () async =>
            PlayOnTvIdentity.fromSeed('tv-id-1', List.filled(32, 7)),
        name: () => 'Living room',
        trust: _Trust(() => allowed, (l) => allowed = l),
        syncAccess: () async => tvAccess,
        handler: (m, {required via}) async {
          played.add(m);
          return const PlayOnTvAnswer(PlayOnTvResult.playing);
        },
        askAllow: (phone) {
          asked.add(phone);
          return answer();
        },
        ready: () => ready,
        onNotReady: notices.add,
        askTimeout: askTimeout ?? const Duration(seconds: 75),
        appHeaders: const {},
        discoveryPort: udpPort,
        httpPort: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        log: (_) {},
      );
      await tv.start();
      addTearDown(tv.stop);
    }

    Future<(PlayOnTvSender, PlayOnTvTv)> phone(
        {PlayOnTvSyncAccess? sync}) async {
      final sender = PlayOnTvSender(
        identity: () async =>
            PlayOnTvIdentity.fromSeed('phone', List.filled(32, 9)),
        name: () => 'Pixel 8',
        syncAccess: () async => sync,
        syncedDevices: () async => const [],
        appHeaders: const {},
        discoveryPort: udpPort,
        probeTargets: () async => [InternetAddress.loopbackIPv4],
        log: (_) {},
      );
      final target =
          (await sender.discover(wait: const Duration(seconds: 1))).single;
      return (sender, target);
    }

    Future<PlayOnTvResult> send((PlayOnTvSender, PlayOnTvTv) p) async =>
        (await p.$1.send(p.$2, item)).result;

    test('no profile chosen yet: not ready, nothing asked or remembered',
        () async {
      await start();
      final p = await phone();
      ready = false;
      expect(await send(p), PlayOnTvResult.notready);
      expect(await send(p), PlayOnTvResult.notready);
      expect(asked, isEmpty);
      expect(allowed, isEmpty);
      expect(played, isEmpty);
      expect(notices, ['Pixel 8'], reason: 'one notice, not one per try');

      // A profile picked: the same phone is asked as if nothing happened.
      ready = true;
      expect(await send(p), PlayOnTvResult.playing);
      expect(asked, ['Pixel 8']);
      expect(played, hasLength(1));
    });

    test('a synced phone waits for the profile too', () async {
      await start();
      final p = await phone(sync: await access('phone-device-01'));
      ready = false;
      expect(await send(p), PlayOnTvResult.notready);
      expect(played, isEmpty);
      ready = true;
      expect(await send(p), PlayOnTvResult.playing);
      expect(asked, isEmpty);
    });

    test("Who's watching? takes the question away: not ready, no lock",
        () async {
      await start();
      final p = await phone();
      // More times than the TV asks in 10 minutes: none of them count.
      for (var i = 0; i < 6; i++) {
        ready = true;
        answer = () async {
          ready = false;
          return null;
        };
        expect(await send(p), PlayOnTvResult.notready);
      }
      ready = true;
      answer = () async => true;
      expect(await send(p), PlayOnTvResult.playing);
      expect(asked, hasLength(7));
    });

    test('a question closed without an answer is not a no', () async {
      await start();
      final p = await phone();
      answer = () async => null;
      expect(await send(p), PlayOnTvResult.refused);
      expect(allowed, isEmpty);
      answer = () async => true;
      expect(await send(p), PlayOnTvResult.playing);
      expect(asked, hasLength(2), reason: 'asked again at once');
    });

    test('a question that never ends stops counting as open', () async {
      await start(askTimeout: const Duration(milliseconds: 200));
      final p = await phone();
      answer = () => Completer<bool?>().future;
      expect(await send(p), PlayOnTvResult.refused);
      answer = () async => true;
      expect(await send(p), PlayOnTvResult.playing);
    });
  });

  test('the phone says to pick a profile; an older phone just fails', () {
    expect(playOnTvResultText(PlayOnTvResult.notready, 'Den'),
        'Pick a profile on the TV first, then try again.');
    expect(PlayOnTvResult.parse('notready'), PlayOnTvResult.notready);
    // What a build without this code does with it.
    expect(PlayOnTvResult.parse('a-result-it-never-heard-of'),
        PlayOnTvResult.failed);
  });

  group('the question', () {
    final navigator = GlobalKey<NavigatorState>();
    bool? result;
    late bool done;

    Future<void> open(WidgetTester tester,
        {Duration timeout = const Duration(minutes: 1)}) async {
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator, home: const Scaffold(body: Text('home'))));
      done = false;
      result = null;
      unawaited(showPlayOnTvAllow(navigator.currentContext!, 'Pixel 8',
              timeout: timeout)
          .then((r) {
        done = true;
        result = r;
      }));
      await tester.pumpAndSettle();
      expect(find.text('Allow Pixel 8 to play on this TV?'), findsOneWidget);
    }

    testWidgets("Allow and Don't allow answer", (tester) async {
      await open(tester);
      await tester.tap(find.text('Allow'));
      await tester.pumpAndSettle();
      expect((done, result), (true, true));

      await open(tester);
      await tester.tap(find.text("Don't allow"));
      await tester.pumpAndSettle();
      expect((done, result), (true, false));
    });

    testWidgets('Back is no answer', (tester) async {
      await open(tester);
      await navigator.currentState!.maybePop();
      await tester.pumpAndSettle();
      expect((done, result), (true, null));
    });

    testWidgets("the app replaced by Who's watching? ends it at once",
        (tester) async {
      await open(tester);
      await tester.pumpWidget(const MaterialApp(
          key: ValueKey('startup-profile-selector'),
          home: Text("Who's watching?")));
      await tester.pump();
      expect((done, result), (true, null));
    });

    testWidgets('leaving the screen takes it down', (tester) async {
      await open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect((done, result), (true, null));
      expect(find.text('Allow Pixel 8 to play on this TV?'), findsNothing);
    });

    testWidgets('time up removes the question, not the page over it',
        (tester) async {
      await open(tester, timeout: const Duration(seconds: 30));
      unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('player')))));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect((done, result), (true, null));
      expect(find.text('player'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });
  });
}

class _Trust implements PlayOnTvTrust {
  _Trust(this._load, this._save);
  final List<PlayOnTvAllowed> Function() _load;
  final void Function(List<PlayOnTvAllowed>) _save;

  @override
  List<PlayOnTvAllowed> load() => List.of(_load());

  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async => _save(allowed);
}
