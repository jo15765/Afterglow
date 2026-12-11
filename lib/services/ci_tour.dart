import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../models/playlist_profile.dart';
import '../widgets/player_controls.dart';
import 'storage_service.dart';
import 'vesper_ai/vesper_ai.dart';

class CiTour {
  CiTour._();

  static const enabled = bool.fromEnvironment('VESPER_CI_TOUR');

  static Future<void> seed(StorageService storage) async {
    if (!enabled || storage.getPlaylists().isNotEmpty) return;
    await storage.setPlaylists([
      PlaylistProfile(
        id: 'ci-tour',
        name: 'iptv-org UK',
        mode: 'm3u',
        m3uUrl: 'https://iptv-org.github.io/iptv/countries/uk.m3u',
        sortOrder: 0,
        autoSync: true,
        createdAt: DateTime.now(),
      ),
    ]);
    _log('seeded the iptv-org UK playlist');
  }

  static Future<void> run() async {
    if (!enabled) return;
    _log('waiting for the app');
    final deadline = DateTime.now().add(const Duration(minutes: 4));
    while (!await _open('tv')) {
      if (DateTime.now().isAfter(deadline)) {
        await _shot('never-ready');
        _log('done (the app never came up)');
        return;
      }
      await _wait(2);
    }
    await _wait(5);
    await _shot('tv');

    await _open('group', query: 'News');
    await _wait(4);
    await _shot('news-group');
    await _key('down');
    await _key('down');
    await _wait(1);
    await _shot('news-down');
    await _key('enter');
    await _wait(10);
    await _shot('preview');
    await _key('enter');
    await _wait(8);
    await _shot('full-screen');

    await _key('down');
    await _wait(1);
    await _shot('zap-info-bar');
    await _key('up');
    await _wait(6);
    await _key('enter');
    await _wait(2);
    await _shot('full-screen-bar');
    await _key('down');
    await _wait(1);
    await _shot('options-row');
    for (var i = 0; i < 16 && _focusedLabel() != tr('Open in Multiview'); i++) {
      await _key('right');
    }
    await _wait(1);
    await _shot('options-multiview');

    await _key('enter');
    await _wait(8);
    await _shot('multiview-tips');
    await _key('enter');
    await _wait(3);
    await _shot('multiview');
    await _key('up');
    await _wait(1);
    await _shot('multiview-header');
    for (var i = 0; i < 4 && _focusedText() != tr('Add screen'); i++) {
      await _key('right');
    }
    await _key('enter');
    await _wait(3);
    await _shot('multiview-picker');

    await _back();
    await _wait(1);
    await _back();
    await _wait(1);
    await _back();
    await _wait(6);
    await _shot('back-from-multiview');
    await _back();
    await _wait(3);
    await _shot('back-to-guide');
    await _key('left');
    await _wait(2);
    await _shot('groups');

    await _open('movies');
    await _wait(4);
    await _shot('movies');

    await _open('sports');
    await _wait(12);
    await _shot('sports');
    await _key('down');
    await _wait(2);
    await _shot('sports-down');
    await _back();
    await _wait(3);

    await _open('settings');
    await _wait(4);
    await _shot('settings');
    await _key('down');
    await _key('enter');
    await _wait(3);
    await _shot('settings-page');
    await _key('enter');
    await _wait(2);
    await _shot('settings-choice');
    await _back();
    await _back();
    await _back();
    await _wait(3);

    await _open('search', query: 'news');
    await _wait(6);
    await _shot('search');
    await _back();
    await _wait(2);
    await _shot('end');
    _log('done');
  }

  static Future<bool> _open(String section, {String? query}) async {
    final box = VesperAi.instance.toolbox;
    if (box == null) return false;
    final r = await box.call('open', {
      'section': section,
      if (query != null) 'query': query,
    });
    _log('open $section${query == null ? '' : ' "$query"'}: $r');
    return r['error'] == null;
  }

  static Future<void> _shot(String name) async {
    _log('shot $name');

    await _wait(2);
  }

  static const _keys = {
    'up': 0x52,
    'down': 0x51,
    'left': 0x50,
    'right': 0x4f,
    'enter': 0x28,
  };

  static Future<void> _key(String name) async {
    for (final type in const ['keydown', 'keyup']) {
      final data = SystemChannels.keyEvent.codec.encodeMessage({
        'type': type,
        'keymap': 'ios',
        'keyCode': _keys[name],
        'characters': '',
        'charactersIgnoringModifiers': '',
        'modifiers': 0,
      });
      final handled = Completer<void>();
      ui.channelBuffers.push(SystemChannels.keyEvent.name, data, (_) {
        if (!handled.isCompleted) handled.complete();
      });
      await handled.future
          .timeout(const Duration(seconds: 2), onTimeout: () {});
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    await WidgetsBinding.instance.endOfFrame;
    final focus = FocusManager.instance.primaryFocus;
    _log('key $name -> '
        '${_focusedLabel() ?? focus?.debugLabel ?? focus?.context?.widget}');
  }

  static String? _focusedText() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    String? text;
    void visit(Element e) {
      if (text != null) return;
      final w = e.widget;
      if (w is Text) {
        text = w.data;
        return;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return text;
  }

  static String? _focusedLabel() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<LabeledIconButton>()
      ?.label;

  static Future<void> _back() async {
    final data =
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
    final done = Completer<void>();
    ui.channelBuffers.push(SystemChannels.navigation.name, data, (_) {
      if (!done.isCompleted) done.complete();
    });
    await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    _log('back');
  }

  static Future<void> _wait(int seconds) =>
      Future<void>.delayed(Duration(seconds: seconds));

  static void _log(String message) => debugPrint('VesperTour: $message');
}
