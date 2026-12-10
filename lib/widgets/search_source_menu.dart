// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'glass_menu.dart';
import 'gold_tag.dart';
import 'hold_to_activate.dart';
import 'tv_dialog_option.dart';

/// One row of [showSearchSourceMenu].
class SearchSourceOption {
  const SearchSourceOption(
      {required this.source, required this.title, this.quality});

  /// The playlist's name, or "IPTV" when every copy is from one playlist.
  final String source;

  /// The provider's own full title ("4KDV: You Can See Everything (2026)").
  final String title;

  /// The gold tag on the left ("4K DV", "FHD"), null = none.
  final String? quality;
}

/// Search's "Choose a source" (OK on a result the provider lists several
/// times, `services/search_title_groups.dart`): the frosted hold-menu
/// glass, one row per copy, the first row focused for the remote; tap /
/// click works the same. Returns the picked row's index, null on Back.
Future<int?> showSearchSourceMenu(
  BuildContext context, {
  required String title,
  required List<SearchSourceOption> options,
}) {
  final tagged = options.any((o) => o.quality != null);
  return showGlassMenu<int>(
    context: context,
    builder: (ctx) => SwallowHeldActivate(
      child: GlassMenuDialog(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Text(
              tr('Choose a source · {n} available', {'n': options.length}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
        children: [
          for (var i = 0; i < options.length; i++)
            TvDialogOption(
              key: ValueKey('search-source-$i'),
              autofocus: i == 0,
              onPressed: () => Navigator.pop(ctx, i),
              child: Row(
                children: [
                  // One column for the tags, so the names line up.
                  if (tagged)
                    SizedBox(
                      width: 72,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: options[i].quality == null
                            ? null
                            : GoldTag(label: options[i].quality!),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(options[i].source,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15)),
                        const SizedBox(height: 2),
                        Text(options[i].title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 12.5,
                                fontWeight: FontWeight.normal)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
