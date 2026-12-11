import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:nox_iptv/services/aether/aether_player.dart';
import 'package:nox_iptv/utils/video_fit.dart';
import 'package:nox_iptv/widgets/aether_video.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vesper/aether');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return {'ok': true};
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> send(int id, Map<String, Object?> event) async {
    const codec = StandardMethodCodec();
    final done = Completer<void>();
    await messenger.handlePlatformMessage(
        'vesper/aether',
        codec.encodeMethodCall(MethodCall('event', {...event, 'id': id})),
        (_) => done.complete());
    await done.future;
  }

  Rect lastFrame() {
    final a = calls.lastWhere((c) => c.method == 'frame').arguments as Map;
    return Rect.fromLTWH((a['x'] as num).toDouble(), (a['y'] as num).toDouble(),
        (a['w'] as num).toDouble(), (a['h'] as num).toDouble());
  }

  testWidgets('the hole goes where the fitted picture is, then hides',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final aether = AetherPlayer();
    final player = Player(platformPlayer: aether);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: AetherVideo(player: aether, fit: VideoFit.fit),
    ));
    await tester.pump();

    expect(lastFrame(), const Rect.fromLTWH(0, 0, 1920, 1080));

    await send(aether.id, {'type': 'video', 'w': 1440, 'h': 1080});
    await tester.pump();
    await tester.pump();
    expect(lastFrame(), const Rect.fromLTWH(240, 0, 1440, 1080));

    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: AetherVideo(player: aether, fit: VideoFit.crop),
    ));
    await tester.pump();
    expect(lastFrame(), const Rect.fromLTWH(0, -180, 1920, 1440));

    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: AetherVideo(player: aether, fit: VideoFit.stretch),
    ));
    await tester.pump();
    expect(lastFrame(), const Rect.fromLTWH(0, 0, 1920, 1080));

    calls.clear();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(calls.map((c) => c.method), contains('hide'));
    await tester.runAsync(player.dispose);
  });
}
