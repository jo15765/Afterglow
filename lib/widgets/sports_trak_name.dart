import 'package:flutter/material.dart';

class SportsTrakName extends StatelessWidget {
  const SportsTrakName({super.key, required this.style});

  final TextStyle style;

  static const gold = Color(0xFFF0C75E);

  @override
  Widget build(BuildContext context) {
    final size = DefaultTextStyle.of(context).style.merge(style).fontSize ?? 14;
    final small = size * 0.58;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: 'Sports', style: style),

          WidgetSpan(
            alignment: PlaceholderAlignment.aboveBaseline,
            baseline: TextBaseline.alphabetic,
            child: Transform.translate(
              offset: Offset(size * 0.06, -size * 0.3),
              child: Text(
                'Trak',
                style: style.copyWith(
                  fontSize: small,
                  height: 1,
                  color: gold,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ]),
        maxLines: 1,
        softWrap: false,
        semanticsLabel: 'Sports Trak',
      ),
    );
  }
}
