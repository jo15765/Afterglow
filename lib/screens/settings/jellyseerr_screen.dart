import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/jellyseerr.dart';
import '../../services/storage_service.dart';
import '../../utils/reveal_on_screen.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_text_field_gate.dart';

/// Settings > Jellyseerr. The address and API key stay on this device
/// (and are copied by Set up another device). Requests go to that
/// Jellyseerr, which already talks to Sonarr, Radarr and SABnzbd.
class JellyseerrScreen extends StatefulWidget {
  const JellyseerrScreen({super.key});

  @override
  State<JellyseerrScreen> createState() => _JellyseerrScreenState();
}

class _JellyseerrScreenState extends State<JellyseerrScreen> {
  late final TextEditingController _url;
  late final TextEditingController _key;
  final _query = TextEditingController();
  final _urlFocus = FocusNode();
  final _keyFocus = FocusNode();
  final _saveFocus = FocusNode();
  final _queryFocus = FocusNode();
  final _searchFocus = FocusNode();
  bool _busy = false;
  String? _message;
  List<JellyseerrHit> _hits = const [];
  final Set<String> _sending = {};

  @override
  void initState() {
    super.initState();
    final storage = context.read<StorageService>();
    _url = TextEditingController(text: storage.getJellyseerrUrl());
    _key = TextEditingController(text: storage.getJellyseerrKey());
    HardwareKeyboard.instance.addHandler(_escapeField);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_escapeField);
    _url.dispose();
    _key.dispose();
    _query.dispose();
    _urlFocus.dispose();
    _keyFocus.dispose();
    _saveFocus.dispose();
    _queryFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _escapeField(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    if (event.logicalKey != LogicalKeyboardKey.arrowDown) return false;
    final focus = FocusManager.instance.primaryFocus;
    final FocusNode? next = switch (focus) {
      _ when focus == _urlFocus => _keyFocus,
      _ when focus == _keyFocus => _saveFocus,
      _ when focus == _queryFocus => _searchFocus,
      _ => null,
    };
    if (next == null) return false;
    next.requestFocus();
    final target = next.context;
    if (target != null) revealOnScreenSoon(target, whileFocused: next);
    return true;
  }

  JellyseerrClient? _client() {
    final url = JellyseerrClient.normalize(_url.text);
    final key = _key.text.trim();
    if (url.isEmpty || key.isEmpty) return null;
    return JellyseerrClient(baseUrl: url, apiKey: key);
  }

  /// Writes the address and key when they changed. Search uses this and
  /// goes straight to the lookup. Save is the only action that also asks
  /// Jellyseerr whether the key is accepted.
  Future<bool> _persist() async {
    final url = JellyseerrClient.normalize(_url.text);
    final key = _key.text.trim();
    if (_url.text != url) _url.text = url;
    final storage = context.read<StorageService>();
    if (url == storage.getJellyseerrUrl() && key == storage.getJellyseerrKey()) {
      return url.isNotEmpty && key.isNotEmpty;
    }
    await storage.setJellyseerr(url, key);
    return url.isNotEmpty && key.isNotEmpty;
  }

  Future<void> _save() async {
    final ready = await _persist();
    if (!mounted) return;
    if (!ready) {
      setState(() => _message = tr('Cleared'));
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _client()!.check();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = tr('Saved. This Jellyseerr accepted the key.');
      });
    } on JellyseerrException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = tr('Could not reach that Jellyseerr');
      });
    }
  }

  Future<void> _search() async {
    final ready = await _persist();
    final client = _client();
    final query = _query.text.trim();
    if (!ready || client == null || query.length < 2 || !mounted) {
      if (mounted && ready && query.length < 2) {
        setState(() => _message = tr('Type at least 2 letters'));
      }
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final hits = await client.search(query);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _hits = hits;
        _message = hits.isEmpty ? tr('Nothing matched') : null;
      });
    } on JellyseerrException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = tr('Could not reach that Jellyseerr');
      });
    }
  }

  Future<void> _request(JellyseerrHit hit) async {
    final client = _client();
    final token = '${hit.mediaType}:${hit.id}';
    if (client == null || _sending.contains(token)) return;
    setState(() => _sending.add(token));
    try {
      await client.request(hit);
      if (!mounted) return;
      setState(() {
        _sending.remove(token);
        _hits = [
          for (final item in _hits)
            item.id == hit.id && item.mediaType == hit.mediaType
                ? item.copyWith(status: 2)
                : item,
        ];
      });
    } on JellyseerrException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending.remove(token);
        _message = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending.remove(token);
        _message = tr('Could not reach that Jellyseerr');
      });
    }
  }

  Widget _field({
    required TextEditingController controller,
    required FocusNode focus,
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
          onSubmitted: (_) => onDone?.call(),
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: tr('Jellyseerr'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        children: [
          Text(tr(
              'Enter the address and API key from your Jellyseerr. Requests are sent there, and Jellyseerr passes them to the Sonarr, Radarr and SABnzbd you already set up. The key is saved on this device and copied when you set up another device.')),
          const SizedBox(height: 16),
          _field(
            controller: _url,
            focus: _urlFocus,
            label: tr('Jellyseerr address'),
            hint: 'http://192.168.1.20:5055',
            keyboard: TextInputType.url,
          ),
          const SizedBox(height: 12),
          _field(
            controller: _key,
            focus: _keyFocus,
            label: tr('API key'),
            obscure: true,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              focusNode: _saveFocus,
              onPressed: _busy ? null : _save,
              child: Text(tr('Save')),
            ),
          ),
          const SizedBox(height: 28),
          _field(
            controller: _query,
            focus: _queryFocus,
            label: tr('Search movies and shows'),
            onDone: _search,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              focusNode: _searchFocus,
              onPressed: _busy ? null : _search,
              child: Text(_busy ? tr('Working…') : tr('Search')),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 16),
            Text(_message!),
          ],
          for (final hit in _hits) _row(hit),
        ],
      ),
    );
  }

  Widget _row(JellyseerrHit hit) {
    final sending = _sending.contains('${hit.mediaType}:${hit.id}');
    final label = hit.available
        ? tr('On the server')
        : hit.requested
            ? tr('Requested')
            : tr('Request');
    final poster = hit.posterUrl;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          if (poster != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Image.network(
                poster,
                width: 48,
                height: 72,
                cacheWidth: 96,
                cacheHeight: 144,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) =>
                    const SizedBox(width: 48, height: 72),
              ),
            ),
          Expanded(
            child: Text(
              [
                hit.title,
                if (hit.year != null) hit.year,
                hit.mediaType == 'tv' ? tr('Show') : tr('Movie'),
              ].join(' · '),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: hit.available || hit.requested || sending
                ? null
                : () => _request(hit),
            child: Text(sending ? tr('Working…') : label),
          ),
        ],
      ),
    );
  }
}
