import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/playlist_profile.dart';
import '../../services/app_preferences.dart';
import '../../services/epg_service.dart';
import '../../services/playlist_manager.dart';
import '../../services/playlist_dns.dart';
import '../../services/playlist_wireguard.dart';
import '../../services/xtream_switch.dart';
import '../../utils/smart_add_parser.dart';
import '../../utils/tv_theme.dart';
import '../../utils/xtream.dart';
import '../../services/phone_pairing_service.dart';
import '../../services/local_playlist_files.dart';
import '../../services/playlist_file_import.dart';
import '../../widgets/phone_pair_panel.dart';
import '../../widgets/playlist_upload_panel.dart';
import '../../widgets/section_label.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../../widgets/tv_menu_tile.dart';
import '../catalog_sync_screen.dart';
import '../../l10n/l10n.dart';
import '../../utils/refined_finish.dart';
import '../../utils/reveal_on_screen.dart';
import '../../widgets/playlist_dns_field.dart';

void _ensureVisible(BuildContext context) {
  Scrollable.ensureVisible(context,
      duration: const Duration(milliseconds: 150), alignment: 0.5);
}

String _groupedCount(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

class AddPlaylistScreen extends StatefulWidget {
  const AddPlaylistScreen(
      {super.key,
      this.editPlaylistId,
      this.prefill,
      this.autoSave = false,
      this.fileImport});

  final String? editPlaylistId;

  final PlaylistProfile? prefill;

  final bool autoSave;

  final PlaylistFileImport? fileImport;

  @override
  State<AddPlaylistScreen> createState() => _AddPlaylistScreenState();
}

class _AddPlaylistScreenState extends State<AddPlaylistScreen> {
  late String
      _mode;
  late TextEditingController _nameController;
  late TextEditingController _m3uController;
  late TextEditingController _epgController;

  String _tunnelId = '';

  PlaylistDnsChoice _dnsChoice = PlaylistDnsChoice.system;

  final _dnsFocus = FocusNode();
  final _tunnelFocus = FocusNode();
  late TextEditingController _xtreamServerController;
  late TextEditingController _xtreamUsernameController;
  late TextEditingController _xtreamPasswordController;

  final _smartPasteController = TextEditingController();

  List<String> _smartServerCandidates = [];
  String? _smartSelectedServer;

  bool _smartParsed = false;

  final _nameFocus = FocusNode();
  final _m3uFocus = FocusNode();
  final _epgFocus = FocusNode();
  final _serverFocus = FocusNode();
  final _usernameFocus = FocusNode();
  final _passwordFocus = FocusNode();

  final _modeM3uFocus = FocusNode();
  final _modeXtreamFocus = FocusNode();
  final _modeSmartFocus = FocusNode();
  final _modePhoneFocus = FocusNode();

  final _phoneToggleFocus = FocusNode();

  final _modeFileFocus = FocusNode();
  final _fileChooseFocus = FocusNode();
  late final PlaylistFileImport _files =
      widget.fileImport ?? PlaylistFileImport();

  PickedPlaylistFile? _picked;
  bool _pickedKept = false;

  String? _autoName;
  bool _picking = false;

  bool _noPicker = false;
  String? _fileError;
  bool _pruned = false;

  FocusNode get _currentModeListFocus => switch (_mode) {
        'xtream' => _modeXtreamFocus,
        'smart' => _modeSmartFocus,
        'phone' => _modePhoneFocus,
        'file' => _modeFileFocus,
        _ => _modeM3uFocus,
      };

  FocusNode get _firstModeFieldFocus => switch (_mode) {
        'm3u' => _m3uFocus,
        'smart' => _smartParsed ? _serverFocus : _smartPasteFocus,
        'phone' => _phoneToggleFocus,
        'file' => _files.canPick ? _fileChooseFocus : _epgFocus,
        _ => _serverFocus,
      };

  final _modeScope = FocusScopeNode(debugLabel: 'add-playlist-modes');
  final _fieldsScope = FocusScopeNode(debugLabel: 'add-playlist-fields');
  final _statusScope = FocusScopeNode(debugLabel: 'add-playlist-status');

  final _smartPasteFocus = FocusNode();
  final _parseButtonFocus = FocusNode();

  final _addButtonFocus = FocusNode();

  FocusNode? _lastFocusedTextField;

  void _trackTextFieldFocus() {
    for (final node in _allTrackedFields) {
      if (node.hasFocus) {
        _lastFocusedTextField = node;
        return;
      }
    }
  }

  bool _saving = false;

  String? _failure;

  PlaylistProfile? _editingProfile;

  @override
  void initState() {
    super.initState();
    final editId = widget.editPlaylistId;
    PlaylistProfile? existing;
    if (editId != null) {
      for (final p in context.read<PlaylistManager>().profiles) {
        if (p.id == editId) {
          existing = p;
          break;
        }
      }
    }
    _editingProfile = existing;
    final seed = existing ?? widget.prefill;

    final fromFile =
        existing != null && LocalPlaylistFiles.isFilePlaylist(existing);
    _mode = fromFile ? 'file' : (seed?.mode ?? 'm3u');
    _nameController = TextEditingController(text: seed?.name ?? '');
    _m3uController =
        TextEditingController(text: fromFile ? '' : (seed?.m3uUrl ?? ''));

    final existingAutoEpg = (existing != null && existing.mode == 'xtream')
        ? XtreamHelper.buildEpgUrl(
            server: existing.xtreamServer ?? '',
            username: existing.xtreamUsername ?? '',
            password: existing.xtreamPassword ?? '')
        : null;
    _tunnelId = existing == null
        ? ''
        : PlaylistWireGuard.instance.tunnelFor(existing.id)?.id ?? '';
    _dnsChoice = existing == null
        ? PlaylistDnsChoice.system
        : PlaylistDns.instance.choiceFor(existing.id);
    _epgController = TextEditingController(
        text: existing == null
            ? (seed?.isXtream == true ? '' : (seed?.epgUrl ?? ''))
            : existing.epgUrl == existingAutoEpg
                ? ''
                : (existing.epgUrl ?? ''));
    _xtreamServerController =
        TextEditingController(text: seed?.xtreamServer ?? '');
    _xtreamUsernameController =
        TextEditingController(text: seed?.xtreamUsername ?? '');
    _xtreamPasswordController =
        TextEditingController(text: seed?.xtreamPassword ?? '');
    HardwareKeyboard.instance.addHandler(_handleFieldEscapeKey);
    for (final node in _allTrackedFields) {
      node.addListener(_trackTextFieldFocus);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _currentModeListFocus.requestFocus();
      if (widget.autoSave && existing == null && widget.prefill != null) {
        _save();
      }
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleFieldEscapeKey);
    for (final node in _allTrackedFields) {
      node.removeListener(_trackTextFieldFocus);
    }
    _nameController.dispose();
    _m3uController.dispose();
    _epgController.dispose();
    _xtreamServerController.dispose();
    _xtreamUsernameController.dispose();
    _xtreamPasswordController.dispose();
    _smartPasteController.dispose();
    _nameFocus.dispose();
    _m3uFocus.dispose();
    _epgFocus.dispose();
    _dnsFocus.dispose();
    _tunnelFocus.dispose();
    _serverFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    _addButtonFocus.dispose();
    _smartPasteFocus.dispose();
    _parseButtonFocus.dispose();
    _modeM3uFocus.dispose();
    _modeXtreamFocus.dispose();
    _modeSmartFocus.dispose();
    _modePhoneFocus.dispose();
    _phoneToggleFocus.dispose();
    _modeFileFocus.dispose();
    _fileChooseFocus.dispose();

    final picked = _picked;
    if (picked != null && !_pickedKept) unawaited(_files.discard(picked));
    _modeScope.dispose();
    _fieldsScope.dispose();
    _statusScope.dispose();
    super.dispose();
  }

  bool _handleFieldEscapeKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;

    if (event.logicalKey != LogicalKeyboardKey.arrowDown &&
        event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return false;
    }

    final current = FocusManager.instance.primaryFocus;

    if (current == _dnsFocus || current == _tunnelFocus) return false;
    if (TvTextFieldGate.isEditing(current) ||
        TvTextFieldGate.isEditing(_lastFocusedTextField)) {
      return false;
    }

    final effective =
        (current == _nameFocus || _allTrackedFields.contains(current))
            ? current
            : _lastFocusedTextField;

    final fields = switch (_mode) {
      'm3u' => [_nameFocus, _m3uFocus, _epgFocus],
      'smart' => _smartParsed
          ? [
              _nameFocus,
              _serverFocus,
              _usernameFocus,
              _passwordFocus,
              _epgFocus
            ]
          : [_nameFocus],

      'phone' || 'file' => <FocusNode>[],
      _ => [
          _nameFocus,
          _serverFocus,
          _usernameFocus,
          _passwordFocus,
          _epgFocus
        ],
    };
    final index = fields.indexWhere((n) => n == effective);
    if (index < 0) return false;

    final delta = event.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : -1;
    final next = index + delta;
    if (next < 0) {

      return true;
    }
    if (_mode == 'smart' && !_smartParsed && next >= fields.length) {

      _smartPasteFocus.requestFocus();
      return true;
    }
    if (next >= fields.length) {

      final pickers = _pickers;
      if (current != _addButtonFocus && pickers.isNotEmpty) {
        pickers.first.requestFocus();
      } else {
        _addButtonFocus.requestFocus();
      }
      return true;
    }
    fields[next].requestFocus();
    _lastFocusedTextField = fields[next];
    return true;
  }

  List<FocusNode> get _allTrackedFields => [
        _nameFocus,
        _m3uFocus,
        _epgFocus,
        _serverFocus,
        _usernameFocus,
        _passwordFocus
      ];

  String get _effectiveMode => _mode == 'smart' ? 'xtream' : _mode;

  void _handleSmartParse() {
    final raw = _smartPasteController.text.trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Paste some text first.'))),
      );
      return;
    }
    final result = parseSmartAddText(raw);
    if (result.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr("Couldn't find anything usable in that text."))),
      );
      return;
    }
    setState(() {
      _smartServerCandidates = result.serverCandidates;
      _smartSelectedServer = result.serverCandidates.isNotEmpty
          ? result.serverCandidates.first
          : null;
      _xtreamServerController.text = _smartSelectedServer ?? '';
      _xtreamUsernameController.text = result.username;
      _xtreamPasswordController.text = result.password;
      _smartParsed = true;
    });
  }

  String? get _currentFileUrl {
    final editing = _editingProfile;
    return editing != null && LocalPlaylistFiles.isFilePlaylist(editing)
        ? editing.m3uUrl
        : null;
  }

  void _pruneFiles() {
    if (_pruned) return;
    _pruned = true;
    unawaited(_files.pruneUnused(context.read<PlaylistManager>().profiles));
  }

  Future<void> _pickFile() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _fileError = null;
    });
    String? error;
    try {
      final picked = await _files.pick();
      if (picked != null) {
        if (mounted) {
          _applyFile(picked);
        } else {
          await _files.discard(picked);
        }
      }
    } on PlaylistFileException catch (e) {
      error = e.message;
    } on PlatformException catch (e) {
      debugPrint('AddPlaylist: file pick failed: ${e.code}');
      if (e.code == 'NO_PICKER') {
        _noPicker = true;
        error = tr(
            'This device has no file picker. Send the file from your phone instead.');
      } else {
        error = tr('Could not read this file.');
      }
    } catch (e) {
      debugPrint('AddPlaylist: file pick failed: $e');
      error = tr('Could not read this file.');
    }
    if (!mounted) return;
    setState(() {
      _picking = false;
      if (error != null) _fileError = error;
    });
  }

  void _applyFile(PickedPlaylistFile picked, {bool fromPhone = false}) {

    if (_saving) {
      unawaited(_files.discard(picked));
      return;
    }
    _pruneFiles();
    final old = _picked;
    if (old != null && old.file.path != picked.file.path && !_pickedKept) {
      unawaited(_files.discard(old));
    }
    final typed = _nameController.text.trim();
    setState(() {
      _picked = picked;
      _pickedKept = false;
      _fileError = null;
      _failure = null;
      if (typed.isEmpty || typed == _autoName) {
        _autoName = picked.suggestedName;
        _nameController.text = _autoName!;
      }
    });
    if (fromPhone) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(
              'Received {name} from your phone. Check the name, then press Add Playlist.',
              {'name': picked.name}))));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _addButtonFocus.requestFocus();
    });
  }

  List<Widget> _fileFields(BuildContext context) {
    final theme = Theme.of(context);
    final tv = context.read<AppPreferences>().isTelevision;
    final canPick = _files.canPick;
    final picked = _picked;
    final current = picked == null && _currentFileUrl != null
        ? LocalPlaylistFiles.displayName(_editingProfile!)
        : null;
    return [
      SectionLabel(tr('Playlist name')),
      const SizedBox(height: 8),
      TvTextFieldGate(
        focusNode: _nameFocus,
        builder: (context, readOnly) => TextField(
          controller: _nameController,
          focusNode: _nameFocus,
          readOnly: readOnly,
          decoration: InputDecoration(
            labelText: tr('Name'),
            hintText: tr('e.g. My Provider, or 8kStrong'),
            border: const OutlineInputBorder(),
          ),
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _firstModeFieldFocus.requestFocus(),
        ),
      ),
      const SizedBox(height: 16),
      SectionLabel(tr('Playlist file')),
      const SizedBox(height: 8),

      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _picking
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.insert_drive_file_outlined,
                        color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _picking
                        ? tr('Copying the file…')
                        : picked != null
                            ? '${picked.name} · '
                                '${PlaylistFileImport.sizeLabel(picked.size)}'
                            : current != null
                                ? tr('Current file: {name}', {'name': current})
                                : tr('No file chosen yet.'),
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
            if (_fileError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_fileError!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
          ],
        ),
      ),
      if (canPick) ...[
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: Builder(
            builder: (button) => OutlinedButton.icon(
              focusNode: _fileChooseFocus,
              icon: const Icon(Icons.folder_open),
              label: Text(picked == null && current == null
                  ? tr('Choose a file')
                  : tr('Choose another file')),
              onPressed: _picking ? null : _pickFile,
              onFocusChange: (f) {
                if (f) _ensureVisible(button);
              },
            ),
          ),
        ),
      ],

      if (tv || _noPicker || !canPick) ...[
        const SizedBox(height: 20),
        PlaylistUploadPanel(
          key: const ValueKey('add-playlist-upload'),
          files: _files,
          onFile: (file) => _applyFile(file, fromPhone: true),
        ),
      ],
      const SizedBox(height: 20),
      TvTextFieldGate(
        key: const ValueKey('add-playlist-file-epg'),
        focusNode: _epgFocus,
        builder: (context, readOnly) => TextField(
          controller: _epgController,
          focusNode: _epgFocus,
          readOnly: readOnly,
          decoration: InputDecoration(
            labelText: tr('EPG (XMLTV) URL'),
            border: const OutlineInputBorder(),
          ),
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _addButtonFocus.requestFocus(),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        tr('The playlist stays on this device: Sync leaves it out, Transfer and backups take it along. Update Content reads this copy again; for a newer file, choose it again.'),
        style: theme.textTheme.bodySmall,
      ),
    ];
  }

  Future<void> _fileSaved(PlaylistProfile profile) async {
    final picked = _picked;
    if (picked != null && profile.m3uUrl == picked.file.uri.toString()) {
      _pickedKept = true;
    }
    final before = _editingProfile?.m3uUrl;
    if (before != null && before != profile.m3uUrl) {
      try {
        await _files.local.delete(before);
      } catch (e) {
        debugPrint('AddPlaylist: old playlist copy not deleted: $e');
      }
    }
  }

  void _applyPhoneResult(PairingResult r) {
    if (!mounted) return;
    setState(() {
      if (r.name.isNotEmpty) _nameController.text = r.name;
      _epgController.text = r.epgUrl;
      if (r.mode == 'm3u') {
        _mode = 'm3u';
        _m3uController.text = r.m3uUrl;
      } else {
        _mode = 'xtream';
        _xtreamServerController.text = r.server;
        _xtreamUsernameController.text = r.username;
        _xtreamPasswordController.text = r.password;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
            'Received from your phone — check the details, then press Add Playlist.'))));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      (_nameController.text.trim().isEmpty ? _nameFocus : _addButtonFocus)
          .requestFocus();
    });
  }

  void _resetSmartAdd() {
    setState(() {
      _smartParsed = false;
      _smartServerCandidates = [];
      _smartSelectedServer = null;
    });
  }

  bool get _hasTunnelPicker =>
      PlaylistWireGuard.supported &&
      PlaylistWireGuard.instance.tunnels.isNotEmpty;

  List<FocusNode> get _pickers => [
        if (PlaylistDns.supported) _dnsFocus,
        if (_hasTunnelPicker) _tunnelFocus,
      ];

  void _leaveGuideField() =>
      (_pickers.firstOrNull ?? _addButtonFocus).requestFocus();

  Widget _pickerKeys(FocusNode node, Widget picker) {
    void step(int delta) {
      final pickers = _pickers;
      final next = pickers.indexOf(node) + delta;
      if (next < 0) {
        _epgFocus.requestFocus();
      } else if (next >= pickers.length) {
        _addButtonFocus.requestFocus();
      } else {
        pickers[next].requestFocus();
      }
    }

    return CallbackShortcuts(
      bindings: {
        const TvNavigationActivator(LogicalKeyboardKey.arrowUp): () => step(-1),
        const TvNavigationActivator(LogicalKeyboardKey.arrowDown): () =>
            step(1),
      },
      child: Builder(
        builder: (context) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (f) {
            if (f) revealOnScreenSoon(context);
          },
          child: picker,
        ),
      ),
    );
  }

  List<Widget> _dnsPicker() {
    if (!PlaylistDns.supported) return const [];
    return [
      const SizedBox(height: 16),
      _pickerKeys(
        _dnsFocus,
        PlaylistDnsField(
          focusNode: _dnsFocus,
          value: _dnsChoice,
          onChanged: (value) => setState(() => _dnsChoice = value),
        ),
      ),
    ];
  }

  List<Widget> _tunnelPicker() {
    final wg = PlaylistWireGuard.instance;
    if (!_hasTunnelPicker) return const [];
    return [
      const SizedBox(height: 16),
      _pickerKeys(
        _tunnelFocus,
        DropdownButtonFormField<String>(
          focusNode: _tunnelFocus,
          initialValue: wg.tunnelById(_tunnelId) == null ? '' : _tunnelId,
          decoration: InputDecoration(
            labelText: tr('WireGuard tunnel'),
            border: const OutlineInputBorder(),
          ),
          items: [
            DropdownMenuItem(value: '', child: Text(tr('No tunnel'))),
            for (final t in wg.tunnels)
              DropdownMenuItem(value: t.id, child: Text(t.name)),
          ],
          onChanged: (value) => setState(() => _tunnelId = value ?? ''),
        ),
      ),
    ];
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_mode == 'phone') {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              tr('Scan the code with your phone and send the form first.'))));
      return;
    }
    if (_mode == 'file' && _picked == null && _currentFileUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Choose a playlist file first.'))));
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Playlist name is required.'))),
      );
      return;
    }
    setState(() {
      _saving = true;
      _failure = null;
    });

    PlaylistManager? manager;
    String? newId;
    try {
      final mode = _effectiveMode;
      final isEditing = _editingProfile != null;

      final playlistId = _editingProfile?.id ??
          DateTime.now().microsecondsSinceEpoch.toString();

      if (!mounted) return;
      final playlist = context.read<PlaylistManager>();
      final epg = context.read<EpgService>();

      String epgUrl;
      PlaylistProfile profile;

      final base =
          playlist.profiles.where((p) => p.id == playlistId).firstOrNull ??
              _editingProfile ??
              PlaylistProfile(
                  id: playlistId,
                  name: name,
                  mode: mode,
                  sortOrder: playlist.profiles.length,
                  createdAt: DateTime.now());

      if (mode == 'xtream') {
        final server =
            XtreamHelper.normalizeServer(_xtreamServerController.text);
        final username = _xtreamUsernameController.text.trim();
        final password = _xtreamPasswordController.text.trim();

        if (server.isEmpty || username.isEmpty || password.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    tr('Server, username, and password are all required.'))),
          );
          return;
        }

        final customEpgUrl = _epgController.text.trim();
        epgUrl = customEpgUrl.isNotEmpty
            ? customEpgUrl
            : XtreamHelper.buildEpgUrl(
                server: server, username: username, password: password);
        profile = base.withLogin(
          name: name,
          mode: 'xtream',
          xtreamServer: server,
          xtreamUsername: username,
          xtreamPassword: password,
          epgUrl: epgUrl,
        );
      } else if (_mode == 'file') {

        final picked = _picked;
        final keep = picked == null ? _currentFileUrl : null;
        if (picked != null && !await picked.file.exists()) {
          if (mounted) setState(() => _picked = null);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tr('The file is gone. Choose it again.'))));
          return;
        }
        epgUrl = _epgController.text.trim();
        profile = base.withLogin(
          name: name,
          mode: 'm3u',
          m3uUrl: picked?.file.uri.toString() ?? keep,
          epgUrl: epgUrl,
          localFile: true,
        );
      } else {
        final m3uUrl = _m3uController.text.trim();
        epgUrl = _epgController.text.trim();
        if (m3uUrl.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('M3U playlist URL is required.'))),
          );
          return;
        }
        profile = base.withLogin(
            name: name, mode: 'm3u', m3uUrl: m3uUrl, epgUrl: epgUrl);
      }

      final dns = PlaylistDns.instance;
      if (!isEditing) {
        manager = playlist;
        newId = playlistId;
      }
      if (PlaylistDns.supported &&
          mode != 'file' &&
          dns.choiceFor(playlistId) != _dnsChoice) {
        await dns.setChoice(playlistId, _dnsChoice);
      }
      if (PlaylistWireGuard.supported) {
        await PlaylistWireGuard.instance
            .assign(playlistId, _tunnelId.isEmpty ? null : _tunnelId);
      }
      if (PlaylistDns.supported || PlaylistWireGuard.supported) {
        dns.notePlaylists([profile]);
      }
      final m3uProfile = profile.isXtream ? null : profile;
      final asXtream =
          m3uProfile == null ? null : await _xtreamProfileFor(m3uProfile);
      if (asXtream != null) {
        profile = asXtream;
        epgUrl = asXtream.epgUrl ?? '';

        if (PlaylistDns.supported) dns.notePlaylists([asXtream]);
      }

      if (base.isXtream &&
          profile.isXtream &&
          XtreamHelper.normalizeServer(base.xtreamServer ?? '') !=
              profile.xtreamServer &&
          base.xtreamUsername != profile.xtreamUsername) {
        profile = profile.copyWith(backupServers: <String>[]);
      }
      if (!isEditing) {
        await playlist.addPlaylist(profile);
      } else if (_editingProfile!.mode != profile.mode) {
        await playlist.switchPlaylistType(profile);
      } else {
        await playlist.updatePlaylist(profile);
      }
      await _fileSaved(profile);
      final freshXtream = !isEditing && profile.isXtream;
      if (freshXtream) {
        await playlist.connectPlaylist(playlistId);
      } else {
        await playlist.loadPlaylist(playlistId);
      }
      if (asXtream != null && playlist.error != null) {
        debugPrint('AddPlaylist: Xtream login failed (${playlist.error}), '
            'loading the M3U');
        profile = m3uProfile!;
        epgUrl = m3uProfile.epgUrl ?? '';
        await playlist.switchPlaylistType(profile);
        await playlist.loadPlaylist(playlistId);
      }

      if (!mounted) return;
      if (playlist.error != null) {

        setState(() => _failure = playlist.error);
        if (!isEditing) await playlist.removePlaylist(playlistId);

        if (!isEditing && _pickedKept && mounted) {
          setState(() => _picked = null);
        }
        return;
      }

      if (!isEditing && profile.isXtream) {
        if (!mounted) return;

        unawaited(epg.pullCloudGuide());
        final pull = playlist.pullThreeCatalogs(playlistId);
        await runBehindProgressPage(
          Navigator.of(context),
          pull,
          (_) => Scaffold(
              backgroundColor: Colors.black,
              body: CatalogSyncBody(playlist: playlist)),
        );
      }

      if (!mounted) return;
      if (epgUrl.isNotEmpty) {

        unawaited(epg.refresh(epgUrl,
            knownChannelIds: playlist.knownChannelIdsFor(playlistId)));
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              isEditing ? tr('Playlist updated.') : tr('Playlist added.'))));
      if (isEditing) {

        Navigator.of(context).pop();
      } else {

        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } finally {
      await _dropUnusedDns(manager, newId);
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _dropUnusedDns(PlaylistManager? manager, String? newId) async {
    if (manager == null || newId == null) return;
    final dns = PlaylistDns.instance;
    if (dns.choiceFor(newId) == PlaylistDnsChoice.system) return;
    if (manager.profiles.any((p) => p.id == newId)) return;
    await dns.setChoice(newId, PlaylistDnsChoice.system);
  }

  Future<PlaylistProfile?> _xtreamProfileFor(PlaylistProfile m3u) async {
    final before = _editingProfile;
    if (before != null && !before.isXtream) {
      final blocker = context
          .read<PlaylistManager>()
          .xtreamSwitchBlocker(m3u, userAsked: true);
      if (blocker != null) {
        debugPrint('XtreamSwitch: Edit login keeps the M3U: $blocker');
        return null;
      }
    }
    return XtreamSwitch.profileFor(m3u);
  }

  static Widget _scrollIfNarrow(bool narrow, Widget child) => narrow
      ? SingleChildScrollView(padding: const EdgeInsets.all(8), child: child)
      : child;

  static Widget _expandedUnlessNarrow(bool narrow, Widget child) =>
      narrow ? child : Expanded(child: child);

  @override
  Widget build(BuildContext context) {
    final playlist = context.watch<PlaylistManager>();
    final narrow = MediaQuery.sizeOf(context).width < 600;

    return withTvThemeIfNeeded(
        context,
        (context) => SettingsScaffold(

            wide: true,
            title: _editingProfile != null
                ? tr('Edit Playlist')
                : tr('Add Playlist'),

            body: CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{

                const TvNavigationActivator(LogicalKeyboardKey.arrowLeft): () {
                  if (_statusScope.hasFocus) {
                    (_mode == 'phone' ? _phoneToggleFocus : _nameFocus)
                        .requestFocus();
                  } else if (_fieldsScope.hasFocus) {
                    _currentModeListFocus.requestFocus();
                  }

                },
                const TvNavigationActivator(LogicalKeyboardKey.arrowRight): () {
                  if (_modeScope.hasFocus) {
                    (_mode == 'phone' ? _phoneToggleFocus : _nameFocus)
                        .requestFocus();
                  } else if (_fieldsScope.hasFocus && _mode != 'phone') {
                    _addButtonFocus.requestFocus();
                  }

                },
              },

              child: _scrollIfNarrow(
                narrow,
                Flex(
                  direction: narrow ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: narrow
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: narrow ? null : 260,
                      child: FocusScope(
                        node: _modeScope,
                        child: ListView(
                          shrinkWrap: narrow,
                          physics: narrow
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          padding: const EdgeInsets.all(8),
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              child: SectionLabel(tr('Playlist source')),
                            ),
                            const SizedBox(height: 4),
                            TvMenuTile(
                              focusNode: _modeM3uFocus,
                              icon: Icons.link,
                              title: tr('M3U URL'),
                              trailing: _mode == 'm3u'
                                  ? Icon(Icons.check,
                                      color:
                                          Theme.of(context).colorScheme.primary)
                                  : const SizedBox.shrink(),
                              onTap: () => setState(() => _mode = 'm3u'),
                            ),
                            TvMenuTile(
                              focusNode: _modeXtreamFocus,
                              icon: Icons.dns,
                              title: tr('Xtream Codes'),
                              trailing: _mode == 'xtream'
                                  ? Icon(Icons.check,
                                      color:
                                          Theme.of(context).colorScheme.primary)
                                  : const SizedBox.shrink(),
                              onTap: () => setState(() => _mode = 'xtream'),
                            ),
                            TvMenuTile(
                              focusNode: _modeSmartFocus,
                              icon: Icons.auto_fix_high,
                              title: tr('Smart Add'),
                              trailing: _mode == 'smart'
                                  ? Icon(Icons.check,
                                      color:
                                          Theme.of(context).colorScheme.primary)
                                  : const SizedBox.shrink(),
                              onTap: () => setState(() => _mode = 'smart'),
                            ),
                            TvMenuTile(
                              focusNode: _modePhoneFocus,
                              icon: Icons.qr_code_2,
                              title: tr('From phone'),
                              trailing: _mode == 'phone'
                                  ? Icon(Icons.check,
                                      color:
                                          Theme.of(context).colorScheme.primary)
                                  : const SizedBox.shrink(),
                              onTap: () => setState(() => _mode = 'phone'),
                            ),
                            TvMenuTile(
                              focusNode: _modeFileFocus,
                              icon: Icons.upload_file,
                              title: tr('File'),
                              trailing: _mode == 'file'
                                  ? Icon(Icons.check,
                                      color:
                                          Theme.of(context).colorScheme.primary)
                                  : const SizedBox.shrink(),
                              onTap: () => setState(() => _mode = 'file'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _expandedUnlessNarrow(
                      narrow,
                      FocusScope(
                        node: _fieldsScope,
                        child: ListView(
                          shrinkWrap: narrow,
                          physics: narrow
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (_mode == 'phone')
                              PhonePairPanel(
                                toggleFocusNode: _phoneToggleFocus,
                                onResult: _applyPhoneResult,
                              )
                            else if (_mode == 'file')
                              ..._fileFields(context)
                            else ...[
                              SectionLabel(tr('Playlist name')),
                              const SizedBox(height: 8),
                              TvTextFieldGate(
                                focusNode: _nameFocus,
                                builder: (context, readOnly) => TextField(
                                  controller: _nameController,
                                  focusNode: _nameFocus,
                                  readOnly: readOnly,
                                  decoration: InputDecoration(
                                    labelText: tr('Name'),
                                    hintText:
                                        tr('e.g. My Provider, or 8kStrong'),
                                    border: const OutlineInputBorder(),
                                  ),
                                  textInputAction: TextInputAction.next,

                                  onSubmitted: (_) =>
                                      _firstModeFieldFocus.requestFocus(),
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (_mode == 'm3u') ...[
                                TvTextFieldGate(
                                  focusNode: _m3uFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _m3uController,
                                    focusNode: _m3uFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr('M3U Playlist URL'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _epgFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _epgFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _epgController,
                                    focusNode: _epgFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr('EPG (XMLTV) URL'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _leaveGuideField(),
                                  ),
                                ),
                                ..._dnsPicker(),
                                ..._tunnelPicker(),
                              ] else if (_mode == 'smart' && !_smartParsed) ...[

                                Text(
                                  tr('Paste the message your provider sent you — we\'ll pull out the server, username, and password.'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 8),
                                TvTextFieldGate(
                                  focusNode: _smartPasteFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _smartPasteController,
                                    focusNode: _smartPasteFocus,
                                    readOnly: readOnly,
                                    maxLines: 6,
                                    minLines: 3,
                                    decoration: InputDecoration(
                                      labelText: tr('Paste provider message'),
                                      hintText:
                                          'username=...\npassword=...\nhttp://server.example.com/get.php?...',
                                      alignLabelWithHint: true,
                                      border: const OutlineInputBorder(),
                                    ),

                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) =>
                                        _parseButtonFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                FilledButton.icon(
                                  focusNode: _parseButtonFocus,
                                  icon: const Icon(Icons.auto_fix_high),
                                  label: Text(tr('Parse')),
                                  onPressed: _handleSmartParse,
                                  onFocusChange: (f) {
                                    if (f) _ensureVisible(context);
                                  },
                                ),
                              ] else if (_mode == 'smart') ...[

                                Text(tr('Confirm the server'),
                                    style:
                                        Theme.of(context).textTheme.titleSmall),
                                const SizedBox(height: 4),
                                if (_smartServerCandidates.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(
                                      tr('No server URL found in that text — enter it below.'),
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error),
                                    ),
                                  )
                                else

                                  RadioGroup<String>(
                                    groupValue: _smartSelectedServer,
                                    onChanged: (value) => setState(() {
                                      _smartSelectedServer = value;
                                      _xtreamServerController.text =
                                          value ?? '';
                                    }),
                                    child: Column(
                                      children: _smartServerCandidates
                                          .map((url) => RadioListTile<String>(
                                                value: url,
                                                dense: true,
                                                contentPadding: EdgeInsets.zero,
                                                title: Text(url,
                                                    style: const TextStyle(
                                                        fontFamily:
                                                            'monospace')),
                                              ))
                                          .toList(),
                                    ),
                                  ),
                                const SizedBox(height: 8),
                                TvTextFieldGate(
                                  focusNode: _serverFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _xtreamServerController,
                                    focusNode: _serverFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr(
                                          'Server URL (e.g. http://host:port)'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _usernameFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _usernameFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _xtreamUsernameController,
                                    focusNode: _usernameFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr('Username'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _passwordFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _passwordFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _xtreamPasswordController,
                                    focusNode: _passwordFocus,
                                    readOnly: readOnly,

                                    decoration: InputDecoration(
                                      labelText: tr('Password'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _epgFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _epgFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _epgController,
                                    focusNode: _epgFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr(
                                          'Custom EPG (XMLTV) URL — optional'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _leaveGuideField(),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  tr('Leave blank to use the panel\'s own xmltv.php. Set this if your provider\'s EPG is empty or unreliable (e.g. a third-party feed like EPGgenius) — it only fills in a channel if that feed\'s ids match this panel\'s.'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                ..._dnsPicker(),
                                ..._tunnelPicker(),
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  icon: const Icon(Icons.arrow_back),
                                  label: Text(tr('Paste different text')),
                                  onPressed: _resetSmartAdd,
                                  onFocusChange: (f) {
                                    if (f) _ensureVisible(context);
                                  },
                                ),
                              ] else ...[
                                TvTextFieldGate(
                                  focusNode: _serverFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _xtreamServerController,
                                    focusNode: _serverFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr(
                                          'Server URL (e.g. http://host:port)'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _usernameFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _usernameFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _xtreamUsernameController,
                                    focusNode: _usernameFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr('Username'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _passwordFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _passwordFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _xtreamPasswordController,
                                    focusNode: _passwordFocus,
                                    readOnly: readOnly,

                                    decoration: InputDecoration(
                                      labelText: tr('Password'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    textInputAction: TextInputAction.next,
                                    onSubmitted: (_) =>
                                        _epgFocus.requestFocus(),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TvTextFieldGate(
                                  focusNode: _epgFocus,
                                  builder: (context, readOnly) => TextField(
                                    controller: _epgController,
                                    focusNode: _epgFocus,
                                    readOnly: readOnly,
                                    decoration: InputDecoration(
                                      labelText: tr(
                                          'Custom EPG (XMLTV) URL — optional'),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _leaveGuideField(),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  tr('Leave blank to use the panel\'s own xmltv.php. Set this if your provider\'s EPG is empty or unreliable (e.g. a third-party feed like EPGgenius) — it only fills in a channel if that feed\'s ids match this panel\'s.'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                ..._dnsPicker(),
                                ..._tunnelPicker(),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ),

                    if (_mode != 'phone') ...[
                      const SizedBox(width: 16),

                      SizedBox(
                        width: narrow ? null : 320,
                        child: FocusScope(
                          node: _statusScope,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SectionLabel(tr('Status')),
                              const SizedBox(height: 8),

                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(minHeight: 56),
                                child: Builder(builder: (context) {
                                  final error = playlist.error ?? _failure;
                                  Color? accent;
                                  Widget content = const SizedBox.shrink();
                                  if (playlist.isLoading) {
                                    accent =
                                        Theme.of(context).colorScheme.primary;
                                    final percent = playlist.downloadPercent;
                                    final count = playlist.downloadCount;
                                    content = Row(
                                      children: [
                                        SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2, color: accent),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (percent != null)
                                                Text(
                                                  '$percent%',
                                                  style: const TextStyle(
                                                      fontSize: 22,
                                                      fontWeight:
                                                          FontWeight.bold),
                                                ),
                                              if (count > 0)
                                                Text(
                                                  _groupedCount(count),
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600),
                                                ),
                                              Text(
                                                playlist.loadingPhase ??
                                                    tr('Loading...'),
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.bold),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    );
                                  } else if (error != null) {
                                    accent =
                                        Theme.of(context).colorScheme.error;
                                    content = Text(

                                      tr('Failed to add playlist: {p}', {
                                        'p': error.replaceFirst(
                                            'Exception: ', '')
                                      }),
                                      style: TextStyle(
                                          color: accent,
                                          fontWeight: FontWeight.bold),
                                    );
                                  }

                                  return Container(
                                    decoration: accent == null
                                        ? null
                                        : BoxDecoration(
                                            color: Colors.white
                                                .withValues(alpha: 0.07),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border(
                                                left: BorderSide(
                                                    color: accent, width: 4)),
                                          ),
                                    padding: const EdgeInsets.all(16),
                                    child: content,
                                  );
                                }),
                              ),
                              const SizedBox(height: 16),

                              ListenableBuilder(
                                listenable: _addButtonFocus,
                                builder: (context, _) {
                                  final scheme = Theme.of(context).colorScheme;
                                  final focused = _addButtonFocus.hasFocus;
                                  return Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(100),
                                      color: focused ? null : Colors.black,
                                      gradient: focused
                                          ? LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                Colors.black,
                                                Color.lerp(
                                                    Colors.black,
                                                    scheme.primaryContainer,
                                                    0.4)!,
                                                Colors.black,
                                              ],
                                              stops: const [0.0, 0.5, 1.0],
                                            )
                                          : null,
                                      boxShadow: GlassBlur.shadows(focused
                                          ? [
                                              BoxShadow(
                                                  color: scheme.primary
                                                      .withValues(alpha: 0.35),
                                                  blurRadius: 10)
                                            ]
                                          : const []),
                                    ),
                                    child: FilledButton(
                                      focusNode: _addButtonFocus,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        disabledBackgroundColor:
                                            Colors.transparent,
                                        foregroundColor: focused
                                            ? scheme.primary
                                            : Colors.white,
                                        disabledForegroundColor: Colors.white38,
                                        overlayColor: Colors.transparent,
                                        side: BorderSide(
                                            color: focused
                                                ? scheme.primary
                                                : Colors.white24,
                                            width: focused ? 2.5 : 1),
                                      ),
                                      onPressed: (playlist.isLoading || _saving)
                                          ? null
                                          : _save,
                                      child: Text(_editingProfile != null
                                          ? tr('Save Changes')
                                          : tr('Add Playlist')),
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                              Text(
                                tr(
                                    'Fill in the form on the left, then press {p} above.',
                                    {
                                      'p': _editingProfile != null
                                          ? tr('Save Changes')
                                          : tr('Add Playlist')
                                    }),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            )));
  }
}
