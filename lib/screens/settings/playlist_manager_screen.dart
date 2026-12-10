import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/playlist_profile.dart';
import '../../services/local_playlist_files.dart';
import '../../services/playback_service.dart';
import '../../services/playlist_manager.dart';
import '../../services/viewer_profile_service.dart';
import '../../utils/time_format.dart';
import '../../utils/constants.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/section_label.dart';
import '../../widgets/settings_panel.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/source_profiles.dart';
import '../../widgets/tv_app_bar_button.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../../widgets/tv_menu_tile.dart';
import '../../widgets/tv_switch_list_tile.dart';
import 'add_playlist_screen.dart';
import 'group_management_screen.dart';
import 'hidden_channels_screen.dart';
import 'playlist_priority_screen.dart';
import 'wireguard_screen.dart';
import '../../l10n/l10n.dart';
import '../../services/connection_check.dart';
import '../../services/playlist_dns.dart';
import '../../widgets/playlist_dns_field.dart';
import '../../services/playlist_user_agent.dart';
import '../../services/playlist_wireguard.dart';

/// Playlist selection and management share one route. Highlighting a playlist
/// only selects its detail pane; it does not enable it or start playback.
class PlaylistManagerScreen extends StatefulWidget {
  const PlaylistManagerScreen({super.key});

  @override
  State<PlaylistManagerScreen> createState() => _PlaylistManagerScreenState();
}

class _PlaylistManagerScreenState extends State<PlaylistManagerScreen> {
  String? _selectedId;
  final _detailsFocus = FocusScopeNode(debugLabel: 'Playlist details');
  final _enabledFocus = FocusNode(debugLabel: 'Playlist enabled');
  final _listFocus = FocusScopeNode(debugLabel: 'Playlist list');
  final _playlistNodes = <String, FocusNode>{};

  FocusNode _playlistNode(String id) => _playlistNodes.putIfAbsent(
      id, () => FocusNode(debugLabel: 'Playlist $id'));

  void _backToList() {
    final profiles = context.read<PlaylistManager>().profiles;
    final id = profiles.any((p) => p.id == _selectedId)
        ? _selectedId
        : profiles.firstOrNull?.id;
    if (id != null && _playlistNode(id).context != null) {
      _playlistNode(id).requestFocus();
    } else {
      _listFocus.nextFocus();
    }
  }

  @override
  void dispose() {
    _enabledFocus.dispose();
    _detailsFocus.dispose();
    _listFocus.dispose();
    for (final node in _playlistNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _select(String id) {
    if (_selectedId != id) setState(() => _selectedId = id);
  }

  @override
  Widget build(BuildContext context) {
    final playlist = context.watch<PlaylistManager>();
    final profiles = playlist.profiles;
    final selectedId = profiles.any((p) => p.id == _selectedId)
        ? _selectedId
        : profiles.firstOrNull?.id;
    return withTvThemeIfNeeded(
        context,
        (context) => PopScope(
            canPop: !_detailsFocus.hasFocus,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _backToList();
            },
            child: SettingsScaffold(
              // A multi-pane tool: the glass panel spans the screen.
              wide: true,
              title: tr('Playlist Manager'),
              body: LayoutBuilder(builder: (context, constraints) {
                final wide = constraints.maxWidth >= 760;
                final list = ListView(
                  key: const PageStorageKey('playlist-manager-list'),
                  padding: const EdgeInsets.all(12),
                  children: [
                    _PlaylistPanel(padding: EdgeInsets.zero, children: [
                      TvMenuTile(
                        icon: Icons.add,
                        title: tr('Add Playlist'),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const AddPlaylistScreen())),
                      ),
                      if (profiles.where((p) => p.enabled).length >= 2) ...[
                        const Divider(height: 1),
                        TvMenuTile(
                          icon: Icons.low_priority,
                          title: tr('Playlist Priority'),
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const PlaylistPriorityScreen())),
                        ),
                      ],
                    ]),
                    const SizedBox(height: 12),
                    for (final profile in profiles)
                      Padding(
                        key: ValueKey(profile.id),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Focus(
                          canRequestFocus: false,
                          onFocusChange: (focused) {
                            if (focused) _select(profile.id);
                          },
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: selectedId == profile.id
                                  ? Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: .12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: selectedId == profile.id
                                      ? Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withValues(alpha: .5)
                                      : Colors.transparent),
                            ),
                            child: Material(
                              type: MaterialType.transparency,
                              child: TvMenuTile(
                                key: ValueKey('playlist-row-${profile.id}'),
                                focusNode: _playlistNode(profile.id),
                                autofocus: profile.id == selectedId,
                                icon: profile.isXtream ? Icons.dns : Icons.link,
                                title: profile.name,
                                titleMaxLines: 2,
                                subtitle: profile.isXtream
                                    ? tr('Xtream Codes')
                                    : 'M3U',
                                trailing: Icon(
                                    playlist.isPlaylistEnabled(profile.id)
                                        ? Icons.check_circle
                                        : Icons.pause_circle_outline,
                                    color:
                                        playlist.isPlaylistEnabled(profile.id)
                                            ? Colors.greenAccent
                                            : Colors.white38,
                                    size: 20),
                                onTap: () {
                                  _select(profile.id);
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (mounted && _selectedId == profile.id) {
                                      _enabledFocus.requestFocus();
                                    }
                                  });
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (profiles.isEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Text(tr(
                              'No playlists yet — tap "Add Playlist" above to get started.'))),
                  ],
                );
                final details = FocusScope(
                  node: _detailsFocus,
                  onFocusChange: (_) {
                    if (mounted) setState(() {});
                  },
                  child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.arrowLeft):
                            _backToList,
                      },
                      child: selectedId == null
                          ? const SizedBox.expand()
                          : _PlaylistDetailsPane(
                              key: ValueKey(selectedId),
                              playlistId: selectedId,
                              enabledFocus: _enabledFocus)),
                );
                final rail = FocusScope(
                    node: _listFocus,
                    child: CallbackShortcuts(bindings: {
                      const SingleActivator(LogicalKeyboardKey.arrowRight):
                          () => _enabledFocus.requestFocus(),
                    }, child: list));
                return wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                            SizedBox(
                                width: constraints.maxWidth < 1000 ? 250 : 300,
                                child: rail),
                            const VerticalDivider(width: 1),
                            Expanded(child: details),
                          ])
                    : Column(children: [
                        SizedBox(
                            height: constraints.maxHeight * .32, child: rail),
                        const Divider(height: 1),
                        Expanded(child: details),
                      ]);
              }),
            )));
  }
}

class _PlaylistDetailsPane extends StatefulWidget {
  const _PlaylistDetailsPane(
      {super.key, required this.playlistId, required this.enabledFocus});

  final String playlistId;
  final FocusNode enabledFocus;

  @override
  State<_PlaylistDetailsPane> createState() => _PlaylistDetailsPaneState();
}

class _PlaylistDetailsPaneState extends State<_PlaylistDetailsPane> {
  final _contentFocus = FocusNode(debugLabel: 'Playlist content controls');

  @override
  void dispose() {
    _contentFocus.dispose();
    super.dispose();
  }

  Future<void> _confirmDelete(
      PlaylistManager playlist, PlaylistProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete playlist?')),
        content: Text(
          tr('This removes "{name}"\'s login and cached catalog from this device. Its favorited channels/movies stay in your shared Favorites list, but will no longer play unless you add this playlist back.',
              {'name': profile.name}),
        ),
        // Plain TextButton/FilledButton left which one has D-pad focus
        // ambiguous — FilledButton's permanent solid fill looks the same
        // whether it's actually focused or not. ModeButton is this app's
        // established fix elsewhere for exactly this.
        actions: [
          ModeButton(
            label: tr('Cancel'),
            selected: false,
            onTap: () => Navigator.of(context).pop(false),
          ),
          ModeButton(
            label: tr('Delete'),
            selected: false,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await playlist.removePlaylist(profile.id);
  }

  Future<void> _promptForBackupServer(
      BuildContext context, PlaylistManager playlist) async {
    final controller = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Add backup server')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('The full address, exactly like the main one — for example http://backup.example.com:8080'),
            ),
            const SizedBox(height: 12),
            FocusNodeOwner(
              builder: (context, node) => TvTextFieldGate(
                focusNode: node,
                builder: (context, readOnly) => TextField(
                  controller: controller,
                  focusNode: node,
                  readOnly: readOnly,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tr('Server address'),
                    hintText: 'http://',
                  ),
                  onSubmitted: (value) => Navigator.of(context).pop(value),
                ),
              ),
            ),
          ],
        ),
        // Same ModeButton reasoning as _confirmDelete above.
        actions: [
          ModeButton(
            label: tr('Cancel'),
            selected: false,
            onTap: () => Navigator.of(context).pop(),
          ),
          ModeButton(
            label: tr('Add'),
            selected: false,
            onTap: () => Navigator.of(context).pop(controller.text),
          ),
        ],
      ),
    );
    controller.dispose();
    if (entered == null || entered.trim().isEmpty) return;
    await playlist.addBackupServer(widget.playlistId, entered);
    // Reported directly: the new entry only appeared after backing out of
    // this screen and re-entering. The write itself is fine (it *was*
    // persisted) — this is purely about this screen repainting, so don't
    // rely solely on the PlaylistManager notification arriving while a
    // dialog route is unwinding on top of it.
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final playlist = context.watch<PlaylistManager>();
    PlaylistProfile? found;
    for (final p in playlist.profiles) {
      if (p.id == widget.playlistId) {
        found = p;
        break;
      }
    }
    if (found == null) {
      return const SizedBox.shrink();
    }
    // A separate, genuinely final binding — `found` above is reassigned
    // inside the loop, so Dart won't promote its type across the
    // null-check for the rest of this method.
    final profile = found;
    // No profile service (a page on its own in a test) = one profile.
    final viewers = context.watch<ViewerProfileService?>();
    final perProfile = viewers != null && SourceProfiles.shown(viewers);

    final summary = playlist.summaryFor(profile.id);
    final lastLoaded = playlist.lastLoadedFor(profile.id);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(children: [
            Expanded(
                child: Text(profile.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge)),
            TvAppBarButton.icon(
              icon: Icons.edit_outlined,
              tooltip: tr('Edit login'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) =>
                        AddPlaylistScreen(editPlaylistId: profile.id)),
              ),
            ),
            TvAppBarButton.icon(
              icon: Icons.delete_outline,
              tooltip: tr('Delete playlist'),
              onTap: () => _confirmDelete(playlist, profile),
            ),
          ]),
        ),
        Expanded(
            child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: _PlaylistSections(
            focusEnabled: widget.enabledFocus.requestFocus,
            focusContent: _contentFocus.requestFocus,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionLabel(tr('This Playlist')),
                    const SizedBox(height: 8),
                    _PlaylistPanel(
                      padding: EdgeInsets.zero,
                      children: [
                        TvSwitchListTile(
                          focusNode: widget.enabledFocus,
                          title: Text(tr('Playlist enabled')),
                          subtitle: Text(
                            perProfile
                                ? tr(
                                    'On this profile only ({name}). Each profile has its own switch; off on every profile frees the account\'s stream slot.',
                                    {
                                        'name': viewers.active.displayName
                                      })
                                : tr(
                                    'Frees up this account\'s stream slot for another device — stops playback here immediately, keeps everything else intact.'),
                          ),
                          value: playlist.isPlaylistEnabled(profile.id),
                          onChanged: (value) {
                            // Only the profile in use (owner, 2026-12-01).
                            playlist.setPlaylistShown(profile.id, value);
                            if (value) return;
                            final playback = context.read<PlaybackService>();
                            if (!perProfile ||
                                playback.currentChannel?.playlistId ==
                                    profile.id) {
                              playback.stop();
                            }
                          },
                        ),
                        SourceProfilesRow(
                          key: const ValueKey('playlist-profiles'),
                          title: tr('Profiles'),
                          profileIds: perProfile
                              ? playlist.playlistViewers(profile.id)
                              : null,
                          onChanged: (ids) {
                            final active = viewers?.active.id;
                            playlist.setPlaylistProfiles(profile.id, ids);
                            if (active == null || ids.contains(active)) return;
                            final playback = context.read<PlaybackService>();
                            if (playback.currentChannel?.playlistId ==
                                profile.id) {
                              playback.stop();
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SectionLabel(tr('Login Details')),
                    const SizedBox(height: 8),
                    _PlaylistPanel(
                      children: [
                        if (profile.isXtream) ...[
                          _DetailRow(
                              label: tr('Server'),
                              value: profile.xtreamServer ?? ''),
                          _DetailRow(
                              label: tr('Username'),
                              value: profile.xtreamUsername ?? ''),
                          _DetailRow(
                              label: tr('Password'),
                              value:
                                  '•' * (profile.xtreamPassword?.length ?? 0)),
                          // Only ever shown once a connect has
                          // actually reported one (see
                          // PlaylistProfile.expiresAt's doc
                          // comment) — an M3U playlist, or an
                          // Xtream account that hasn't connected
                          // yet or genuinely has no expiry to
                          // report, shows nothing here rather than
                          // a fabricated placeholder.
                          if (profile.expiresAt != null)
                            _DetailRow(
                              label: tr('Expires'),
                              value: DateFormat('yyyy-MM-dd')
                                  .format(profile.expiresAt!),
                              valueColor:
                                  profile.expiresAt!.isBefore(DateTime.now())
                                      ? Colors.redAccent
                                      : null,
                            ),
                          // Same "only shown once actually reported"
                          // rule as Expires above — see
                          // PlaylistProfile.maxConnections' own doc
                          // comment for why this is worth surfacing:
                          // a provider's own per-stream connection
                          // cap is easy to mistake for a playback
                          // bug, especially in Multiview.
                          if (profile.maxConnections != null)
                            _DetailRow(
                              label: tr('Max connections'),
                              value: '${profile.maxConnections}',
                            )
                          else if (profile.unlimitedConnections)
                            _DetailRow(
                              label: tr('Max connections'),
                              value: tr('Unlimited'),
                            ),
                          if (profile.maxConnections != null ||
                              profile.unlimitedConnections)
                            _ConnectionsInUseRow(profileId: profile.id),
                        ] else if (LocalPlaylistFiles.isFilePlaylist(
                            profile)) ...[
                          // Its private copy's path means nothing to the
                          // viewer (Add Playlist > File).
                          _DetailRow(
                              label: tr('File'),
                              value: LocalPlaylistFiles.displayName(profile)),
                          Text(
                            tr('On this device only: Sync leaves it out. Update Content reads this copy again; for a newer file, choose it again.'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.upload_file),
                            label: Text(tr('Choose the file again')),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => AddPlaylistScreen(
                                      editPlaylistId: profile.id)),
                            ),
                          ),
                        ] else
                          _DetailRow(
                              label: tr('M3U URL'),
                              value: profile.m3uUrl ?? ''),
                      ],
                    ),
                    if (profile.isXtream) ...[
                      const SizedBox(height: 20),
                      SectionLabel(tr('Backup Servers')),
                      const SizedBox(height: 8),
                      _PlaylistPanel(
                        children: [
                          if (profile.backupServers.isEmpty)
                            Text(
                              tr('None yet. If your provider gave you more than one server address for this same account, add them here and this playlist will try them in order whenever the main one can\'t be reached.'),
                              style: Theme.of(context).textTheme.bodySmall,
                            )
                          else
                            for (final backup in profile.backupServers)
                              _BackupServerRow(
                                server: backup,
                                isLastWorking:
                                    profile.lastWorkingServer == backup,
                                onRemove: () async {
                                  await playlist.removeBackupServer(
                                      profile.id, backup);
                                  // Same repaint reasoning as
                                  // _promptForBackupServer.
                                  if (mounted) setState(() {});
                                },
                              ),
                          const SizedBox(height: 16),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.dns_outlined),
                            label: Text(tr('Add backup server')),
                            onPressed: () =>
                                _promptForBackupServer(context, playlist),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              tr('Same username and password as above — only the address differs. Tried in order, a few seconds apart, and whichever answers is used first next time.'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionLabel(tr('Content Overview')),
                    const SizedBox(height: 8),
                    _PlaylistPanel(
                      children: [
                        if (summary == null)
                          Text(tr('Not loaded yet.'))
                        else
                          Text(
                            profile.isXtream
                                ? tr(
                                    '{p} live channels · {p2} movie categories · {p3} TV show categories',
                                    {
                                        'p': summary['tv'],
                                        'p2': summary['vod'],
                                        'p3': summary['series']
                                      })
                                : tr('{p} live · {p2} movies · {p3} TV shows', {
                                    'p': summary['tv'],
                                    'p2': summary['vod'],
                                    'p3': summary['series']
                                  }),
                          ),
                        if (lastLoaded != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              tr('Last updated: {p}',
                                  {'p': TimeFormat.dateTime(lastLoaded)}),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        // Persisted, unlike "Last updated" above
                        // (only ever set in-memory during a live
                        // add/edit — resets to nothing on every
                        // cold restart regardless of which playlist
                        // it is). Reported directly as needed after
                        // several failed add attempts against the
                        // same login silently left duplicate
                        // profiles behind (fixed separately) — with
                        // several identically-named entries and no
                        // "Last updated" to go by post-restart,
                        // there was no way to tell which one was
                        // the original, deliberately-configured
                        // playlist apart from the orphaned retries.
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            tr('Added: {p}',
                                {'p': TimeFormat.dateTime(profile.createdAt)}),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.visibility_outlined),
                          focusNode: _contentFocus,
                          label: Text(tr('Group Management')),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => GroupManagementScreen(
                                    playlistId: profile.id)),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.visibility_off_outlined),
                            label: Text(tr('Hidden Channels')),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => HiddenChannelsScreen(
                                      playlistId: profile.id)),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            tr('Hide a group here and it\'s excluded from the background download too, not just the browse tabs.'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    if (profile.isXtream) ...[
                      const SizedBox(height: 20),
                      SectionLabel(tr('Full Catalog Sync')),
                      const SizedBox(height: 8),
                      _PlaylistPanel(
                        children: [
                          DropdownButtonFormField<int>(
                            key: ValueKey(
                                '${profile.id}:${profile.syncIntervalHours}'),
                            initialValue: profile.syncIntervalHours,
                            decoration: InputDecoration(
                              labelText: tr('Update content every'),
                              border: const OutlineInputBorder(),
                            ),
                            items: {
                              ...AppConstants.syncFrequencyHoursOptions,
                              profile.syncIntervalHours,
                            }
                                .map((h) => DropdownMenuItem(
                                    value: h,
                                    child: Text(h < 24
                                        ? h == 1
                                            ? tr('1 hour')
                                            : tr('{h} hours', {'h': h})
                                        : h % 24 != 0
                                            ? tr('{h} hours', {'h': h})
                                            : h == 24
                                                ? tr('1 day')
                                                : tr('{d} days',
                                                    {'d': h ~/ 24}))))
                                .toList(),
                            onChanged: (value) {
                              if (value != null) {
                                // Whole days also go in the legacy
                                // field, read by older app versions.
                                playlist.updatePlaylist(profile.copyWith(
                                    syncFrequencyDays:
                                        value % 24 == 0 ? value ~/ 24 : null,
                                    syncFrequencyHours: value));
                              }
                            },
                          ),
                          TvSwitchListTile(
                            title: Text(tr('Update automatically')),
                            subtitle: Text(tr(
                                'On: when an update is due, it runs at launch without asking. Off: the app asks "Update content now?" first.')),
                            value: profile.autoSync,
                            onChanged: (v) => playlist
                                .updatePlaylist(profile.copyWith(autoSync: v)),
                          ),
                          if (profile.isXtream)
                            TvSwitchListTile(
                              title: Text(tr('Live stream format: HLS')),
                              subtitle: Text(tr(
                                  'Off: MPEG-TS (default, fastest start). On: HLS, like the HLS option in TiviMate. Plays about 10 seconds further behind live, but hides servers that send live TV in bursts. Applies from the next channel.')),
                              value: profile.liveHls,
                              onChanged: (v) => playlist
                                  .updatePlaylist(profile.copyWith(liveHls: v)),
                            ),
                        ],
                      ),
                    ],
                    // Which DNS finds this provider (PlaylistDns: Android,
                    // Apple TV, iPhone): its lists, guides and streams. This
                    // device only.
                    if (PlaylistDns.supported) ...[
                      const SizedBox(height: 20),
                      SectionLabel(tr('DNS')),
                      const SizedBox(height: 8),
                      _PlaylistPanel(children: [
                        _PlaylistDnsChoice(playlistId: profile.id),
                      ]),
                    ],
                    // A WireGuard tunnel for this playlist (PlaylistWireGuard,
                    // Android): this device only.
                    if (PlaylistWireGuard.supported) ...[
                      const SizedBox(height: 20),
                      SectionLabel(tr('WireGuard')),
                      const SizedBox(height: 8),
                      _PlaylistPanel(children: [
                        _PlaylistTunnelChoice(playlistId: profile.id),
                      ]),
                    ],
                    // What this playlist says it is to its provider
                    // (PlaylistUserAgent): every platform, travels with the
                    // playlist.
                    const SizedBox(height: 20),
                    SectionLabel(tr('User agent')),
                    const SizedBox(height: 8),
                    _PlaylistPanel(children: [
                      PlaylistUserAgentChoice(profile: profile),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        )),
      ],
    );
  }
}

/// Settings > Playlist Manager > a playlist > DNS (owner, 2026-12-04, from
/// Nuvio One's list).
class _PlaylistDnsChoice extends StatefulWidget {
  const _PlaylistDnsChoice({required this.playlistId});

  final String playlistId;

  @override
  State<_PlaylistDnsChoice> createState() => _PlaylistDnsChoiceState();
}

class _PlaylistDnsChoiceState extends State<_PlaylistDnsChoice> {
  @override
  Widget build(BuildContext context) {
    final dns = PlaylistDns.instance;
    final choice = dns.choiceFor(widget.playlistId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PlaylistDnsField(
          key: ValueKey('${widget.playlistId}:dns:${choice.name}'),
          value: choice,
          onChanged: (value) async {
            await dns.setChoice(widget.playlistId, value);
            if (mounted) setState(() {});
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            tr("System: your internet provider's DNS, and Cloudflare / Google when it can't find this provider. Cloudflare or Google: always theirs, for a provider your internet provider blocks. For this provider's lists, guides and channels, on this device only. Applies from the next channel."),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// Settings > Playlist Manager > a playlist > User agent (Discord suggestion
/// "Custom useragent support", 2026-12-07: some providers only play, or only
/// play without ads, in apps they know): Default (VesperTV's own), an app's
/// ([UserAgentPreset]) or Custom (typed in a dialog). Saved on the playlist
/// ([PlaylistProfile.userAgentPreset]), so it syncs and transfers with it.
class PlaylistUserAgentChoice extends StatefulWidget {
  const PlaylistUserAgentChoice({super.key, required this.profile});

  final PlaylistProfile profile;

  @override
  State<PlaylistUserAgentChoice> createState() =>
      _PlaylistUserAgentChoiceState();
}

class _PlaylistUserAgentChoiceState extends State<PlaylistUserAgentChoice> {
  /// The menu's value for Default.
  static const _default = '';

  /// Bumped when Custom is picked and then cancelled: the menu shows the
  /// saved choice again.
  int _rev = 0;

  PlaylistProfile get _profile => widget.profile;

  /// The menu's value for the saved choice; a preset name this build
  /// doesn't know (a newer build's) shows as Default, which it acts as.
  String get _value {
    final preset = _profile.userAgentPreset;
    if (preset == null) return _default;
    if (preset == PlaylistUserAgent.custom) {
      return PlaylistUserAgent.of(_profile) == null ? _default : preset;
    }
    return UserAgentPreset.values.asNameMap().containsKey(preset)
        ? preset
        : _default;
  }

  Future<void> _save(PlaylistProfile updated) async {
    await context.read<PlaylistManager>().updatePlaylist(updated);
    debugPrint('PlaylistUserAgent: a playlist uses '
        '${updated.userAgentPreset ?? 'the default'}');
  }

  Future<void> _picked(String? value) async {
    if (value == null || value == _value) return;
    if (value == _default) {
      await _save(_profile.copyWith(clearUserAgent: true));
    } else if (value == PlaylistUserAgent.custom) {
      await _editCustom();
    } else {
      await _save(_profile.copyWith(userAgentPreset: value));
    }
  }

  /// The typed User-Agent: saved when Save is pressed with text in it.
  Future<void> _editCustom() async {
    final entered = await showDialog<String>(
      context: context,
      builder: (context) =>
          _UserAgentDialog(initial: _profile.userAgentCustom ?? ''),
    );
    final text = PlaylistUserAgent.clean(entered);
    if (text != null) {
      await _save(_profile.copyWith(
          userAgentPreset: PlaylistUserAgent.custom, userAgentCustom: text));
    } else if (mounted) {
      // Cancelled or nothing typed: the saved choice stays.
      setState(() => _rev++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    final agent = PlaylistUserAgent.of(_profile);
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('${_profile.id}:ua:$value:${agent ?? ''}:$_rev'),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: tr('User agent for this provider'),
            border: const OutlineInputBorder(),
          ),
          items: [
            DropdownMenuItem(value: _default, child: Text(tr('Default'))),
            for (final p in UserAgentPreset.values)
              DropdownMenuItem(value: p.name, child: Text(p.label)),
            DropdownMenuItem(
                value: PlaylistUserAgent.custom, child: Text(tr('Custom'))),
          ],
          onChanged: _picked,
        ),
        if (agent != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('Sends: {agent}', {'agent': agent}), style: small),
          ),
        if (value == PlaylistUserAgent.custom)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton.icon(
              onPressed: _editCustom,
              icon: const Icon(Icons.edit_outlined),
              label: Text(tr('Edit…')),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            tr("What this playlist's list, guide and channels tell the provider they are. Some providers only play, or only play without ads, in apps they know. A channel's own user agent from the playlist still wins. Applies from the next channel."),
            style: small,
          ),
        ),
      ],
    );
  }
}

/// Custom User-Agent: one gated field, Cancel / Save. Pops with the text on
/// Save. Owns its controller and nodes (the closing animation still builds
/// the field after the result is back).
class _UserAgentDialog extends StatefulWidget {
  const _UserAgentDialog({required this.initial});

  final String initial;

  @override
  State<_UserAgentDialog> createState() => _UserAgentDialogState();
}

class _UserAgentDialogState extends State<_UserAgentDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  final _field = FocusNode(debugLabel: 'User agent field');
  final _save = FocusNode(debugLabel: 'User agent save');

  @override
  void dispose() {
    _controller.dispose();
    _field.dispose();
    _save.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('User agent')),
        content: TvTextFieldGate(
          focusNode: _field,
          builder: (context, readOnly) => TextField(
            controller: _controller,
            focusNode: _field,
            readOnly: readOnly,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              LengthLimitingTextInputFormatter(PlaylistUserAgent.maxLength),
            ],
            decoration: InputDecoration(
              labelText: tr('User agent'),
              hintText: UserAgentPreset.tivimate.agent,
            ),
            // Never pops: Fire OS sends a submit when Back closes its
            // keyboard. Save is one step away.
            onSubmitted: (_) => _save.requestFocus(),
          ),
        ),
        actions: [
          ModeButton(
            label: tr('Cancel'),
            selected: false,
            onTap: () => Navigator.of(context).pop(),
          ),
          ModeButton(
            focusNode: _save,
            label: tr('Save'),
            selected: false,
            onTap: () => Navigator.of(context).pop(_controller.text),
          ),
        ],
      );
}

/// Settings > Playlist Manager > a playlist > WireGuard (owner, 2026-12-04:
/// "Wired guard. Per playlist."): Off or one of this device's tunnels.
class _PlaylistTunnelChoice extends StatefulWidget {
  const _PlaylistTunnelChoice({required this.playlistId});

  final String playlistId;

  @override
  State<_PlaylistTunnelChoice> createState() => _PlaylistTunnelChoiceState();
}

class _PlaylistTunnelChoiceState extends State<_PlaylistTunnelChoice> {
  PlaylistWireGuard get _wg => PlaylistWireGuard.instance;

  @override
  void initState() {
    super.initState();
    _wg.addListener(_changed);
  }

  @override
  void dispose() {
    _wg.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final current = _wg.tunnelFor(widget.playlistId)?.id ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(
              '${widget.playlistId}:wireguard:$current:${_wg.tunnels.length}'),
          initialValue: current,
          decoration: InputDecoration(
            labelText: tr('WireGuard tunnel'),
            border: const OutlineInputBorder(),
          ),
          items: [
            DropdownMenuItem(value: '', child: Text(tr('No tunnel'))),
            for (final t in _wg.tunnels)
              DropdownMenuItem(value: t.id, child: Text(t.name)),
          ],
          onChanged: (value) async {
            if (value == null) return;
            await _wg.assign(widget.playlistId, value.isEmpty ? null : value);
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            tr("This playlist's lists, guides and channels go through the tunnel, on this device only; its DNS is the tunnel's. Applies from the next channel."),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: () => WireGuardScreen.open(context),
          icon: const Icon(Icons.vpn_lock_outlined),
          label: Text(tr('WireGuard tunnels…')),
        ),
      ],
    );
  }
}

/// Ink paints above the panel fill instead of beneath its decoration.
class _PlaylistPanel extends StatelessWidget {
  const _PlaylistPanel(
      {required this.children, this.padding = const EdgeInsets.all(16)});
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) =>
      SettingsPanel(padding: padding, children: [
        Material(
            type: MaterialType.transparency,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children))
      ]);
}

/// Keep the detail quadrants readable after reserving space for the playlist rail.
class _PlaylistSections extends StatelessWidget {
  const _PlaylistSections(
      {required this.children,
      required this.focusEnabled,
      required this.focusContent});
  final VoidCallback focusEnabled;
  final VoidCallback focusContent;
  final List<Expanded> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        // Group each column; horizontal movement has
        // concrete targets rather than skipping the tall enabled tile.
        final sections = [
          for (var i = 0; i < children.length; i++)
            FocusTraversalGroup(
              child: CallbackShortcuts(
                bindings: {
                  if (i == 0)
                    const SingleActivator(LogicalKeyboardKey.arrowRight):
                        focusContent
                  else
                    const SingleActivator(LogicalKeyboardKey.arrowLeft):
                        focusEnabled,
                },
                child: children[i].child,
              ),
            ),
        ];
        return c.maxWidth >= 640
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: sections[0]),
                const SizedBox(width: 16),
                Expanded(child: sections[1]),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                sections[0],
                const SizedBox(height: 20),
                sections[1],
              ]);
      });
}

/// One configured backup server, with its own remove action. Marks the
/// one this playlist actually connected through last, so a list of
/// near-identical hostnames still tells you which is currently carrying
/// the account.
class _BackupServerRow extends StatelessWidget {
  const _BackupServerRow({
    required this.server,
    required this.isLastWorking,
    required this.onRemove,
  });

  final String server;
  final bool isLastWorking;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(server,
                      style: const TextStyle(fontFamily: 'monospace')),
                ),
                if (isLastWorking) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_circle,
                      size: 16, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 4),
                  Text(tr('in use'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary)),
                ],
              ],
            ),
          ),
          TvAppBarButton.icon(
            icon: Icons.close,
            tooltip: tr('Remove {server}', {'server': server}),
            onTap: onRemove,
          ),
        ],
      ),
    );
  }
}

/// "In use now: 2 of 5" (owner, 2026-12-02: "show active connections for
/// a server with 5 and if 2 people are active on it at the moment"): the
/// provider's own count (every device on the account), asked once when the
/// page opens ([ConnectionCheck.inUse]); nothing when it doesn't answer.
class _ConnectionsInUseRow extends StatefulWidget {
  const _ConnectionsInUseRow({required this.profileId});
  final String profileId;

  @override
  State<_ConnectionsInUseRow> createState() => _ConnectionsInUseRowState();
}

class _ConnectionsInUseRowState extends State<_ConnectionsInUseRow> {
  late final Future<({int active, int? max})?> _inUse =
      ConnectionCheck.instance.inUse(widget.profileId);

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<({int active, int? max})?>(
        future: _inUse,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return _DetailRow(label: tr('In use now'), value: '…');
          }
          final n = snap.data;
          if (n == null) return const SizedBox.shrink();
          final max = n.max;
          final limited = max != null && max > 0;
          return _DetailRow(
            label: tr('In use now'),
            value: limited
                ? tr('{active} of {max}', {'active': n.active, 'max': max})
                : tr('{active} (no limit)', {'active': n.active}),
            valueColor: limited && n.active >= max ? Colors.orangeAccent : null,
          );
        },
      );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 90,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
              child: Text(value,
                  style:
                      TextStyle(fontFamily: 'monospace', color: valueColor))),
        ],
      ),
    );
  }
}
