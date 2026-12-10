import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/channel_numbers.dart';
import 'package:nox_iptv/services/m3u_parser.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';

// di5cord20 (Discord, 2026-12-02): "honour channel numbers from providers
// ... key them in to change channels". The owner's Tuliprox sends a distinct
// `num` on every live channel of its Xtream output (17,320 on trex_1, with
// gaps like 81 -> 454); its M3U output has no tvg-chno.

Channel _ch(String id, {int? number, String playlist = 'pl'}) => Channel(
    id: '$playlist::$id',
    rawId: id,
    playlistId: playlist,
    name: id,
    group: 'G',
    url: 'http://h/$id.ts',
    number: number);

class _Target implements ChannelNumberTarget {
  _Target(this.shown, this.all);

  final List<Channel> shown;
  final List<Channel> all;
  bool takes = true;
  final played = <Channel>[];

  @override
  bool get takesNumbers => takes;
  @override
  List<Channel> get numberedList => shown;
  @override
  List<Channel> allNumbered() => all;
  @override
  String? get numberPlaylistId => 'pl';
  @override
  void playNumbered(Channel channel) => played.add(channel);
}

KeyDownEvent _down(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) =>
    KeyDownEvent(
        physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero);

KeyUpEvent _up(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) =>
    KeyUpEvent(
        physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero);

const _digits = [
  (LogicalKeyboardKey.digit0, PhysicalKeyboardKey.digit0),
  (LogicalKeyboardKey.digit1, PhysicalKeyboardKey.digit1),
  (LogicalKeyboardKey.digit2, PhysicalKeyboardKey.digit2),
  (LogicalKeyboardKey.digit3, PhysicalKeyboardKey.digit3),
  (LogicalKeyboardKey.digit4, PhysicalKeyboardKey.digit4),
  (LogicalKeyboardKey.digit5, PhysicalKeyboardKey.digit5),
  (LogicalKeyboardKey.digit6, PhysicalKeyboardKey.digit6),
  (LogicalKeyboardKey.digit7, PhysicalKeyboardKey.digit7),
  (LogicalKeyboardKey.digit8, PhysicalKeyboardKey.digit8),
  (LogicalKeyboardKey.digit9, PhysicalKeyboardKey.digit9),
];

/// Presses and releases each digit of [number]; true when every press was
/// taken.
bool _type(String number) {
  var taken = true;
  for (final d in number.split('')) {
    final (logical, physical) = _digits[int.parse(d)];
    taken &= ChannelNumberKeys.instance.handle(_down(logical, physical));
    ChannelNumberKeys.instance.handle(_up(logical, physical));
  }
  return taken;
}

void main() {
  group('reading the numbers', () {
    test('Channel.numberFrom: whole positive numbers only', () {
      expect(Channel.numberFrom(105), 105);
      expect(Channel.numberFrom('7199'), 7199);
      expect(Channel.numberFrom(' 42 '), 42);
      expect(Channel.numberFrom(0), isNull);
      expect(Channel.numberFrom('0'), isNull);
      expect(Channel.numberFrom(-3), isNull);
      expect(Channel.numberFrom('5.1'), isNull);
      expect(Channel.numberFrom(''), isNull);
      expect(Channel.numberFrom(null), isNull);
    });

    test('Xtream num (int or string) becomes the channel number', () async {
      final channels = await http.runWithClient(
          () => XtreamApiService(
                  server: 'http://host:80',
                  username: 'u',
                  password: 'p',
                  playlistId: 'pl')
              .getLiveStreams(categoryNames: const {}),
          () => MockClient((req) async => http.Response(
              jsonEncode([
                {'num': 81, 'stream_id': 1, 'name': 'A'},
                {'num': '454', 'stream_id': 2, 'name': 'B'},
                {'num': 0, 'stream_id': 3, 'name': 'C'},
                {'stream_id': 4, 'name': 'D'},
              ]),
              200)));
      final byName = {for (final c in channels) c.name: c.number};
      expect(byName, {'A': 81, 'B': 454, 'C': null, 'D': null});
    });

    test('M3U tvg-chno on live channels, never on movies', () {
      final list = M3uParser.parse('''
#EXTM3U
#EXTINF:-1 tvg-id="a" tvg-chno="105" group-title="News",A
http://h/a.ts
#EXTINF:-1 tvg-id="b" group-title="News",B
http://h/b.ts
#EXTINF:-1 tvg-id="m" tvg-chno="9" group-title="Movies",M
http://h/m.mp4
''', playlistId: 'pl');
      final by = {for (final c in list) c.name: c.number};
      expect(by['A'], 105);
      expect(by['B'], isNull);
      expect(by['M'], isNull);
    });

    test('kept through the saved list, copies and unique ids', () {
      final c = _ch('a', number: 7199);
      expect(Channel.fromJson(c.toJson()).number, 7199);
      expect(c.copyWith(url: 'http://x').number, 7199);
      final unique = Channel.withUniqueIds([c, _ch('a', number: 7200)]);
      expect(unique.map((c) => c.number), [7199, 7200]);
      expect(_ch('b').toJson().containsKey('number'), isFalse);
    });
  });

  group('which channel a number names', () {
    final numbered = [_ch('a', number: 81), _ch('b', number: 454)];
    final plain = [_ch('x'), _ch('y'), _ch('z')];
    final all = [
      ...numbered,
      _ch('other', number: 900, playlist: 'pl2'),
      _ch('mine', number: 900),
      _ch('elsewhere', number: 55910, playlist: 'pl2'),
    ];

    test('the list on screen by its own numbers', () {
      expect(ChannelNumbers.find(454, shown: numbered, all: () => all)?.rawId,
          'b');
    });

    test('a list without numbers by place, as the guide shows it', () {
      expect(ChannelNumbers.find(2, shown: plain, all: () => all)?.rawId, 'y');
      expect(ChannelNumbers.find(4, shown: plain, all: () => all), isNull);
    });

    test('another group: the playing playlist first, then any', () {
      expect(
          ChannelNumbers.find(900,
                  shown: numbered, all: () => all, playlistId: 'pl')
              ?.rawId,
          'mine');
      expect(
          ChannelNumbers.find(55910,
                  shown: numbered, all: () => all, playlistId: 'pl')
              ?.rawId,
          'elsewhere');
      expect(ChannelNumbers.find(12, shown: numbered, all: () => all), isNull);
    });

    test('what the guide shows before each row', () {
      expect(
          ChannelNumbers.shown(numbered, 1, provider: true, positions: false),
          454);
      expect(ChannelNumbers.shown(plain, 1, provider: true, positions: false),
          2);
      // Off: today's row count, or nothing.
      expect(
          ChannelNumbers.shown(numbered, 1, provider: false, positions: true),
          2);
      expect(
          ChannelNumbers.shown(numbered, 1, provider: false, positions: false),
          isNull);
      expect(ChannelNumbers.widestDigits(all, provider: true), 5);
      expect(ChannelNumbers.widestDigits(plain, provider: true), 1);
    });
  });

  group('the number keys', () {
    late _Target target;

    setUp(() {
      ChannelNumberKeys.instance.debugReset();
      target = _Target([_ch('a', number: 81), _ch('b', number: 454)], [
        _ch('a', number: 81),
        _ch('b', number: 454),
        _ch('c', number: 7199),
      ]);
      ChannelNumberKeys.instance.register(target);
    });

    tearDown(() => ChannelNumberKeys.instance.debugReset());

    testWidgets('digits gather, then the channel plays 2 s later',
        (tester) async {
      expect(_type('454'), isTrue);
      expect(ChannelNumberKeys.instance.entry.value?.digits, '454');
      expect(ChannelNumberKeys.instance.entry.value?.channel?.rawId, 'b');
      await tester.pump(const Duration(milliseconds: 1900));
      expect(target.played, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      expect(target.played.single.rawId, 'b');
      expect(ChannelNumberKeys.instance.entry.value, isNull);
    });

    testWidgets('OK plays at once and is taken', (tester) async {
      _type('7199');
      expect(
          ChannelNumberKeys.instance.handle(
              _down(LogicalKeyboardKey.select, PhysicalKeyboardKey.select)),
          isTrue);
      expect(target.played.single.rawId, 'c');
      // Its release too: it must not press what is focused.
      expect(
          ChannelNumberKeys.instance.handle(
              _up(LogicalKeyboardKey.select, PhysicalKeyboardKey.select)),
          isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(target.played, hasLength(1));
    });

    testWidgets('Back forgets the digits; arrows forget and pass',
        (tester) async {
      _type('45');
      expect(
          ChannelNumberKeys.instance.handle(
              _down(LogicalKeyboardKey.goBack, PhysicalKeyboardKey.escape)),
          isTrue);
      expect(ChannelNumberKeys.instance.entry.value, isNull);
      _type('8');
      expect(
          ChannelNumberKeys.instance.handle(_down(
              LogicalKeyboardKey.arrowDown, PhysicalKeyboardKey.arrowDown)),
          isFalse);
      expect(ChannelNumberKeys.instance.entry.value, isNull);
      await tester.pump(const Duration(seconds: 3));
      expect(target.played, isEmpty);
    });

    testWidgets('a number nobody has: "No channel N", then gone',
        (tester) async {
      _type('12');
      await tester.pump(const Duration(seconds: 2));
      expect(target.played, isEmpty);
      expect(ChannelNumberKeys.instance.entry.value?.missing, isTrue);
      expect(ChannelNumberKeys.instance.entry.value?.digits, '12');
      await tester.pump(ChannelNumberKeys.missingFor);
      expect(ChannelNumberKeys.instance.entry.value, isNull);
    });

    testWidgets('setting off / app not ready: digits pass through',
        (tester) async {
      target.takes = false;
      expect(_type('4'), isFalse);
      target.takes = true;
      ChannelNumberKeys.instance.isActive = () => false;
      expect(_type('4'), isFalse);
      expect(ChannelNumberKeys.instance.entry.value, isNull);
    });

    testWidgets('a text field with the cursor keeps its digits',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: TextField(
                  autofocus: true,
                  controller: controller,
                  // tv-text-field-gate: exempt — a test field.
                  decoration: const InputDecoration()))));
      await tester.pump();
      expect(_type('4'), isFalse);
    });

    testWidgets('through the real key path: the focused widget never sees it',
        (tester) async {
      ChannelNumberKeys.instance.install();
      final seen = <LogicalKeyboardKey>[];
      await tester.pumpWidget(MaterialApp(
          home: Focus(
              autofocus: true,
              onKeyEvent: (_, e) {
                if (e is KeyDownEvent) seen.add(e.logicalKey);
                return KeyEventResult.handled;
              },
              child: const SizedBox.expand())));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(seen, isEmpty);
      expect(target.played.single.rawId, 'a');
      // Without digits typed, OK goes where it always did.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(seen, [LogicalKeyboardKey.select]);
    });
  });
}
