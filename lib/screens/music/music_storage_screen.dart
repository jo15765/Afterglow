// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../utils/app_store.dart';
import '../../services/app_preferences.dart';
import '../../services/music/music_library.dart';
import '../../services/music/music_look.dart';
import '../../services/music/music_player.dart';
import '../../widgets/top_notice_overlay.dart';
import 'music_settings_parts.dart';
import 'music_widgets.dart';

/// V-Musik settings > Storage (owner, 2026-12-05, after a music app's
/// "Downloads and storage" page): what V-Musik keeps on this device and
/// clearing it. V-Musik downloads no songs: the covers are its only files;
/// the library, the listening history and the queue are small saved lists.
class MusicStorageScreen extends StatefulWidget {
  const MusicStorageScreen({super.key});

  @override
  State<MusicStorageScreen> createState() => _MusicStorageScreenState();
}

class _MusicStorageScreenState extends State<MusicStorageScreen> {
  int? _covers;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
    MusicLibrary.instance?.addListener(_changed);
  }

  @override
  void dispose() {
    MusicLibrary.instance?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _measure() async {
    final bytes = await MusicCovers.bytes();
    if (mounted) setState(() => _covers = bytes);
  }

  Future<void> _clearCovers() async {
    await MusicCovers.clear();
    TopNotice.show(tr('Covers cleared. They download again when they show.'));
    await _measure();
  }

  Future<void> _clearHistory() async {
    final library = MusicLibrary.instance;
    if (library == null) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MusicStyle.card,
        title: Text(tr('Clear listening history?'),
            style: const TextStyle(color: Colors.white)),
        content: Text(
            tr('Quick picks start over from what you play next. Your liked songs and playlists stay.'),
            style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Clear')),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await library.clearHistory();
    TopNotice.show(tr('Listening history cleared.'));
  }

  static int _bytesOf(String? saved) =>
      saved == null ? 0 : utf8.encode(saved).length;

  @override
  Widget build(BuildContext context) {
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    final storage = MusicPlayer.storageHook;
    final library = MusicLibrary.instance;
    final libraryBytes = _bytesOf(storage?.getMusicLibrary());
    final historyBytes = _bytesOf(storage?.getMusicHistory());
    final queueBytes = _bytesOf(storage?.getMusicQueue());
    final covers = _covers;
    final parts = [
      (
        const Color(0xFFE8C26A),
        tr('Covers'),
        covers,
      ),
      (
        const Color(0xFF8FB3A0),
        tr('Library: {liked} liked songs, {playlists} playlists', {
          'liked': '${library?.liked.length ?? 0}',
          'playlists': '${library?.playlists.length ?? 0}',
        }),
        libraryBytes,
      ),
      (
        const Color(0xFF5C9BD6),
        tr('Listening history: {n} plays',
            {'n': '${library?.plays.length ?? 0}'}),
        historyBytes,
      ),
      (const Color(0xFF9A7BD0), tr('Queue'), queueBytes),
    ];
    final total = parts.fold<int>(0, (sum, p) => sum + (p.$3 ?? 0));
    return MusicSettingsPage(
      title: tr('Storage'),
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: MusicStyle.card,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(covers == null ? '…' : musicBytesText(total),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 34,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 14,
                    child: total <= 0
                        ? const ColoredBox(color: Colors.white12)
                        : Row(children: [
                            for (final (colour, _, bytes) in parts)
                              if ((bytes ?? 0) > 0)
                                Expanded(
                                  // At least a sliver for a small part.
                                  flex:
                                      ((bytes! * 1000) ~/ total).clamp(8, 1000),
                                  child: ColoredBox(color: colour),
                                ),
                          ]),
                  ),
                ),
                const SizedBox(height: 16),
                for (final (colour, label, bytes) in parts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                            color: colour, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(label,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 15.5)),
                      ),
                      Text(bytes == null ? '…' : musicBytesText(bytes),
                          style: const TextStyle(
                              color: MusicStyle.muted, fontSize: 15)),
                    ]),
                  ),
                const SizedBox(height: 6),
                Text(
                    kAppStoreBinary
                        ? tr(
                            'V-Musik downloads no songs: they play from your V-Musik server.')
                        : tr(
                            'V-Musik downloads no songs: they play from YouTube Music.'),
                    style: const TextStyle(
                        color: MusicStyle.muted, fontSize: 13.5)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        MusicSettingsCard(
          id: 'storage-cleanup',
          icon: Icons.cleaning_services_outlined,
          title: tr('Cleaning up'),
          subtitle: tr('Covers and listening history'),
          initiallyOpen: true,
          autofocus: tv,
          children: [
            MusicSettingLink(
              icon: Icons.image_outlined,
              title: tr('Clear covers'),
              subtitle: tr('They download again when they show.'),
              value: covers == null ? null : musicBytesText(covers),
              onTap: () => unawaited(_clearCovers()),
            ),
            MusicSettingLink(
              icon: Icons.history,
              title: tr('Clear listening history'),
              subtitle: tr('Quick picks start over. Your library stays.'),
              onTap: () => unawaited(_clearHistory()),
            ),
          ],
        ),
      ],
    );
  }
}

/// 0 B, 812 KB, 36 MB, 1.2 GB.
String musicBytesText(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 10 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}
