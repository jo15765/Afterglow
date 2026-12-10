import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../services/app_restart.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/cloud_sync.dart'
    show
        SyncDeviceLimit,
        SyncDeviceSlot,
        SyncDeviceSlots,
        SyncServer,
        SyncServerProblem,
        SyncServerRefused,
        kSyncMaxDevices;
import '../../services/cloud_transfer.dart';
import '../../services/device_transfer.dart';
import '../../services/parental_pin.dart';
import '../../services/sync_link.dart';
import '../../utils/time_format.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/pin_pad.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_menu_tile.dart';
import '../../widgets/tv_text_field_gate.dart';
import 'transfer_screen.dart' show TransferCodeKey;

String _syncDeviceLimitText() => tr(
    'This sync already has {max} devices. Stop syncing on one of them, then try again. A device unused for 30 days frees its place on its own.',
    {'max': kSyncMaxDevices});

/// [server]: where the sync lives (a Tuliprox is named when it can't be
/// reached).
String _syncError(TransferException error, {SyncServer? server}) =>
    switch (error.kind) {
      TransferError.tooBig => tr(
          'This setup is too big to upload. Use the same-Wi-Fi transfer instead.'),
      TransferError.notFound || TransferError.closed => tr(
          'Nothing was found for that code. Check it — the upload may also have expired or been deleted.'),
      TransferError.wrongCode ||
      TransferError.invalid =>
        tr('That code isn\'t right. Check it on the other device.'),
      _ when server != null && server.dispatcharr => tr(
          'Couldn\'t reach your Dispatcharr server ({host}). Check this device\'s internet connection and try again.',
          {'host': server.host}),
      _ when server != null => tr(
          'Couldn\'t reach your Tuliprox server ({host}). Check this device\'s internet connection and try again.',
          {'host': server.host}),
      _ => tr(
          'Couldn\'t reach the Afterglow TV transfer server. Check this device\'s internet connection and try again.'),
    };

/// "96 KB" ("?" when unknown).
String _kb(int? bytes) => bytes == null ? '?' : '${(bytes / 1024).ceil()} KB';

/// The sync's Tuliprox or Dispatcharr refused it ([SyncServerRefused]).
/// [server]: the one that refused (the move's target while moving).
String _serverProblemText(SyncServerRefused refusal, SyncServer? server) {
  final problem = refusal.problem;
  if (server != null && server.dispatcharr) {
    final words = {
      'host': server.host,
      'size': _kb(refusal.size),
      'limit': _kb(refusal.limit),
    };
    return switch (problem) {
      SyncServerProblem.off => tr(
          'Your Dispatcharr server ({host}) has no app data storage: it needs Dispatcharr 0.33 or newer. Update Dispatcharr, or keep the sync on Afterglow TV\'s server.',
          words),
      SyncServerProblem.signIn => tr(
          'Your Dispatcharr server ({host}) refused the sign-in Afterglow TV keeps for the sync. Move the sync back to Afterglow TV\'s server, then move it to Dispatcharr again.',
          words),
      SyncServerProblem.network => tr(
          'Your Dispatcharr server ({host}) doesn\'t let this device\'s network in (Dispatcharr\'s Network Access settings). Allow it there, or keep the sync on Afterglow TV\'s server.',
          words),
      SyncServerProblem.full => tr(
          'Your Dispatcharr user on {host} has no room left for app data ({size} needed, {limit} free). Clear another app\'s data in Dispatcharr (Users, App Data), or keep the sync on Afterglow TV\'s server.',
          words),
      SyncServerProblem.tooBig => tr(
          'Your sync is {size}, and your Dispatcharr server ({host}) keeps up to {limit} for each app. It stays on Afterglow TV\'s server. Dispatcharr\'s admin may be able to raise the limit.',
          words),
    };
  }
  final host = {'host': server?.host ?? 'Tuliprox'};
  return switch (problem) {
    SyncServerProblem.off => tr(
        'Your Tuliprox server ({host}) turned Vesper sync off for this playlist user. Move the sync back to Afterglow TV\'s server, or ask the server\'s owner to turn it on again.',
        host),
    SyncServerProblem.signIn || SyncServerProblem.network => tr(
        'Your Tuliprox server ({host}) refused the playlist\'s sign-in. Check the playlist\'s user name and password, or move the sync back to Afterglow TV\'s server.',
        host),
    SyncServerProblem.full || SyncServerProblem.tooBig => tr(
        'Your Tuliprox server ({host}) is out of room for the sync. Free some space on it, or move the sync back to Afterglow TV\'s server.',
        host),
  };
}

/// Settings > Device & data > Sync. The app owns lifecycle and live apply;
/// this route only observes the service and performs explicit user actions.
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, this.notice});

  /// Shown first (a scanned QR on a device that already syncs).
  final String? notice;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final _nodes = <String, FocusNode>{};
  final _back = FocusNode();
  bool _busy = false;
  String? _error;
  SyncStatus? _shown;
  bool _restartShown = false;

  /// Tuliprox servers of this device's playlists that keep the sync
  /// (Tuliprox 3.3.215+, uzumaki): Set up sync asks where, Move offers it.
  List<SyncServer> _homes = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadHomes());
  }

  Future<void> _loadHomes() async {
    try {
      final homes = await context.read<CloudSyncService>().tuliproxHomes();
      if (mounted) setState(() => _homes = homes);
    } catch (e) {
      debugPrint('Sync: no Tuliprox to keep the sync on ($e)');
    }
  }

  FocusNode _node(String id) => _nodes.putIfAbsent(id, FocusNode.new);

  void _focus(String id) => WidgetsBinding.instance.addPostFrameCallback((_) {
        // A failed join changes status while its code-entry route is still
        // open. The banner underneath must not steal that route's focus.
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          _node(id).requestFocus();
        }
      });

  Future<void> _run(String returnTo, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on SyncDeviceLimit {
      if (mounted) setState(() => _error = _syncDeviceLimitText());
    } on TransferException catch (e) {
      if (mounted) {
        setState(() => _error =
            _syncError(e, server: context.read<CloudSyncService>().server));
      }
    } on SyncServerRefused catch (e) {
      if (mounted) {
        setState(() => _error = _serverProblemText(
            e, _moving ?? context.read<CloudSyncService>().server));
      }
    } finally {
      _moving = null;
      if (mounted) {
        setState(() => _busy = false);
        final status = context.read<CloudSyncService>().status;
        _focus(status == SyncStatus.on ? returnTo : 'setup');
      }
    }
  }

  /// Where a move is going while it runs: a refusal names that server.
  SyncServer? _moving;

  /// uzumaki / owner, 2026-12-01: the sync on the viewer's own Tuliprox (no
  /// device limit), or back to VesperTV's server. Owner, 2026-12-02: or the
  /// viewer's Dispatcharr ([dispatcharr]: its App Data).
  Widget _moveTile(CloudSyncService sync, {SyncServer? dispatcharr}) {
    final back = sync.server != null;
    final id = dispatcharr != null ? 'move-dispatcharr' : 'move';
    final title = back
        ? tr('Move the sync back to Afterglow TV\'s server')
        : dispatcharr != null
            ? tr('Move the sync to your Dispatcharr server')
            : tr('Move the sync to your Tuliprox server');
    return _tile(
        id,
        back ? Icons.cloud_outlined : Icons.dns_outlined,
        title,
        () => _run(id, () async {
              final target = back ? null : dispatcharr ?? _homes.first;
              final ok = await _confirm(
                  title,
                  back
                      ? tr(
                          'Afterglow TV\'s server takes up to {max} devices. Your devices follow at their next sync; past {max}, a device stops syncing until another one is removed.',
                          {
                              'max': kSyncMaxDevices
                            })
                      : target!.dispatcharr
                          ? tr(
                              'Your devices follow at their next sync, with no device limit. Everything keeps syncing: every playlist. Your Dispatcharr ({host}) only stores the data sealed in its app data: it can\'t read it. Dispatcharr keeps a limited amount for each app (128 KB unless its admin raised it): if the sync grows past it, the sync moves back to Afterglow TV\'s server on its own. Devices on an older Afterglow TV stay on the old copy until they\'re updated.',
                              {
                                  'host': target.host
                                })
                          : tr(
                              'Your devices follow at their next sync, with no device limit. Everything keeps syncing: every playlist, Tuliprox or not. Your Tuliprox ({host}) only stores the data sealed: it can\'t read it. Devices on Afterglow TV 1.0.74 or older stay on the old copy until they\'re updated.',
                              {'host': target.host}));
              if (!ok || !mounted) return;
              _moving = target;
              await sync.moveTo(target);
            }));
  }

  /// Reddit user, 2026-11-29: which devices hold the places, and free one.
  Widget _devicesTile() => _tile(
      'devices',
      Icons.devices_other,
      tr('Devices on this sync'),
      () => _run('devices', () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const _SyncDevicesScreen()));
          }));

  Future<bool> _unlock() async {
    if (!context.read<ParentalPin>().isSet) return true;
    return promptForPin(context);
  }

  Future<void> _showCode(String code, {bool first = false}) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => _SyncCodeScreen(recovery: code, first: first)));
  }

  Future<bool> _confirm(String title, String detail) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => _SyncConfirmScreen(title: title, detail: detail))) ??
      false;

  Widget _tile(String id, IconData icon, String title, VoidCallback tap) =>
      TvMenuTile(
        key: ValueKey('sync-$id'),
        focusNode: _node(id),
        icon: icon,
        title: title,
        onTap: () {
          if (!_busy) tap();
        },
      );

  @override
  void dispose() {
    _back.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<CloudSyncService>();
    final on = sync.status == SyncStatus.on;
    final restart = on && sync.restartNeeded;
    final home = sync.server;
    final canMove = home != null || _homes.isNotEmpty;
    // Settings > Dispatcharr signed in: the sync can live there too.
    final dispatcharr = home == null ? sync.dispatcharrHome() : null;
    final ids = on
        ? [
            if (restart) 'restart',
            'now',
            'devices',
            if (canMove) 'move',
            if (dispatcharr != null) 'move-dispatcharr',
            'link',
            'recovery',
            'reset',
            'stop'
          ]
        : [if (sync.canListDevices) 'devices', 'setup', 'join'];
    if (_shown != sync.status || restart != _restartShown) {
      _shown = sync.status;
      _restartShown = restart;
      _focus(ids.first);
    }
    return withTvThemeIfNeeded(
      context,
      (context) => _SyncNavigation(
        nodes: [_back, for (final id in ids) _node(id)],
        child: SettingsScaffold(
          title: tr('Sync'),
          backFocusNode: _back,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.notice != null) ...[
                    Text(widget.notice!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                  ],
                  Text(
                      tr('Keep your setup and watch progress together across devices. No account needed.'),
                      style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  Text(
                      tr('Some changes appear after you restart Afterglow TV. Profile photos stay on each device. Playlists imported from a file (USB drive, SD card or folder) do not sync: import the file on each device. Playlists added with a link or an Xtream login sync normally.'),
                      style: const TextStyle(color: Colors.white54)),
                  if (sync.status == SyncStatus.full) ...[
                    const SizedBox(height: 16),
                    Text(_syncDeviceLimitText()),
                    if (sync.canListDevices) _devicesTile(),
                  ],
                  if (sync.status == SyncStatus.removed) ...[
                    const SizedBox(height: 16),
                    Text(tr(
                        'Another device removed this one from the sync. Link it again to sync.')),
                  ],
                  if (sync.status == SyncStatus.revoked) ...[
                    const SizedBox(height: 16),
                    Text(tr(
                        'The sync code was reset on another device. Link this device again.')),
                  ],
                  const SizedBox(height: 16),
                  if (restart) ...[
                    Text(tr('Your playlists and sources from your other devices are ready. Restart Afterglow TV to load them.'),
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600)),
                    _tile('restart', Icons.restart_alt, tr('Restart now'),
                        () => unawaited(restartApp())),
                    const SizedBox(height: 16),
                  ],
                  if (on) ...[
                    Text(sync.lastSync == null
                        ? tr('Not synced yet')
                        : tr('Last sync: {time}', {
                            'time':
                                TimeFormat.dateTime(sync.lastSync!.toLocal())
                          })),
                    Text(
                        home == null
                            ? tr(
                                'Kept on Afterglow TV\'s server (up to {max} devices).',
                                {
                                    'max': kSyncMaxDevices
                                  })
                            : home.dispatcharr
                                ? tr(
                                    'Kept on your Dispatcharr server ({host}), no device limit.',
                                    {
                                        'host': home.host
                                      })
                                : tr(
                                    'Kept on your Tuliprox server ({host}), no device limit.',
                                    {'host': home.host}),
                        style: const TextStyle(color: Colors.white54)),
                    if (sync.movedBack case final moved? when home == null) ...[
                      const SizedBox(height: 8),
                      Text(
                          tr(
                              'The sync grew past what your Dispatcharr server ({host}) keeps for one app ({limit}), so it moved back to Afterglow TV\'s server. Your devices follow at their next sync.',
                              {
                                'host': moved.from.host,
                                'limit': _kb(moved.why.limit),
                              }),
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.primary)),
                    ],
                    if (sync.serverRefusal != null) ...[
                      const SizedBox(height: 8),
                      Text(_serverProblemText(sync.serverRefusal!, home),
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ],
                    _tile(
                        'now',
                        Icons.sync,
                        tr('Sync now'),
                        () => _run('now', () async {
                              if (!sync.syncing) await sync.syncNow();
                            })),
                    _devicesTile(),
                    if (canMove) _moveTile(sync),
                    if (dispatcharr != null)
                      _moveTile(sync, dispatcharr: dispatcharr),
                    _tile(
                        'link',
                        Icons.add_to_queue,
                        tr('Link a device'),
                        () => _run('link', () async {
                              final link = await sync.createLinkCode();
                              if (!context.mounted || link == null) return;
                              await Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                      builder: (_) =>
                                          _SyncCodeScreen(link: link)));
                            })),
                    _tile(
                        'recovery',
                        Icons.key,
                        tr('Show recovery code'),
                        () => _run('recovery', () async {
                              if (!await _unlock() || !mounted) {
                                return;
                              }
                              final code = await sync.recoveryCode();
                              if (code != null) await _showCode(code);
                            })),
                    _tile(
                        'reset',
                        Icons.lock_reset,
                        tr('Reset sync code'),
                        () => _run('reset', () async {
                              if (!await _unlock() || !mounted) {
                                return;
                              }
                              if (!await _confirm(tr('Reset sync code'),
                                  tr('Resetting the sync code removes all your encrypted data from the server. Every other device stops syncing and must be linked again with a new code. Save the new recovery code.'))) {
                                return;
                              }
                              if (!mounted) return;
                              await _showCode(await sync.resetCode(),
                                  first: true);
                            })),
                    _tile(
                        'stop',
                        Icons.sync_disabled,
                        tr('Stop syncing on this device'),
                        () => _run('stop', () async {
                              if (!await _confirm(
                                  tr('Stop syncing on this device'),
                                  tr('Your data stays on this device. Other devices keep syncing.'))) {
                                return;
                              }
                              if (mounted) await sync.stop();
                            })),
                  ] else ...[
                    _tile(
                        'setup',
                        Icons.sync,
                        tr('Set up sync'),
                        () => _run('now', () async {
                              SyncServer? where;
                              if (_homes.isNotEmpty) {
                                final tuliprox = await Navigator.of(context)
                                    .push<bool>(MaterialPageRoute(
                                        builder: (_) => _SyncWhereScreen(
                                            home: _homes.first)));
                                if (tuliprox == null || !mounted) return;
                                if (tuliprox) where = _homes.first;
                              }
                              await sync.setUp();
                              Object? notMoved;
                              if (where != null) {
                                try {
                                  await sync.moveTo(where);
                                } catch (e) {
                                  notMoved = e;
                                }
                              }
                              final code = await sync.recoveryCode();
                              if (code != null) {
                                await _showCode(code, first: true);
                              }
                              // Synced on VesperTV's server: say why.
                              if (notMoved != null) throw notMoved;
                            })),
                    _tile(
                        'join',
                        Icons.input,
                        tr('I have a code'),
                        () => _run('now', () async {
                              await Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                      builder: (_) => const _SyncJoinScreen()));
                            })),
                  ],
                  if (_busy || sync.syncing) const LinearProgressIndicator(),
                  if (_error != null || sync.lastError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                          _error ?? _syncError(sync.lastError!, server: home),
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                ]),
          ),
        ),
      ),
    );
  }
}

/// A scanned Link a device QR ([SyncLinks]): Sync, and over it the join
/// screen with the code filled in. It still asks first: a QR from someone
/// else would otherwise put this device's setup into their sync.
Future<void> openSyncLink(NavigatorState nav, String code) async {
  final sync = nav.context.read<CloudSyncService>();
  if (sync.status == SyncStatus.on) {
    await nav.push(MaterialPageRoute<void>(
        builder: (_) => SyncScreen(
            notice: tr(
                'This device already syncs. To link it with the scanned code, stop syncing here first.'))));
    return;
  }
  unawaited(
      nav.push(MaterialPageRoute<void>(builder: (_) => const SyncScreen())));
  await nav.push(MaterialPageRoute<void>(
      builder: (_) => _SyncJoinScreen(initialCode: code)));
}

/// First launch > From another device > Sync: Sync, and over it I have a
/// code. A new device joins the other one's sync: its Set up sync row
/// would start a second, empty sync (BallerMC, Discord, 2026-11-22).
Future<void> openSyncJoin(NavigatorState nav) async {
  final on = nav.context.read<CloudSyncService>().status == SyncStatus.on;
  unawaited(
      nav.push(MaterialPageRoute<void>(builder: (_) => const SyncScreen())));
  if (!on) {
    await nav
        .push(MaterialPageRoute<void>(builder: (_) => const _SyncJoinScreen()));
  }
}

/// Explicit traversal also includes the header Back button. Non-lazy content
/// keeps every destination mounted; ensureVisible uses an immediate jump.
class _SyncNavigation extends StatelessWidget {
  const _SyncNavigation({required this.nodes, required this.child});
  final List<FocusNode> nodes;
  final Widget child;

  void _move(int step) {
    final available =
        nodes.where((n) => n.context != null && n.canRequestFocus).toList();
    if (available.isEmpty) return;
    final current = available.indexWhere((n) => n.hasFocus);
    final next = (current + step).clamp(0, available.length - 1);
    final node = available[next];
    node.requestFocus();
    final ctx = node.context;
    if (ctx != null) Scrollable.ensureVisible(ctx);
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
        },
        child: child,
      );
}

/// Settings > Sync > Devices on this sync: the relay's places with the names
/// the devices sealed (`SyncDeviceLabel`), most recently seen first; OK on
/// another device = Remove (it stops at its next sync). On a device refused
/// for the limit it makes room, then joins.
class _SyncDevicesScreen extends StatefulWidget {
  const _SyncDevicesScreen();

  @override
  State<_SyncDevicesScreen> createState() => _SyncDevicesScreenState();
}

class _SyncDevicesScreenState extends State<_SyncDevicesScreen> {
  final _back = FocusNode();
  final _retry = FocusNode();
  final _rows = <String, FocusNode>{};
  SyncDeviceSlots? _slots;
  String? _error;
  bool _busy = false;

  FocusNode _row(String id) => _rows.putIfAbsent(id, FocusNode.new);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _back.dispose();
    _retry.dispose();
    for (final n in _rows.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _focusLater(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && node.context != null) node.requestFocus();
      });

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final slots = await context.read<CloudSyncService>().devices();
      if (!mounted) return;
      setState(() => _slots = slots);
      final first = slots.devices.where((d) => !d.you).firstOrNull ??
          slots.devices.firstOrNull;
      _focusLater(first == null ? _back : _row(first.id));
    } on TransferException catch (e) {
      if (!mounted) return;
      setState(() => _error =
          _syncError(e, server: context.read<CloudSyncService>().server));
      _focusLater(_retry);
    } on SyncServerRefused catch (e) {
      if (!mounted) return;
      setState(() => _error =
          _serverProblemText(e, context.read<CloudSyncService>().server));
      _focusLater(_retry);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _name(SyncDeviceSlot d) =>
      d.label?.name ?? tr('A device without a name');

  IconData _icon(SyncDeviceSlot d) => switch (d.label?.kind) {
        'tv' => Icons.tv,
        'phone' => Icons.smartphone,
        'computer' => Icons.computer,
        _ => Icons.devices_other,
      };

  Future<void> _remove(SyncDeviceSlot d) async {
    if (d.you || _busy) return;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
            builder: (_) => _SyncConfirmScreen(
                title: tr('Remove {name}', {'name': _name(d)}),
                detail: tr(
                    'It stops syncing and its place is freed. What is on it stays there. To sync it again, link it with a new code.')))) ??
        false;
    if (!ok || !mounted) return;
    final sync = context.read<CloudSyncService>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await sync.removeDevice(d.id);
      if (sync.status == SyncStatus.full) {
        // This device was the one refused: take the place just freed.
        try {
          await sync.joinAgain();
        } on SyncDeviceLimit {
          // Still full (another device took it): the list says so.
        }
        if (!mounted) return;
        if (sync.status == SyncStatus.on) {
          Navigator.of(context).pop();
          return;
        }
      }
      if (mounted) await _load();
    } on TransferException catch (e) {
      if (mounted) {
        setState(() => _error = _syncError(e, server: sync.server));
      }
    } on SyncServerRefused catch (e) {
      if (mounted) {
        setState(() => _error = _serverProblemText(e, sync.server));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<CloudSyncService>();
    final slots = _slots;
    final devices = slots?.devices ?? const <SyncDeviceSlot>[];
    return withTvThemeIfNeeded(
      context,
      (context) => _SyncNavigation(
        nodes: [
          _back,
          for (final d in devices) _row(d.id),
          if (_error != null) _retry,
        ],
        child: SettingsScaffold(
          title: tr('Devices on this sync'),
          backFocusNode: _back,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (slots != null)
                    Text(
                        slots.max == 0 && (sync.server?.dispatcharr ?? false)
                            ? tr(
                                '{used} devices on this sync. Your Dispatcharr server has no device limit. Each device shows when it last sent a change.',
                                {
                                    'used': devices.length
                                  })
                            : slots.max == 0
                                ? tr(
                                    '{used} devices on this sync. Your Tuliprox server has no device limit. A device unused for 30 days drops off on its own.',
                                    {
                                        'used': devices.length
                                      })
                                : tr(
                                    '{used} of {max} places used. A device unused for 30 days frees its place on its own.',
                                    {'used': devices.length, 'max': slots.max}),
                        style: const TextStyle(color: Colors.white70)),
                  if (sync.status == SyncStatus.full) ...[
                    const SizedBox(height: 8),
                    Text(tr('Remove one to make room for this device.'),
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600)),
                  ],
                  const SizedBox(height: 12),
                  for (final d in devices)
                    TvMenuTile(
                      key: ValueKey('sync-device-${d.id}'),
                      focusNode: _row(d.id),
                      icon: _icon(d),
                      title: _name(d),
                      subtitle: [
                        d.you
                            ? tr('This device')
                            : tr('Last synced: {time}', {
                                'time': TimeFormat.dateTime(d.seen.toLocal())
                              }),
                        if (d.label == null)
                          tr('Its name shows once it has Afterglow TV 1.0.74 or newer.'),
                      ].join('\n'),
                      onTap: () => unawaited(_remove(d)),
                    ),
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                    TvMenuTile(
                        focusNode: _retry,
                        icon: Icons.refresh,
                        title: tr('Try again'),
                        onTap: () => unawaited(_load())),
                  ],
                ]),
          ),
        ),
      ),
    );
  }
}

/// Set up sync with a Tuliprox that keeps it: where the sync lives. Pops
/// true = [home], false = VesperTV's server, null = Back.
class _SyncWhereScreen extends StatefulWidget {
  const _SyncWhereScreen({required this.home});
  final SyncServer home;
  @override
  State<_SyncWhereScreen> createState() => _SyncWhereScreenState();
}

class _SyncWhereScreenState extends State<_SyncWhereScreen> {
  final _tuliprox = FocusNode();
  final _relay = FocusNode();
  final _back = FocusNode();

  @override
  void dispose() {
    _tuliprox.dispose();
    _relay.dispose();
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => withTvThemeIfNeeded(
        context,
        (context) => _SyncNavigation(
          nodes: [_back, _tuliprox, _relay],
          child: SettingsScaffold(
            title: tr('Where should the sync live?'),
            backFocusNode: _back,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TvMenuTile(
                        key: const ValueKey('sync-where-tuliprox'),
                        focusNode: _tuliprox,
                        autofocus: true,
                        icon: Icons.dns_outlined,
                        title: tr('Your Tuliprox server'),
                        subtitle: tr(
                            '{host} · no device limit. It stores your data sealed: it can\'t read it.',
                            {'host': widget.home.host}),
                        onTap: () => Navigator.of(context).pop(true)),
                    TvMenuTile(
                        key: const ValueKey('sync-where-relay'),
                        focusNode: _relay,
                        icon: Icons.cloud_outlined,
                        title: tr('Afterglow TV\'s server'),
                        subtitle: tr(
                            'Up to {max} devices.', {'max': kSyncMaxDevices}),
                        onTap: () => Navigator.of(context).pop(false)),
                  ]),
            ),
          ),
        ),
      );
}

class _SyncConfirmScreen extends StatefulWidget {
  const _SyncConfirmScreen({required this.title, required this.detail});
  final String title, detail;
  @override
  State<_SyncConfirmScreen> createState() => _SyncConfirmScreenState();
}

class _SyncConfirmScreenState extends State<_SyncConfirmScreen> {
  final _cancel = FocusNode();
  final _confirm = FocusNode();
  final _back = FocusNode();

  @override
  void dispose() {
    _cancel.dispose();
    _confirm.dispose();
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SyncNavigation(
        nodes: [_back, _cancel, _confirm],
        child: SettingsScaffold(
          title: widget.title,
          backFocusNode: _back,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.detail),
                  TvMenuTile(
                      focusNode: _cancel,
                      autofocus: true,
                      icon: Icons.close,
                      title: tr('Cancel'),
                      onTap: () => Navigator.of(context).pop(false)),
                  TvMenuTile(
                      focusNode: _confirm,
                      icon: Icons.check,
                      title: widget.title,
                      onTap: () => Navigator.of(context).pop(true)),
                ]),
          ),
        ),
      );
}

class _SyncCodeScreen extends StatefulWidget {
  const _SyncCodeScreen({this.recovery, this.link, this.first = false});
  final String? recovery;
  final CloudTransfer? link;
  final bool first;

  @override
  State<_SyncCodeScreen> createState() => _SyncCodeScreenState();
}

class _SyncCodeScreenState extends State<_SyncCodeScreen> {
  Timer? _timer;
  final _done = FocusNode();
  final _back = FocusNode();

  @override
  void initState() {
    super.initState();
    if (widget.link != null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _done.dispose();
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final remaining = link?.expires.difference(DateTime.now()).inSeconds ?? 0;
    final active = link == null || remaining > 0;
    final code = widget.recovery ?? link!.code;
    return _SyncNavigation(
      nodes: [_back, _done],
      child: SettingsScaffold(
        title: link == null ? tr('Recovery code') : tr('Link a device'),
        backFocusNode: _back,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            Text(link == null
                ? tr(
                    'Save this code. It\'s the only way back in if you lose all your devices. We can\'t recover it.')
                : tr(
                    'On the other device, open Settings > Backup & devices > Sync > I have a code.')),
            if (link != null) ...[
              const SizedBox(height: 12),
              Text(
                  tr('This code works for one device, once. Create a new code to link another device.'),
                  style: const TextStyle(color: Colors.white70)),
            ],
            const SizedBox(height: 20),
            if (active) ...[
              // A link code's QR is a link a phone's camera opens VesperTV
              // with, the code after the # (never sent to a server:
              // syncLinkUrl). The recovery code's stays plain text.
              ExcludeFocus(
                  child: SelectableText(
                link == null ? code : formatCloudCode(code),
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.primary),
              )),
              const SizedBox(height: 16),
              ColoredBox(
                  color: Colors.white,
                  child: Builder(builder: (context) {
                    final data = link == null ? code : syncLinkUrl(code);
                    return QrImageView(
                        key: ValueKey('sync-qr:$data'), data: data, size: 180);
                  })),
              if (link != null) ...[
                const SizedBox(height: 8),
                Text(tr('Sync a phone? Scan the QR code'),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(tr('Expires in {time}', {
                  'time':
                      '${remaining ~/ 60}:${(remaining % 60).toString().padLeft(2, '0')}'
                })),
              ],
            ] else
              Text(tr('This code has expired. Go back and start again.')),
            const SizedBox(height: 16),
            TvMenuTile(
                focusNode: _done,
                autofocus: true,
                icon: Icons.check,
                title:
                    widget.first ? tr('I saved my recovery code') : tr('Done'),
                onTap: () => Navigator.of(context).pop()),
          ]),
        ),
      ),
    );
  }
}

class _SyncJoinScreen extends StatefulWidget {
  const _SyncJoinScreen({this.initialCode});

  /// From a scanned QR ([openSyncLink]): filled in, Join focused.
  final String? initialCode;
  @override
  State<_SyncJoinScreen> createState() => _SyncJoinScreenState();
}

class _SyncJoinScreenState extends State<_SyncJoinScreen> {
  final _controller = TextEditingController();
  final _field = FocusNode();
  final _mode = FocusNode();
  final _join = FocusNode();
  final _back = FocusNode();
  final _keys = List.generate(12, (_) => FocusNode());
  bool _recovery = false, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final code = widget.initialCode;
    if (code != null) _controller.text = code;
  }

  String get _clean => _controller.text.replaceAll(RegExp(r'[\s-]'), '');
  bool get _valid =>
      _recovery ? _clean.length == 26 : RegExp(r'^\d{16}$').hasMatch(_clean);

  Future<void> _submit() async {
    if (_busy || !_valid) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final sync = context.read<CloudSyncService>();
    try {
      if (_recovery) {
        if (!await sync.joinWithRecoveryCode(_controller.text)) {
          throw const TransferException(TransferError.wrongCode);
        }
      } else {
        await sync.joinWithLinkCode(_clean);
      }
      if (!mounted) return;
      // A join can return normally with a network error: keep the code here
      // so the user can retry, rather than presenting success.
      if (sync.lastError != null) throw sync.lastError!;
      if (sync.status != SyncStatus.on) {
        throw const TransferException(TransferError.invalid);
      }
      Navigator.of(context).pop();
    } on SyncDeviceLimit {
      if (mounted) setState(() => _error = _syncDeviceLimitText());
    } on TransferException catch (e) {
      if (mounted) setState(() => _error = _syncError(e));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _join.requestFocus();
      }
    }
  }

  void _type(String value) {
    if (_busy) return;
    if (value == 'ok') {
      unawaited(_submit());
      return;
    }
    final old = _clean;
    if (value == 'back') {
      _controller.text = old.isEmpty ? '' : old.substring(0, old.length - 1);
    } else if (old.length < 16) {
      _controller.text = old + value;
    }
    setState(() => _error = null);
  }

  void _moveKey(int index, int dr, int dc) {
    final row = (index ~/ 3 + dr).clamp(0, 3);
    if (index < 3 && dr < 0) {
      _field.requestFocus();
      return;
    }
    if (index >= 9 && dr > 0) {
      _join.requestFocus();
      return;
    }
    _keys[row * 3 + (index % 3 + dc).clamp(0, 2)].requestFocus();
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final node in [_field, _mode, _join, _back, ..._keys]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final order = [_back, _mode, _field, if (!_recovery) ..._keys, _join];
    const labels = [
      '1',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
      '8',
      '9',
      'back',
      '0',
      'ok'
    ];
    return _SyncNavigation(
      nodes: order,
      child: SettingsScaffold(
        title: tr('I have a code'),
        backFocusNode: _back,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_recovery
                ? tr('Enter your 26-character recovery code')
                : widget.initialCode != null
                    ? tr(
                        'Join the sync of the device that showed this code? From then on both keep the same playlists, favourites and settings.')
                    : tr(
                        'Enter the 16-digit link code shown on the other device')),
            TvMenuTile(
                focusNode: _mode,
                icon: Icons.swap_horiz,
                title: _recovery
                    ? tr('Use a link code')
                    : tr('Use a recovery code'),
                onTap: () {
                  if (_busy) return;
                  setState(() {
                    _recovery = !_recovery;
                    _controller.clear();
                    _error = null;
                  });
                  _field.requestFocus();
                }),
            TvTextFieldGate(
                focusNode: _field,
                builder: (context, readOnly) => TextField(
                      key: const ValueKey('sync-code-entry'),
                      controller: _controller,
                      focusNode: _field,
                      autofocus: widget.initialCode == null,
                      readOnly: readOnly || _busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType:
                          _recovery ? TextInputType.text : TextInputType.number,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: _recovery
                          ? [
                              FilteringTextInputFormatter.allow(
                                  RegExp(r'[a-zA-Z0-9\s-]')),
                              LengthLimitingTextInputFormatter(40)
                            ]
                          : [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(16)
                            ],
                      decoration: InputDecoration(
                          labelText: _recovery
                              ? tr('Recovery code')
                              : tr('Link code')),
                      onChanged: (_) => setState(() => _error = null),
                      onSubmitted: (_) => _join.requestFocus(),
                    )),
            if (!_recovery) ...[
              const SizedBox(height: 12),
              Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (var row = 0; row < 4; row++)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    for (var col = 0; col < 3; col++)
                      Builder(builder: (context) {
                        final i = row * 3 + col;
                        return CallbackShortcuts(
                            bindings: {
                              const SingleActivator(LogicalKeyboardKey.arrowUp):
                                  () => _moveKey(i, -1, 0),
                              const SingleActivator(
                                      LogicalKeyboardKey.arrowDown):
                                  () => _moveKey(i, 1, 0),
                              const SingleActivator(
                                      LogicalKeyboardKey.arrowLeft):
                                  () => _moveKey(i, 0, -1),
                              const SingleActivator(
                                      LogicalKeyboardKey.arrowRight):
                                  () => _moveKey(i, 0, 1),
                            },
                            child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: TransferCodeKey(
                                    focusNode: _keys[i],
                                    label: labels[i],
                                    enabled:
                                        !_busy && (labels[i] != 'ok' || _valid),
                                    onPressed: () => _type(labels[i]))));
                      }),
                  ]),
              ])),
            ],
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            TvMenuTile(
                focusNode: _join,
                autofocus: widget.initialCode != null,
                icon: Icons.sync,
                title: tr('Join sync'),
                onTap: _submit),
          ]),
        ),
      ),
    );
  }
}
