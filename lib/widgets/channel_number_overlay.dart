import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/channel_numbers.dart';
import '../utils/refined_finish.dart';
import 'popup_surface.dart';

/// The number being typed with the remote's number keys, at the top right
/// of the screen, with the channel it names so far ([ChannelNumberKeys]).
/// App-wide like [TopNoticeOverlay]: never takes focus or touches.
class ChannelNumberOverlay extends StatelessWidget {
  const ChannelNumberOverlay({super.key});

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<ChannelNumberEntry?>(
        valueListenable: ChannelNumberKeys.instance.entry,
        builder: (context, entry, _) {
          if (entry == null) return const SizedBox.shrink();
          return IgnorePointer(
            child: ExcludeFocus(
              child: SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 32, 0),
                    child: _NumberBox(entry: entry),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

class _NumberBox extends StatelessWidget {
  const _NumberBox({required this.entry});

  final ChannelNumberEntry entry;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final clear = transparentPopups(context);
    final name = entry.missing
        ? tr('No channel {n}', {'n': entry.digits})
        : entry.channel?.name;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 120, maxWidth: 360),
      child: Semantics(
        liveRegion: true,
        child: Material(
          key: const ValueKey('channel-number-box'),
          color: clear
              ? Colors.transparent
              : RefinedFinish.surface(context, const Color(0xFA15171C)),
          elevation: clear ? 0 : 12,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: clear
                ? BorderSide.none
                : BorderSide(color: accent.withValues(alpha: 0.55)),
          ),
          child: PopupTextShadow(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    entry.missing ? entry.digits : '${entry.digits}_',
                    style: TextStyle(
                      color: entry.missing ? Colors.white54 : accent,
                      fontSize: 40,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      height: 1.1,
                    ),
                  ),
                  if (name != null)
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 15, height: 1.3),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
