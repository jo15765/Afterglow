import 'package:flutter/material.dart';

class SkipStep {
  SkipStep._();

  static const choices = [5, 10, 15, 30, 60];
  static const defaultSeconds = 10;

  static int _seconds = defaultSeconds;
  static int get seconds => _seconds;
  static set seconds(int s) {
    _seconds = choices.contains(s) ? s : defaultSeconds;
    changes.value = _seconds;
  }

  static final ValueNotifier<int> changes = ValueNotifier(defaultSeconds);

  static Duration get tap => Duration(seconds: _seconds);

  static IconData? builtinIcon({required bool forward}) => switch (_seconds) {
        5 => forward ? Icons.forward_5 : Icons.replay_5,
        10 => forward ? Icons.forward_10 : Icons.replay_10,
        30 => forward ? Icons.forward_30 : Icons.replay_30,
        _ => null,
      };
}

class SkipIcon extends StatelessWidget {
  const SkipIcon(
      {super.key, required this.forward, this.size = 24, this.color});

  final bool forward;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final builtin = SkipStep.builtinIcon(forward: forward);
    final c = color ?? IconTheme.of(context).color;
    if (builtin != null) return Icon(builtin, size: size, color: c);
    final arrow = Icon(Icons.replay, size: size, color: c);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        forward ? Transform.flip(flipX: true, child: arrow) : arrow,
        Padding(
          padding: EdgeInsets.only(top: size * 0.12),
          child: Text('${SkipStep.seconds}',
              style: TextStyle(
                  color: c,
                  fontSize: size * 0.3,
                  fontWeight: FontWeight.w700,
                  height: 1)),
        ),
      ]),
    );
  }
}
