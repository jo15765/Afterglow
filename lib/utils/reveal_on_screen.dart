import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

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

class RevealListEnd extends StatefulWidget {
  const RevealListEnd({super.key, required this.child, this.maxHidden = 0.4});

  final Widget child;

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

    if (_controlBelow(node, list, view, bottom)) return;
    final room = top - _margin;
    if (room <= 0) return;
    final target = math.min(position.maxScrollExtent, position.pixels + room);
    if (target > position.pixels) position.jumpTo(target);
  }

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
