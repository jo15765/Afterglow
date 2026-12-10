import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/archive_service.dart';
import '../../services/device_setup.dart';
import '../../services/playlist_manager.dart';
import '../../widgets/settings_scaffold.dart';
import 'transfer_screen.dart';

/// Shows a one-time code for this device's setup, or applies a code from
/// a device that is already configured.
class DeviceSetupScreen extends StatefulWidget {
  const DeviceSetupScreen({super.key});

  @override
  State<DeviceSetupScreen> createState() => _DeviceSetupScreenState();
}

class _DeviceSetupScreenState extends State<DeviceSetupScreen> {
  static const _keys = [
    ['1', '2', '3'],
    ['4', '5', '6'],
    ['7', '8', '9'],
    ['back', '0', 'ok'],
  ];

  String? _pin;
  String _entered = '';
  int _secondsLeft = 0;
  Timer? _timer;
  bool _busy = false;
  String? _message;
  final List<String> _done = [];
  String? _step;
  late final List<List<FocusNode>> _nodes = [
    for (final row in _keys) [for (final _ in row) FocusNode()],
  ];

  @override
  void dispose() {
    _timer?.cancel();
    for (final row in _nodes) {
      for (final node in row) {
        node.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _share() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final issued = await DeviceSetup.share();
      if (!mounted) return;
      _timer?.cancel();
      setState(() {
        _pin = issued.code;
        _secondsLeft = issued.expiresIn;
        _busy = false;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) return;
        if (_secondsLeft <= 1) {
          timer.cancel();
          setState(() {
            _pin = null;
            _secondsLeft = 0;
          });
          return;
        }
        setState(() => _secondsLeft -= 1);
      });
    } on DeviceSetupException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = tr('Could not create a code');
      });
    }
  }

  void _type(String key) {
    if (_busy) return;
    if (key == 'ok') {
      unawaited(_claim());
      return;
    }
    setState(() {
      _message = null;
      if (key == 'back') {
        if (_entered.isNotEmpty) {
          _entered = _entered.substring(0, _entered.length - 1);
        }
      } else if (_entered.length < 6) {
        _entered += key;
      }
    });
  }

  Future<void> _claim() async {
    if (_entered.length != 6) {
      setState(() => _message = tr('Enter the 6-digit code'));
      return;
    }
    final digits = _entered;
    setState(() {
      _busy = true;
      _message = null;
      _done.clear();
      _step = null;
    });
    try {
      await DeviceSetup.claim(digits, onStep: _showStep);
      if (!mounted) return;
      final preferences = context.read<AppPreferences>();
      final playlists = context.read<PlaylistManager>();
      final archive = context.read<ArchiveService?>();
      await preferences.init();
      if (!mounted) return;
      archive?.reloadSources();
      unawaited(playlists.init());
      setState(() {
        if (_step != null) _done.add(_step!);
        _done.add('Opening playlists');
        _step = null;
        _busy = false;
        _message = tr(
            'You can leave this screen. The theme, stars, hidden groups, media servers and Jellyseerr are ready. Channels show up as each playlist opens.');
      });
    } on DeviceSetupException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = tr('That code did not work');
      });
    }
  }

  void _showStep(String step) {
    if (!mounted) return;
    setState(() {
      if (_step != null && _step != step) _done.add(_step!);
      _step = step;
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final digit = _digitOf(key);
    if (digit != null) {
      _type(digit);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      _type('back');
      return KeyEventResult.handled;
    }
    final dir = switch (key) {
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowDown => (1, 0),
      LogicalKeyboardKey.arrowLeft => (0, -1),
      LogicalKeyboardKey.arrowRight => (0, 1),
      _ => null,
    };
    if (dir == null) return KeyEventResult.ignored;
    for (var r = 0; r < _keys.length; r++) {
      for (var c = 0; c < _keys[r].length; c++) {
        if (_nodes[r][c].hasFocus) {
          final nr = (r + dir.$1).clamp(0, _keys.length - 1);
          final nc = (c + dir.$2).clamp(0, _keys[nr].length - 1);
          _nodes[nr][nc].requestFocus();
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  static String? _digitOf(LogicalKeyboardKey key) {
    const digits = [
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    const numpad = [
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
    ];
    var i = digits.indexOf(key);
    if (i < 0) i = numpad.indexOf(key);
    return i < 0 ? null : '$i';
  }

  Widget _codeBoxes(String code, {required double box, required double font}) {
    final scheme = Theme.of(context).colorScheme;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 6; i++) ...[
            if (i == 3) SizedBox(width: box * 0.35),
            Container(
              width: box,
              height: box * 1.25,
              alignment: Alignment.center,
              margin: EdgeInsets.symmetric(horizontal: box * 0.06),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: i < code.length ? scheme.primary : Colors.white24,
                  width: 2,
                ),
              ),
              child: Text(
                i < code.length ? code[i] : '',
                style: TextStyle(
                  fontSize: font,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final minutes = (_secondsLeft ~/ 60).toString();
    final seconds = (_secondsLeft % 60).toString().padLeft(2, '0');
    return SettingsScaffold(
      title: tr('Set up another device'),
      body: Focus(
        canRequestFocus: false,
        onKeyEvent: _onKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            Text(tr(
                'On the device that is already set up, create a code. On the new device, enter that code with the number buttons. It copies playlists, every Emby server, every Jellyfin server, Jellyseerr, stars, hidden groups and the theme. The code works once, for 10 minutes. You can leave this screen while the channel lists open.')),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: _busy ? null : _share,
                child: Text(tr('Create a code on this device')),
              ),
            ),
            if (_pin != null) ...[
              const SizedBox(height: 20),
              _codeBoxes(_pin!, box: 92, font: 64),
              const SizedBox(height: 8),
              Text(
                tr('Expires in {time}', {'time': '$minutes:$seconds'}),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 32),
            Text(tr('Code from the other device'),
                textAlign: TextAlign.center),
            const SizedBox(height: 12),
            _codeBoxes(_entered, box: 56, font: 36),
            const SizedBox(height: 16),
            for (final (r, row) in _keys.indexed)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final (c, key) in row.indexed)
                    Padding(
                      padding: const EdgeInsets.all(5),
                      child: TransferCodeKey(
                        focusNode: _nodes[r][c],
                        autofocus: r == 0 && c == 0,
                        label: key,
                        enabled: !_busy && (key != 'ok' || _entered.length == 6),
                        onPressed: () => _type(key),
                      ),
                    ),
                ],
              ),
            if (_done.isNotEmpty || _step != null) ...[
              const SizedBox(height: 20),
              for (final step in _done)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(tr(step)),
                ),
              if (_step != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  title: Text(tr(_step!)),
                ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 16),
              Text(_message!),
            ],
          ],
        ),
      ),
    );
  }
}
