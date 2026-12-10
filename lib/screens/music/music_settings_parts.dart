// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'music_widgets.dart';

/// V-Musik settings in sections (owner, 2026-12-05, with a music app's
/// settings: "dedicated sections for settings instead of a plain list we
/// have now"): the first page lists [MusicSettingsSection]s, each opening a
/// [MusicSettingsPage] of [MusicSettingsCard]s that open in place.
class MusicSettingsPage extends StatelessWidget {
  const MusicSettingsPage(
      {super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: MusicStyle.background,
        appBar: AppBar(
          backgroundColor: MusicStyle.background,
          foregroundColor: Colors.white,
          title: Text(title),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: children,
            ),
          ),
        ),
      );
}

/// The square icon in front of a section or a card.
class MusicSettingsIcon extends StatelessWidget {
  const MusicSettingsIcon(this.icon, {super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(icon, color: Colors.white70, size: 24),
      );
}

/// The title and the line under it, in a section or card header.
class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17.5,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 2),
          Text(subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: MusicStyle.muted, fontSize: 14)),
        ],
      );
}

/// A section of the first page: icon, title, what's in it, a chevron.
class MusicSettingsSection extends StatelessWidget {
  const MusicSettingsSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.icon = Icons.settings,
    this.leading,
    this.focusNode,
    this.autofocus = false,
  });

  final IconData icon;

  /// In the icon's place (the account's picture).
  final Widget? leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          // Its own Material: the rows' ink and focus show on it.
          color: MusicStyle.card,
          borderRadius: BorderRadius.circular(24),
          child: MusicTile(
            focusNode: focusNode,
            autofocus: autofocus,
            radius: 24,
            padding: const EdgeInsets.all(14),
            onTap: onTap,
            builder: (context, focused) => Row(children: [
              leading ?? MusicSettingsIcon(icon),
              const SizedBox(width: 14),
              Expanded(child: _Heading(title: title, subtitle: subtitle)),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: Colors.white38),
            ]),
          ),
        ),
      );
}

/// A card that opens in place: its header says what's inside, a chevron
/// turns; open, its rows show under the header. Which cards are open is
/// kept while the app runs ([id]).
class MusicSettingsCard extends StatefulWidget {
  const MusicSettingsCard({
    super.key,
    required this.id,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
    this.initiallyOpen = false,
    this.autofocus = false,
  });

  final String id;
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;
  final bool initiallyOpen;
  final bool autofocus;

  static final _open = <String, bool>{};

  /// Tests: every card back to its first state.
  @visibleForTesting
  static void debugReset() => _open.clear();

  @override
  State<MusicSettingsCard> createState() => _MusicSettingsCardState();
}

class _MusicSettingsCardState extends State<MusicSettingsCard> {
  late bool _open = MusicSettingsCard._open[widget.id] ?? widget.initiallyOpen;

  void _toggle() {
    setState(() => _open = !_open);
    MusicSettingsCard._open[widget.id] = _open;
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          // Its own Material: the rows' ink and focus show on it.
          color: MusicStyle.card,
          borderRadius: BorderRadius.circular(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            MusicTile(
              autofocus: widget.autofocus,
              radius: 24,
              padding: const EdgeInsets.all(14),
              onTap: _toggle,
              builder: (context, focused) => Row(children: [
                MusicSettingsIcon(widget.icon),
                const SizedBox(width: 14),
                Expanded(
                    child: _Heading(
                        title: widget.title, subtitle: widget.subtitle)),
                const SizedBox(width: 8),
                Semantics(
                  label: _open ? tr('Close') : tr('Open'),
                  child: AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.keyboard_arrow_down,
                        color: Colors.white60),
                  ),
                ),
              ]),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: _open
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: widget.children,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ]),
        ),
      );
}

/// A switch row inside a card.
class MusicSettingSwitch extends StatelessWidget {
  const MusicSettingSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.focusNode,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => SwitchListTile(
        focusNode: focusNode,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MusicStyle.corner)),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!,
                style:
                    const TextStyle(color: MusicStyle.muted, fontSize: 13.5)),
        value: value,
        onChanged: onChanged,
      );
}

/// A row that opens something (a page, a picker), its value on the right.
class MusicSettingLink extends StatelessWidget {
  const MusicSettingLink({
    super.key,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.value,
    this.icon,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MusicStyle.corner)),
        leading: icon == null ? null : Icon(icon, color: Colors.white70),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!,
                style:
                    const TextStyle(color: MusicStyle.muted, fontSize: 13.5)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (value case final value?)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(color: MusicStyle.muted, fontSize: 14.5)),
            ),
          const Icon(Icons.chevron_right, color: Colors.white38),
        ]),
        onTap: onTap,
      );
}

/// One of a few choices, as chips under the title.
class MusicSettingChoice<T> extends StatelessWidget {
  const MusicSettingChoice({
    super.key,
    required this.title,
    required this.options,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(color: Colors.white, fontSize: 16)),
          if (subtitle case final subtitle?)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(subtitle,
                  style:
                      const TextStyle(color: MusicStyle.muted, fontSize: 13.5)),
            ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (option, label) in options)
              ChoiceChip(
                label: Text(label),
                selected: option == value,
                showCheckmark: false,
                selectedColor: accent.withValues(alpha: 0.28),
                backgroundColor: Colors.white.withValues(alpha: 0.06),
                labelStyle: TextStyle(
                    color: option == value ? Colors.white : Colors.white70),
                side: BorderSide(
                    color: option == value ? accent : Colors.white24),
                onSelected: (_) => onChanged(option),
              ),
          ]),
        ],
      ),
    );
  }
}

/// A slider row: its title, the value on the right, the slider under them
/// (a remote's Left / Right move it while it has the focus).
class MusicSettingSlider extends StatelessWidget {
  const MusicSettingSlider({
    super.key,
    required this.title,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
  });

  final String title;
  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(title,
                    style: TextStyle(
                        color:
                            onChanged == null ? Colors.white38 : Colors.white,
                        fontSize: 16)),
              ),
              Text(label,
                  style:
                      const TextStyle(color: MusicStyle.muted, fontSize: 15)),
            ]),
            Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ],
        ),
      );
}

/// Round colour dots (None first) under a title.
class MusicSettingColours extends StatelessWidget {
  const MusicSettingColours({
    super.key,
    required this.title,
    required this.colours,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final List<Color> colours;
  final Color? value;
  final ValueChanged<Color?> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 10, children: [
              _Dot(
                  colour: null,
                  label: tr('None'),
                  selected: value == null,
                  onTap: () => onChanged(null)),
              for (final c in colours)
                _Dot(
                    colour: c,
                    label: '#${c.toARGB32().toRadixString(16).substring(2)}',
                    selected: value?.toARGB32() == c.toARGB32(),
                    onTap: () => onChanged(c)),
            ]),
          ],
        ),
      );
}

class _Dot extends StatelessWidget {
  const _Dot(
      {required this.colour,
      required this.label,
      required this.selected,
      required this.onTap});

  final Color? colour;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        selected: selected,
        button: true,
        child: MusicTile(
          radius: 22,
          padding: const EdgeInsets.all(3),
          onTap: onTap,
          builder: (context, focused) => Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colour ?? Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                  color: selected ? Colors.white : Colors.white24,
                  width: selected ? 3 : 1.5),
            ),
            child: colour == null
                ? const Icon(Icons.block, size: 20, color: Colors.white54)
                : null,
          ),
        ),
      );
}
