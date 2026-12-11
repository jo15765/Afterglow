import 'package:flutter/material.dart';

class WholeWordsText extends StatelessWidget {
  const WholeWordsText(this.text,
      {super.key,
      required this.maxLines,
      required this.overflow,
      required this.style});

  final String text;
  final int maxLines;
  final TextOverflow overflow;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    var drawn = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      drawn = drawn.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    return LayoutBuilder(builder: (context, box) {
      var scale = 1.0;
      if (box.maxWidth.isFinite) {
        var widest = 0.0;
        for (final word in text.split(RegExp(r'\s+'))) {
          if (word.isEmpty) continue;
          final painter = TextPainter(
            text: TextSpan(text: word, style: drawn),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          if (painter.width > widest) widest = painter.width;
          painter.dispose();
        }

        if (widest > box.maxWidth - 1) scale = (box.maxWidth - 1) / widest;
      }
      return Text(
        text,
        maxLines: maxLines,
        overflow: overflow,
        style: scale < 1
            ? style.copyWith(fontSize: (drawn.fontSize ?? 14) * scale * 0.98)
            : style,
      );
    });
  }
}
