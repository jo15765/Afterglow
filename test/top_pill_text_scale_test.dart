import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';

/// On Demand's sub-pill is an overlay hung under its anchor slot, shown only
/// while the remote is in it (owner, 1243): at any system text size (iPad
/// Dynamic Type, Android font scale) the bar keeps its height when it opens
/// (nothing under it moves), and the sub-pill shows whole on screen.
void main() {
  for (final scale in [1.0, 1.5, 3.0]) {
    testWidgets('the sub-pill opens over the page at text scale $scale',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scope = FocusScopeNode();
      addTearDown(scope.dispose);
      final controller = TvTopPillController();
      TvPillItem item(String id, {bool selected = false}) => TvPillItem(
          id: id, icon: Icons.tv, label: id, selected: selected, onTap: (_) {});
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: TvTopPill(
                        scope: scope,
                        controller: controller,
                        items: [item('ondemand', selected: true)],
                        subItems: [
                          item('Movies', selected: true),
                          item('Series')
                        ],
                        subAnchorId: 'ondemand',
                      ),
                    ),
                  ))));
      await tester.pumpAndSettle();
      final closed = tester.getRect(find.byType(TvTopPill));
      final sub = find.byKey(const ValueKey('top-sub-pill-Movies'));
      expect(sub, findsNothing, reason: 'closed until asked');
      controller.openSub();
      await tester.pumpAndSettle();
      expect(controller.subOpen, isTrue);
      expect(tester.getRect(find.byType(TvTopPill)), closed,
          reason: 'an overlay: the bar keeps its size');
      final slot = tester.getRect(sub);
      expect(slot.top, greaterThanOrEqualTo(closed.bottom - 1));
      expect(slot.bottom, lessThanOrEqualTo(720));
      expect(Focus.of(tester.element(find.text('Movies'))).hasFocus, isTrue,
          reason: 'the remote on its selected slot');
      // Up: back to the anchor, closed.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(sub, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
