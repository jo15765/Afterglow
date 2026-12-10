import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/native_video_hole.dart';

/// Picture in picture on native tiles (owner's work Fire Sticks,
/// LOG-TH6TWN): a small screen asks for the overlay layer before its player
/// starts, and the native side's layer notes reach Send log.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vespertv/multiview_tiles');
  final calls = <MethodCall>[];
  final printed = <String>[];
  late DebugPrintCallback previousPrint;

  setUp(() {
    calls.clear();
    printed.clear();
    previousPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) printed.add(message);
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'notes') {
        return ['tile 3 surface created over the other tiles'];
      }
      return null;
    });
  });

  tearDown(() {
    debugPrint = previousPrint;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('a small screen asks for the overlay layer, a big one does not',
      () async {
    await NativeMultiviewTiles.nextIsTile(overlay: true);
    await NativeMultiviewTiles.nextIsTile();
    expect(calls.map((c) => c.arguments), [
      {'overlay': true},
      {'overlay': false},
    ]);
  });

  test('layer notes go to Send log', () async {
    await NativeMultiviewTiles.logNotes();
    expect(printed,
        ['MultiviewTiles: tile 3 surface created over the other tiles']);
  });

  test('an older plugin without notes says nothing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw MissingPluginException();
    });
    await NativeMultiviewTiles.logNotes();
    expect(printed, isEmpty);
  });
}
