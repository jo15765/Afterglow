// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'hold_to_activate.dart';
import 'phone_pill_bar.dart';

class TvPillItem {
  const TvPillItem({
    required this.id,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.focusNode,
    this.onHold,
    this.onMoveStep,
  });

  final String id;
  final IconData icon;
  final String label;
  final void Function(BuildContext slotContext) onTap;
  final bool selected;

  final FocusNode? focusNode;

  final void Function(BuildContext slotContext)? onHold;

  final ValueChanged<int>? onMoveStep;
}

class TvTopPillController {
  _TvTopPillState? _state;

  void openSub() => _state?._openSub();

  bool get subOpen => _state?._subOpen ?? false;
}

class TopPillSpec {
  const TopPillSpec({required this.items, this.slides = false, this.trailing});

  final List<TvPillItem> Function(BuildContext homeContext) items;
  final bool slides;

  final Widget? trailing;
}

class TvTopPill extends StatefulWidget {
  const TvTopPill({
    super.key,
    required this.items,
    required this.scope,
    this.onDown,
    this.onFocusChange,
    this.slotWidth = 72,
    this.trailing,
    this.subItems = const [],
    this.subAnchorId,
    this.controller,
  });

  final List<TvPillItem> items;
  final FocusScopeNode scope;

  final VoidCallback? onDown;
  final ValueChanged<bool>? onFocusChange;
  final double slotWidth;

  final List<TvPillItem> subItems;
  final String? subAnchorId;

  final TvTopPillController? controller;

  final Widget? trailing;

  @override
  State<TvTopPill> createState() => _TvTopPillState();
}

class _TvTopPillState extends State<TvTopPill> {
  final _own = <String, FocusNode>{};
  final _scroll = ScrollController();

  final _anchor = LayerLink();

  static const _subFontSize = 12.0;

  bool get _hasSub =>
      widget.subItems.isNotEmpty &&
      widget.items.any((i) => i.id == widget.subAnchorId);

  bool _subOpen = false;

  bool _subEntered = false;

  final _portal = OverlayPortalController();

  bool _portalBuilt = false;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
  }

  @override
  void didUpdateWidget(TvTopPill old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._state == this) old.controller!._state = null;
      widget.controller?._state = this;
    }
    if (!_hasSub && _subOpen) _closeSub();
  }

  void _openSub() {
    if (!mounted || !_hasSub) return;
    if (!_subOpen) {
      setState(() {
        _subOpen = true;
        _subEntered = false;
      });
    }
    _syncPortal();
    _focusSubWhenBuilt(3);
  }

  void _focusSubWhenBuilt(int frames) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_subOpen) return;
      final selected = widget.subItems.indexWhere((i) => i.selected);
      final node = _nodeOf(widget.subItems[selected < 0 ? 0 : selected]);
      if (node.context?.mounted ?? false) {
        node.requestFocus();
      } else if (frames > 0) {
        _focusSubWhenBuilt(frames - 1);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _closeSub() {
    if (!_subOpen) return;
    _subOpen = false;
    _subEntered = false;
    if (mounted) setState(() {});
  }

  void _syncPortal() {
    if (!mounted || !_hasSub || !(_portalBuilt)) return;
    if (_subOpen && !_portal.isShowing) {
      _portal.show();
    } else if (!_subOpen && _portal.isShowing) {
      _portal.hide();
    }
  }

  void _onSubFocus(bool has) {
    if (has) {
      _subEntered = true;
    } else if (_subEntered) {
      _closeSub();
    }
  }

  FocusNode _nodeOf(TvPillItem item) =>
      item.focusNode ??
      _own.putIfAbsent(
        item.id,
        () => FocusNode(debugLabel: 'top-pill-${item.id}'),
      );

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller!._state = null;
    for (final n in _own.values) {
      n.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  int get _focusedIndex => widget.items.indexWhere((i) => _nodeOf(i).hasFocus);

  int get _subFocusedIndex =>
      widget.subItems.indexWhere((i) => _nodeOf(i).hasFocus);

  void _focusAt(int index) {
    if (index < 0 || index >= widget.items.length) return;
    _nodeOf(widget.items[index]).requestFocus();
  }

  void _focusSubAt(int index) {
    if (index < 0 || index >= widget.subItems.length) return;
    _nodeOf(widget.subItems[index]).requestFocus();
  }

  void _onScopeFocus(bool has) {
    widget.onFocusChange?.call(has);
    if (!has) {
      _closeSub();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || FocusManager.instance.primaryFocus != widget.scope) {
        return;
      }
      final selected = widget.items.indexWhere((i) => i.selected);
      _focusAt(selected < 0 ? 0 : selected);
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final sub = _hasSub ? _subFocusedIndex : -1;
    if (sub >= 0) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (sub > 0) _focusSubAt(sub - 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (sub < widget.subItems.length - 1) _focusSubAt(sub + 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        final anchor =
            widget.items.indexWhere((i) => i.id == widget.subAnchorId);
        _focusAt(anchor);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (event is KeyDownEvent) widget.onDown?.call();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final at = _focusedIndex;

    final step = at >= 0 ? widget.items[at].onMoveStep : null;
    if (step != null) {
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        step(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_subOpen && !_subEntered) _closeSub();
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (at > 0) _focusAt(at - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (at >= 0 && at < widget.items.length - 1) _focusAt(at + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (event is KeyDownEvent) {

        if (_hasSub && at >= 0 && widget.items[at].id == widget.subAnchorId) {
          _openSub();
        } else {
          widget.onDown?.call();
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: widget.scope,
      onFocusChange: _onScopeFocus,
      child: Focus(

        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: _withSub(PhonePillShell(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in widget.items)
                      _anchored(
                          item,
                          _TvPillSlot(
                            key: ValueKey('top-pill-${item.id}'),
                            item: item,
                            node: _nodeOf(item),
                            width: widget.slotWidth,
                          )),
                  ],
                ),
              ),
            ),
            if (widget.trailing case final trailing?) trailing,
          ]),
        )),
      ),
    );
  }

  Widget _anchored(TvPillItem item, Widget slot) =>
      item.id == widget.subAnchorId
          ? TapRegion(
              groupId: this,
              child: CompositedTransformTarget(link: _anchor, child: slot))
          : slot;

  void _onTapOutsideSub(PointerDownEvent _) {
    if (!_subOpen) return;
    final inSub = widget.subItems.any((i) => _nodeOf(i).hasFocus);
    _closeSub();
    if (!inSub) return;
    for (final item in widget.items) {
      if (item.id == widget.subAnchorId) _nodeOf(item).requestFocus();
    }
  }

  Widget _withSub(Widget main) {

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _portalBuilt = _hasSub;
      _syncPortal();
    });
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (_) => !_hasSub
          ? const SizedBox.shrink()
          : Stack(children: [
              Positioned(
                left: 0,
                top: 0,
                child: CompositedTransformFollower(
                  link: _anchor,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomCenter,
                  followerAnchor: Alignment.topCenter,
                  offset: const Offset(0, 6),
                  child: Focus(

                    canRequestFocus: false,
                    skipTraversal: true,
                    onFocusChange: _onSubFocus,
                    child: TapRegion(
                        groupId: this,
                        onTapOutside: _onTapOutsideSub,
                        child: PhonePillShell(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              for (final item in widget.subItems)
                                _TvPillSlot(
                                  key: ValueKey('top-sub-pill-${item.id}'),
                                  item: item,
                                  node: _nodeOf(item),
                                  width: widget.slotWidth,
                                  small: true,
                                ),
                            ]),
                          ),
                        )),
                  ),
                ),
              ),
            ]),
      child: main,
    );
  }
}

class _TvPillSlot extends StatefulWidget {
  const _TvPillSlot({
    super.key,
    required this.item,
    required this.node,
    required this.width,
    this.small = false,
  });

  final TvPillItem item;
  final FocusNode node;
  final double width;

  final bool small;

  @override
  State<_TvPillSlot> createState() => _TvPillSlotState();
}

class _TvPillSlotState extends State<_TvPillSlot> {
  bool _focused = false;

  void _onFocus(bool f) {
    setState(() => _focused = f);

    if (f) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: Duration.zero,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final item = widget.item;
    final lit = _focused || item.selected;
    final labelText = Text(
      item.label,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        color: _focused
            ? accent
            : item.selected
                ? Colors.white
                : Colors.white70,
        fontSize: widget.small ? _TvTopPillState._subFontSize : 11,
        fontWeight: lit ? FontWeight.w700 : FontWeight.w500,
      ),
    );

    final boldPainter = TextPainter(
      text: TextSpan(
          text: item.label,
          style: DefaultTextStyle.of(context)
              .style
              .merge(labelText.style!.copyWith(fontWeight: FontWeight.w700))),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final boldWidth = boldPainter.width;
    boldPainter.dispose();
    final steadyLabel = SizedBox(
      width: boldWidth.ceilToDouble(),
      child: Center(child: labelText),
    );
    final slot = Semantics(
      selected: item.selected,
      button: true,
      label: item.label,
      child: RepaintBoundary(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            focusNode: widget.node,
            onTap: () => item.onTap(context),
            onLongPress:
                item.onHold == null ? null : () => item.onHold!(context),
            onFocusChange: _onFocus,
            borderRadius: BorderRadius.circular(26),
            focusColor: Colors.transparent,
            hoverColor: Colors.white10,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: widget.small ? null : widget.width,
              margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),

              padding: widget.small
                  ? EdgeInsets.symmetric(
                      horizontal: _focused ? 14 : 15,
                      vertical: _focused ? 6 : 7)
                  : EdgeInsets.fromLTRB(_focused ? 0 : 1, _focused ? 4 : 5,
                      _focused ? 0 : 1, _focused ? 4 : 5),
              decoration: BoxDecoration(

                color: _focused
                    ? accent.withValues(alpha: 0.22)
                    : item.selected
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.transparent,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                  color: _focused || item.onMoveStep != null
                      ? accent
                      : item.selected
                          ? Colors.white.withValues(alpha: 0.18)
                          : Colors.transparent,
                  width: _focused ? 2 : 1,
                ),
              ),
              child: widget.small
                  ? steadyLabel
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          item.icon,
                          size: 20,
                          color: lit
                              ? accent
                              : Colors.white.withValues(alpha: 0.8),
                        ),
                        const SizedBox(height: 2),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),

                          child: FittedBox(
                              fit: BoxFit.scaleDown, child: steadyLabel),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );

    final moved = item.onMoveStep == null
        ? slot
        : Stack(clipBehavior: Clip.none, children: [
            slot,
            for (final (side, step) in const [(-1.0, -1), (1.0, 1)])
              Positioned.fill(
                child: Align(
                  alignment: Alignment(side, 0),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => item.onMoveStep!(step),
                    child: Icon(
                        step < 0 ? Icons.chevron_left : Icons.chevron_right,
                        size: 18,
                        color: accent),
                  ),
                ),
              ),
          ]);
    final onHold = item.onMoveStep == null ? item.onHold : null;

    return onHold == null
        ? moved
        : HoldToActivate(
            onTap: () => item.onTap(context),
            onHold: () => onHold(context),
            child: slot);
  }
}
