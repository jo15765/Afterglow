import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';

/// Owner's Homatics photo (test build 1244, Main tabs = Top pill): the
/// focused "On Demand" slot wrapped onto two lines, the slot grew, and the
/// whole pill jumped up and down as the remote moved along it; every focused
/// slot grew a little (its ring is 2 px, the rest border 1). A label stays on
/// one line (shrunk to the slot, never "…") and focus changes nothing in the
/// layout: the pill's rect and every slot's rect are the same on any focus.
/// Home's pill is the same widget ([TvTopPill], `TopPillSpec`).
void main() {
  const labels = {
    'English': ['TV', 'Movies', 'On Demand', 'Sports Trak', 'Media Hub'],
    'Français': ['TV', 'Films', 'À la demande', 'Sports Trak', 'Media Hub'],
    'Deutsch': ['TV', 'Filme', 'Auf Abruf', 'Sports Trak', 'Media Hub'],
    'Ελληνικά': [
      'TV',
      'Ταινίες',
      'Κατά παραγγελία',
      'Sports Trak',
      'Media Hub',
    ],
    'Polski': ['TV', 'Filmy', 'Na żądanie', 'Sports Trak', 'Media Hub'],
    'Українська': ['TV', 'Фільми', 'За запитом', 'Sports Trak', 'Media Hub'],
  };

  for (final size in const [Size(960, 540), Size(1920, 1080)]) {
    for (final slotWidth in const [64.0, 72.0, 84.0]) {
      for (final MapEntry(key: language, value: names) in labels.entries) {
        testWidgets(
            '$language ${size.width.toInt()}x${size.height.toInt()} '
            'slot $slotWidth: focus moves nothing', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final scope = FocusScopeNode();
          addTearDown(scope.dispose);
          await tester.pumpWidget(MaterialApp(
              home: Align(
            alignment: Alignment.topCenter,
            child: TvTopPill(
              scope: scope,
              slotWidth: slotWidth,
              trailing: const SizedBox(width: 60, height: 20),
              items: [
                for (final (i, n) in names.indexed)
                  TvPillItem(
                      id: n,
                      icon: Icons.tv,
                      label: n,
                      selected: i == 1,
                      onTap: (_) {}),
              ],
            ),
          )));
          await tester.pumpAndSettle();
          Rect slotOf(String n) =>
              tester.getRect(find.byKey(ValueKey('top-pill-$n')));
          final pillAtRest = tester.getRect(find.byType(TvTopPill));
          final slotsAtRest = {for (final n in names) n: slotOf(n)};
          for (final n in names) {
            Focus.of(tester.element(find.text(n))).requestFocus();
            await tester.pumpAndSettle();
            expect(tester.getRect(find.byType(TvTopPill)), pillAtRest,
                reason: 'the pill with the focus on "$n"');
            for (final other in names) {
              expect(slotOf(other), slotsAtRest[other],
                  reason: 'slot "$other" with the focus on "$n"');
            }
            // One line: a paragraph of a single line's height.
            final text = find.text(n);
            final paragraph = tester.renderObject<RenderParagraph>(text);
            expect(
                paragraph.getFullHeightForCaret(const TextPosition(offset: 0)),
                lessThan(20),
                reason: '"$n" is one line');
            expect(paragraph.didExceedMaxLines, isFalse);
            final shown = tester.getRect(text);
            final slot = slotOf(n);
            expect(shown.left, greaterThanOrEqualTo(slot.left - 0.5),
                reason: '"$n" fits its slot');
            expect(shown.right, lessThanOrEqualTo(slot.right + 0.5));
          }
          // Left / Right along it, too.
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pumpAndSettle();
          expect(tester.getRect(find.byType(TvTopPill)), pillAtRest);
        });
      }
    }
  }
}
