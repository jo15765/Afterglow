import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/held_key_swallow.dart';
import 'package:nox_iptv/widgets/live_source_drawer.dart';

/// Owner, Fire Stick, 2026-11-29: "back from the new multiview-more sources
/// closes multiview. The back double fires". The drawer closed on Back's
/// press; Android acts on its release, which then reached Multiview (no
/// handler there) and left it. The drawer keeps the release.
void main() {
  for (final key in [LogicalKeyboardKey.goBack, LogicalKeyboardKey.escape]) {
    testWidgets(
        'Back (${key.keyLabel}) closes the drawer and keeps its release',
        (tester) async {
      final channel = Channel(
          id: 'p::a',
          rawId: 'a',
          playlistId: 'p',
          name: 'ESPN HD',
          group: 'Sports',
          url: 'http://host/live/u/p/1.ts');
      late BuildContext page;
      int? picked = -9;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          page = context;
          return const Scaffold(body: SizedBox.expand());
        }),
      ));
      showLiveSourceDrawer(page, entries: [
        LiveSourceEntry(channel: channel, playlist: 'Main', current: true),
        LiveSourceEntry(
            channel: channel.copyWith(url: 'http://host/live/u/p/2.ts'),
            playlist: 'Main',
            current: false),
      ]).then((v) => picked = v);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-source-drawer')), findsOneWidget);

      // The remote's Back has no key of a PC keyboard: name its code.
      final physical =
          key == LogicalKeyboardKey.goBack ? PhysicalKeyboardKey.escape : null;
      await tester.sendKeyDownEvent(key, physicalKey: physical);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-source-drawer')), findsNothing);
      expect(picked, isNull);
      // Nothing under the drawer takes the release: it must be kept, or
      // Android turns it into a Back for the page.
      expect(await tester.sendKeyUpEvent(key, physicalKey: physical), isTrue);
      // A press right after a release would still be the same one (remotes
      // that repeat a held key as presses: HeldKeySwallow.repeatGap).
      await tester.pump(HeldKeySwallow.repeatGap * 2);
      expect(HeldKeySwallow.active, isFalse);
    });
  }
}
