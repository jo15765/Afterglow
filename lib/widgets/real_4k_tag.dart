import 'package:flutter/material.dart';

import '../services/real_4k_channels.dart';
import 'gold_tag.dart';

class Real4kTag extends StatelessWidget {
  const Real4kTag({super.key, required this.channelId, this.compact = false});

  final String channelId;

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Set<String>>(
      valueListenable: Real4kChannels.ids,
      builder: (context, ids, _) {
        if (!ids.contains(channelId)) return const SizedBox.shrink();
        return GoldTag(
          label: '4K',
          compact: compact,
          margin: compact ? null : const EdgeInsets.symmetric(horizontal: 4),
        );
      },
    );
  }
}
