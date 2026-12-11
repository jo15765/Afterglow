import 'package:flutter/material.dart';

import '../../services/phone_pairing_service.dart';
import '../../widgets/phone_pair_panel.dart';
import '../../widgets/settings_scaffold.dart';

class PhoneLinkScreen extends StatefulWidget {
  const PhoneLinkScreen(
      {super.key, required this.title, this.kind = PairingKind.link})
      : assert(kind == PairingKind.link ||
            kind == PairingKind.apiKey ||
            kind == PairingKind.poster ||
            kind == PairingKind.badges ||
            kind == PairingKind.styles ||
            kind == PairingKind.wireguard);

  final String title;
  final PairingKind kind;

  static Future<String?> open(BuildContext context,
          {required String title, PairingKind kind = PairingKind.link}) =>

      openSettingsPage<String>(
          context, (_) => PhoneLinkScreen(title: title, kind: kind),
          floating: true);

  @override
  State<PhoneLinkScreen> createState() => _PhoneLinkScreenState();
}

class _PhoneLinkScreenState extends State<PhoneLinkScreen> {
  final _toggleFocus = FocusNode();

  @override
  void initState() {
    super.initState();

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
      title: widget.title,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: PhonePairPanel(
          kind: widget.kind,
          toggleFocusNode: _toggleFocus,
          onResult: (r) {
            if (mounted) Navigator.of(context).pop(r.link);
          },
        ),
      ),
    );
  }
}
