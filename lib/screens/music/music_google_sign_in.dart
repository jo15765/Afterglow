// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/l10n.dart';
import '../../services/music/ytm_account.dart';
import 'music_widgets.dart';

/// Google's own sign-in page in a web view, for V-Musik's YouTube Music
/// account (V-Musik settings, or a TV's "Use your phone" on the phone): the
/// music.youtube.com cookies once the viewer is signed in, as Metrolist and
/// other YouTube Music apps take them. The web view keeps nothing: its
/// cookies (the whole Google session) are wiped as soon as YouTube Music's
/// are read, and when the page closes.
class MusicGoogleSignIn extends StatefulWidget {
  const MusicGoogleSignIn({super.key});

  /// Android (phones and TV boxes) and Windows have a web view; Linux
  /// doesn't (its V-Musik signs in through a phone).
  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  /// The cookies, or null when the viewer closed the page.
  static Future<Map<String, String>?> open(BuildContext context) =>
      Navigator.of(context).push<Map<String, String>>(MaterialPageRoute(
          builder: (_) => const MusicGoogleSignIn(),
          settings: const RouteSettings(name: 'music-google-sign-in')));

  @override
  State<MusicGoogleSignIn> createState() => _MusicGoogleSignInState();
}

class _MusicGoogleSignInState extends State<MusicGoogleSignIn> {
  /// YouTube Music's own Sign in link: Google's sign-in, then back to
  /// music.youtube.com, where the cookies are read.
  static const _start = 'https://accounts.google.com/ServiceLogin'
      '?ltmpl=music&service=youtube&passive=true'
      '&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin'
      '%3Faction_handle_signin%3Dtrue%26next%3Dhttps%253A%252F%252Fmusic.youtube.com%252F';

  WebViewEnvironment? _environment;
  String? _folder;
  String? _agent;
  InAppWebViewController? _controller;
  bool _ready = false;
  bool _done = false;
  bool _cleaned = false;
  double _progress = 0;
  String? _failed;
  final _closeNode = FocusNode(debugLabel: 'music-sign-in-close');

  /// The page's own focus: on Android every key under it goes to the web
  /// view (a remote has to reach Google's fields with the D-pad).
  final _pageNode = FocusNode(debugLabel: 'music-sign-in-page');
  static const _webFocus = MethodChannel('vespertv/webview_focus');

  CookieManager get _cookies =>
      CookieManager.instance(webViewEnvironment: _environment);

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    try {
      if (!MusicGoogleSignIn.supported) throw UnsupportedError('no web view');
      if (Platform.isWindows) {
        if (await WebViewEnvironment.getAvailableVersion() == null) {
          throw StateError('WebView2 unavailable');
        }
        final root = await getApplicationSupportDirectory();
        _folder = '${root.path}${Platform.pathSeparator}ytm_sign_in';
        _environment = await WebViewEnvironment.create(
            settings: WebViewEnvironmentSettings(userDataFolder: _folder));
      }
      // A clean start: nobody's earlier session in the web view.
      await _cookies.deleteAllCookies();
      if (Platform.isAndroid) {
        // Google turns sign-ins away in browsers built into apps by the web
        // view's own mark in its name ("; wv"); the same page in Chrome
        // has none.
        final agent = await InAppWebViewController.getDefaultUserAgent();
        _agent = agent
            .replaceAll('; wv', '')
            .replaceAll(RegExp(r' Version/[\d.]+'), '');
      }
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      debugPrint('Music: sign-in page unavailable (${e.runtimeType})');
      if (!mounted) return;
      setState(
          () => _failed = tr("This device can't show Google's sign-in page."));
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _closeNode.requestFocus());
    }
  }

  /// On music.youtube.com with a finished sign-in: its cookies, then the web
  /// view wiped.
  Future<void> _check(WebUri? url) async {
    if (_done || url == null || url.host != 'music.youtube.com') return;
    final List<Cookie> list;
    try {
      list = await _cookies.getCookies(url: WebUri(YtmSignIn.musicOrigin));
    } catch (_) {
      return;
    }
    final cookies = <String, String>{
      for (final c in list)
        if (c.name.isNotEmpty && c.value != null) c.name: '${c.value}'
    };
    if (_done || !YtmSignIn.signedIn(cookies)) return;
    _done = true;
    await _wipe();
    if (mounted) Navigator.of(context).pop(cookies);
  }

  Future<void> _wipe() async {
    try {
      await _cookies.deleteAllCookies();
    } catch (_) {}
    if (Platform.isAndroid) {
      try {
        await WebStorageManager.instance().deleteAllData();
      } catch (_) {}
    }
  }

  /// The page closed: nothing of the sign-in stays in the web view.
  Future<void> _cleanUp() async {
    if (_cleaned) return;
    _cleaned = true;
    if (!_done) await _wipe();
    final environment = _environment;
    final folder = _folder;
    if (environment == null) return;
    try {
      await environment.dispose();
    } catch (_) {}
    if (folder == null) return;
    // WebView2 lets go of its folder a moment later.
    await Future<void>.delayed(const Duration(seconds: 2));
    try {
      await Directory(folder).delete(recursive: true);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_cleanUp());
    _closeNode.dispose();
    _pageNode.dispose();
    super.dispose();
  }

  /// A remote never touches the screen, so the web view never had Android's
  /// focus and the D-pad stayed in Flutter (apple session, alpha 1198 on the
  /// TV emulator: the arrows only reached the back arrow). The web view on
  /// top takes the focus (`WebViewFocus.kt`) and the keys pass through
  /// [_pageNode].
  Future<void> _focusPage() async {
    if (!Platform.isAndroid || _done || !mounted) return;
    _pageNode.requestFocus();
    try {
      await _webFocus.invokeMethod<bool>('focus');
    } catch (_) {/* An older app: the page still works by touch. */}
  }

  Future<void> _back() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_failed case final failed?) {
      body = Center(
        child: MusicEmpty(
            icon: Icons.public_off,
            text: failed,
            action: tr('Close'),
            focusNode: _closeNode,
            onAction: () => Navigator.of(context).pop()),
      );
    } else if (!_ready) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final web = InAppWebView(
        webViewEnvironment: _environment,
        initialUrlRequest: URLRequest(url: WebUri(_start)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          userAgent: _agent ?? '',
          thirdPartyCookiesEnabled: true,
          // Texture composition, as the trailers' web view
          // (youtube_platform_view.dart): hybrid froze the UI on boxes.
          useHybridComposition: false,
          needInitialFocus: true,
          supportMultipleWindows: false,
          isInspectable: false,
        ),
        onWebViewCreated: (controller) => _controller = controller,
        onLoadStop: (_, url) {
          unawaited(_check(url));
          unawaited(_focusPage());
        },
        onUpdateVisitedHistory: (_, url, __) => unawaited(_check(url)),
        onProgressChanged: (_, progress) {
          if (mounted) setState(() => _progress = progress / 100);
        },
        onPermissionRequest: (_, request) async => PermissionResponse(
            resources: request.resources,
            action: PermissionResponseAction.DENY),
      );
      body = Platform.isAndroid
          ? Focus(
              focusNode: _pageNode,
              autofocus: true,
              // Unhandled for Flutter: FlutterView hands each key on to the
              // focused web view (its D-pad moves between Google's fields,
              // OK opens the keyboard). Back still closes through PopScope.
              onKeyEvent: (_, __) => KeyEventResult.skipRemainingHandlers,
              child: web,
            )
          : web;
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: MusicStyle.background,
        appBar: AppBar(
          backgroundColor: MusicStyle.background,
          foregroundColor: Colors.white,
          title: Text(tr('Sign in with Google')),
          bottom: _ready && _progress < 1
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child:
                      LinearProgressIndicator(value: _progress, minHeight: 2))
              : null,
        ),
        body: body,
      ),
    );
  }
}
