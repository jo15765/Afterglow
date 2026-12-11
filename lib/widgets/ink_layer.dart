import 'package:flutter/material.dart';

class InkLayer extends StatelessWidget {
  const InkLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
      child: Material(type: MaterialType.transparency, child: child));
}
