import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/phone_picture_in_picture.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

class _Controller extends VideoPlayerHdrController {
  _Controller() : super.networkUrl(Uri.parse('https://example.com/video'));
  int pauses = 0;
  void playing(bool playing) {
    value = VideoPlayerHdrValue(
        duration: const Duration(minutes: 30),
        size: const Size(1920, 1080),
        isInitialized: true,
        isPlaying: playing);
  }

  @override
  Future<void> pause() async {
    pauses++;
    playing(false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vespertv/phone_pip');
  final calls = <MethodCall>[];
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> native(String method, dynamic arguments) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
            channel.name,
            const StandardMethodCodec()
                .encodeMethodCall(MethodCall(method, arguments)),
            (_) {});
  }

  // What the engine does with Android's messages: kept in Flutter's channel
  // buffer while no handler listens, handed over when one is set.
  void engineSends(String method) {
    ServicesBinding.instance.channelBuffers.push(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
        (_) {});
  }

  void lifecycle(AppLifecycleState state) =>
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);

  Widget app(_Controller controller,
          {bool tv = false, GlobalKey<NavigatorState>? nav}) =>
      MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [appRouteObserver],
        home: PhonePictureInPicture(
          controller: controller,
          isTelevision: tv,
          builder: (context, pip) =>
              Scaffold(body: Text(pip ? 'video only' : 'controls')),
        ),
      );

  // Android says "stopped" each time the app leaves the screen
  // (MainActivity.onStop). With no full-screen player listening, Flutter kept
  // it and gave it to the next player's handler, which paused the stream just
  // opened: Sports Trak's small player, Home, back, full screen = paused
  // (cillfog LOG-N4EPNR on 1170, owner LOG-UPYRTT on alpha 1198, 2026-12-05).
  testWidgets('away with no player open: the first one then is not paused',
      (tester) async {
    lifecycle(AppLifecycleState.resumed);
    lifecycle(AppLifecycleState.paused);
    engineSends('stopped');
    lifecycle(AppLifecycleState.resumed);
    final controller = _Controller()..playing(true);
    await tester.pumpWidget(app(controller));
    await tester.pump();
    expect(controller.pauses, 0);
    expect(controller.value.isPlaying, true);
    await tester.pumpWidget(const SizedBox());
    await controller.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('away after full screen closed: the next one is not paused',
      (tester) async {
    lifecycle(AppLifecycleState.resumed);
    final first = _Controller()..playing(true);
    await tester.pumpWidget(app(first));
    await tester.pumpWidget(const SizedBox());
    lifecycle(AppLifecycleState.paused);
    engineSends('stopped');
    lifecycle(AppLifecycleState.resumed);
    final next = _Controller()..playing(true);
    await tester.pumpWidget(app(next));
    await tester.pump();
    expect(next.pauses, 0);
    expect(first.pauses, 0);
    await tester.pumpWidget(const SizedBox());
    await first.dispose();
    await next.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('only initialized playing phone video arms PiP; close pauses',
      (tester) async {
    final controller = _Controller();
    await tester.pumpWidget(app(controller));
    expect(calls.last.arguments['enabled'], false);
    controller.playing(true);
    await tester.pump();
    expect(calls.last.arguments['enabled'], true);
    expect(calls.last.arguments['aspect'], closeTo(16 / 9, 0.001));
    await native('modeChanged', true);
    await tester.pump();
    expect(find.text('video only'), findsOneWidget);
    expect(controller.value.isPlaying, true);
    await native('modeChanged', false);
    await tester.pump();
    expect(find.text('controls'), findsOneWidget);
    expect(controller.pauses, 0);
    // The PiP window closed: Android stops the app, then says so.
    lifecycle(AppLifecycleState.paused);
    await native('stopped', null);
    await tester.pump();
    expect(controller.pauses, 1);
    expect(calls.last.arguments['enabled'], false);
    lifecycle(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
    await controller.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'covering player disarms PiP, returning rearms, disposal releases',
      (tester) async {
    final controller = _Controller()..playing(true);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(app(controller, nav: nav));
    expect(calls.last.arguments['enabled'], true);
    nav.currentState!
        .push<void>(MaterialPageRoute(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    expect(calls.last.arguments['enabled'], false);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(calls.last.arguments['enabled'], true);
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.arguments['enabled'], false);
    await controller.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('TV never registers or arms phone PiP', (tester) async {
    final controller = _Controller()..playing(true);
    await tester.pumpWidget(app(controller, tv: true));
    expect(calls, isEmpty);
    await native('stopped', null);
    expect(controller.pauses, 0);
    await tester.pumpWidget(const SizedBox());
    await controller.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
