import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/storage_service.dart';

class StartupRoutes {
  bool _generated = false;
  bool _rootClaimed = false;
  String section = 'tv';

  bool homeInRoot = false;
  Timer? _guardTimer;

  AppLifecycleListener? _leaveListener;

  void reopen(StorageService storage) {
    if (_guardTimer?.isActive ?? false) _guardDone(storage);
    _generated = false;
    _rootClaimed = false;
  }

  void _guardDone(StorageService storage) {
    _guardTimer?.cancel();
    _guardTimer = null;
    final leave = _leaveListener;
    _leaveListener = null;
    if (leave != null) scheduleMicrotask(leave.dispose);
    unawaited(storage.setStartSectionPending(false));
  }

  String takeRootSection() {
    if (_rootClaimed) {
      return 'tv';
    }
    _rootClaimed = true;
    return section;
  }

  List<Route<dynamic>> generate({
    required AppPreferences preferences,
    required StorageService storage,
    required WidgetBuilder rootBuilder,
    required Map<String, WidgetBuilder> destinations,
    bool portraitPhone = false,
  }) {
    final first = !_generated;
    if (first) {

      final ownRoot = preferences.sportsMode || AppPreferences.musicOnly;
      section = ownRoot ? 'tv' : preferences.effectiveStartSection;
      if (ownRoot && storage.getStartSectionPending()) {
        unawaited(storage.setStartSectionPending(false));
      }
      if (!AppPreferences.startSections.any((entry) => entry.$1 == section)) {
        section = preferences.fallbackStartSection;
      }
      if (section != 'tv') {
        if (storage.getStartSectionPending()) {

          final chosen = section;
          section = preferences.hideLiveTv ? 'home' : 'tv';
          debugPrint('StartupRoute: the last start on $chosen ended within '
              '15 s without leaving the app (a crash?): $section this once');
          unawaited(storage.setStartSectionPending(false));
        } else {
          unawaited(storage.setStartSectionPending(true));
          _guardTimer =
              Timer(const Duration(seconds: 15), () => _guardDone(storage));
          void left() {
            if (_guardTimer == null) return;
            debugPrint('StartupRoute: left the app while $section opened: '
                'not a crash');
            _guardDone(storage);
          }

          _leaveListener = AppLifecycleListener(onInactive: left, onHide: left);
        }
      }
      homeInRoot = section == 'home' && portraitPhone;
      _generated = true;
    }
    return [
      MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/'), builder: rootBuilder),
      if (first &&
          destinations.containsKey(section) &&
          !(section == 'home' && (preferences.hideLiveTv || homeInRoot)))
        MaterialPageRoute<void>(
            settings: RouteSettings(name: '/startup-$section'),
            builder: destinations[section]!),
    ];
  }

  void dispose() {
    _guardTimer?.cancel();
    _leaveListener?.dispose();
    _leaveListener = null;
  }
}
