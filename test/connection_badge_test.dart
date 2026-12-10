i
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/connection_check.dart';
import 'package:nox_iptv/widgets/connection_badge.dart';
import 'package:nox_iptv/widgets/roll_down_menu.dart';

ConnectionAccount account(String id, {int? max, int active = 0}) =>
    ConnectionAccount(
        key: '$id.example|u',
        name: id,
        max: max,
        unlimited: max == null,
        status: () async => (max: max ?? 0, active: active));

void main() {
  final check = ConnectionCheck.instance;
  late Map<String, ConnectionAccount> accounts;

  setUp(() {
    check.reset();
    accounts = {
      'room': account('room', max: 5, active: 2),
      'full': account('full', max: 5, active: 5),
      'open': account('open', active: 3),
      'm3u': const ConnectionAccount(key: 'playlist:m3u', name: 'M3U'),
    };
    check.accountOf = (id) => accounts[id];
  });

  Future<void> pump(WidgetTester tester, String id) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Center(child: ConnectionBadge(playlistId: id)))));
    await tester.pumpAndSettle();
  }

  Color colourOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style!.color!;

  testWidgets('room left: the count in green', (tester) async {
    await pump(tester, 'room');
    expect(colourOf(tester, '2/5'), ConnectionBadge.free);
    expect(find.bySemanticsLabel('2 of 5 connections in use'), findsOneWidget);
  });

  testWidgets('maxed out: the count in red', (tester) async {
    await pump(tester, 'full');
    expect(colourOf(tester, '5/5'), ConnectionBadge.full);
  });

  testWidgets('no limit: green, with ∞', (tester) async {
    await pump(tester, 'open');
    expect(colourOf(tester, '3/∞'), ConnectionBadge.free);
  });

  testWidgets('an M3U playlist (no counts): nothing', (tester) async {
    await pump(tester, 'm3u');
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('the playlist menu shows it at the end of the row',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showRollDownMenu<String>(context,
                  anchor: null,
                  title: 'Jump to playlist',
                  items: const [
                    RollDownMenuItem(
                        value: 'jump:full',
                        icon: Icons.playlist_play,
                        label: 'Full playlist',
                        trailing: ConnectionBadge(playlistId: 'full')),
                  ]),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Full playlist'), findsOneWidget);
    expect(colourOf(tester, '5/5'), ConnectionBadge.full);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      "Multiview's picker: the playlist name and a small badge; one request "
      'for all the rows of an account', (tester) async {
    var asked = 0;
    accounts['shared'] = ConnectionAccount(
        key: 'shared.example|u',
        name: 'shared',
        max: 4,
        status: () async {
          asked++;
          return (max: 4, active: 1);
        });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      for (var i = 0; i < 12; i++)
        const ConnectionSourceTag(playlistId: 'shared', name: 'blck'),
    ]))));
    await tester.pumpAndSettle();
    expect(asked, 1, reason: 'twelve rows, one question');
    expect(find.text('blck'), findsNWidgets(12));
    expect(find.text('1/4'), findsNWidgets(12));
    final count = tester.widget<Text>(find.text('1/4').first);
    expect(count.style!.color, ConnectionBadge.free);
    expect(count.style!.fontSize, lessThan(12));
  });

  testWidgets('one playlist: the badge alone, no name', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ConnectionSourceTag(playlistId: 'full'))));
    await tester.pumpAndSettle();
    expect(find.text('5/5'), findsOneWidget);
    expect(find.byType(Text), findsOneWidget);
  });
}
