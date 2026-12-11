import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/app_preferences.dart';
import '../services/app_update_service.dart';
import '../utils/constants.dart';
import 'mode_button.dart';
import 'release_notes_view.dart';

enum UpdatePromptChoice { update, later, skip }

class UpdatePromptDialog extends StatefulWidget {
  const UpdatePromptDialog({super.key, required this.update});

  final UpdateInfo update;

  static Future<UpdatePromptChoice?> show(
          BuildContext context, UpdateInfo update) =>
      showDialog<UpdatePromptChoice>(
        context: context,
        builder: (_) => UpdatePromptDialog(update: update),
      );

  @override
  State<UpdatePromptDialog> createState() => _UpdatePromptDialogState();
}

class _UpdatePromptDialogState extends State<UpdatePromptDialog> {
  final FocusNode _updateFocus = FocusNode(debugLabel: 'update-prompt');
  final FocusNode _notesFocus = FocusNode(debugLabel: 'update-notes');
  String _currentVersion = '';
  bool _notesOverflow = false;
  bool _notesFocused = false;

  @override
  void initState() {
    super.initState();
    _notesFocus.addListener(() {
      if (mounted && _notesFocus.hasFocus != _notesFocused) {
        setState(() => _notesFocused = _notesFocus.hasFocus);
      }
    });
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _currentVersion = info.version);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _updateFocus.dispose();
    _notesFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notes = widget.update.releaseNotes.trim();
    final tv = context.read<AppPreferences?>()?.isTelevision ?? false;
    void close(UpdatePromptChoice c) => Navigator.of(context).pop(c);
    final buttons = [
      ModeButton(
        label: tr('Skip this version'),
        selected: false,
        onTap: () => close(UpdatePromptChoice.skip),
      ),
      ModeButton(
        label: tr('Later'),
        selected: false,
        onTap: () => close(UpdatePromptChoice.later),
      ),
      ModeButton(
        icon: Icons.system_update,
        label: tr('Update'),
        selected: false,
        focusNode: _updateFocus,
        onTap: () => close(UpdatePromptChoice.update),
      ),
    ];
    return AlertDialog(
      title: Text(widget.update.testBuild
          ? tr('Test build {version} is available',
              {'version': widget.update.version})
          : tr('{appName} {version} is available', {
              'appName': AppConstants.appName,
              'version': widget.update.version,
            })),

      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

              Text(
                _currentVersion.isEmpty
                    ? tr('Current version: —')
                    : tr('Current version: {currentVersion}',
                        {'currentVersion': _currentVersion}),
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              if (notes.isNotEmpty) ...[
                Text(tr("What's new:"),
                    style: TextStyle(
                        color: scheme.primary, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Flexible(
                  child: ScrollingNotes(
                    focusNode: _notesFocus,
                    onDownAtEnd: _updateFocus.requestFocus,
                    onOverflowChanged: (over) =>
                        setState(() => _notesOverflow = over),
                    child: ReleaseNotesText(notes),
                  ),
                ),

                if (tv && _notesOverflow)
                  Visibility(
                    visible: !_notesFocused,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(tr('Up: read all the notes'),
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: Colors.white60)),
                    ),
                  ),
              ] else
                Text(tr('A new version is ready to install.')),
            ],
          ),
        ),
      ),

      actions: [
        if (MediaQuery.sizeOf(context).width >= 600)
          Row(children: [
            for (final (i, b) in buttons.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: b),
            ],
          ])
        else
          ...buttons,
      ],
    );
  }
}
