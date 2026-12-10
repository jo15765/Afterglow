// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/connection_check.dart';

/// A playlist's connections in use, as a small coloured count (owner,
/// 2026-12-02: "a green number when there is free connections and a red
/// number when it's maxed out", in the groups column's playlist selector):
/// "2/5" green with room, "5/5" red when full, "3/∞" green with no limit.
/// The provider's own count (every device on the account), asked when the
/// badge shows ([ConnectionCheck.inUse], answers kept 15 s); nothing until it
/// answers, and nothing for an M3U playlist or a provider that doesn't.
class ConnectionBadge extends StatefulWidget {
  const ConnectionBadge(
      {super.key, required this.playlistId, this.small = false});

  final String playlistId;

  /// Smaller, for a list row (Multiview's channel picker).
  final bool small;

  /// The colours, for tests.
  static const free = Color(0xFF4CD964);
  static const full = Color(0xFFFF5A5F);

  @override
  State<ConnectionBadge> createState() => _ConnectionBadgeState();
}

class _ConnectionBadgeState extends State<ConnectionBadge> {
  ({int active, int? max})? _inUse;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  /// A list row that now shows another playlist's channel asks again.
  @override
  void didUpdateWidget(ConnectionBadge old) {
    super.didUpdateWidget(old);
    if (old.playlistId != widget.playlistId) {
      _inUse = null;
      _ask();
    }
  }

  void _ask() {
    final id = widget.playlistId;
    ConnectionCheck.instance.inUse(id).then((n) {
      if (mounted && n != null && id == widget.playlistId) {
        setState(() => _inUse = n);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = _inUse;
    if (n == null) return const SizedBox.shrink();
    final max = n.max;
    final limited = max != null && max > 0;
    final isFull = limited && n.active >= max;
    final colour = isFull ? ConnectionBadge.full : ConnectionBadge.free;
    final small = widget.small;
    return Semantics(
      label: limited
          ? tr('{active} of {max} connections in use',
              {'active': n.active, 'max': max})
          : tr('{active} connections in use (no limit)', {'active': n.active}),
      child: ExcludeSemantics(
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: small ? 5 : 7, vertical: small ? 1 : 2),
          decoration: BoxDecoration(
            color: colour.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(small ? 8 : 10),
            border: Border.all(color: colour.withValues(alpha: 0.7)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lan_outlined, size: small ? 10 : 12, color: colour),
            SizedBox(width: small ? 3 : 4),
            Text(limited ? '${n.active}/$max' : '${n.active}/∞',
                style: TextStyle(
                    color: colour,
                    fontSize: small ? 10.5 : 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ),
      ),
    );
  }
}

/// A channel row's playlist (its name when [name] is given: 2+ playlists)
/// with its small [ConnectionBadge] beside it (owner, 2026-12-02: "a cue in
/// multiview ... when adding a channel ... beside the playlist name ... the
/// same kind of 1/4 cue in small").
class ConnectionSourceTag extends StatelessWidget {
  const ConnectionSourceTag({super.key, required this.playlistId, this.name});

  final String playlistId;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final name = this.name;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (name != null && name.isNotEmpty) ...[
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 120),
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ),
        const SizedBox(width: 5),
      ],
      ConnectionBadge(playlistId: playlistId, small: true),
    ]);
  }
}
