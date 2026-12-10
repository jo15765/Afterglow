import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Scrolls [context]'s whole box into view once this frame is laid out,
/// [margin] clear of the scrolling area's top and bottom edges, as little as
/// needed (nothing when it shows already), with a jump. Only while
/// [whileFocused] (when given) still has focus.
///
/// Flutter's D-pad traversal reveals only the focused node's own box. For a
/// text field that is its line of text, not the label and border around it,
/// and a plain `requestFocus` reveals nothing: in Settings > Debrid accounts
/// the token field stayed cut at the floating panel's lower edge and the
/// TorBox field and Save were focused out of sight below it (owner,
/// 2026-12-05).
void revealOnScreenSoon(BuildContext context,
    {FocusNode? whileFocused, double margin = 12}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    if (whileFocused != null && !whileFocused.hasFocus) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    box.showOnScreen(
      rect: Rect.fromLTRB(0, -margin, box.size.width, box.size.height + margin),
    );
  });
  SchedulerBinding.instance.ensureVisualUpdate();
}

/// Brings the end of its scrolling list into view when the remote reaches
/// the last control in it. Text under that control can't take focus, so the
/// list only ever scrolled as far as the control and the text's last line
/// stayed cut at the panel's edge: Dispatcharr's note about the password,
/// Online subtitles' note about what an add-on is sent (owner, 2026-12-05).
///
/// Only when a little is still hidden below (at most [maxHidden] of the
/// list's height), and never so far that the control leaves the view. A
/// jump, like every programmatic scroll on TV (NOTES.md §10).
class RevealListEnd extends StatefulWidget {
  const RevealListEnd({super.key, required this.child, this.maxHidden = 0.4});

  final Widget child;

  /// The most of the list's visible height that may still be hidden below
  /// the last control for the end to be brought up.
  final double maxHidden;

  @override
  State<RevealListEnd> createState() => _RevealListEndState();
}

class _RevealListEndState extends State<RevealListEnd> {
  static const _margin = 12.0;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    final context = node?.context;
    if (node == null || context == null || !context.mounted) return;
    if (context.findAncestorStateOfType<_RevealListEndState>() != this) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(node));
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _reveal(FocusNode node) {
    if (!mounted || !node.hasPrimaryFocus) return;
    final context = node.context;
    if (context == null || !context.mounted) return;
    final list = _verticalScrollable(context);
    if (list == null ||
        list.context.findAncestorStateOfType<_RevealListEndState>() != this) {
      return;
    }
    final position = list.position;
    if (!position.hasContentDimensions || !position.hasPixels) return;
    final hidden = position.maxScrollExtent - position.pixels;
    if (hidden <= 0.5 ||
        hidden > position.viewportDimension * widget.maxHidden) {
      return;
    }
    final view = list.context.findRenderObject();
    final box = context.findRenderObject();
    if (view is! RenderBox || !view.hasSize) return;
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final bottom = top + box.size.height;
    // Another control further down: Down goes there and reveals it.
    if (_controlBelow(node, list, view, bottom)) return;
    final room = top - _margin;
    if (room <= 0) return;
    final target = math.min(position.maxScrollExtent, position.pixels + room);
    if (target > position.pixels) position.jumpTo(target);
  }

  /// The nearest vertical list holding [context] (a row of chips or cards
  /// inside it scrolls sideways).
  static ScrollableState? _verticalScrollable(BuildContext context) {
    var list = context.findAncestorStateOfType<ScrollableState>();
    while (list != null && list.position.axis != Axis.vertical) {
      list = list.context.findAncestorStateOfType<ScrollableState>();
    }
    return list;
  }

  static bool _controlBelow(
      FocusNode node, ScrollableState list, RenderBox view, double bottom) {
    final scope = node.nearestScope;
    if (scope == null) return false;
    for (final other in scope.traversalDescendants) {
      if (identical(other, node) || !other.canRequestFocus) continue;
      final context = other.context;
      if (context == null || !context.mounted) continue;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (_verticalScrollable(context) != list) continue;
      if (box.localToGlobal(Offset.zero, ancestor: view).dy >= bottom - 1) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
