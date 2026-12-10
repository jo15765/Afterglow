import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/radio_detect.dart';
import 'package:nox_iptv/widgets/radio_screen.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

class _Playing extends VideoPlayerHdrController {
  _Playing() : super.networkUrl(Uri.parse('https://example.com/radio.ts')) {
    value = const VideoPlayerHdrValue(
        duration: Duration.zero, isInitialized: true, isPlaying: true);
  }
  @override
  int get textureId => 7;
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
  @override
  Future<bool> isHdrSupported() async => false;
}

final _radio = Channel(
  id: 'p::bbc.r4',
  rawId: 'bbc.r4',
  playlistId: 'p',
  name: 'BBC Radio 4',
  group: 'Radio',
  url: 'http://host/live/u/pw/40.ts',
);

const _audioOnly = {'audioMime': 'audio/mp4a-latm', 'audioChannels': 2};
const _withPicture = {
  'mime': 'video/avc',
  'width': 1920,
  'height': 1080,
  'audioMime': 'audio/mp4a-latm',
  'audioChannels': 2,
};

Widget _app(Widget child) =>
    MaterialApp(home: Scaffold(body: SizedBox.expand(child: child)));

double _opacity(WidgetTester tester) =>
    tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

void main() {
  group('RadioDetect', () {
    test('Android: sound without a video format = radio', () {
      expect(RadioDetect.androidAudioOnly(_audioOnly), isTrue);
      expect(RadioDetect.androidAudioOnly(_withPicture), isFalse);
    });

    test('Android: a video format without a size still counts as a picture',
        () {
      expect(
          RadioDetect.androidAudioOnly(
              {..._audioOnly, 'mime': 'video/hevc', 'height': -1}),
          isFalse);
    });

    test('Android: nothing at all (starting) is not radio', () {
      expect(RadioDetect.androidAudioOnly(const {}), isFalse);
    });

    test('mpv: no video track and sound = radio', () {
      expect(RadioDetect.mpvAudioOnly('', '2'), isTrue);
      expect(RadioDetect.mpvAudioOnly('1', '2'), isFalse);
      expect(RadioDetect.mpvAudioOnly('', ''), isFalse);
      expect(RadioDetect.mpvAudioOnly(' ', '0'), isFalse);
    });

    test('AetherEngine: no picture, no video codec and a sound track = radio',
        () {
      bool radio(
              {bool first = false,
              String? codec,
              int? height,
              int audio = 1}) =>
          RadioDetect.aetherAudioOnly(
              firstFrame: first,
              videoCodec: codec,
              videoHeight: height,
              audioTracks: audio);
      expect(radio(), isTrue);
      expect(radio(codec: ''), isTrue);
      // A 4K channel slow to show its first picture already has its codec.
      expect(radio(codec: 'hevc'), isFalse);
      expect(radio(height: 2160), isFalse);
      expect(radio(first: true), isFalse);
      expect(radio(audio: 0), isFalse); // nothing read yet
    });

    test('RadioWatch: three readings in a row turn it on, a picture off', () {
      final w = RadioWatch();
      expect(w.add(true), isFalse);
      expect(w.add(true), isFalse);
      expect(w.add(false), isFalse); // a picture resets the run
      expect(w.add(true), isFalse);
      expect(w.add(true), isFalse);
      expect(w.add(true), isTrue);
      expect(w.on, isTrue);
      expect(w.add(true), isFalse);
      expect(w.add(false), isTrue);
      expect(w.on, isFalse);
    });
  });

  testWidgets('a preview shows the logo fallback, the name and "Radio"',
      (tester) async {
    await tester.pumpWidget(_app(RadioScreen(channel: _radio)));
    expect(find.text('BBC Radio 4'), findsOneWidget);
    expect(find.text('Radio'), findsOneWidget);
    expect(find.byIcon(Icons.radio), findsOneWidget);
    expect(find.byType(AnimatedAlign), findsNothing); // no drift in previews
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('full screen dims after 2 min, a button wakes it, it drifts',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(RadioScreen(channel: _radio, full: true)));
    expect(_opacity(tester), 1);
    final start =
        tester.widget<AnimatedAlign>(find.byType(AnimatedAlign)).alignment;
    expect(start, Alignment.center);

    await tester.pump(const Duration(seconds: 31));
    final moved =
        tester.widget<AnimatedAlign>(find.byType(AnimatedAlign)).alignment;
    expect(moved, isNot(Alignment.center));

    await tester.pump(RadioScreen.dimAfter);
    expect(_opacity(tester), RadioScreen.dimmedOpacity);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_opacity(tester), 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a key on the radio screen still reaches the player',
      (tester) async {
    var got = 0;
    await tester.pumpWidget(_app(Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent) got++;
        return KeyEventResult.handled;
      },
      child: RadioScreen(channel: _radio, full: true),
    )));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(got, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Android layer: shows after 3 audio-only seconds, hides on a '
      'picture', (tester) async {
    var stats = <Object?, Object?>{..._audioOnly};
    final controller = _Playing();
    await tester.pumpWidget(_app(RadioLayer(
      controller: controller,
      channel: _radio,
      statsOf: (_) async => stats,
    )));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(RadioScreen), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(RadioScreen), findsOneWidget);
    expect(find.text('BBC Radio 4'), findsOneWidget);

    stats = {..._withPicture};
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(RadioScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Android layer: a paused player is never read', (tester) async {
    var asked = 0;
    final controller = _Playing();
    controller.value = controller.value.copyWith(isPlaying: false);
    await tester.pumpWidget(_app(RadioLayer(
      controller: controller,
      channel: _radio,
      statsOf: (_) async {
        asked++;
        return _audioOnly;
      },
    )));
    await tester.pump(const Duration(seconds: 5));
    expect(asked, 0);
    expect(find.byType(RadioScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
