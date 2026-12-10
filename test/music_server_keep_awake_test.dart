import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music_server/music_server_keep_awake.dart';

/// The V-Musik server's keep-awake (MusicServerService.kt): what the Dart side
/// sends on `vespertv/music_server` and how it reads the answers.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('vespertv/music_server');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  void answer(Object? Function(MethodCall call) reply) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return reply(call);
    });
  }

  setUp(() {
    calls = [];
    MusicServerKeepAwake.debugAndroid = true;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    MusicServerKeepAwake.debugAndroid = null;
  });

  test('start sends the notification text and returns what Android says',
      () async {
    answer((call) => true);
    expect(
        await MusicServerKeepAwake.start(
            title: 'V-Musik server is on',
            text: 'Phones and Apple TVs can play V-Musik from this box',
            channelName: 'V-Musik server'),
        isTrue);
    expect(calls.single.method, 'start');
    expect(calls.single.arguments, {
      'title': 'V-Musik server is on',
      'text': 'Phones and Apple TVs can play V-Musik from this box',
      'channel': 'V-Musik server',
    });

    answer((call) => false);
    expect(await MusicServerKeepAwake.start(title: 't', text: 'x'), isFalse);
    expect(calls.last.arguments, {'title': 't', 'text': 'x'},
        reason: 'no channel name = Android keeps its own');
  });

  test('a refusal or no Android side is false, never an exception', () async {
    answer((call) => throw PlatformException(code: 'boom'));
    expect(await MusicServerKeepAwake.start(title: 't', text: 'x'), isFalse);
    expect(await MusicServerKeepAwake.running(), isFalse);
    expect(await MusicServerKeepAwake.standbyHint(), isNull);
    await MusicServerKeepAwake.stop();

    messenger.setMockMethodCallHandler(channel, null);
    expect(await MusicServerKeepAwake.start(title: 't', text: 'x'), isFalse);
    expect(await MusicServerKeepAwake.running(), isFalse);
    expect(await MusicServerKeepAwake.standbyHint(), isNull);
    await MusicServerKeepAwake.stop();
  });

  test('stop and running', () async {
    answer((call) => call.method == 'running' ? true : null);
    await MusicServerKeepAwake.stop();
    expect(await MusicServerKeepAwake.running(), isTrue);
    expect(calls.map((c) => c.method), ['stop', 'running']);
  });

  test('standby hints: the two known codes, anything else is none', () async {
    Object? code;
    answer((call) => code);
    code = 'low_power_standby';
    expect(await MusicServerKeepAwake.standbyHint(),
        MusicServerStandby.lowPowerStandby);
    code = 'fire_tv';
    expect(await MusicServerKeepAwake.standbyHint(), MusicServerStandby.fireTv);
    code = null;
    expect(await MusicServerKeepAwake.standbyHint(), isNull);
    code = 'something_new';
    expect(await MusicServerKeepAwake.standbyHint(), isNull);
    expect(calls.every((c) => c.method == 'standbyHint'), isTrue);
  });

  test('not Android: nothing is asked', () async {
    MusicServerKeepAwake.debugAndroid = false;
    answer((call) => true);
    expect(await MusicServerKeepAwake.start(title: 't', text: 'x'), isFalse);
    await MusicServerKeepAwake.stop();
    expect(await MusicServerKeepAwake.running(), isFalse);
    expect(await MusicServerKeepAwake.standbyHint(), isNull);
    expect(await MusicServerKeepAwake.openStandbySettings(), isFalse);
    expect(calls, isEmpty);
  });
}
