import 'dart:async';
import 'dart:ui' as ui show Image, PictureRecorder;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'ink_layer.dart';

Future<T?> showGlassMenu<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) {
  final frost = GlassFrost.capture(context);
  return frost.during(showDialog<T>(
    context: context,
    builder: (context) => frost.scope(builder(context)),
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor ?? Colors.black38,
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
  ));
}

class GlassFrost {
  GlassFrost._();

  static const _scale = 0.2;
  static const _sigma = 12 * _scale;

  final ValueNotifier<_Frost?> _frost = ValueNotifier(null);
  bool _closed = false;

  static GlassFrost capture(BuildContext context) {
    final frost = GlassFrost._();
    if (GlassBlur.live) frost._start(context);
    return frost;
  }

  void _start(BuildContext context) {
    try {
      final screen = MediaQuery.maybeSizeOf(context);
      RenderRepaintBoundary? page;
      RenderObject? r = context.findRenderObject();

      while (r != null) {
        if (r is RenderRepaintBoundary &&
            r.attached &&
            r.hasSize &&
            (screen == null ||
                (r.size.width >= screen.width - 1 &&
                    r.size.height >= screen.height - 1))) {
          page = r;
        }
        r = r.parent;
      }
      if (page == null) return;
      if (kDebugMode && page.debugNeedsPaint) return;

      final onScreen = MatrixUtils.transformRect(
          page.getTransformTo(null), Offset.zero & page.size);
      unawaited(page.toImage(pixelRatio: _scale).then((raw) async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawImage(
            raw,
            Offset.zero,
            Paint()
              ..imageFilter = ImageFilter.blur(
                  sigmaX: _sigma, sigmaY: _sigma, tileMode: TileMode.clamp));
        final picture = recorder.endRecording();
        final image = await picture.toImage(raw.width, raw.height);
        picture.dispose();
        raw.dispose();
        if (_closed) {
          image.dispose();
          return;
        }
        _frost.value = _Frost(image, onScreen);
      }).catchError((Object _) {}));
    } catch (_) {

    }
  }

  Widget scope(Widget child) => _FrostOwner(
      onDispose: _release,
      child: _GlassFrostScope._(frost: _frost, child: child));

  Future<T?> during<T>(Future<T?> menu) =>
      menu.whenComplete(() => _closed = true);

  void _release() {
    _closed = true;
    final image = _frost.value?.image;
    _frost.value = null;
    image?.dispose();
  }
}

class _FrostOwner extends StatefulWidget {
  const _FrostOwner({required this.onDispose, required this.child});
  final VoidCallback onDispose;
  final Widget child;

  @override
  State<_FrostOwner> createState() => _FrostOwnerState();
}

class _FrostOwnerState extends State<_FrostOwner> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Frost {
  const _Frost(this.image, this.rect);
  final ui.Image image;

  final Rect rect;
}

class _GlassFrostScope extends InheritedWidget {
  const _GlassFrostScope._({required this.frost, required super.child});
  final ValueListenable<_Frost?> frost;

  @override
  bool updateShouldNotify(_GlassFrostScope oldWidget) =>
      frost != oldWidget.frost;
}

class _FrostPainter extends CustomPainter {
  _FrostPainter(this.frost, this.box, {this.dim}) : super(repaint: frost);
  final ValueListenable<_Frost?> frost;
  final RenderBox? Function() box;

  final Color? dim;

  @override
  void paint(Canvas canvas, Size size) {
    final f = frost.value;
    final b = box();
    if (f == null || b == null || !b.attached) return;

    final global =
        MatrixUtils.transformRect(b.getTransformTo(null), Offset.zero & size);
    final sx = f.image.width / f.rect.width;
    final sy = f.image.height / f.rect.height;
    final src = Rect.fromLTRB(
        (global.left - f.rect.left) * sx,
        (global.top - f.rect.top) * sy,
        (global.right - f.rect.left) * sx,
        (global.bottom - f.rect.top) * sy);
    canvas.drawImageRect(f.image, src, Offset.zero & size,
        Paint()..filterQuality = FilterQuality.low);
    if (dim != null) canvas.drawRect(Offset.zero & size, Paint()..color = dim!);
  }

  @override
  bool shouldRepaint(_FrostPainter old) => old.frost != frost;
}

class _FrostedBackdrop extends StatefulWidget {
  const _FrostedBackdrop({required this.child, this.dim});
  final Widget child;
  final Color? dim;

  @override
  State<_FrostedBackdrop> createState() => _FrostedBackdropState();
}

class _FrostedBackdropState extends State<_FrostedBackdrop> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_GlassFrostScope>();

    if (scope == null || !GlassBlur.live) return widget.child;
    return CustomPaint(
      key: _key,
      painter: _FrostPainter(scope.frost,
          () => _key.currentContext?.findRenderObject() as RenderBox?,
          dim: widget.dim),
      child: widget.child,
    );
  }
}

class GlassMenuSurface extends StatelessWidget {
  const GlassMenuSurface({super.key, required this.child, this.radius = 20});

  final Widget child;
  final double radius;

  static ThemeData? _menuThemeFor, _menuTheme;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassMenuScope>() != null;

  static bool quietRows(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassMenuScope>()?.quiet ??
      false;

  static Decoration rowDecoration(BuildContext context,
      {required bool focused,
      bool selected = false,
      double radius = 10,
      bool quiet = false}) {
    final accent = Theme.of(context).colorScheme.primary;
    final lit = focused || selected;
    if (FocusLook.of(context)) {

      final shape = BorderRadius.circular(radius);
      if (focused) return FocusLook.row(shape, width: 2);
      final idle = BoxDecoration(
          borderRadius: shape,
          border: Border.all(color: Colors.transparent, width: 2));
      return selected ? FocusLook.selectedBar(accent, base: idle) : idle;
    }
    if (quiet && !lit) {

      return BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: Colors.transparent, width: 2));
    }
    return RefinedFinish.decorate(
        context,
        BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: lit ? 0.16 : 0.045),
              accent.withValues(alpha: lit ? 0.16 : 0.018),
              Colors.black.withValues(alpha: 0.06),
            ],
          ),
          border: Border.all(
              color: focused ? accent : Colors.white.withValues(alpha: 0.08),
              width: 2),
        ),
        focused: focused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderRadius = BorderRadius.circular(radius);
    Color readableAccent(Color color) {
      if (theme.brightness != Brightness.light ||
          color.computeLuminance() >= 0.18) {
        return color;
      }
      final hsl = HSLColor.fromColor(color);
      return hsl.withLightness(hsl.saturation < 0.05 ? 1 : 0.72).toColor();
    }

    final accent = readableAccent(theme.colorScheme.primary);

    final frosted = GlassBlur.live &&
        context.getInheritedWidgetOfExactType<_GlassFrostScope>() != null;

    final menuTheme = identical(theme, _menuThemeFor)
        ? _menuTheme!
        : _menuTheme = theme.copyWith(
            colorScheme: theme.colorScheme.copyWith(
              brightness: Brightness.dark,
              primary: accent,
              onPrimary: ThemeData.estimateBrightnessForColor(accent) ==
                      Brightness.light
                  ? Colors.black
                  : Colors.white,
              primaryContainer:
                  readableAccent(theme.colorScheme.primaryContainer),
              secondary: readableAccent(theme.colorScheme.secondary),
              tertiary: readableAccent(theme.colorScheme.tertiary),
              surface: const Color(0xFF17191F),
              onSurface: Colors.white,
              onSurfaceVariant: Colors.white70,
            ),
            textTheme: theme.textTheme
                .apply(bodyColor: Colors.white, displayColor: Colors.white),
            iconTheme: theme.iconTheme.copyWith(color: Colors.white70),
            disabledColor: Colors.white38,
            dividerColor: Colors.white12,
          );
    _menuThemeFor = theme;
    return _GlassMenuScope(
      child: Theme(
        data: menuTheme,
        child: RefinedFinishBackdrop(
          translucent: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,

              boxShadow: GlassBlur.shadows(GlassBlur.live
                  ? const [
                      BoxShadow(
                          color: Colors.black54,
                          blurRadius: 28,
                          offset: Offset(0, 10)),
                    ]
                  : null),
            ),
            child: ClipRRect(
              borderRadius: borderRadius,
              child: _FrostedBackdrop(

                child: ColoredBox(
                  color: frosted ? Colors.transparent : const Color(0xEB0D1016),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Ink(
                      decoration: BoxDecoration(
                        borderRadius: borderRadius,
                        border: Border.all(color: Colors.white24),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.white.withValues(alpha: 0.15),
                            accent.withValues(alpha: 0.045),
                            Colors.black.withValues(alpha: 0.10),
                          ],
                          stops: const [0, 0.35, 1],
                        ),
                      ),

                      child: RepaintBoundary(child: child),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassMenuScope extends InheritedWidget {
  const _GlassMenuScope({required super.child, this.quiet = false});
  final bool quiet;
  @override
  bool updateShouldNotify(_GlassMenuScope oldWidget) =>
      quiet != oldWidget.quiet;
}

class GlassRowScope extends StatelessWidget {
  const GlassRowScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _GlassMenuScope(quiet: true, child: child);
}

class GlassFocusFrame extends StatefulWidget {
  const GlassFocusFrame({super.key, required this.child, this.radius = 10});

  final Widget child;
  final double radius;

  @override
  State<GlassFocusFrame> createState() => _GlassFocusFrameState();
}

class _GlassFocusFrameState extends State<GlassFocusFrame> {
  bool _focused = false;
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _node.hasFocus != _focused) {
        setState(() => _focused = _node.hasFocus);
      }
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) {
          if (f != _focused) setState(() => _focused = f);
        },
        child: Container(
          decoration: GlassMenuSurface.rowDecoration(context,
              focused: _focused, radius: widget.radius, quiet: true),
          child: InkLayer(child: widget.child),
        ),
      );
}

class GlassPanel extends StatelessWidget {
  const GlassPanel(
      {super.key,
      required this.child,
      this.radius = 20,
      this.padding,
      this.blur = false,
      this.dim});

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  final bool blur;

  final Color? dim;

  static const _base = Color(0xBF0D1016);

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final borderRadius = BorderRadius.circular(radius);
    Widget glass = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(color: Colors.white24),

        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(Colors.white.withValues(alpha: 0.12), _base),
            Color.alphaBlend(accent.withValues(alpha: 0.04), _base),
            Color.alphaBlend(Colors.black.withValues(alpha: 0.10), _base),
          ],
          stops: const [0, 0.35, 1],
        ),
      ),
      child: Material(
        type: MaterialType.transparency,

        child: RepaintBoundary(
            child: padding == null
                ? child
                : Padding(padding: padding!, child: child)),
      ),
    );
    if (blur) glass = _FrostedBackdrop(dim: dim, child: glass);
    return RefinedFinishBackdrop(
      translucent: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: GlassBlur.shadows(const [
            BoxShadow(
                color: Colors.black45, blurRadius: 24, offset: Offset(0, 8)),
          ]),
        ),
        child: ClipRRect(borderRadius: borderRadius, child: glass),
      ),
    );
  }
}

class GlassMenuDialog extends StatelessWidget {
  const GlassMenuDialog({
    super.key,
    this.title,
    this.children,
    this.content,
    this.actions,
    this.titlePadding = const EdgeInsets.fromLTRB(20, 18, 20, 12),
    this.contentPadding = const EdgeInsets.fromLTRB(8, 8, 8, 12),
    this.actionsPadding = const EdgeInsets.fromLTRB(12, 0, 12, 12),
    this.insetPadding =
        const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    this.alignment,
    this.maxWidth = 560,
    this.scrollable = true,
  })  : assert(children == null || content == null),
        child = null;

  const GlassMenuDialog.custom({
    super.key,
    required this.child,
    this.insetPadding =
        const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    this.alignment,
    this.maxWidth = 760,
  })  : title = null,
        children = null,
        content = null,
        actions = null,
        titlePadding = EdgeInsets.zero,
        contentPadding = EdgeInsets.zero,
        actionsPadding = EdgeInsets.zero,
        scrollable = false;

  final Widget? title;
  final List<Widget>? children;
  final Widget? content;
  final List<Widget>? actions;
  final Widget? child;
  final EdgeInsetsGeometry titlePadding, contentPadding, actionsPadding;
  final EdgeInsets insetPadding;
  final AlignmentGeometry? alignment;
  final double maxWidth;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final body = content ??
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children ?? const [],
        );
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      alignment: alignment,
      insetPadding: insetPadding,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: maxWidth,
            maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: GlassMenuSurface(
          child: child ??
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (title != null) ...[
                    Padding(
                      padding: titlePadding,
                      child: Semantics(
                        namesRoute: true,
                        child: DefaultTextStyle.merge(
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w800),
                          child: title!,
                        ),
                      ),
                    ),
                    const Divider(height: 1, color: Colors.white12),
                  ],
                  if (content != null || children != null)
                    Flexible(
                      child: Padding(
                        padding: contentPadding,
                        child: scrollable
                            ? SingleChildScrollView(child: body)
                            : body,
                      ),
                    ),
                  if (actions?.isNotEmpty ?? false)
                    Padding(
                      padding: actionsPadding,
                      child: OverflowBar(
                        alignment: MainAxisAlignment.end,
                        spacing: 8,
                        overflowSpacing: 8,
                        children: actions!,
                      ),
                    ),
                ],
              ),
        ),
      ),
    );
  }
}
