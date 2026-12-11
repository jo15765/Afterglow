import 'glass_menu.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'mode_button.dart';
import 'tv_dialog_option.dart';
import 'tv_text_field_gate.dart';

class MoveToGroupChoice {
  const MoveToGroupChoice(this.title);
  final String? title;
}

Future<MoveToGroupChoice?> showMoveToGroupDialog(
  BuildContext context, {
  required String channelName,
  required List<String> userGroups,
  required String currentGroup,
  required String providerGroup,
  String? title,
}) async {
  final moved = currentGroup != providerGroup;
  final choice = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      title: Text(title ?? tr('Move {name} to', {'name': channelName}),
          maxLines: 2, overflow: TextOverflow.ellipsis),
      children: [
        for (final g in userGroups)
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop('g:$g'),
            child: Row(children: [
              Expanded(child: Text(g)),
              if (g == currentGroup)
                Icon(Icons.check,
                    size: 18, color: Theme.of(context).colorScheme.primary),
            ]),
          ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop('new'),
          child: Row(children: [
            const Icon(Icons.add, size: 18),
            const SizedBox(width: 8),
            Text(tr('New group…')),
          ]),
        ),
        if (moved)
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('back'),
            child: Text(tr('Back to {group}', {'group': providerGroup})),
          ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (choice == 'back') return const MoveToGroupChoice(null);
  if (choice.startsWith('g:')) return MoveToGroupChoice(choice.substring(2));
  final name = await askGroupName(context);
  return name == null ? null : MoveToGroupChoice(name);
}

Future<String?> askGroupName(BuildContext context) async {
  final controller = TextEditingController();
  final entered = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      title: Text(tr('New group')),
      content: FocusNodeOwner(
        builder: (context, node) => TvTextFieldGate(
          focusNode: node,
          builder: (context, readOnly) => TextField(
            controller: controller,
            focusNode: node,
            readOnly: readOnly,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr('Group name')),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
      ),

      actions: [
        ModeButton(
          label: tr('Cancel'),
          selected: false,
          onTap: () => Navigator.of(context).pop(),
        ),
        ModeButton(
          label: tr('Create'),
          selected: false,
          onTap: () => Navigator.of(context).pop(controller.text),
        ),
      ],
    ),
  );
  _disposeAfterClose(controller);
  final name = entered?.trim();
  return name == null || name.isEmpty ? null : name;
}

Future<String?> askChannelName(BuildContext context, String current) =>
    _askNewName(context, current,
        title: tr('Rename channel'), label: tr('Channel name'));

Future<String?> askGroupRename(BuildContext context, String current) =>
    _askNewName(context, current,
        title: tr('Rename group'), label: tr('Group name'));

Future<String?> _askNewName(BuildContext context, String current,
    {required String title, required String label}) async {
  final controller = TextEditingController(text: current);
  final entered = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      title: Text(title),
      content: FocusNodeOwner(
        builder: (context, node) => TvTextFieldGate(
          focusNode: node,
          builder: (context, readOnly) => TextField(
            controller: controller,
            focusNode: node,
            readOnly: readOnly,
            autofocus: true,
            decoration: InputDecoration(labelText: label),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
      ),
      actions: [
        ModeButton(
          label: tr('Cancel'),
          selected: false,
          onTap: () => Navigator.of(context).pop(),
        ),
        ModeButton(
          label: tr('Save'),
          selected: false,
          onTap: () => Navigator.of(context).pop(controller.text),
        ),
      ],
    ),
  );
  _disposeAfterClose(controller);
  return entered?.trim();
}

void _disposeAfterClose(TextEditingController controller) =>
    Future.delayed(const Duration(seconds: 1), controller.dispose);

Future<String?> askPresetName(BuildContext context, String current) =>
    _askNewName(context, current,
        title: tr('Rename preset'), label: tr('Preset name'));
