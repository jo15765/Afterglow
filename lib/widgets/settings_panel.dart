import '../utils/refined_finish.dart';
import 'package:flutter/material.dart';

class SettingsPanel extends StatelessWidget {
  const SettingsPanel(
      {super.key,
      required this.children,
      this.padding = const EdgeInsets.all(16)});

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,

      clipBehavior: Clip.antiAlias,
      decoration: RefinedFinish.decorate(
          context,
          BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          focused: false),
      child: Padding(
        padding: padding,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }
}
