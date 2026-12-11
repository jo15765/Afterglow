import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../utils/desktop_platform.dart';

class AppleTvMenu {
  static const _channel = MethodChannel('vespertv/tvos');
  static bool _atRoot = false;

  static void listen() {
    if (!isAppleTv) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'menuToSystem') {
        debugPrint(
            'AppleTvMenu: a Menu press went to tvOS (${call.arguments}), '
            'not to the app');
        onLeftApp?.call();
      } else if (call.method == 'menuPress') {
        debugPrint('AppleTvMenu: Menu pressed (${call.arguments})');
      }
      return null;
    });

    WidgetsBinding.instance.addPostFrameCallback(
        (_) => WidgetsBinding.instance.addObserver(_BackLogger()));
  }

  static VoidCallback? onLeftApp;

  static final List<Route<dynamic>> _routes = [];
  static int _closes = 0;

  static String describe(Route<dynamic>? route) {
    if (route == null) return 'the first page';
    final kind = route is PageRoute
        ? (route.opaque ? 'page' : 'floating page')
        : route is PopupRoute
            ? 'popup'
            : route.runtimeType.toString();
    final what = route.settings.name ?? _screenOf(route);
    return what == null ? kind : '$kind $what';
  }

  static String? _screenOf(Route<dynamic> route) {
    if (route is! ModalRoute) return null;
    final root = route.subtreeContext;
    if (root == null) return null;
    String? found;
    var budget = 600;
    void visit(Element e) {
      if (found != null || budget-- <= 0) return;
      final t = e.widget.runtimeType.toString();
      if (!t.startsWith('_') &&
          (t.endsWith('Screen') ||
              t.endsWith('Panel') ||
              t.endsWith('Dialog') ||
              t.endsWith('Sheet'))) {
        found = t;
        return;
      }
      e.visitChildren(visit);
    }

    try {
      root.visitChildElements(visit);
    } catch (_) {}
    return found;
  }

  static void _noteBack() {
    final top = _routes.isEmpty ? null : _routes.last;
    debugPrint('AppleTvMenu: Back reached the app (top: ${describe(top)})');
    if (top == null) return;
    final before = _closes;
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (_closes == before) {
        debugPrint('AppleTvMenu: that Back closed nothing (top: '
            '${describe(top)}, ${_routes.length} open)');
      }
    });
  }

  static void setAtRoot(bool atRoot, {bool resync = false}) {
    if (!isAppleTv || (atRoot == _atRoot && !resync)) return;
    _atRoot = atRoot;
    unawaited(_channel
        .invokeMethod<int>('setMenuExits', atRoot)
        .then((switched) {

      if (atRoot) {
        debugPrint('AppleTvMenu: Menu leaves the app from here (engine Menu '
            'recognizers switched off: ${switched ?? '?'})');
      }
    }).catchError(
            (Object e) => debugPrint('AppleTvMenu: setMenuExits failed: $e')));
  }

  static Future<bool> armExit() async {
    if (!isAppleTv) return false;
    try {
      final armed = await _channel.invokeMethod<bool>('armMenuExit') ?? false;
      debugPrint('AppleTvMenu: next Menu press within 10 s leaves the app '
          '(armed: $armed)');
      return armed;
    } catch (e) {
      debugPrint('AppleTvMenu: armMenuExit failed: $e');
      return false;
    }
  }

  static final NavigatorObserver observer = _MenuRouteObserver();
}

class _MenuRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppleTvMenu.setAtRoot(false, resync: true);
    if (!isAppleTv || route.isFirst) return;
    AppleTvMenu._routes.add(route);

    WidgetsBinding.instance.addPostFrameCallback(
        (_) => debugPrint('Routes: opened ${AppleTvMenu.describe(route)} '
            '(${AppleTvMenu._routes.length} open)'));
  }

  void _closed(Route<dynamic> route, String how) {
    if (!isAppleTv || !AppleTvMenu._routes.remove(route)) return;
    AppleTvMenu._closes++;
    debugPrint('Routes: $how ${AppleTvMenu.describe(route)} '
        '(${AppleTvMenu._routes.length} open)');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _closed(route, 'closed');
    AppleTvMenu.setAtRoot(false, resync: true);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    AppleTvMenu.setAtRoot(false, resync: true);
    if (oldRoute != null) _closed(oldRoute, 'replaced');
    if (isAppleTv && newRoute != null && !newRoute.isFirst) {
      AppleTvMenu._routes.add(newRoute);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _closed(route, 'removed');
    AppleTvMenu.setAtRoot(false, resync: true);
  }
}

class _BackLogger extends WidgetsBindingObserver {
  @override
  Future<bool> didPopRoute() async {
    AppleTvMenu._noteBack();
    return false;
  }
}
