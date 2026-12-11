// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/connection_check.dart';

class ConnectionBadge extends StatefulWidget {
  const ConnectionBadge(
      {super.key, required this.playlistId, this.small = false});

  final String playlistId;

  final bool small;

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
