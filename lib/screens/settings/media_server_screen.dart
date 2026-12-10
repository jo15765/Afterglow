import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/archive_service.dart';
import '../../services/media_server_api.dart';
import '../../services/phone_pairing_service.dart';
import '../../widgets/phone_pair_panel.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../../widgets/tv_menu_tile.dart';
import 'plex_connect_screen.dart';
import 'silo_connect_screen.dart';

/// Media Hub > Connect a media server: Plex and Silo open their own
/// sign-in screens; Jellyfin / Emby here: server address, user name and
/// password. The server kind (and Emby's `/emby` path) is detected, so
/// there is nothing to pick. On success the server's movie and TV
/// libraries become Media Hub rows (see `MediaServerApi`); the server is
/// then listed with the other sources (hold OK there to remove it).
class MediaServerScreen extends StatefulWidget {
  const MediaServerScreen({super.key});

  @override
  State<MediaServerScreen> createState() => _MediaServerScreenState();
}

class _MediaServerScreenState extends State<MediaServerScreen> {
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _addressFocus = FocusNode();
  final _userFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _connectFocus = FocusNode();
  final _phoneFocus = FocusNode();
  final _bottomKey = GlobalKey();
  bool _connecting = false;

  /// Up/Down order of the form (fields keep the arrow keys, so they're
  /// moved by hand — same fix as ArchiveSourcesScreen._escapeLinkField).
  late final _order = [
    _addressFocus,
    _userFocus,
    _passwordFocus,
    _connectFocus
  ];

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_escapeField);
    _connectFocus.addListener(_revealButtons);
    _phoneFocus.addListener(_revealButtons);
    // TV: start on the first field (keyboard only on OK, TvTextFieldGate).
    if (context.read<AppPreferences>().isTelevision) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addressFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_escapeField);
    for (final c in [_address, _user, _password]) {
      c.dispose();
    }
    for (final f in _order) {
      f.dispose();
    }
    _phoneFocus.dispose();
    super.dispose();
  }

  /// Buttons don't scroll themselves into view like fields do: on an Apple
  /// TV (540 points tall) Connect / From phone stayed on the bottom edge
  /// and Down never showed them (owner's photo, build 1050). The buttons
  /// and the note under them come into view together.
  void _revealButtons() {
    if (!_connectFocus.hasFocus && !_phoneFocus.hasFocus) return;
    final ctx = _bottomKey.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx,
        alignment: 1, duration: const Duration(milliseconds: 150));
  }

  bool _escapeField(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final i = _order.indexWhere((f) => f.hasFocus);
    if (i < 0 || i == _order.length - 1) return false;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _order[i + 1].requestFocus();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && i > 0) {
      _order[i - 1].requestFocus();
      return true;
    }
    return false;
  }

  Future<void> _connect() async {
    if (_connecting) return;
    final address = _address.text.trim();
    final user = _user.text.trim();
    if (address.isEmpty || user.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Enter the server address and your user name.'))));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final service = context.read<ArchiveService>();
    setState(() => _connecting = true);
    String? error;
    String? name;
    try {
      name = (await service.addMediaServer(address, user, _password.text)).name;
    } on MediaServerLoginException {
      error = tr('Wrong user name or password.');
    } on MediaServerNoLibraryException {
      error = tr('This account has no movie or TV library.');
    } catch (_) {
      error = tr("Couldn't find a Jellyfin or Emby server at that address.");
    }
    if (!mounted) return;
    setState(() => _connecting = false);
    if (error != null) {
      messenger.showSnackBar(
          SnackBar(content: Text(error), backgroundColor: Colors.red.shade900));
      return;
    }
    messenger.showSnackBar(
        SnackBar(content: Text(tr('{name} added.', {'name': name}))));
    navigator.pop();
  }

  /// "From phone": the Add Playlist QR flow, server kind — the phone signs
  /// in, the details land in the fields here to check, Connect is focused.
  Future<void> _fromPhone() async {
    final r = await Navigator.of(context).push<PairingResult>(
        MaterialPageRoute(builder: (_) => const _PhoneServerScreen()));
    if (r == null || !mounted) return;
    _address.text = r.server;
    _user.text = r.username;
    _password.text = r.password;
    _connectFocus.requestFocus();
  }

  Widget _field({
    required TextEditingController controller,
    required FocusNode focus,
    required FocusNode next,
    required String label,
    String? hint,
    bool obscure = false,
    TextInputType? keyboard,
    VoidCallback? onDone,
  }) =>
      TvTextFieldGate(
        focusNode: focus,
        builder: (context, readOnly) => TextField(
          controller: controller,
          focusNode: focus,
          readOnly: readOnly,
          obscureText: obscure,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: keyboard,
          textInputAction:
              onDone == null ? TextInputAction.next : TextInputAction.done,
          // The keyboard's Next/Done only moves focus (Fire OS sends it for
          // Back too): the next field's keyboard opens on OK, never by
          // itself (NOTES.md §10).
          onSubmitted: (_) {
            next.requestFocus();
            onDone?.call();
          },
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  Widget _userField() => _field(
        controller: _user,
        focus: _userFocus,
        next: _passwordFocus,
        label: tr('User name'),
      );

  Widget _passwordField() => _field(
        controller: _password,
        focus: _passwordFocus,
        next: _connectFocus,
        label: tr('Password'),
        obscure: true,
        onDone: _connect,
      );

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: tr('Connect a media server'),
      body: ListView(
        // Sized to its rows: a floating panel hugs them.
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          TvMenuTile(
            icon: Icons.dns_outlined,
            title: tr('Connect Plex'),
            subtitle: tr('Sign in on your phone and choose a Plex server'),
            onTap: () async {
              final added = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const PlexConnectScreen()));
              if (added == true && context.mounted) Navigator.of(context).pop();
            },
          ),
          TvMenuTile(
            icon: Icons.dns_outlined,
            title: tr('Connect Silo'),
            subtitle:
                tr('Sign in with a code on this screen, then pick a profile'),
            onTap: () async {
              final added = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const SiloConnectScreen()));
              if (added == true && context.mounted) Navigator.of(context).pop();
            },
          ),
          const SizedBox(height: 16),
          Text(tr('Connect Jellyfin / Emby')),
          const SizedBox(height: 12),
          Text(tr(
              'Sign in to your own Jellyfin or Emby server: its movie and TV libraries show up in the Media Hub. Files play as they are stored on the server (no transcoding).')),
          const SizedBox(height: 16),
          _field(
            controller: _address,
            focus: _addressFocus,
            next: _userFocus,
            label: tr('Server address'),
            hint: 'http://192.168.1.10:8096',
            keyboard: TextInputType.url,
          ),
          const SizedBox(height: 12),
          // A wide screen (TV, computer) puts both on one line: the page is
          // a row shorter and fits an Apple TV with less scrolling.
          if (MediaQuery.sizeOf(context).width >= 700)
            Row(children: [
              Expanded(child: _userField()),
              const SizedBox(width: 12),
              Expanded(child: _passwordField()),
            ])
          else ...[
            _userField(),
            const SizedBox(height: 12),
            _passwordField(),
          ],
          const SizedBox(height: 16),
          Column(
              key: _bottomKey,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(spacing: 12, runSpacing: 12, children: [
                  OutlinedButton.icon(
                    focusNode: _connectFocus,
                    onPressed: _connecting ? null : _connect,
                    icon: _connecting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.dns_outlined),
                    label: Text(tr('Connect')),
                  ),
                  OutlinedButton.icon(
                    focusNode: _phoneFocus,
                    onPressed: _connecting ? null : _fromPhone,
                    icon: const Icon(Icons.qr_code_2),
                    label: Text(tr('From phone')),
                  ),
                ]),
                const SizedBox(height: 16),
                Text(
                  tr('Your password is only sent to your server. Afterglow TV keeps the sign-in token the server gives back, not the password.'),
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ]),
        ],
      ),
    );
  }
}

/// The QR page behind "From phone"; pops with what the phone sent.
class _PhoneServerScreen extends StatefulWidget {
  const _PhoneServerScreen();

  @override
  State<_PhoneServerScreen> createState() => _PhoneServerScreenState();
}

class _PhoneServerScreenState extends State<_PhoneServerScreen> {
  final _toggleFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    // The panel's only focusable control; without it the remote has
    // nothing focused (NOTES.md §10).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toggleFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _toggleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: tr('Connect Jellyfin / Emby'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: PhonePairPanel(
          kind: PairingKind.mediaServer,
          toggleFocusNode: _toggleFocus,
          onResult: (r) {
            if (mounted) Navigator.of(context).pop(r);
          },
        ),
      ),
    );
  }
}
