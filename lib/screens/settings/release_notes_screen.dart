// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_update_service.dart';
import '../../services/storage_service.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/release_notes_view.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_menu_tile.dart';

/// Settings > Backup & devices > Release notes (Discord suggestion,
/// 2026-12-04: "a change log page within settings would be nice"): the
/// recent releases from GitHub, newest first, the installed one marked; test
/// builds too when Check for Updates' Update channel is Test builds. OK opens
/// a release's notes ([ReleaseNoteScreen]).
class ReleaseNotesScreen extends StatefulWidget {
  const ReleaseNotesScreen({super.key, this.updateService});

  final AppUpdateService? updateService;

  @override
  State<ReleaseNotesScreen> createState() => _ReleaseNotesScreenState();
}

class _ReleaseNotesScreenState extends State<ReleaseNotesScreen> {
  late final _service = widget.updateService ?? AppUpdateService();
  List<ReleaseNote>? _releases;
  String? _error;
  String _installed = '';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _installed = info.version);
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _releases = null;
      _error = null;
    });
    final channel = UpdateChannel.parse(
        context.read<StorageService?>()?.getUpdateChannel());
    try {
      final list = await _service.releaseHistory(channel: channel);
      if (mounted) setState(() => _releases = list);
    } catch (e) {
      debugPrint('ReleaseNotes: $e');
      if (mounted) setState(() => _error = e.toString());
    }
  }

  static String title(ReleaseNote r) => r.testBuild
      ? tr('Test build {version}', {'version': r.version})
      : tr('Version {version}', {'version': r.version});

  String _subtitle(BuildContext context, ReleaseNote r) {
    final date = r.published;
    return [
      if (date != null)
        MaterialLocalizations.of(context).formatMediumDate(date),
      if (_installed.isNotEmpty &&
          AppUpdateService.sameVersion(r.version, _installed))
        tr('Installed'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final releases = _releases;
    final List<Widget> rows;
    if (_error != null) {
      rows = [
        Text(tr('Something went wrong: {p}', {'p': _error!}),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 12),
        ModeButton(
            autofocus: true,
            label: tr('Try Again'),
            selected: false,
            onTap: _load),
      ];
    } else if (releases == null) {
      rows = [
        const Center(
            child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator())),
      ];
    } else if (releases.isEmpty) {
      rows = [Text(tr('No release notes found.'))];
    } else {
      rows = [
        for (final (i, r) in releases.indexed)
          TvMenuTile(
            autofocus: i == 0,
            icon: r.testBuild ? Icons.science_outlined : Icons.new_releases,
            title: title(r),
            subtitle: _subtitle(context, r),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ReleaseNoteScreen(release: r))),
          ),
      ];
    }
    return withTvThemeIfNeeded(
        context,
        (context) => SettingsScaffold(
              title: tr('Release notes'),
              body: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(16),
                children: rows,
              ),
            ));
  }
}

/// One release's notes: the whole page scrolls with Up / Down.
class ReleaseNoteScreen extends StatelessWidget {
  const ReleaseNoteScreen({super.key, required this.release});

  final ReleaseNote release;

  @override
  Widget build(BuildContext context) => withTvThemeIfNeeded(
      context,
      (context) => SettingsScaffold(
            title: _ReleaseNotesScreenState.title(release),
            body: Padding(
              padding: const EdgeInsets.all(10),
              child: ScrollingNotes(
                autofocus: true,
                alwaysFocusable: true,
                child: release.notes.isEmpty
                    ? Text(tr('No release notes found.'))
                    : ReleaseNotesText(release.notes),
              ),
            ),
          ));
}
