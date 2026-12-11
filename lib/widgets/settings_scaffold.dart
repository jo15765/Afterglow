import 'baked_backdrop.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../utils/refined_finish.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'glass_menu.dart';
import 'tv_app_bar_button.dart';
import 'tv_menu_tile.dart';
import '../l10n/l10n.dart';
import '../services/app_preferences.dart';
import '../services/device_memory_service.dart';
import '../services/home_wallpaper.dart';
import '../utils/desktop_platform.dart';
import '../utils/reveal_on_screen.dart';

class SettingsScaffold extends StatelessWidget {
  const SettingsScaffold(
      {super.key,
      required this.title,
      required this.body,
      this.backFocusNode,
      this.actions,
      this.bottom,
      this.panel = true,
      this.wide = false});

  final String title;
  final Widget body;
  final FocusNode? backFocusNode;
  final List<Widget>? actions;

  final PreferredSizeWidget? bottom;

  final bool panel;

  final bool wide;

  static const panelWidth = 760.0;

  static bool get compact => DeviceTypeService.television || isDesktopTarget;

  static final _glassThemes = Expando<List<ThemeData?>>();

  static ThemeData _glassFor(ThemeData theme, bool compact) {
    final cached = _glassThemes[theme] ??= List<ThemeData?>.filled(2, null);
    return cached[compact ? 1 : 0] ??= glassTheme(theme, compact: compact);
  }

  static ThemeData glassTheme(ThemeData theme, {bool compact = false}) {
    final scheme = theme.colorScheme;
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width));
    return theme.copyWith(
      focusColor: Colors.white.withValues(alpha: 0.10),
      hoverColor: Colors.white.withValues(alpha: 0.05),
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        enabledBorder: border(Colors.white24, 1),
        focusedBorder: border(scheme.primary, 2),
        isDense: compact ? true : null,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12)
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (SettingsFloating.of(context)) return _buildFloating(context);
    final glass = compact && panel;
    return Theme(
      data: _glassFor(Theme.of(context), compact),
      child: Stack(
        children: [
          const Positioned.fill(
              child: RepaintBoundary(child: SettingsBackdrop())),
          Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,

              leading: Builder(
                builder: (context) => ModalRoute.of(context)?.canPop ?? false
                    ? Center(
                        child: TvAppBarButton.icon(
                          focusNode: backFocusNode,
                          icon: Icons.arrow_back,
                          tooltip: tr('Back'),
                          onTap: () => Navigator.of(context).pop(),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              title: Text(title),
              actions: actions,
              bottom: bottom,
            ),

            body: SafeArea(
              top: false,
              child: GlassRowScope(
                child: compact
                    ? CompactMenus(
                        child: CompactMenus.listTheme(context,
                            child: glass ? _floating(body) : body))
                    : body,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _floating(Widget body) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxWidth: wide ? double.infinity : panelWidth),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
            child: SizedBox(
                width: double.infinity, child: GlassPanel(child: body)),
          ),
        ),
      );

  Widget _buildFloating(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    return Theme(
      data: _glassFor(Theme.of(context), compact),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: wide ? 900 : floatingWidth,
                maxHeight: size.height * 0.9),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: GlassPanel(
                blur: true,
                dim: floatingBarrier,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 12, 2),
                      child: Row(children: [
                        if (canPop)
                          TvAppBarButton.icon(
                            focusNode: backFocusNode,
                            icon: Icons.arrow_back,
                            tooltip: tr('Back'),
                            onTap: () => Navigator.of(context).maybePop(),
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w700)),
                        ),
                        ...?actions,
                      ]),
                    ),
                    Flexible(
                      child: GlassRowScope(
                        child: CompactMenus(

                          child: CompactMenus.listTheme(context,
                              child: RevealListEnd(child: body)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const floatingWidth = 680.0;

  static const floatingBarrier = Colors.black54;
}

class SettingsFloating extends InheritedWidget {
  const SettingsFloating({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsFloating>() != null;

  @override
  bool updateShouldNotify(SettingsFloating oldWidget) => false;
}

Future<T?> openSettingsPage<T>(BuildContext context, WidgetBuilder builder,
    {bool floating = false}) {
  final navigator = Navigator.of(context);
  if (!floating || !SettingsScaffold.compact) {
    return navigator.push<T>(MaterialPageRoute(builder: builder));
  }

  final frost = GlassFrost.capture(context);
  return frost.during(navigator.push<T>(PageRouteBuilder<T>(
    opaque: false,
    barrierDismissible: true,
    barrierColor: SettingsScaffold.floatingBarrier,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: const Duration(milliseconds: 180),
    reverseTransitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (_, __, ___) =>
        frost.scope(SettingsFloating(child: Builder(builder: builder))),
    transitionsBuilder: (_, animation, __, child) {
      final curve =
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curve,
        child: ScaleTransition(
            scale: Tween(begin: 0.96, end: 1.0).animate(curve), child: child),
      );
    },
  )));
}

class SettingsBackdrop extends StatefulWidget {
  const SettingsBackdrop({super.key});

  static Future<ui.Image> blurred(Uint8List bytes, {double sigma = 1}) async {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 160);
    final source = (await codec.getNextFrame()).image;
    codec.dispose();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(
        source,
        Offset.zero,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
              sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp));
    final picture = recorder.endRecording();
    final image = await picture.toImage(source.width, source.height);
    picture.dispose();
    source.dispose();
    return image;
  }

  @override
  State<SettingsBackdrop> createState() => _SettingsBackdropState();
}

class _SettingsBackdropState extends State<SettingsBackdrop> {
  static String? _cachedFor;
  static ui.Image? _cached;
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    HomeWallpaper.instance.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    HomeWallpaper.instance.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final viewer = context.read<AppPreferences?>()?.storage.getActiveViewerId();
    if (viewer == null) return;
    final key = '$viewer#${HomeWallpaper.instance.changes.value}';
    if (_cachedFor == key) {
      if (_image != _cached) setState(() => _image = _cached);
      return;
    }
    final bytes = await HomeWallpaper.instance.load(viewer);
    ui.Image? image;
    if (bytes != null) {
      try {
        image = _dimmed(await SettingsBackdrop.blurred(bytes));
      } catch (e) {
        debugPrint('SettingsBackdrop: wallpaper failed: $e');
      }
    }
    _cachedFor = key;
    _cached = image;
    if (mounted && image != _image) setState(() => _image = image);
  }

  static ui.Image _dimmed(ui.Image source) {
    final w = source.width, h = source.height;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawImage(source, Offset.zero, Paint())
      ..drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()..color = const Color(0x80000000));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    source.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final image = _image;
    if (image != null) {
      return RepaintBoundary(
        child: RawImage(
          image: image,
          fit: BoxFit.cover,

          filterQuality: FilterQuality.low,
        ),
      );
    }
    return BakedBackdrop(layers: [
      BoxDecoration(
        color: Colors.black,
        gradient: RadialGradient(
          center: const Alignment(-0.8, -0.9),
          radius: 1.7,
          colors: [
            Color.alphaBlend(
                scheme.primary.withValues(alpha: 0.16), Colors.black),
            Color.alphaBlend(
                scheme.secondary.withValues(alpha: 0.05), Colors.black),
            Colors.black,
          ],
          stops: const [0, 0.5, 1],
        ),
      ),
    ]);
  }
}

class SettingsGradientBackground extends StatelessWidget {
  const SettingsGradientBackground({super.key});

  @override
  Widget build(BuildContext context) => const _SettingsGradientBackground();
}

class _SettingsGradientBackground extends StatelessWidget {
  const _SettingsGradientBackground();

  @override
  Widget build(BuildContext context) {

    if (!RefinedFinish.of(context)) {
      return const ColoredBox(color: Colors.black);
    }
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
        decoration: BoxDecoration(
            color: Colors.black,
            gradient: RadialGradient(
                center: const Alignment(-0.75, -0.8),
                radius: 1.65,
                colors: [
                  Color.alphaBlend(
                      scheme.primary.withValues(alpha: 0.14), Colors.black),
                  Color.alphaBlend(
                      scheme.secondary.withValues(alpha: 0.035), Colors.black),
                  Colors.black
                ],
                stops: const [
                  0,
                  0.5,
                  1
                ])));
  }
}
