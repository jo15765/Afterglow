import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract interface class GuideTarget {

  ModalRoute<dynamic>? get guideRoute;

  void openGuide();

  void showPlayingGroup();

  void guideLayoutBehindPlayer();

  bool openSection(String section, {String? query});
}

class GuideKey {
  GuideKey._();

  static final _targets = <GuideTarget>[];

  static bool _pending = false;

  static void openGuideOnNextHome() => _pending = true;

  static void register(GuideTarget target) {
    _targets.add(target);
    if (_pending) {
      _pending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => target.openGuide());
    }
    if (_layoutPending) {
      _layoutPending = false;
      target.guideLayoutBehindPlayer();
    }
    if (_groupPending) {
      _groupPending = false;

      WidgetsBinding.instance
          .addPostFrameCallback((_) => target.showPlayingGroup());
    }
  }

  static bool _groupPending = false;

  static void showPlayingGroupOnHome() {
    if (_targets.isEmpty) {
      _groupPending = true;
      return;
    }
    _targets.last.showPlayingGroup();
  }

  static bool _layoutPending = false;

  static void guideLayoutBehindPlayer() {

    showPlayingGroupOnHome();
    if (_targets.isEmpty) {
      _layoutPending = true;
      return;
    }
    _targets.last.guideLayoutBehindPlayer();
  }

  static void unregister(GuideTarget target) => _targets.remove(target);

  static void focusPlayingOnHome() {
    for (final target in _targets.reversed) {
      final route = target.guideRoute;
      if (route == null || !route.isCurrent) continue;
      target.showPlayingGroup();
      target.openGuide();
      return;
    }
  }

  static VoidCallback? _opener;
  static Object? _openerOwner;

  static void registerOpener(Object owner, VoidCallback open) {
    _openerOwner = owner;
    _opener = open;
  }

  static void unregisterOpener(Object owner) {
    if (_openerOwner != owner) return;
    _openerOwner = null;
    _opener = null;
  }

  static bool isGuide(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.guide ||

      event.physicalKey.usbHidUsage == 0x110000016a ||
      event.logicalKey.keyId == 0x11000000e4;

  static bool? openSection(NavigatorState navigator, String section,
      {String? query}) {
    for (final target in _targets.reversed) {
      final route = target.guideRoute;
      if (route == null || !route.isActive) continue;
      navigator.popUntil((r) => r == route);
      return target.openSection(section, query: query);
    }
    final open = _opener;
    if (open != null && (section == 'tv' || section == 'guide')) {
      navigator.popUntil((r) => r.isFirst);
      open();
      return true;
    }
    return null;
  }

  static bool handle(KeyEvent event, {required NavigatorState? navigator}) {
    if (event is! KeyDownEvent || !isGuide(event) || navigator == null) {
      return false;
    }

    for (final target in _targets.reversed) {
      final route = target.guideRoute;
      if (route == null || !route.isActive) continue;
      navigator.popUntil((r) => r == route);
      target.openGuide();
      return true;
    }
    final open = _opener;
    if (open == null) return false;
    navigator.popUntil((r) => r.isFirst);
    open();
    return true;
  }
}
