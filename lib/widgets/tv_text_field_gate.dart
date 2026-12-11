import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import '../services/device_defaults.dart';
import '../utils/desktop_platform.dart';
import '../utils/reveal_on_screen.dart';

class FocusNodeOwner extends StatefulWidget {
  const FocusNodeOwner({super.key, required this.builder});

  final Widget Function(BuildContext context, FocusNode node) builder;

  @override
  State<FocusNodeOwner> createState() => _FocusNodeOwnerState();
}

class _FocusNodeOwnerState extends State<FocusNodeOwner> {
  final _node = FocusNode(debugLabel: 'gated-text-field');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _node);
}

class TvTextFieldGate extends StatefulWidget {
  const TvTextFieldGate({
    super.key,
    required this.focusNode,
    required this.builder,
  });

  final FocusNode focusNode;
  final Widget Function(BuildContext context, bool readOnly) builder;

  static final _editors = <FocusNode, _TvTextFieldGateState>{};

  static bool isEditing(FocusNode? node) =>
      !_fullScreenKeyboard && (_editors[node]?._typing ?? false);

  @visibleForTesting
  static bool? debugFullScreenKeyboard;

  static bool get _fullScreenKeyboard => debugFullScreenKeyboard ?? isAppleTv;

  static Future<bool?> _keyboardShown() async {
    final fake = debugKeyboardShown;
    if (fake != null) return fake();
    try {
      return await const MethodChannel('com.nox.nox_iptv/device_type')
          .invokeMethod<bool>('keyboardShown');
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static Future<bool?> Function()? debugKeyboardShown;

  @visibleForTesting
  static bool? debugFireOs;

  static void stopEditing(FocusNode node) => _editors[node]?._stopTyping();

  @override
  State<TvTextFieldGate> createState() => _TvTextFieldGateState();
}

class TvNavigationActivator extends SingleActivator {
  const TvNavigationActivator(super.trigger);

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      !TvTextFieldGate.isEditing(FocusManager.instance.primaryFocus) &&
      super.accepts(event, state);
}

class _TvTextFieldGateState extends State<TvTextFieldGate>
    with WidgetsBindingObserver {
  bool _typing = false;

  final Set<LogicalKeyboardKey> _openingKeys = {};

  DateTime? _holdFocusUntil;

  bool _keyboardShown = false;

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  bool get _canRecover =>
      mounted && _foreground && (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
    TvTextFieldGate._editors[widget.focusNode] = this;
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() {
    if (!_typing || !mounted) return;
    final view = View.maybeOf(context);
    if (view == null) return;
    final inset = view.viewInsets.bottom;
    if (inset > 0) {
      _keyboardShown = true;
      return;
    }
    if (!_keyboardShown) return;

    if (!widget.focusNode.hasFocus &&
        (_openingKeys.isNotEmpty ||
            (_holdFocusUntil != null &&
                DateTime.now().isBefore(_holdFocusUntil!)))) {
      _keyboardShown = false;
      return;
    }

    if (!_isFireOs && !TvTextFieldGate._fullScreenKeyboard) {
      unawaited(_keepTypingIfKeyboardUp());
      return;
    }
    _endTypingFromInset();
  }

  Future<void> _keepTypingIfKeyboardUp() async {
    final shown = await TvTextFieldGate._keyboardShown();
    if (!mounted || !_typing) return;
    if (shown == true) {
      _keyboardShown = false;
      return;
    }
    _endTypingFromInset();
  }

  void _endTypingFromInset() {
    _keyboardShown = false;
    if (!_typing) return;
    setState(() => _typing = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canRecover) return;
      final now = FocusManager.instance.primaryFocus;
      if (now == null || now is FocusScopeNode) {
        widget.focusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(TvTextFieldGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocus);
      if (TvTextFieldGate._editors[oldWidget.focusNode] == this) {
        TvTextFieldGate._editors.remove(oldWidget.focusNode);
      }
      TvTextFieldGate._editors[widget.focusNode] = this;
      _rehide?.cancel();
      _typing = false;
      _openingKeys.clear();
      _holdFocusUntil = null;
      _keyboardShown = false;
      widget.focusNode.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    _rehide?.cancel();
    widget.focusNode.removeListener(_onFocus);
    if (TvTextFieldGate._editors[widget.focusNode] == this) {
      TvTextFieldGate._editors.remove(widget.focusNode);
    }
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _rehide?.cancel();
    if (_typing) _log('$state while typing');

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _keyboardShown = false;

      if (TvTextFieldGate._fullScreenKeyboard) return;
      if (_typing && mounted) setState(() => _typing = false);
    }
  }

  void _log(String what) {
    if (TvTextFieldGate._fullScreenKeyboard) debugPrint('TextGate: $what');
  }

  void _stopTyping() {
    if (!_typing) return;
    _keyboardShown = false;
    _rehide?.cancel();
    setState(() => _typing = false);
    if (_canRecover) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      if (!_isFireOs) _hideAgainLater();
    }
  }

  Future<void> _checkClosed(TraversalDirection arrow) async {
    final shown = await TvTextFieldGate._keyboardShown();
    if (shown != false || !_typing || !_canRecover) return;
    if (!widget.focusNode.hasPrimaryFocus) return;
    debugPrint('TextGate: keyboard closed without telling the app, '
        'typing ended: ${arrow.name}');
    _keyboardGone(arrow);
  }

  void _keyboardGone(TraversalDirection direction) {
    _log('typing ended: ${direction.name}');
    _keyboardShown = false;
    _rehide?.cancel();
    setState(() => _typing = false);
    _move(direction);
  }

  void _onFocus() {
    if (widget.focusNode.hasFocus) {
      _revealWhole();
      return;
    }
    if (_retainFocus) {

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_canRecover || !_retainFocus) return;
        if (!widget.focusNode.hasFocus) widget.focusNode.requestFocus();
      });
      return;
    }
    _openingKeys.clear();
    _holdFocusUntil = null;
    if (!_typing) return;
    _log('typing ended: focus left');
    _keyboardShown = false;
    setState(() => _typing = false);
    if (!_isFireOs && _canRecover) _hideAgainLater();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canRecover) return;
      final now = FocusManager.instance.primaryFocus;
      if (now == null || now is FocusScopeNode) {
        widget.focusNode.requestFocus();
      }
    });
  }

  void _revealWhole() {
    if (!mounted || !context.read<AppPreferences>().isTelevision) return;
    revealOnScreenSoon(context, whileFocused: widget.focusNode);
  }

  bool _isOpenKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.gameButtonA ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter;

  bool get _retainFocus {
    if (!_typing) return false;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    if (pressed.any(_arrows.containsKey)) return false;
    if (_openingKeys.isNotEmpty) return true;
    final until = _holdFocusUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _startTyping() {
    _rehide?.cancel();
    _keyboardShown = (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;
    _log('typing');
    if (_typing) return;
    setState(() => _typing = true);
  }

  String? _glyph(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return null;
    }
    final raw = event.character;
    if (raw != null && raw.length == 1) {
      final code = raw.codeUnitAt(0);
      if (code >= 32) return raw;
    }
    final label = event.logicalKey.keyLabel;
    if (label.length != 1) return null;
    final letter = label.toLowerCase() != label.toUpperCase();
    if (!letter) return label;
    return keys.isShiftPressed ? label.toUpperCase() : label.toLowerCase();
  }

  EditableTextState? _field() {
    EditableTextState? found;
    void walk(Element element) {
      if (found != null) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        found = element.state as EditableTextState;
        return;
      }
      element.visitChildren(walk);
    }

    context.visitChildElements(walk);
    return found;
  }

  bool _putCharacter(KeyEvent event) {
    final text = _glyph(event);
    if (text == null) return false;
    final field = _field();
    if (field == null) return false;
    if (!_typing) _startTyping();
    final value = field.textEditingValue;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    final next = value.text.replaceRange(start, end, text);
    field.userUpdateTextEditingValue(
      TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start + text.length),
      ),
      SelectionChangedCause.keyboard,
    );
    return true;
  }

  void _deleteCharacter() {
    final field = _field();
    if (field == null) return;
    final value = field.textEditingValue;
    final selection = value.selection;
    if (!selection.isValid || (selection.isCollapsed && selection.start == 0)) {
      return;
    }
    final start = selection.isCollapsed ? selection.start - 1 : selection.start;
    final end = selection.end;
    final next = value.text.replaceRange(start, end, '');
    field.userUpdateTextEditingValue(
      TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start),
      ),
      SelectionChangedCause.keyboard,
    );
  }

  bool _onKey(KeyEvent event) {
    if (!widget.focusNode.hasFocus) {
      if (event is KeyUpEvent &&
          _openingKeys.remove(event.logicalKey) &&
          _openingKeys.isEmpty) {
        _holdFocusUntil =
            DateTime.now().add(const Duration(milliseconds: 400));
      }
      return false;
    }
    if (!_canRecover) return false;
    if (!context.read<AppPreferences>().isTelevision) return false;
    final key = event.logicalKey;
    if (event is KeyUpEvent) {
      if (!_openingKeys.remove(key)) return false;
      if (_openingKeys.isEmpty) {
        _holdFocusUntil = DateTime.now().add(const Duration(milliseconds: 400));
      }

      return false;
    }
    if (event is KeyRepeatEvent) {
      if (_putCharacter(event)) return true;
      return _openingKeys.contains(key);
    }
    if (event is! KeyDownEvent) return false;
    final ok = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.gameButtonA;
    if (_typing) {
      final arrow = _arrows[key];
      if (arrow != null) {

        if (TvTextFieldGate._fullScreenKeyboard) {
          _keyboardGone(arrow);
        } else if (!_keyboardShown && !_isFireOs) {

          unawaited(_checkClosed(arrow));
        }
        return false;
      }

      if (_isOpenKey(key) &&
          (_openingKeys.isNotEmpty ||
              (_holdFocusUntil != null &&
                  DateTime.now().isBefore(_holdFocusUntil!)))) {
        _openingKeys.add(key);
        return true;
      }
      if (_putCharacter(event)) return true;
      if (key == LogicalKeyboardKey.backspace) {
        _deleteCharacter();
        return true;
      }

      if (!ok) return false;
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return true;
    }
    if (_putCharacter(event)) return true;
    if (!_isOpenKey(key)) return false;

    _openingKeys.add(key);
    _startTyping();
    return true;
  }

  Timer? _rehide;

  void _hideAgainLater() {
    _rehide?.cancel();
    _rehide = Timer(const Duration(milliseconds: 250), () {
      if (!_canRecover || _typing) return;
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    });
  }

  static final _arrows = {
    LogicalKeyboardKey.arrowUp: TraversalDirection.up,
    LogicalKeyboardKey.arrowDown: TraversalDirection.down,
    LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
    LogicalKeyboardKey.arrowRight: TraversalDirection.right,
  };

  static bool get _isFireOs =>
      TvTextFieldGate.debugFireOs ??
      DeviceDefaults.fingerprint.manufacturer.toLowerCase() == 'amazon';

  void _move(TraversalDirection direction) => scheduleMicrotask(() {
        if (_canRecover && !_typing && widget.focusNode.hasPrimaryFocus) {
          widget.focusNode.focusInDirection(direction);
        }
      });

  @override
  Widget build(BuildContext context) {
    if (!context.read<AppPreferences>().isTelevision) {
      return widget.builder(context, false);
    }

    final fullScreenKeyboard = TvTextFieldGate._fullScreenKeyboard;
    return PopScope(
      canPop: !_typing || fullScreenKeyboard,
      onPopInvokedWithResult: (didPop, _) {
        if (!_typing) return;
        if (fullScreenKeyboard) _log('typing ended: Back');

        if (!didPop) _stopTyping();
      },
      child: Actions(
        actions: _typing
            ? const <Type, Action<Intent>>{}
            : {
                ExtendSelectionVerticallyToAdjacentLineIntent:
                    _FieldArrowAction<
                        ExtendSelectionVerticallyToAdjacentLineIntent>(
                  widget.focusNode,
                  (i) => _move(i.forward
                      ? TraversalDirection.down
                      : TraversalDirection.up),
                ),
                ExtendSelectionByCharacterIntent:
                    _FieldArrowAction<ExtendSelectionByCharacterIntent>(
                  widget.focusNode,
                  (i) => _move(i.forward
                      ? TraversalDirection.right
                      : TraversalDirection.left),
                ),
              },
        child: widget.builder(context, !_typing),
      ),
    );
  }
}

class _FieldArrowAction<T extends Intent> extends Action<T> {
  _FieldArrowAction(this._node, this._onInvoke);

  final FocusNode _node;
  final void Function(T intent) _onInvoke;

  @override
  bool isEnabled(T intent) => _node.hasPrimaryFocus;

  @override
  Object? invoke(T intent) {
    _onInvoke(intent);
    return null;
  }
}
