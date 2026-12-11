import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import '../utils/refined_finish.dart';

bool transparentPopups(BuildContext context) =>
    context.watch<AppPreferences?>()?.transparentPopups ?? false;

class PopupTextShadow extends StatelessWidget {
  const PopupTextShadow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!transparentPopups(context)) return child;
    return DefaultTextStyle.merge(
      style: TextStyle(
          shadows: GlassBlur.shadows([
        const Shadow(color: Colors.black, blurRadius: 6),
        const Shadow(color: Colors.black, blurRadius: 2),
      ])),
      child: child,
    );
  }
}
