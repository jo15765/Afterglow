import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../l10n/l10n.dart';
import '../services/phone_pairing_service.dart' show deviceOnVpn;
import '../services/playlist_file_import.dart';
import '../services/playlist_upload_server.dart';
import 'live_resume_hint.dart';

/// Add Playlist > File on a TV box or Apple TV: a QR code that opens a page
/// on the phone, which sends the playlist file to this TV over the same
/// Wi-Fi ([PlaylistUploadServer]). Owns one server while it's on screen;
/// the same look as `PhonePairPanel`. Nothing in it takes focus until the
/// code expires (New code), so the remote passes over it.
class PlaylistUploadPanel extends StatefulWidget {
  const PlaylistUploadPanel({super.key, required this.onFile, this.files});

  /// A file the phone sent, copied and checked.
  final ValueChanged<PickedPlaylistFile> onFile;

  /// Where the copies go (tests); null = the app's own folder.
  final PlaylistFileImport? files;

  @override
  State<PlaylistUploadPanel> createState() => _PlaylistUploadPanelState();
}

class _PlaylistUploadPanelState extends State<PlaylistUploadPanel>
    with AutomaticKeepAliveClientMixin {
  PlaylistUploadServer? _server;

  /// In a scrolling list (Add Playlist's form): scrolled out of sight it
  /// stays, or its server would stop in the middle of a file.
  @override
  bool get wantKeepAlive => true;
  StreamSubscription<PickedPlaylistFile>? _sub;
  bool _starting = true;
  bool _failed = false;
  String? _received;

  /// A VPN on this TV usually also catches the replies to a phone on the
  /// home Wi-Fi, and a file has no relay to go through instead.
  bool _vpn = false;

  /// The "Hold > to resume" pill sat on top of the steps.
  late final VoidCallback _showResumeHint;

  @override
  void initState() {
    super.initState();
    _showResumeHint = LiveResumeHint.hideWhileMounted();
    unawaited(_start());
  }

  Future<void> _start() async {
    await _sub?.cancel();
    final old = _server;
    if (old != null) await old.stop();
    final server = PlaylistUploadServer(files: widget.files);
    _server = server;
    if (!mounted) return;
    setState(() {
      _starting = true;
      _failed = false;
    });
    _sub = server.files.listen((file) {
      if (!mounted) return;
      setState(() => _received = file.name);
      widget.onFile(file);
    });
    try {
      await server.start();
    } catch (e) {
      debugPrint('PlaylistUpload: could not open the local server: $e');
      if (mounted && identical(_server, server)) setState(() => _failed = true);
    }
    final vpn = await deviceOnVpn();
    if (!mounted || !identical(_server, server)) return;
    setState(() {
      _starting = false;
      _vpn = vpn;
    });
  }

  @override
  void dispose() {
    _showResumeHint();
    unawaited(_sub?.cancel());
    unawaited(_server?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: Colors.white60);
    final server = _server;
    final url = server?.lanUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Send it from your phone'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          tr('Scan this code with your phone on the same Wi-Fi as this TV and pick the playlist file there (Downloads, Google Drive, iCloud…). It comes straight to this TV, not through the internet.'),
          style: muted,
        ),
        const SizedBox(height: 12),
        if (server == null || _starting)
          const SizedBox(
              width: 220,
              height: 220,
              child: Center(child: CircularProgressIndicator()))
        else if (_failed || url == null)
          _problem(
              context,
              tr('No network address found. Connect this TV to your Wi-Fi or network, then try again.'),
              tr('Try again'))
        else
          ValueListenableBuilder<bool>(
            valueListenable: server.expired,
            builder: (context, expired, _) => expired
                ? _problem(context, tr('Code expired'), tr('New code'))
                : _ready(context, server, url, muted),
          ),
      ],
    );
  }

  Widget _problem(BuildContext context, String text, String action) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => unawaited(_start()),
            icon: const Icon(Icons.refresh),
            label: Text(action),
          ),
        ],
      );

  Widget _ready(BuildContext context, PlaylistUploadServer server, String url,
          TextStyle? muted) =>
      LayoutBuilder(
        builder: (context, limits) => Wrap(
          spacing: 20,
          runSpacing: 16,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: QrImageView(
                data: url,
                size: 196,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                backgroundColor: Colors.white,
              ),
            ),
            SizedBox(
              width: limits.maxWidth < 520
                  ? limits.maxWidth
                  : limits.maxWidth - 240,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _UploadStep(
                      n: 1,
                      text: tr(
                          'Connect your phone to the same Wi-Fi as this TV, then scan.')),
                  _UploadStep(
                      n: 2,
                      text: tr('Pick the playlist file and tap Send to TV.')),
                  _UploadStep(
                      n: 3,
                      text:
                          tr('Check the name here, then press Add Playlist.')),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<int?>(
                    valueListenable: server.receiving,
                    builder: (context, bytes, _) => Row(
                      children: [
                        if (bytes != null || _received == null) ...[
                          const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            bytes != null
                                ? tr('Receiving… {size}', {
                                    'size': PlaylistFileImport.sizeLabel(bytes)
                                  })
                                : _received != null
                                    ? tr(
                                        'Received {name}. Send another file to replace it.',
                                        {'name': _received!})
                                    : tr('Waiting for your phone…'),
                            style: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(tr('Or open on the phone:'), style: muted),
                  SelectableText(url,
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 13)),
                  if (_vpn)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                          tr('Page does not open on the phone? A VPN on this TV can block it: turn the VPN off while you send the file.'),
                          style: muted),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
}

class _UploadStep extends StatelessWidget {
  const _UploadStep({required this.n, required this.text});
  final int n;
  final String text;

  @override
  Widget build(BuildContext context) {
    final gold = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: gold),
            child: Text('$n',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimary,
                    fontWeight: FontWeight.w800,
                    fontSize: 12)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
