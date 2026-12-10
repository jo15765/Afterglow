// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/desktop_tray.dart';
import '../../services/music/music_player.dart';
import '../../services/music_server/music_server.dart';
import '../../services/music_server/music_server_keep_awake.dart';
import '../../widgets/music_server_standby_warning.dart';
import 'music_settings_parts.dart';
import 'music_widgets.dart';

/// V-Musik settings > V-Musik server (Android, computers): this device
/// shares its V-Musik with VesperTV on an iPhone, iPad or Apple TV, which
/// adds it in Media Hub as a Jellyfin server (owner, 2026-12-06: "use this
/// box as a V-Musik server. That gives them a login? Users install
/// tailscale on their box and their iPhone"). The switch, this profile's
/// login, the addresses (home Wi-Fi, Tailscale) and the steps on the
/// iPhone. dev-notes/vmusik-server.md.
class MusicServerSettingsScreen extends StatefulWidget {
  const MusicServerSettingsScreen({super.key, MusicServer? server})
      : _server = server;

  final MusicServer? _server;

  @override
  State<MusicServerSettingsScreen> createState() =>
      _MusicServerSettingsScreenState();
}

class _MusicServerSettingsScreenState extends State<MusicServerSettingsScreen> {
  MusicServer? get _server => widget._server ?? MusicServer.instance;

  Future<List<({String address, bool tailscale})>>? _addresses;
  Future<MusicServerStandby?>? _standby;

  /// Windows: Start with Windows as the registry says.
  bool _startsWithWindows = false;

  @override
  void initState() {
    super.initState();
    _server?.addListener(_changed);
    _refresh();
    if (DesktopTray.supported) {
      unawaited(DesktopTray.startsWithWindows().then((on) {
        if (mounted) setState(() => _startsWithWindows = on);
      }));
    }
  }

  Future<void> _setKeepRunning(bool on) async {
    final storage = MusicPlayer.storageHook;
    if (storage == null) return;
    await DesktopTray.setKeepRunning(storage, on);
    if (!on) _startsWithWindows = false;
    if (mounted) setState(() {});
  }

  Future<void> _setStartsWithWindows(bool on) async {
    final ok = await DesktopTray.setStartsWithWindows(on);
    final now = await DesktopTray.startsWithWindows();
    if (!mounted) return;
    setState(() => _startsWithWindows = now);
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(tr("Windows didn't allow it. Try again."))));
    }
  }

  @override
  void dispose() {
    _server?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(_refresh);
  }

  void _refresh() {
    final server = _server;
    _addresses = server?.on == true ? server!.addresses() : null;
    _standby = server?.on == true ? MusicServerKeepAwake.standbyHint() : null;
  }

  /// The profile in use: its name is the login.
  ({String id, String name}) _profile() {
    final storage = MusicPlayer.storageHook;
    final id = storage?.getActiveViewerId() ?? 'main';
    for (final p in storage?.getViewerProfiles() ?? const []) {
      if (p.id == id) return (id: p.id, name: p.name);
    }
    return (id: id, name: id == 'main' ? 'Main' : id);
  }

  Future<void> _newPassword(String profileId) async {
    final server = _server;
    if (server == null) return;
    await server.newPassword(profileId);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(tr(
            'Devices signed in with the old password have to sign in again.'))));
  }

  @override
  Widget build(BuildContext context) {
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    final server = _server;
    final on = server?.on == true;
    final profile = _profile();
    final port = server?.port ?? 8097;
    final keep = DesktopTray.supported &&
        (MusicPlayer.storageHook?.getMusicServerBackground() ?? false);
    return MusicSettingsPage(
      title: tr('V-Musik server'),
      children: [
        MusicSettingsCard(
          id: 'server-share',
          icon: Icons.cast_connected_outlined,
          title: tr('Share V-Musik'),
          subtitle: on ? tr('On') : tr('Off'),
          initiallyOpen: true,
          autofocus: tv,
          children: [
            MusicSettingSwitch(
              title: tr('Use this device as a V-Musik server'),
              subtitle: tr(
                  'Afterglow TV on an iPhone, iPad or Apple TV plays V-Musik from this device.'),
              value: on,
              onChanged: server == null
                  ? null
                  : (v) async {
                      await server.setOn(v);
                      // Boxes that turn their network off in standby say so
                      // when it's switched on (owner, 2026-12-06: "add these
                      // energy warning to users when they toggle it on").
                      if (v && context.mounted) {
                        await showMusicServerStandbyWarning(context);
                      }
                    },
            ),
            if (on && server!.error != null)
              _Note(
                  tr("The server couldn't start: port {port} is in use.",
                      {'port': '$port'}),
                  warning: true),
            if (on && !keep)
              _Note(tr(
                  'Keep this device on and Afterglow TV open: Back keeps the server running, Exit Afterglow TV stops it.')),
            if (on)
              FutureBuilder<MusicServerStandby?>(
                future: _standby,
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : _Note(musicServerStandbyText(snap.data!), warning: true),
              ),
          ],
        ),
        // Windows: the server without the window (owner, 2026-12-09).
        if (DesktopTray.supported)
          MusicSettingsCard(
            id: 'server-pc',
            icon: Icons.desktop_windows_outlined,
            title: tr('On this PC'),
            subtitle: keep ? tr('On') : tr('Off'),
            initiallyOpen: on,
            children: [
              MusicSettingSwitch(
                title: tr('Keep running when Afterglow TV is closed'),
                subtitle: tr(
                    'Closing Afterglow TV leaves it in the notification area (beside the clock), so iPhones and Apple TVs can still play. Quit it from that icon.'),
                value: keep,
                onChanged: (v) => unawaited(_setKeepRunning(v)),
              ),
              if (keep)
                MusicSettingSwitch(
                  title: tr('Start with Windows'),
                  subtitle: tr(
                      'Afterglow TV starts in the notification area when you sign in to Windows, without a window.'),
                  value: _startsWithWindows,
                  onChanged: (v) => unawaited(_setStartsWithWindows(v)),
                ),
              if (keep)
                _Note(tr(
                    "While an iPhone or Apple TV plays, this PC doesn't go to sleep.")),
              if (on)
                _Note(
                    tr('If Windows asks, allow Afterglow TV on private networks.')),
            ],
          ),
        if (on)
          MusicSettingsCard(
            id: 'server-login',
            icon: Icons.key_outlined,
            title: tr('Your login'),
            subtitle: tr('For the profile in use. Each profile has its own.'),
            initiallyOpen: true,
            children: [
              FutureBuilder<List<({String address, bool tailscale})>>(
                future: _addresses,
                builder: (context, snap) {
                  final list = snap.data ?? const [];
                  final home = [
                    for (final a in list)
                      if (!a.tailscale) 'http://${a.address}:$port'
                  ];
                  final away = [
                    for (final a in list)
                      if (a.tailscale) 'http://${a.address}:$port'
                  ];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Line(
                          tr('Address'), home.isEmpty ? '…' : home.join('\n')),
                      if (away.isNotEmpty)
                        _Line(
                            tr('Away from home (Tailscale)'), away.join('\n')),
                    ],
                  );
                },
              ),
              _Line(tr('User'), profile.name),
              _Line(tr('Password'), server!.passwordFor(profile.id)),
              if (server.devicesOf(profile.id) case final devices
                  when devices.isNotEmpty)
                _Line(
                    tr('Signed in'),
                    devices
                        .map((d) => d.isEmpty ? tr('A device') : d)
                        .join(', ')),
              MusicSettingLink(
                icon: Icons.refresh,
                title: tr('New password'),
                subtitle: tr(
                    'Devices signed in with the old password have to sign in again.'),
                onTap: () => unawaited(_newPassword(profile.id)),
              ),
            ],
          ),
        MusicSettingsCard(
          id: 'server-how',
          icon: Icons.help_outline,
          title: tr('How to'),
          subtitle: tr('On the iPhone, iPad or Apple TV'),
          initiallyOpen: on,
          children: [
            _Note(tr(
                'On the iPhone, iPad or Apple TV: Afterglow TV > Settings > Media Hub sources > Media servers > Jellyfin, Emby or Plex. Type the address, your profile name and this password. The V-Musik tab then appears.')),
            _Note(tr(
                'Away from home (the car, the gym): install Tailscale on this device and on the iPhone, sign in to the same account, then use the Tailscale address.')),
          ],
        ),
      ],
    );
  }
}

/// A label and its value, readable from across the room (a TV).
class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style:
                    const TextStyle(color: MusicStyle.muted, fontSize: 13.5)),
            const SizedBox(height: 2),
            Text(value,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Text(text,
            style: TextStyle(
                color: warning ? const Color(0xFFF2C94C) : MusicStyle.muted,
                fontSize: 14.5,
                height: 1.35)),
      );
}
