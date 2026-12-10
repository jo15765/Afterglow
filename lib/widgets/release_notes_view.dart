// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// What one line of a release's notes is ([ReleaseNotesText.parse]).
enum NoteKind { heading, bullet, numbered, text, gap }

/// One line of a release's notes. [text] keeps its `**bold**` marks for
/// [ReleaseNotesText.spans]; links and backticks are already gone.
class NoteBlock {
  const NoteBlock(this.kind, this.text, {this.marker = '', this.indent = 0});

  final NoteKind kind;
  final String text;

  /// "1." for a numbered item.
  final String marker;

  /// Nesting: 0, or 1-2 for indented bullets and a numbered item's lines.
  final int indent;

  @override
  String toString() => '$kind($indent,$marker,$text)';
}

/// A GitHub release's notes (Markdown: `##` headings, `**bold**`, bullets,
/// numbered "What to test" items) drawn as formatted text: headings in the
/// accent colour, bullets and numbers hanging, bold kept.
///
/// Was a popup of five bullets cut to two lines each, and the last one ran
/// under the buttons on a TV (Discord suggestion "Scrollable change log on
/// update available view", owner's photo of test build 1170, 2026-12-04).
class ReleaseNotesText extends StatelessWidget {
  const ReleaseNotesText(this.notes, {super.key, this.style});

  final String notes;
  final TextStyle? style;

  static final _heading = RegExp(r'^#{1,6}\s+(.*)$');
  static final _boldLine = RegExp(r'^\*\*([^*]+)\*\*:?$');
  static final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final _numbered = RegExp(r'^(\s*)(\d+[.)])\s+(.*)$');
  static final _rule = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
  static final _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');

  /// The notes, line by line. Blank lines and rules become one [NoteKind.gap]
  /// between blocks (never first or last).
  static List<NoteBlock> parse(String notes) {
    String inline(String s) => s
        .replaceAllMapped(_link, (m) => m[1]!)
        .replaceAll('`', '')
        .replaceAll('__', '**')
        .trim();
    final out = <NoteBlock>[];
    void gap() {
      if (out.isNotEmpty && out.last.kind != NoteKind.gap) {
        out.add(const NoteBlock(NoteKind.gap, ''));
      }
    }

    for (final raw in notes.replaceAll('\r', '').split('\n')) {
      final line = raw.replaceAll('\t', '    ').trimRight();
      if (line.trim().isEmpty || _rule.hasMatch(line)) {
        gap();
        continue;
      }
      final lead = line.length - line.trimLeft().length;
      final t = line.trimLeft();
      RegExpMatch? m;
      if ((m = _heading.firstMatch(t)) != null) {
        gap();
        out.add(
            NoteBlock(NoteKind.heading, inline(m![1]!).replaceAll('**', '')));
      } else if ((m = _boldLine.firstMatch(t)) != null && lead == 0) {
        gap();
        out.add(NoteBlock(NoteKind.heading, inline(m![1]!)));
      } else if ((m = _bullet.firstMatch(line)) != null) {
        out.add(NoteBlock(NoteKind.bullet, inline(m![2]!),
            indent: math.min(2, lead ~/ 2)));
      } else if ((m = _numbered.firstMatch(line)) != null) {
        out.add(NoteBlock(NoteKind.numbered, inline(m![3]!),
            marker: m[2]!, indent: math.min(2, lead ~/ 2)));
      } else {
        // A numbered item's "Try: / Check: / Tell us:" lines are indented.
        out.add(NoteBlock(NoteKind.text, inline(t), indent: lead > 0 ? 1 : 0));
      }
    }
    while (out.isNotEmpty && out.last.kind == NoteKind.gap) {
      out.removeLast();
    }
    return out;
  }

  /// [text] with its `**bold**` parts bold.
  static List<TextSpan> spans(String text, TextStyle? bold) {
    final parts = text.split('**');
    return [
      for (var i = 0; i < parts.length; i++)
        if (parts[i].isNotEmpty)
          TextSpan(text: parts[i], style: i.isOdd ? bold : null),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = style ?? theme.textTheme.bodyMedium ?? const TextStyle();
    final bold = base.copyWith(fontWeight: FontWeight.bold);
    final headingStyle = base.copyWith(
        fontWeight: FontWeight.bold,
        color: theme.colorScheme.primary,
        fontSize: (base.fontSize ?? 14) + 1);
    final size = base.fontSize ?? 14;
    final blocks = parse(notes);
    Widget hanging(String mark, String text, int indent) => Padding(
          padding: EdgeInsets.only(left: indent * size * 1.2, bottom: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                  width: size * 1.6,
                  child: Text(mark, style: mark == '•' ? base : bold)),
              Expanded(
                  child: Text.rich(
                      TextSpan(style: base, children: spans(text, bold)))),
            ],
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, b) in blocks.indexed)
          switch (b.kind) {
            NoteKind.heading => Padding(
                padding: EdgeInsets.only(bottom: 4, top: i == 0 ? 0 : 2),
                child: Text(b.text, style: headingStyle)),
            NoteKind.bullet => hanging('•', b.text, b.indent),
            NoteKind.numbered => hanging(b.marker, b.text, b.indent),
            NoteKind.text => Padding(
                padding:
                    EdgeInsets.only(left: b.indent * size * 1.6, bottom: 3),
                child: Text.rich(
                    TextSpan(style: base, children: spans(b.text, bold)))),
            NoteKind.gap => SizedBox(height: size * 0.6),
          },
      ],
    );
  }
}

/// A box of text the remote can scroll: focused, Up / Down move it a good
/// part of its height (a jump, never an animation); past the end Down calls
/// [onDownAtEnd] (or lets the focus move on), past the top Up lets the focus
/// move on. Touch and the mouse wheel scroll it as usual; the scrollbar shows
/// whenever there is more than fits.
///
/// Only a focus stop while its text is longer than the box, unless
/// [alwaysFocusable] (a page that is only these notes).
class ScrollingNotes extends StatefulWidget {
  const ScrollingNotes({
    super.key,
    required this.child,
    this.focusNode,
    this.autofocus = false,
    this.alwaysFocusable = false,
    this.onDownAtEnd,
    this.onOverflowChanged,
  });

  final Widget child;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool alwaysFocusable;
  final VoidCallback? onDownAtEnd;

  /// Whether the text is longer than the box (it changes after layout).
  final ValueChanged<bool>? onOverflowChanged;

  @override
  State<ScrollingNotes> createState() => ScrollingNotesState();
}

@visibleForTesting
class ScrollingNotesState extends State<ScrollingNotes> {
  final _controller = ScrollController();
  FocusNode? _ownNode;
  FocusNode get _node =>
      widget.focusNode ?? (_ownNode ??= FocusNode(debugLabel: 'notes'));
  bool _overflows = false;
  bool _focused = false;

  /// More than fits (after the first layout).
  bool get overflows => _overflows;
  ScrollController get controller => _controller;

  @override
  void dispose() {
    _controller.dispose();
    _ownNode?.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetricsNotification n) {
    final over = n.metrics.maxScrollExtent > 0.5;
    if (over != _overflows) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || over == _overflows) return;
        setState(() => _overflows = over);
        widget.onOverflowChanged?.call(over);
      });
    }
    return false;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_controller.hasClients) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.pageDown;
    final up =
        key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.pageUp;
    if (!down && !up) return KeyEventResult.ignored;
    final pos = _controller.position;
    final step = math.max(40.0, pos.viewportDimension * 0.6);
    if (down) {
      if (pos.pixels >= pos.maxScrollExtent - 0.5) {
        // A held Down stops at the end instead of running off it.
        if (event is KeyRepeatEvent) return KeyEventResult.handled;
        final next = widget.onDownAtEnd;
        if (next == null) return KeyEventResult.ignored;
        next();
        return KeyEventResult.handled;
      }
      _controller.jumpTo(math.min(pos.pixels + step, pos.maxScrollExtent));
      return KeyEventResult.handled;
    }
    if (pos.pixels <= 0.5) {
      return event is KeyRepeatEvent
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    _controller.jumpTo(math.max(pos.pixels - step, 0));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Focus(
      focusNode: _node,
      autofocus: widget.autofocus,
      canRequestFocus: widget.alwaysFocusable || _overflows,
      onKeyEvent: _onKey,
      onFocusChange: (f) => setState(() => _focused = f),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              width: 2,
              color: _focused && _overflows ? accent : Colors.transparent),
        ),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onMetrics,
            child: Scrollbar(
              controller: _controller,
              thumbVisibility: _overflows,
              child: SingleChildScrollView(
                controller: _controller,
                padding: EdgeInsets.only(right: _overflows ? 14 : 0),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
