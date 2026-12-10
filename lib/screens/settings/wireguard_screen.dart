// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/phone_pairing_service.dart';
import '../../services/playlist_manager.dart';
import '../../services/playlist_wireguard.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_dialog_option.dart';
import '../../widgets/tv_text_field_gate.dart';
import 'phone_link_screen.dart';

/// Settings > Playlists & sources > WireGuard (owner, 2026-12-04: "Wired
/// guard. Per playlist. ... Import on each device."): the tunnels imported on
/// this device (a wg-quick file typed, pasted, a link to it, picked on a
/// phone or sent from a phone over Wi-Fi), each tested, renamed or removed.
/// A playlist picks one in Playlist Manager or Add Playlist
/// (`PlaylistWireGuard`).
class WireGuardScreen extends StatefulWidget {
  const WireGuardScreen({super.key});

  static Future<void> open(BuildContext context) =>
      openSettingsPage<void>(context, (_) => const WireGuardScreen());

  @override
  State<WireGuardScreen> createState() => _WireGuardScreenState();
}

class _WireGuardScreenState extends State<WireGuardScreen> {
  final _controller = TextEditingController();
  final _fieldFocus = FocusNode();
  final _importFocus = FocusNode();
  bool _busy = false;
  bool? _available;

  PlaylistWireGuard get _wg => PlaylistWireGuard.instance;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_downFromField);
    _wg.addListener(_changed);
    _wg.available().then((v) {
      if (mounted) setState(() => _available = v);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_downFromField);
    _wg.removeListener(_changed);
    _controller.dispose();
    _fieldFocus.dispose();
    _importFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Down out of the field to Import (see `MyLiveStylesScreen`).
  bool _downFromField(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    if (event.logicalKey != LogicalKeyboardKey.arrowDown) return false;
    if (FocusManager.instance.primaryFocus != _fieldFocus) return false;
    if (TvTextFieldGate.isEditing(_fieldFocus)) return false;
    _importFocus.requestFocus();
    return true;
  }

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: error ? Colors.red.shade900 : null,
      content: Text(text),
    ));
  }

  Future<void> _fromPhone() async {
    final text = await PhoneLinkScreen.open(
      context,
      title: tr('WireGuard'),
      kind: PairingKind.wireguard,
    );
    if (text == null || !mounted) return;
    _controller.text = text;
    _importFocus.requestFocus();
  }

  Future<void> _pickFile() async {
    try {
      final file = await openFile(acceptedTypeGroups: [
        const XTypeGroup(label: 'WireGuard', extensions: ['conf', 'txt']),
      ]);
      if (file == null) return;
      if (await file.length() > PairingKind.wireguardMaxChars) {
        throw const FormatException('too big');
      }
      _controller.text = await file.readAsString();
      _importFocus.requestFocus();
    } catch (_) {
      if (mounted) _snack(tr("Couldn't read this file."), error: true);
    }
  }

  /// The file's text: [input] itself, or what its link holds (32 KB at
  /// most).
  Future<String> _textOf(String input) async {
    final uri = Uri.tryParse(input);
    if (input.contains('\n') ||
        uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https'))) {
      return input;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri);
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > PairingKind.wireguardMaxChars) {
          throw const FormatException('too big');
        }
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _import() async {
    final input = _controller.text.trim();
    if (input.isEmpty) {
      _fieldFocus.requestFocus();
      return;
    }
    setState(() => _busy = true);
    try {
      final text = await _textOf(input);
      final tunnel = await _wg.add(text);
      if (!mounted) return;
      _controller.clear();
      _snack(tr('{name} imported. Pick it for a playlist in Playlist Manager.',
          {'name': tunnel.name}));
    } on WgQuickError catch (e) {
      if (mounted) _snack(wireGuardReason(e.message), error: true);
    } catch (e) {
      if (mounted) {
        _snack(
            tr("Couldn't download the WireGuard file ({error}).",
                {'error': '$e'}),
            error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _menu(WireGuardTunnel tunnel) async {
    final pick = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 380,
        title: Text(tunnel.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('test'),
              child: Text(tr('Test the tunnel')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('rename'),
              child: Text(tr('Rename…')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop('remove'),
              child: Text(tr('Remove')),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Cancel')),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'test':
        await _test(tunnel);
      case 'rename':
        await _rename(tunnel);
      case 'remove':
        await _remove(tunnel);
    }
  }

  Future<void> _test(WireGuardTunnel tunnel) async {
    setState(() => _busy = true);
    final health = await _wg.health(tunnel, wait: const Duration(seconds: 12));
    if (!mounted) return;
    setState(() => _busy = false);
    if (health.up) {
      _snack(tr('Connected: the WireGuard server answers.'));
    } else {
      _snack(wireGuardReason(health.reason ?? ''), error: true);
    }
  }

  Future<void> _rename(WireGuardTunnel tunnel) async {
    final controller = TextEditingController(text: tunnel.name);
    final focus = FocusNode();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF15151A),
        title: Text(tr('Rename…')),
        content: SizedBox(
          width: 420,
          child: TvTextFieldGate(
            focusNode: focus,
            builder: (context, readOnly) => TextField(
              controller: controller,
              focusNode: focus,
              readOnly: readOnly,
              autofocus: true,
              onSubmitted: (value) => Navigator.of(context).pop(value),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(tr('Save')),
          ),
        ],
      ),
    );
    controller.dispose();
    focus.dispose();
    if (name != null) await _wg.rename(tunnel.id, name);
  }

  Future<void> _remove(WireGuardTunnel tunnel) async {
    final used = _wg.playlistsOf(tunnel.id).length;
    final ok = await showGlassMenu<bool>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 380,
        title: Text(tr('Remove {name}?', {'name': tunnel.name})),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (used > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                child: Text(
                  tr('{n} playlists use it: they go back to their usual connection.',
                      {'n': '$used'}),
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('Remove')),
            ),
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('Cancel')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _wg.remove(tunnel.id);
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: Colors.white60, fontSize: 12);
    final names = {
      for (final p in context.read<PlaylistManager>().profiles) p.id: p.name
    };
    final tv = context.read<AppPreferences>().isTelevision;
    final tunnels = _wg.tunnels;
    return SettingsScaffold(
      title: tr('WireGuard'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(tr(
              "Send a playlist's lists, guides and channels through a WireGuard tunnel: the .conf file from your VPN provider or your own WireGuard server. Nothing else on this device goes through it, and no VPN permission is asked. Kept on this device only: import it on each device.")),
          const SizedBox(height: 16),
          if (_available == false)
            Text(
              tr("WireGuard isn't in this build of Afterglow TV."),
              style: TextStyle(color: Colors.red.shade300),
            )
          else ...[
            TvTextFieldGate(
              focusNode: _fieldFocus,
              builder: (context, readOnly) => TextField(
                controller: _controller,
                focusNode: _fieldFocus,
                readOnly: readOnly,
                minLines: 2,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: tr('WireGuard file or a link to it'),
                  hintText: '[Interface]  PrivateKey = …',
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                OutlinedButton(
                  focusNode: _importFocus,
                  onPressed: _busy ? null : _import,
                  child: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr('Import')),
                ),
                // TV: the remote starts here (a phone is the easy way to bring
                // a file to a TV box); nothing focused looked frozen.
                OutlinedButton.icon(
                  autofocus: tv,
                  onPressed: _busy ? null : _fromPhone,
                  icon: const Icon(Icons.qr_code_2),
                  label: Text(tr('From phone')),
                ),
                // A TV box often has no file picker.
                if (!tv)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pickFile,
                    icon: const Icon(Icons.file_open_outlined),
                    label: Text(tr('Pick a file')),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            if (tunnels.isEmpty)
              Text(tr('No WireGuard tunnels on this device yet.'), style: muted)
            else ...[
              Text(
                tr('Your tunnels'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                  tr('OK on a tunnel: test, rename or remove it. A playlist picks its tunnel in Settings > Playlist Manager.'),
                  style: muted),
              const SizedBox(height: 6),
              for (final t in tunnels)
                TvDialogOption(
                  key: ValueKey('wireguard-${t.id}'),
                  onPressed: () => _menu(t),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.name,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (t.server.isNotEmpty && t.server != t.name)
                            t.server,
                          () {
                            final used = [
                              for (final id in _wg.playlistsOf(t.id))
                                if (names[id] != null) names[id]!
                            ];
                            return used.isEmpty
                                ? tr('No playlist uses it yet')
                                : tr('Used by {names}',
                                    {'names': used.join(', ')});
                          }(),
                        ].join(' · '),
                        style: muted,
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}
