import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/storage_service.dart';
import 'hold_to_activate.dart';

class PlayerOptionsOrder {
  PlayerOptionsOrder._();

  static final ValueNotifier<String?> moving = ValueNotifier(null);

  static bool get isMoving => moving.value != null;

  static void endMove() => moving.value = null;

  static final _rows = <_ReorderableOptionTilesState>[];

  static bool activate(String id) {
    for (final row in _rows.reversed.toList()) {
      if (row._activate(id)) return true;
    }
    return false;
  }

  static List<T> arrange<T>(
    List<T> items,
    String Function(T) idOf,
    List<String> saved,
  ) {
    if (saved.isEmpty) return items;
    final rank = {for (final (i, id) in saved.indexed) id: i};
    final result = [
      for (final item in items)
        if (rank.containsKey(idOf(item))) item,
    ]..sort((a, b) => rank[idOf(a)]!.compareTo(rank[idOf(b)]!));
    for (final (i, item) in items.indexed) {
      if (rank.containsKey(idOf(item))) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = result.indexOf(items[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      result.insert(at, item);
    }
    return result;
  }

  static List<String> merge(List<String> shown, List<String> saved) {
    final result = [...shown];
    for (final (i, id) in saved.indexed) {
      if (result.contains(id)) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = result.indexOf(saved[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      result.insert(at, id);
    }
    return result;
  }
}

class ReorderableOptionTiles extends StatefulWidget {
  const ReorderableOptionTiles({
    super.key,
    required this.tiles,
    this.active = true,
    this.onActivity,
  });

  final List<(String, Widget)> tiles;

  final bool active;

  final VoidCallback? onActivity;

  @override
  State<ReorderableOptionTiles> createState() => _ReorderableOptionTilesState();
}

class _ReorderableOptionTilesState extends State<ReorderableOptionTiles> {
  StorageService? _storage;
  List<String> _order = const [];

  @override
  void initState() {
    super.initState();
    try {
      _storage = context.read<StorageService>();
    } on ProviderNotFoundException {
      _storage = null;
    }
    _order = _storage?.getPlayerOptionsOrder() ?? const [];
    PlayerOptionsOrder.moving.addListener(_changed);
    PlayerOptionsOrder._rows.add(this);
  }

  @override
  void didUpdateWidget(ReorderableOptionTiles old) {
    super.didUpdateWidget(old);
    if (!widget.active && PlayerOptionsOrder.isMoving) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => PlayerOptionsOrder.endMove(),
      );
    }
  }

  @override
  void dispose() {
    PlayerOptionsOrder._rows.remove(this);
    PlayerOptionsOrder.moving.removeListener(_changed);
    if (PlayerOptionsOrder.isMoving) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => PlayerOptionsOrder.endMove(),
      );
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<(String, Widget)> get _arranged =>
      PlayerOptionsOrder.arrange(widget.tiles, (t) => t.$1, _order);

  void _move(int delta) {
    widget.onActivity?.call();
    final id = PlayerOptionsOrder.moving.value;
    if (id == null) return;
    final ids = [for (final t in _arranged) t.$1];
    final i = ids.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= ids.length) return;
    ids
      ..removeAt(i)
      ..insert(j, id);
    setState(() => _order = PlayerOptionsOrder.merge(ids, _order));
    _storage?.setPlayerOptionsOrder(_order);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, duration: Duration.zero);
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!PlayerOptionsOrder.isMoving) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final arrow = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
    final back =
        key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape;
    if (!arrow && !back) return KeyEventResult.ignored;
    if (event is KeyUpEvent) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.arrowLeft) _move(-1);
    if (key == LogicalKeyboardKey.arrowRight) _move(1);
    if (back) PlayerOptionsOrder.endMove();

    return KeyEventResult.handled;
  }

  final _tileKeys = <String, GlobalKey>{};

  bool _activate(String id) {
    final tile = _tileKeys[id]?.currentContext;
    if (tile == null) return false;
    BuildContext? target;
    void find(Element e) {
      if (target != null) return;
      if (e.widget is Actions) {
        e.visitChildren((child) => target ??= child);
        return;
      }
      e.visitChildren(find);
    }

    (tile as Element).visitChildren(find);
    final at = target;
    if (at == null) return false;
    final action = Actions.maybeFind<ActivateIntent>(at);
    if (action == null || !action.isEnabled(const ActivateIntent())) {
      return false;
    }
    Actions.invoke(at, const ActivateIntent());
    return true;
  }

  static void _activateFocused() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null) Actions.maybeInvoke(ctx, const ActivateIntent());
  }

  @override
  Widget build(BuildContext context) {
    final moving = PlayerOptionsOrder.moving.value;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (id, tile) in _arranged)
            KeyedSubtree(
              key: ValueKey('option:$id'),
              child: HoldToActivate(
                onTap: () {
                  if (PlayerOptionsOrder.isMoving) {
                    PlayerOptionsOrder.endMove();
                  } else {
                    _activateFocused();
                  }
                },
                onHold: () {
                  if (PlayerOptionsOrder.isMoving) return;
                  widget.onActivity?.call();
                  PlayerOptionsOrder.moving.value = id;
                },
                child: _MoveFrame(
                    moving: moving == id,
                    child: KeyedSubtree(
                        key: _tileKeys.putIfAbsent(id, GlobalKey.new),
                        child: tile)),
              ),
            ),
        ],
      ),
    );
  }
}

class _MoveFrame extends StatelessWidget {
  const _MoveFrame({required this.moving, required this.child});

  final bool moving;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: moving ? Colors.amber : Colors.transparent,
          width: 2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Visibility(
            visible: moving,
            maintainSize: false,
            child: const Icon(Icons.chevron_left, color: Colors.amber),
          ),
          child,
          Visibility(
            visible: moving,
            maintainSize: false,
            child: const Icon(Icons.chevron_right, color: Colors.amber),
          ),
        ],
      ),
    );
  }
}
