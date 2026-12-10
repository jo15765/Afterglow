// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'phone_pill_bar.dart';

/// Phones / tablets, full-screen player (owner, 2026-11-29: "a menu option
/// bar ... keeping the pill" of the main tabs and Media Hub): the bottom
/// buttons in the same floating pill ([PhonePillShell], [PhonePillSlot]).
///
/// [slots] are the first pill. A [PlayerPillPage] among them is a slot that
/// swaps the pill for its own (owner: "the more just swaps the first pill
/// with a new one"): Back first, then the page's slots, sliding sideways
/// when they don't fit. Android's player buttons ([LabeledIconButton]) and
/// the iPhone's track buttons draw as pill slots inside it ([inPill]).
class PlayerPill extends StatefulWidget {
  const PlayerPill({super.key, required this.slots, this.visible = true});

  final List<Widget> slots;

  /// False while the player's controls are hidden: the first pill is back
  /// the next time they show.
  final bool visible;

  /// Slot width: five slots and the pill's edge fit a 390-pt phone.
  static const slotWidth = 70.0;

  /// The narrowest a slot gets so the pill's slots all fit (cillfog,
  /// 2026-11-29, phone in portrait: the pill was narrower than five 70 px
  /// slots, the scroll cut into More and the gap after it looked smaller
  /// than the one before Favourite). Narrower than this, they scroll.
  static const minSlotWidth = 56.0;

  /// Slot width in the centred pill of a phone on its side or a tablet
  /// ([PlayerPillRow]): room for "Audio & subtitles" at its full size.
  static const wideSlotWidth = 104.0;

  /// True under a [PlayerPill]: a player button draws as a pill slot.
  static bool inPill(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PillScope>() != null;

  /// A slot of the pill: [PhonePillSlot] at [slotWidth], or narrower when
  /// that lets every slot fit ([minSlotWidth]).
  static Widget slot({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    String? semanticLabel,
    String? detail,
    Color? iconColor,
    bool selected = false,
  }) =>
      _PillSlotBox(
        key: key,
        child: PhonePillSlot(
          icon: icon,
          label: label,
          semanticLabel: semanticLabel,
          detail: detail,
          iconColor: iconColor,
          selected: selected,
          onTap: onTap,
        ),
      );

  @override
  State<PlayerPill> createState() => _PlayerPillState();
}

/// A slot of the first pill that opens a second one ([slots]). Nothing
/// when [slots] is empty.
class PlayerPillPage extends StatelessWidget {
  const PlayerPillPage({
    super.key,
    required this.id,
    required this.icon,
    required this.label,
    required this.slots,
  });

  final String id;
  final IconData icon;
  final String label;
  final List<Widget> slots;

  @override
  Widget build(BuildContext context) {
    if (slots.isEmpty) return const SizedBox.shrink();
    final scope = context.dependOnInheritedWidgetOfExactType<_PillScope>();
    return PlayerPill.slot(
      icon: icon,
      label: label,
      onTap: () => scope?.open(id),
    );
  }
}

class _PlayerPillState extends State<PlayerPill> {
  String? _page;

  @override
  void didUpdateWidget(PlayerPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible) _page = null;
  }

  void _open(String? id) => setState(() => _page = id);

  @override
  Widget build(BuildContext context) {
    final most =
        context.dependOnInheritedWidgetOfExactType<_PillRoom>()?.slotWidth ??
            PlayerPill.slotWidth;
    final page = _page == null
        ? null
        : widget.slots
            .whereType<PlayerPillPage>()
            .where((p) => p.id == _page)
            .firstOrNull;
    final slots = page == null
        ? widget.slots
        : [
            PlayerPill.slot(
              key: const ValueKey('pill-back'),
              icon: Icons.chevron_left,
              label: tr('Back'),
              onTap: () => _open(null),
            ),
            ...page.slots,
          ];
    return PhonePillShell(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The scroll view's 4 px each side.
          final room = constraints.maxWidth - 8;
          final width = !room.isFinite || slots.length * most <= room
              ? most
              : (room / slots.length).floorToDouble().clamp(
                    PlayerPill.minSlotWidth,
                    most,
                  );
          return _PillScope(
            open: _open,
            slotWidth: width,
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: Offset(page == null ? -0.08 : 0.08, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: SingleChildScrollView(
                  key: ValueKey(page?.id ?? 'main'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: slots),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The player's bottom row on phones / tablets: the badges ([info]) and the
/// pill. Wide (a phone on its side, a tablet; [wideFrom]): the badges on the
/// left and the pill in the middle of the screen with wider slots
/// ([PlayerPill.wideSlotWidth]), at most 62 % of the row (owner, 2026-11-29,
/// phone on its side: "the pill could be more centered or take up more
/// space": it sat at the right edge with "Audio & subtitles" shrunk).
/// Narrow: the badges, then the pill centred under them.
class PlayerPillRow extends StatelessWidget {
  const PlayerPillRow({
    super.key,
    required this.info,
    required this.pill,
    this.wideFrom = 600,
    this.narrowTopGap = 0,
  });

  final Widget info;
  final Widget pill;
  final double wideFrom;

  /// Space above the badges in the narrow layout.
  final double narrowTopGap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < wideFrom) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (narrowTopGap > 0) SizedBox(height: narrowTopGap),
                info,
                const SizedBox(height: 6),
                Center(child: pill),
              ],
            );
          }
          // The badges and an empty side share what the pill leaves, so
          // the pill sits in the middle.
          return Row(children: [
            Expanded(child: info),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.62),
              child:
                  _PillRoom(slotWidth: PlayerPill.wideSlotWidth, child: pill),
            ),
            const SizedBox(width: 8),
            const Spacer(),
          ]);
        },
      );
}

/// The widest a [PlayerPill]'s slots get under it ([PlayerPillRow]).
class _PillRoom extends InheritedWidget {
  const _PillRoom({required this.slotWidth, required super.child});

  final double slotWidth;

  @override
  bool updateShouldNotify(_PillRoom oldWidget) =>
      slotWidth != oldWidget.slotWidth;
}

class _PillScope extends InheritedWidget {
  const _PillScope({
    required this.open,
    required this.slotWidth,
    required super.child,
  });

  final void Function(String? id) open;

  /// Every slot's width in this pill ([PlayerPill.slot]).
  final double slotWidth;

  @override
  bool updateShouldNotify(_PillScope oldWidget) =>
      slotWidth != oldWidget.slotWidth;
}

/// A slot at the pill's slot width (its [_PillScope]).
class _PillSlotBox extends StatelessWidget {
  const _PillSlotBox({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: context
                .dependOnInheritedWidgetOfExactType<_PillScope>()
                ?.slotWidth ??
            PlayerPill.slotWidth,
        child: child,
      );
}
