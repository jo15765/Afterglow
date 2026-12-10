import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../services/app_preferences.dart';
import '../services/playlist_editor_server.dart';
import 'mode_button.dart';

/// Group Management > **Use your phone** (and Add Playlist's "Choose on
/// your phone"): a QR code that opens the playlist editor on the phone,
/// straight on this playlist's Groups page ([kind]: Live TV / Movies / TV
/// Shows), where groups are hidden, shown and moved; each Save groups there
/// shows here at once (owner, 2026-11-29: "a QR code when a playlist is
/// being added / inside the group management ... sort with your phone
/// before even saving the playlist"). The server belongs to Group
/// Management and keeps running after this closes, until that page does.
class PhoneGroupsDialog extends StatelessWidget {
  const PhoneGroupsDialog({
    super.key,
    required this.server,
    required this.started,
    required this.playlistId,
    required this.kind,
    this.adding = false,
  });

  final PlaylistEditorServer server;

  /// [PlaylistEditorServer.start], once per Group Management.
  final Future<void> started;
  final String playlistId;

  /// 'tv' / 'vod' / 'series': the Group Management tab it opened from.
  final String kind;

  /// Add Playlist's step: Confirm on the TV still saves the playlist.
  final bool adding;

  @override
  Widget build(BuildContext context) {
    final tv = context.read<AppPreferences?>()?.isTelevision ?? false;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    const big = TextStyle(fontSize: 22, fontWeight: FontWeight.w700);
    return AlertDialog(
      title: Text(tr('Sort the groups on your phone')),
      // Scrolls inside a fixed width: AlertDialog's own scrolling asks the
      // QR code's intrinsic height, which its LayoutBuilder can't give
      // (same as the Trakt connect window).
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: FutureBuilder<void>(
            future: started,
            builder: (context, start) => ListenableBuilder(
              listenable: server,
              builder: (context, _) {
                final qr = server.qrUrlFor(
                    playlistId: playlistId, tab: 'groups', kind: kind);
                final address = server.address;
                if (start.hasError) {
                  return Text(tr('Could not open the editor: {e}',
                      {'e': start.error.toString()}));
                }
                if (qr == null || address == null) {
                  return const SizedBox(
                      height: 120,
                      child: Center(child: CircularProgressIndicator()));
                }
                final code = Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(data: qr, size: narrow ? 160 : 190),
                );
                final steps = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr(
                        'Scan the code with your phone: the playlist editor opens on these groups (Live TV, Movies and TV Shows at the top). Hide, show and move them, then press Save groups there: they change here at once.')),
                    if (adding) ...[
                      const SizedBox(height: 8),
                      Text(tr(
                          'When you are done, press Confirm here to save the playlist and download the groups you kept.')),
                    ],
                    const SizedBox(height: 12),
                    Text(tr('PC: open this address in a browser')),
                    SelectableText(address, style: big),
                    const SizedBox(height: 4),
                    Text(tr('and enter the code')),
                    SelectableText(server.code,
                        style: big.copyWith(letterSpacing: 6)),
                    const SizedBox(height: 8),
                    Text(
                        tr('Same Wi-Fi or network as this device. The phone stays connected until you leave Group Management.'),
                        style: Theme.of(context).textTheme.bodySmall),
                    if (server.lastChange != null) ...[
                      const SizedBox(height: 8),
                      Text(
                          tr('Saved from your phone or PC: {name}',
                              {'name': server.lastChange}),
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.primary)),
                    ],
                    if (!tv) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => launchUrl(Uri.parse(qr),
                            mode: LaunchMode.externalApplication),
                        icon: const Icon(Icons.open_in_new),
                        label: Text(tr('Open in browser')),
                      ),
                    ],
                  ],
                );
                return narrow
                    ? Column(mainAxisSize: MainAxisSize.min, children: [
                        code,
                        const SizedBox(height: 16),
                        steps,
                      ])
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          code,
                          const SizedBox(width: 24),
                          Expanded(child: steps),
                        ],
                      );
              },
            ),
          ),
        ),
      ),
      actions: [
        SizedBox(
          width: 200,
          child: ModeButton(
            autofocus: true,
            label: tr('Close'),
            selected: false,
            onTap: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}
