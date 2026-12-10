import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/storage_service.dart';

/// Resolves the selected destination before the Navigator's first frame.
/// Overlay pages keep the normal TV root underneath for Back navigation.
class StartupRoutes {
  bool _generated = false;
  bool _rootClaimed = false;
  String section = 'tv';

  /// Home opens as the TV root's own Home tab, not a page over it: a
  /// portrait phone, where Home is the bottom pill's first tab (an overlay
  /// page hid the pill, owner 2026-11-13). Set by [generate].
  bool homeInRoot = false;
  Timer? _guardTimer;

  /// Ends the crash guard when the app leaves the screen (Home, recents,
  /// another app): a section that crashed the app never gets that far.
  AppLifecycleListener? _leaveListener;

  /// Who's watching took the app's place (Back at the root with the
  /// selector on, a locked profile coming back): the viewer picked next
  /// opens on Startup > Open on again, like a launch. It opened on TV
  /// (wile.e.coyote, 2026-11-24: Home set, TV after picking the profile).
  /// A start section still in its crash-guard window counts as opened.
  void reopen(StorageService storage) {
    if (_guardTimer?.isActive ?? false) _guardDone(storage);
    _generated = false;
    _rootClaimed = false;
  }

  /// The start section opened fine (15 s up, or the viewer left the app):
  /// the next launch opens on it again. Leaving within 15 s used to count
  /// as a crash: Open on V-Musik, the app swiped away after 4 s, and every
  /// other launch opened Live TV (owner's phone, LOG-DV98CB, 2026-12-07).
  void _guardDone(StorageService storage) {
    _guardTimer?.cancel();
    _guardTimer = null;
    final leave = _leaveListener;
    _leaveListener = null;
    if (leave != null) scheduleMicrotask(leave.dispose);
    unawaited(storage.setStartSectionPending(false));
  }

  /// Only the first root consumes the startup choice. Viewer/language
  /// remounts retain the existing behavior of returning to TV.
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
      // Sports Mode and Music only own the root themselves, with no
      // duplicate startup overlay.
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
          // Home is the safe recovery page when TV is hidden; retrying the
          // first visible browse tab could repeat the startup crash.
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
