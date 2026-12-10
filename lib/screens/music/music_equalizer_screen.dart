// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/music/music_sound.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/top_notice_overlay.dart';
import '../../widgets/tv_dialog_option.dart';
import 'music_menus.dart' show askMusicName;
import 'music_widgets.dart';

/// Opens the equalizer (V-Musik settings > Sound).
Future<void> openMusicEqualizer(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const MusicEqualizerScreen(),
        settings: const RouteSettings(name: 'music-equalizer')));

/// V-Musik's equalizer (owner, 2026-12-05, from a music app's screenshots):
/// on / off, the preamp and ten bands as vertical sliders over the curve
/// they make, Reset to flat, the presets and the viewer's own (Save as
/// preset; hold OK or long press one of them to delete it).
///
/// Touch / mouse: drag a band. Remote / keyboard: Left / Right go band to
/// band, Up / Down move the band half a dB; Right past the last band goes to
/// the switch and presets (beside the bands on a TV, under them on a phone,
/// where Left past the preamp goes up to the switch). Everything is focus
/// nodes moved by this page's own key handler (NOTES.md §10: Flutter's
/// direction search wanders between shapes like these).
class MusicEqualizerScreen extends StatefulWidget {
  const MusicEqualizerScreen({super.key, this.sound});

  /// Tests: a [MusicSound] of their own; else the app's.
  final MusicSound? sound;

  @override
  State<MusicEqualizerScreen> createState() => _MusicEqualizerScreenState();
}

/// The value above a slider and the name under it.
const _valueHeight = 24.0;
const _labelHeight = 26.0;

/// The thumb's room at both ends of a track.
const _thumbRoom = 11.0;

/// Where [db] sits on a track of [height] (+12 at the top).
double _yOf(double db, double height) {
  const max = MusicSound.maxDb;
  final t = 1 - (db.clamp(-max, max) + max) / (2 * max);
  return _thumbRoom + t * (height - 2 * _thumbRoom);
}

class _MusicEqualizerScreenState extends State<MusicEqualizerScreen> {
  MusicSound get _sound => widget.sound ?? MusicSound.instance;

  final _switchNode = FocusNode(debugLabel: 'eq-switch');
  final _resetNode = FocusNode(debugLabel: 'eq-reset');

  /// 0 = the preamp, 1..10 = the bands.
  final _sliderNodes = [
    FocusNode(debugLabel: 'eq-preamp'),
    for (final hz in musicEqBands) FocusNode(debugLabel: 'eq-band-$hz'),
  ];
  final _chipNodes = <String, FocusNode>{};

  int _lastSlider = 1;

  /// The switch / reset / chip the remote was last on (Right from the bands
  /// goes back there).
  FocusNode? _lastSide;

  /// This build's layout, for the key handler.
  bool _wide = false;
  bool _tv = false;
  int _columns = 2;
  List<String> _chipIds = const [];

  @override
  void initState() {
    super.initState();
    _sound.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (context.read<AppPreferences?>()?.isTelevision ?? false)) {
        _switchNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _sound.removeListener(_changed);
    for (final n in [
      _switchNode,
      _resetNode,
      ..._sliderNodes,
      ..._chipNodes.values,
    ]) {
      n.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  FocusNode _chipNode(String id) =>
      _chipNodes.putIfAbsent(id, () => FocusNode(debugLabel: 'eq-chip-$id'));

  static bool _onScreen(FocusNode? n) => n?.context?.mounted ?? false;

  // --- The remote ------------------------------------------------------------

  void _focusSlider(int i) {
    _lastSlider = i.clamp(0, _sliderNodes.length - 1);
    _sliderNodes[_lastSlider].requestFocus();
  }

  void _focusChip(int i) {
    if (_chipIds.isEmpty) return;
    _chipNode(_chipIds[i.clamp(0, _chipIds.length - 1)]).requestFocus();
  }

  void _focusSide() =>
      (_onScreen(_lastSide) ? _lastSide! : _switchNode).requestFocus();

  void _nudge(int slider, int steps) {
    if (slider == 0) {
      _sound.nudgePreamp(steps);
    } else {
      _sound.nudgeBand(slider - 1, steps);
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final side = key == LogicalKeyboardKey.arrowLeft
        ? -1
        : key == LogicalKeyboardKey.arrowRight
            ? 1
            : 0;
    final up = key == LogicalKeyboardKey.arrowUp
        ? -1
        : key == LogicalKeyboardKey.arrowDown
            ? 1
            : 0;
    if (side == 0 && up == 0) return KeyEventResult.ignored;

    final slider = _sliderNodes.indexWhere((n) => n.hasFocus);
    if (slider >= 0) {
      if (up != 0) {
        // Up = louder; held, the key repeats.
        _nudge(slider, -up);
      } else if (slider + side >= 0 && slider + side < _sliderNodes.length) {
        _focusSlider(slider + side);
      } else if (side > 0) {
        _wide ? _focusSide() : _resetNode.requestFocus();
      } else if (!_wide) {
        _switchNode.requestFocus();
      }
      return KeyEventResult.handled;
    }

    if (_switchNode.hasFocus) {
      if (up > 0) {
        _wide ? _resetNode.requestFocus() : _focusSlider(_lastSlider);
      } else if (side < 0 && _wide) {
        _focusSlider(_lastSlider);
      }
      return KeyEventResult.handled;
    }

    if (_resetNode.hasFocus) {
      if (up < 0) {
        _wide ? _switchNode.requestFocus() : _focusSlider(_lastSlider);
      } else if (up > 0) {
        _focusChip(0);
      } else if (side < 0 && _wide) {
        _focusSlider(_lastSlider);
      }
      return KeyEventResult.handled;
    }

    final chip = _chipIds.indexWhere((id) => _chipNodes[id]?.hasFocus ?? false);
    if (chip >= 0) {
      final cols = _columns;
      final col = chip % cols;
      if (side < 0) {
        if (col > 0) {
          _focusChip(chip - 1);
        } else if (_wide) {
          _focusSlider(_lastSlider);
        }
      } else if (side > 0) {
        if (col < cols - 1 && chip + 1 < _chipIds.length) _focusChip(chip + 1);
      } else if (up < 0) {
        chip - cols >= 0 ? _focusChip(chip - cols) : _resetNode.requestFocus();
      } else if (chip + cols < _chipIds.length) {
        _focusChip(chip + cols);
      } else if (chip ~/ cols < (_chipIds.length - 1) ~/ cols) {
        _focusChip(_chipIds.length - 1); // the shorter last row
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // --- Presets ---------------------------------------------------------------

  Future<void> _save() async {
    final mine = _sound.matchingPreset;
    final name = await askMusicName(context,
        title: tr('Save as preset'),
        label: tr('Preset name'),
        initial: mine != null && !mine.builtIn ? mine.name : '');
    if (!mounted || name == null || name.isEmpty) return;
    final saved = _sound.savePreset(name);
    if (saved == null) return;
    TopNotice.show(tr('Saved as {name}', {'name': saved.name}),
        duration: const Duration(seconds: 3));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tv) _chipNode(saved.id).requestFocus();
    });
  }

  Future<void> _confirmDelete(MusicEqPreset preset) async {
    final at = _chipIds.indexOf(preset.id);
    final yes = await showGlassMenu<bool>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(tr('Delete the preset {name}?', {'name': preset.name})),
        children: [
          TvDialogOption(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('Delete preset'))),
          TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('Cancel'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    _sound.deletePreset(preset);
    // Its chip is gone: the remote lands on the one in its place.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tv) _focusChip(at);
    });
  }

  // --- Layout ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    _tv = tv;
    _wide = MediaQuery.sizeOf(context).width >= 760;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: MusicStyle.background,
        appBar: AppBar(
          backgroundColor: MusicStyle.background,
          foregroundColor: Colors.white,
          title: Text(tr('Equalizer')),
        ),
        body:
            SafeArea(top: false, child: _wide ? _wideBody(tv) : _tallBody(tv)),
      ),
    );
  }

  /// TV boxes, computers, tablets on their side: the bands on the left, the
  /// switch and presets beside them.
  Widget _wideBody(bool tv) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Column(children: [
              Expanded(child: _bandsCard()),
              const SizedBox(height: 8),
              _hint(tv),
            ]),
          ),
          const SizedBox(width: 18),
          SizedBox(
            width: 340,
            // Not a lazy list: the remote can only land on chips that are
            // built (NOTES.md §10).
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _switchRow(),
                  const SizedBox(height: 10),
                  _resetButton(),
                  _presetsTitle(),
                  _presetGrid(tv),
                ],
              ),
            ),
          ),
        ]),
      );

  /// Phones: everything one under the other.
  Widget _tallBody(bool tv) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _switchRow(),
                const SizedBox(height: 12),
                SizedBox(height: 310, child: _bandsCard()),
                const SizedBox(height: 8),
                _hint(tv),
                const SizedBox(height: 10),
                _resetButton(),
                _presetsTitle(),
                _presetGrid(tv),
              ],
            ),
          ),
        ),
      );

  Widget _hint(bool tv) => Text(
        tv
            ? tr('Left / Right picks a band, Up / Down moves it')
            : tr('Touch and drag the bands'),
        textAlign: TextAlign.center,
        style: const TextStyle(color: MusicStyle.muted, fontSize: 13.5),
      );

  Widget _switchRow() {
    final sound = _sound;
    return Material(
      // Its own Material: the row's ink and focus show on it.
      color: MusicStyle.card,
      borderRadius: BorderRadius.circular(24),
      child: MusicTile(
        focusNode: _switchNode,
        radius: 24,
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        onFocus: () => _lastSide = _switchNode,
        onTap: () => sound.setEqOn(!sound.eqOn),
        builder: (context, focused) => Row(children: [
          const Icon(Icons.equalizer, color: Colors.white70),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('Equalizer'),
                    style: const TextStyle(color: Colors.white, fontSize: 17)),
                Text(sound.eqSummary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: MusicStyle.muted, fontSize: 14)),
              ],
            ),
          ),
          IgnorePointer(
            child: ExcludeFocus(
                child: Switch(value: sound.eqOn, onChanged: (_) {})),
          ),
        ]),
      ),
    );
  }

  Widget _resetButton() => Align(
        alignment: Alignment.centerLeft,
        child: MusicTile(
          focusNode: _resetNode,
          radius: 22,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          onFocus: () => _lastSide = _resetNode,
          onTap: _sound.resetToFlat,
          builder: (context, focused) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.restart_alt,
                  size: 20,
                  color: _sound.isFlat ? Colors.white38 : Colors.white70),
              const SizedBox(width: 8),
              Text(tr('Reset to flat'),
                  style: TextStyle(
                      fontSize: 15.5,
                      color: _sound.isFlat ? Colors.white54 : Colors.white)),
            ],
          ),
        ),
      );

  Widget _presetsTitle() => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
        child: Text(tr('Presets').toUpperCase(), style: MusicStyle.kicker),
      );

  /// The presets in even columns (Up / Down = a column up or down), then
  /// Save as preset.
  Widget _presetGrid(bool tv) => LayoutBuilder(builder: (context, c) {
        final width = c.maxWidth;
        final sound = _sound;
        final presets = sound.presets;
        final chosen = sound.matchingPreset;
        final cols = _wide ? 2 : (width / 150).floor().clamp(2, 4);
        _columns = cols;
        _chipIds = [for (final p in presets) p.id, 'save'];
        final chipWidth = ((width - (cols - 1) * 8) / cols).floorToDouble();
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in presets)
            _presetChip(p, chosen?.id == p.id, chipWidth, tv: tv),
          _saveChip(chipWidth),
        ]);
      });

  Widget _presetChip(MusicEqPreset preset, bool selected, double width,
      {required bool tv}) {
    final accent = Theme.of(context).colorScheme.primary;
    final node = _chipNode(preset.id);
    return SizedBox(
      width: width,
      child: MusicTile(
        key: ValueKey('eq-preset-${preset.id}'),
        focusNode: node,
        radius: 22,
        onFocus: () => _lastSide = node,
        onTap: () => _sound.applyPreset(preset),
        onHold: preset.builtIn ? null : () => unawaited(_confirmDelete(preset)),
        builder: (context, focused) => Container(
          height: 44,
          padding:
              EdgeInsets.only(left: 14, right: preset.builtIn || tv ? 14 : 2),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.28)
                : Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: selected ? accent : Colors.white12),
          ),
          child: Row(children: [
            if (selected)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(Icons.check, size: 18, color: accent),
              ),
            Expanded(
              child: Text(preset.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 15,
                      color: selected ? Colors.white : Colors.white70)),
            ),
            // Touch / mouse: the viewer's preset's ✕ (a remote holds OK).
            if (!preset.builtIn && !tv)
              ExcludeFocus(
                child: IconButton(
                  tooltip: tr('Delete preset'),
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, color: Colors.white54),
                  onPressed: () => unawaited(_confirmDelete(preset)),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _saveChip(double width) {
    final node = _chipNode('save');
    return SizedBox(
      width: width,
      child: MusicTile(
        key: const ValueKey('eq-preset-save'),
        focusNode: node,
        radius: 22,
        onFocus: () => _lastSide = node,
        onTap: () => unawaited(_save()),
        builder: (context, focused) => Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(children: [
            const Icon(Icons.add, size: 18, color: Colors.white70),
            const SizedBox(width: 6),
            Expanded(
              child: Text(tr('Save as preset'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, color: Colors.white70)),
            ),
          ]),
        ),
      ),
    );
  }

  /// The preamp, a gap, the ten bands over the curve they make.
  Widget _bandsCard() {
    final sound = _sound;
    final on = sound.eqOn;
    final bands = sound.bands;
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      decoration: BoxDecoration(
          color: MusicStyle.card, borderRadius: BorderRadius.circular(24)),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: LayoutBuilder(builder: (context, c) {
        const gap = 12.0;
        // The preamp's column is a little wider: its name is longer.
        final col = (c.maxWidth - gap) / 11.6;
        final pre = col * 1.6;
        return Stack(children: [
          Positioned(
            left: pre + gap,
            width: col * 10,
            top: _valueHeight,
            bottom: _labelHeight,
            child: IgnorePointer(
              child: CustomPaint(
                painter: _CurvePainter(
                    bands: bands,
                    color: on ? accent : Colors.white.withValues(alpha: 0.25)),
              ),
            ),
          ),
          Row(children: [
            SizedBox(
              width: pre,
              child: _BandSlider(
                node: _sliderNodes[0],
                value: sound.preamp,
                label: tr('Preamp'),
                enabled: on,
                onFocus: () => _lastSlider = 0,
                onChanged: sound.setPreamp,
              ),
            ),
            SizedBox(
              width: gap,
              child: Center(
                child: Container(
                  width: 1,
                  margin: const EdgeInsets.symmetric(vertical: _valueHeight),
                  color: Colors.white12,
                ),
              ),
            ),
            for (var i = 0; i < musicEqBands.length; i++)
              SizedBox(
                width: col,
                child: _BandSlider(
                  node: _sliderNodes[i + 1],
                  value: bands[i],
                  label: musicEqBandLabel(musicEqBands[i]),
                  enabled: on,
                  onFocus: () => _lastSlider = i + 1,
                  onChanged: (db) => sound.setBand(i, db),
                ),
              ),
          ]),
        ]);
      }),
    );
  }
}

/// One vertical slider: its value above, its name under, a gold ring with
/// the remote on it. Drag or tap to set it; the remote's keys are the page's.
class _BandSlider extends StatefulWidget {
  const _BandSlider({
    required this.node,
    required this.value,
    required this.label,
    required this.enabled,
    required this.onFocus,
    required this.onChanged,
  });

  final FocusNode node;
  final double value;
  final String label;

  /// The equalizer is on (off: drawn dimmer; moving it turns it on).
  final bool enabled;
  final VoidCallback onFocus;
  final ValueChanged<double> onChanged;

  @override
  State<_BandSlider> createState() => _BandSliderState();
}

class _BandSliderState extends State<_BandSlider> {
  bool _focused = false;

  void _setFrom(Offset at, double height) {
    const max = MusicSound.maxDb;
    final travel = math.max(1.0, height - 2 * _thumbRoom);
    final t = ((at.dy - _thumbRoom) / travel).clamp(0.0, 1.0);
    widget.onChanged(max - t * 2 * max);
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final value = musicDbLabel(widget.value, unit: false);
    return Focus(
      focusNode: widget.node,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) {
          widget.onFocus();
          Scrollable.ensureVisible(context,
              alignment: 0.5,
              duration: Duration.zero,
              alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
        }
      },
      child: Semantics(
        slider: true,
        label: widget.label,
        value: musicDbLabel(widget.value),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: _focused ? accent : Colors.transparent, width: 2.5),
            color: _focused ? accent.withValues(alpha: 0.10) : null,
          ),
          child: Column(children: [
            SizedBox(
              height: _valueHeight - 2.5,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(value,
                      style: TextStyle(
                          fontSize: 12,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: _focused
                              ? Colors.white
                              : widget.enabled
                                  ? Colors.white70
                                  : Colors.white38)),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _setFrom(d.localPosition, c.maxHeight),
                  onVerticalDragStart: (d) =>
                      _setFrom(d.localPosition, c.maxHeight),
                  onVerticalDragUpdate: (d) =>
                      _setFrom(d.localPosition, c.maxHeight),
                  child: CustomPaint(
                    size: Size(c.maxWidth, c.maxHeight),
                    painter: _TrackPainter(
                      value: widget.value,
                      accent: accent,
                      enabled: widget.enabled,
                      focused: _focused,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: _labelHeight - 2.5,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(widget.label,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: _focused ? Colors.white : MusicStyle.muted)),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  _TrackPainter({
    required this.value,
    required this.accent,
    required this.enabled,
    required this.focused,
  });

  final double value;
  final Color accent;
  final bool enabled;
  final bool focused;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final top = _yOf(MusicSound.maxDb, size.height);
    final bottom = _yOf(-MusicSound.maxDb, size.height);
    final zero = _yOf(0, size.height);
    final at = _yOf(value, size.height);
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(x, top), Offset(x, bottom),
        line..color = Colors.white.withValues(alpha: 0.14));
    canvas.drawLine(
        Offset(x - 7, zero),
        Offset(x + 7, zero),
        Paint()
          ..strokeWidth = 1.5
          ..color = Colors.white24);
    if (value != 0) {
      canvas.drawLine(Offset(x, zero), Offset(x, at),
          line..color = enabled ? accent : Colors.white38);
    }
    canvas.drawCircle(
        Offset(x, at),
        focused ? 9 : 7.5,
        Paint()
          ..color =
              focused ? accent : (enabled ? Colors.white : Colors.white54));
    if (focused) {
      canvas.drawCircle(
          Offset(x, at),
          9,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.value != value ||
      old.accent != accent ||
      old.enabled != enabled ||
      old.focused != focused;
}

/// The curve the bands make (what the filters do, overlaps included), drawn
/// behind the sliders: the bands are an octave apart, so octaves from
/// 31.25 Hz land on the columns' centres.
class _CurvePainter extends CustomPainter {
  _CurvePainter({required this.bands, required this.color});

  final List<double> bands;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final col = size.width / musicEqBands.length;
    final zero = _yOf(0, size.height);
    final path = Path();
    const steps = 120;
    for (var i = 0; i <= steps; i++) {
      final x = size.width * i / steps;
      final hz = 31.25 * math.pow(2, (x - col / 2) / col).toDouble();
      final y = _yOf(MusicSound.responseDb(bands, hz), size.height)
          .clamp(0.0, size.height);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    final fill = Path.from(path)
      ..lineTo(size.width, zero)
      ..lineTo(0, zero)
      ..close();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.10));
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: 0.75));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.color != color || !listEquals(old.bands, bands);
}
