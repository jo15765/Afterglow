import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../utils/desktop_platform.dart';

/// The Siri Remote's Menu button at VesperTV's top screen (dev-notes/apple-tv.md).
///
/// The tvOS engine turns every Menu press into Back. At an app's top screen
/// Apple TV expects Menu to leave to its Home screen (App Review checks it),
/// which only happens when the app lets the press go up to the system, a
/// choice the native side makes before Flutter sees the press
/// (`VesperMenu` in tvos/Runner/AppDelegate.swift). So Dart tells it ahead:
///
/// - [setAtRoot]: the TV home reports after each build whether Back would
///   leave the app (tabs column, nothing above it); any new route clears it
///   at once ([observer]), so a stale "true" can't drop a viewer out of a
///   page or dialog.
/// - [armExit]: Back reached a top screen anyway (Sports Mode, Who's
///   watching, or the report was late): the next Menu press within 10 s
///   leaves ([AppExit.warm]).
///
/// No-ops off Apple TV.
class AppleTvMenu {
  static const _channel = MethodChannel('vespertv/tvos');
  static bool _atRoot = false;

  /// Once, at startup: the native side reports each Menu press it hands to
  /// the system (Flutter never sees those), for Send log.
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
    // After the first frame: the app's own observer (WidgetsApp) is in
    // the list by then, and observers are asked newest first.
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => WidgetsBinding.instance.addObserver(_BackLogger()));
  }

  /// The viewer left the app with Menu (the press went to tvOS): main.dart
  /// opens the app like a launch when it comes back (Relaunch: lines).
  static VoidCallback? onLeftApp;

  /// The routes open over the first page, oldest first (Send log).
  static final List<Route<dynamic>> _routes = [];
  static int _closes = 0;

  /// Send log: what a route is ("floating page SendLogScreen").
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

  /// The first widget named like a screen / panel / dialog in [route].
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

  /// Build 1053 / 1055 (owner): the Send log page that Menu couldn't
  /// close, no Menu press handed to tvOS meanwhile. Every Back the app gets
  /// is logged with the page on top, and one that closed nothing says so.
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

  /// [resync]: tell the native side even when nothing changed here, so a
  /// Menu recognizer left off can't outlive a page change.
  static void setAtRoot(bool atRoot, {bool resync = false}) {
    if (!isAppleTv || (atRoot == _atRoot && !resync)) return;
    _atRoot = atRoot;
    unawaited(_channel
        .invokeMethod<int>('setMenuExits', atRoot)
        .then((switched) {
      // The native side switches the engine's own Menu recognizer off here
      // (it kept every Menu press from tvOS: build 1050 never left the
      // app). 0 when nothing changed, -1 when the view wasn't ready.
      if (atRoot) {
        debugPrint('AppleTvMenu: Menu leaves the app from here (engine Menu '
            'recognizers switched off: ${switched ?? '?'})');
      }
    }).catchError(
            (Object e) => debugPrint('AppleTvMenu: setMenuExits failed: $e')));
  }

  /// True when the native side armed the next Menu press.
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

  /// Clears [setAtRoot] whenever a route (page, dialog, menu) opens or the
  /// stack changes; the TV home reports again when it builds.
  static final NavigatorObserver observer = _MenuRouteObserver();
}

class _MenuRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppleTvMenu.setAtRoot(false, resync: true);
    if (!isAppleTv || route.isFirst) return;
    AppleTvMenu._routes.add(route);
    // Named once built (its widgets exist after the frame).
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

/// Logs each Back (Menu = `popRoute`) and lets the app handle it.
class _BackLogger extends WidgetsBindingObserver {
  @override
  Future<bool> didPopRoute() async {
    AppleTvMenu._noteBack();
    return false;
  }
}
