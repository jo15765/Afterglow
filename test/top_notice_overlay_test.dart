import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The player's Sources / Tuliprox messages roll down from the top instead
/// of a snackbar over the player bar and Sources (owner, 2026-11-23).
void main() {
  // Transparent popups is for reminders and goal alerts: without its fill
  // the notice's text ran into V-Musik's search field under it on a phone
  // (owner's screenshot, 2026-12-06).
  testWidgets('keeps its dark pill with Transparent popups on', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    await storage.setTransparentPopups(true);
    await tester.pumpWidget(ChangeNotifierProvider<AppPreferences>.value(
      value: AppPreferences(storage),
      child: const MaterialApp(home: Stack(children: [TopNoticeOverlay()])),
    ));
    TopNotice.show("Couldn't play Fvck Them All.",
        duration: const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final card =
        tester.widget<Material>(find.byKey(const ValueKey('top-notice')));
    expect(card.color!.a, greaterThan(0.9));
    expect(card.elevation, 12);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const ValueKey('top-notice')), findsNothing);
  });

  testWidgets('rolls down from the top, leaves focus alone, then goes',
      (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: [
        Focus(focusNode: focus, autofocus: true, child: const SizedBox()),
        const TopNoticeOverlay(),
      ]),
    ));
    expect(find.byKey(const ValueKey('top-notice')), findsNothing);

    TopNotice.show('Source changed to UK| SKY SPORTS F1 FHD.',
        duration: const Duration(seconds: 2));
    await tester.pump(); // built above the screen
    await tester.pump(); // starts sliding down
    await tester.pump(const Duration(milliseconds: 300));
    final card = find.byKey(const ValueKey('top-notice'));
    expect(card, findsOneWidget);
    expect(
        find.text('Source changed to UK| SKY SPORTS F1 FHD.'), findsOneWidget);
    // At the top of the screen, never where the player bar is.
    expect(tester.getTopLeft(card).dy, lessThan(100));
    expect(focus.hasFocus, isTrue);

    // A newer message replaces it.
    TopNotice.show('That source is already on the list.',
        duration: const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('That source is already on the list.'), findsOneWidget);

    // Rolls back up and leaves the tree.
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const ValueKey('top-notice')), findsNothing);
  });

  // "Opening the usenet file…" (90 s) stayed its full time over the player
  // and the TV home after the file opened in 2 s: taking it down did nothing
  // (di5cord20, LOG-3D38NK, 2026-12-05).
  testWidgets('taken down: rolls up at once, not when its time runs out',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: TopNoticeOverlay()));
    const waiting = 'Opening the usenet file…';
    TopNotice.show(waiting, duration: const Duration(seconds: 90));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(waiting), findsOneWidget);

    TopNotice.hide(waiting);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const ValueKey('top-notice')), findsNothing,
        reason: 'gone well before its 90 s');

    // Taken down while still rolling in: gone too.
    TopNotice.show(waiting, duration: const Duration(seconds: 90));
    await tester.pump(); // built above the screen
    TopNotice.hide(waiting);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const ValueKey('top-notice')), findsNothing);

    // A newer message is never taken down by an older one's hide.
    TopNotice.show(waiting, duration: const Duration(seconds: 90));
    await tester.pump();
    TopNotice.show('Source changed.', duration: const Duration(seconds: 5));
    TopNotice.hide(waiting);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Source changed.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
