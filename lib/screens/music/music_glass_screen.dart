// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/music/music_look.dart';
import '../../services/music/music_player.dart';
import '../../widgets/phone_pill_bar.dart';
import 'music_settings_parts.dart';

/// V-Musik settings > Look (owner, 2026-12-05, after a music app's Glass
/// page): the glass of the phone's mini player and tab bar with a live
/// preview, the merged bars, and Now playing's background.
class MusicLookScreen extends StatelessWidget {
  const MusicLookScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    final phone = !tv && MediaQuery.sizeOf(context).width < 600;
    final look = MusicLook.instance;
    final player = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([look, player]),
      builder: (context, _) => MusicSettingsPage(
        title: tr('Look'),
        children: [
          if (phone) ...[
            MusicGlassPreview(glass: look.glass),
            const SizedBox(height: 14),
            MusicSettingsCard(
              id: 'look-glass',
              icon: Icons.blur_on,
              title: tr('Glass'),
              subtitle: tr('The mini player and the tab bar'),
              initiallyOpen: true,
              children: [
                MusicSettingSwitch(
                  title: tr('Frost'),
                  subtitle: tr(
                      'See-through: the page shows through, blurred. Off: solid glass, lighter on the phone.'),
                  value: look.frost,
                  onChanged: look.setFrost,
                ),
                MusicSettingSlider(
                  title: tr('Frost amount'),
                  label: '${look.blur.round()}',
                  value: look.blur,
                  min: MusicLook.minBlur,
                  max: MusicLook.maxBlur,
                  divisions: (MusicLook.maxBlur - MusicLook.minBlur).round(),
                  onChanged: look.frost ? look.setBlur : null,
                ),
                MusicSettingSlider(
                  title: tr('Colour'),
                  label: '${(look.colour * 100).round()} %',
                  value: look.colour,
                  min: MusicLook.minColour,
                  max: 1,
                  divisions: 16,
                  onChanged: look.setColour,
                ),
                MusicSettingColours(
                  title: tr('Tint'),
                  colours: MusicLook.tints,
                  value: look.tint,
                  onChanged: look.setTint,
                ),
                MusicSettingSwitch(
                  title: tr('Light along the edge'),
                  subtitle: tr('A bright rim and a sheen on the glass.'),
                  value: look.edgeLight,
                  onChanged: look.setEdgeLight,
                ),
                if (!look.isDefault)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                      child: TextButton.icon(
                        onPressed: look.reset,
                        icon: const Icon(Icons.restart_alt),
                        label: Text(tr('Back to the first look')),
                      ),
                    ),
                  ),
              ],
            ),
            MusicSettingsCard(
              id: 'look-bars',
              icon: Icons.view_agenda_outlined,
              title: tr('Bars'),
              subtitle: tr('The mini player and the tabs while scrolling'),
              children: [
                MusicSettingSwitch(
                  title: tr('Merge the bars when scrolling'),
                  subtitle: tr(
                      'Like Square: scrolled down, the player and the tabs become one bar. Its Home button brings the tabs back; the top of the page shows both again.'),
                  value: player.mergeBars,
                  onChanged: player.setMergeBars,
                ),
              ],
            ),
          ],
          MusicSettingsCard(
            id: 'look-nowplaying',
            icon: Icons.album_outlined,
            title: tr('Now playing'),
            subtitle: tr('The background behind the song'),
            initiallyOpen: !phone,
            autofocus: tv,
            children: [
              MusicSettingChoice<MusicBackdrop>(
                title: tr('Background'),
                options: [
                  (MusicBackdrop.cover, tr("The cover's colours")),
                  (MusicBackdrop.bright, tr('Lighter')),
                  (MusicBackdrop.black, tr('Black')),
                ],
                value: look.backdrop,
                onChanged: look.setBackdrop,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The glass as it looks with these settings: the mini player over the tab
/// bar, on a bright, busy picture (where frost and colour show most).
class MusicGlassPreview extends StatelessWidget {
  const MusicGlassPreview({super.key, required this.glass});

  final PillGlass glass;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: SizedBox(
        height: 200,
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xFF6B4E3D),
                  Color(0xFFE07A50),
                  Color(0xFF8FB3A0),
                  Color(0xFF45B5AA),
                  Color(0xFF1E3A40),
                ],
              ),
            ),
          ),
          // Lines of "page" under the bars, so the blur has something to
          // show.
          for (var i = 0; i < 6; i++)
            Positioned(
              top: 22.0 + i * 30,
              left: i.isEven ? 0 : 40,
              right: i.isEven ? 40 : 0,
              height: 9,
              child: ColoredBox(
                  color: (i.isEven ? Colors.white : Colors.black)
                      .withValues(alpha: 0.55)),
            ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 82,
            height: 62,
            child: PhonePillShell(
              glass: glass,
              child: Row(children: [
                const SizedBox(width: 10),
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(21),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _bar(width: 150, alpha: 0.7),
                      const SizedBox(height: 8),
                      _bar(width: 90, alpha: 0.45),
                    ],
                  ),
                ),
                const Icon(Icons.play_arrow_rounded,
                    color: Colors.white, size: 30),
                const SizedBox(width: 12),
              ]),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            height: 64,
            child: PhonePillShell(
              glass: glass,
              child: Row(children: [
                for (final (icon, label) in [
                  (Icons.home_rounded, tr('Home')),
                  (Icons.grid_view_rounded, tr('New')),
                  (Icons.sensors, tr('Radio')),
                  (Icons.music_note, tr('Library')),
                  (Icons.search, tr('Search')),
                ])
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, color: Colors.white, size: 22),
                        const SizedBox(height: 3),
                        Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 11)),
                      ],
                    ),
                  ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  static Widget _bar({required double width, required double alpha}) =>
      Container(
        width: width,
        height: 8,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: alpha),
          borderRadius: BorderRadius.circular(4),
        ),
      );
}
