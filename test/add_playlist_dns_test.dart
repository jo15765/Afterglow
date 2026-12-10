// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Add Playlist's DNS picker (owner, 2026-12-08): set before the first
// request, kept by Edit login, reachable with the remote.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/add_playlist_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_wireguard.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_switch.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key1 = 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=';
const _key2 = 'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=';
const _tunnel = '''
[Interface]
PrivateKey = $_key1
Address = 10.0.0.2/32

[Peer]
PublicKey = $_key2
Endpoint = vpn.test:51820
AllowedIPs = 0.0.0.0/0
''';

const _link =
    'http://provider.test/get.php?username=u&password=p&type=m3u_plus';

class _Manager extends PlaylistManager {
  _Manager(StorageService storage) : super(storage, CatalogDatabase());
  final entries = <PlaylistProfile>[];

  /// The DNS each step of a save went with.
  final seen = <String>[];
  String? failure;

  /// [addPlaylist] throws before saving.
  bool broken = false;

  String _way(String id) => '${PlaylistDns.instance.choiceFor(id).name} '
      '${PlaylistDns.instance.debugPlaylistOn('provider.test') == id}';

  @override
  List<PlaylistProfile> get profiles => entries;
  @override
  Map<String, int>? summaryFor(String id) => null;
  @override
  DateTime? lastLoadedFor(String id) => null;
  @override
  bool isPlaylistEnabled(String id) => true;
  @override
  String? get error => failure;
  @override
  bool get isLoading => false;
  @override
  String? xtreamSwitchBlocker(PlaylistProfile profile,
          {bool userAsked = false}) =>
      null;
  @override
  Future<void> addPlaylist(PlaylistProfile profile) async {
    if (broken) throw const FileSystemException('disk full');
    entries.add(profile);
    seen.add('add ${_way(profile.id)}');
  }

  @override
  Future<void> updatePlaylist(PlaylistProfile profile) async {
    final i = entries.indexWhere((p) => p.id == profile.id);
    if (i >= 0) entries[i] = profile;
    seen.add('update ${_way(profile.id)}');
  }

  @override
  Future<void> loadPlaylist(String id) async => seen.add('load ${_way(id)}');
  @override
  Future<void> removePlaylist(String playlistId) async =>
      entries.removeWhere((p) => p.id == playlistId);
}

void main() {
  final dns = PlaylistDns.instance;
  late StorageService storage;

  setUp(() async {
    dns.debugReset();
    PlaylistDns.debugSupported = true;
    PlaylistWireGuard.instance.debugReset();
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    dns.attach(storage);
  });
  tearDown(() {
    PlaylistDns.debugSupported = null;
    PlaylistWireGuard.debugSupported = null;
    XtreamSwitch.debugCheck = null;
    dns.debugReset();
    PlaylistWireGuard.instance.debugReset();
  });

  PlaylistProfile saved() => PlaylistProfile(
      id: 'p1',
      name: 'Mine',
      mode: 'm3u',
      m3uUrl: 'http://provider.test/list.m3u',
      enabled: true,
      sortOrder: 0,
      createdAt: DateTime(2026));

  Future<(_Manager, List<ChangeNotifier>)> open(WidgetTester tester,
      {String? edit, PlaylistProfile? prefill}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = AppPreferences(storage);
    await prefs.init();
    final manager = _Manager(storage);
    if (edit != null) manager.entries.add(saved());
    final playback = PlaybackService(storage, manager);
    final epg = EpgService(storage);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: manager),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            navigatorKey: navigator,
            home: const Scaffold(body: Text('home')))));
    navigator.currentState!.push(MaterialPageRoute(
        builder: (_) =>
            AddPlaylistScreen(editPlaylistId: edit, prefill: prefill)));
    await tester.pumpAndSettle();
    return (manager, <ChangeNotifier>[playback, prefs, epg]);
  }

  Future<void> close(WidgetTester tester, List<ChangeNotifier> services) async {
    await tester.pumpWidget(const SizedBox());
    for (final s in services) {
      s.dispose();
    }
  }

  PlaylistProfile typed() => saved().copyWith(name: 'New', m3uUrl: _link);

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(find.byType(DropdownButtonFormField<PlaylistDnsChoice>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, String button) async {
    await tester.tap(find.widgetWithText(FilledButton, button));
    await tester.pumpAndSettle();
  }

  testWidgets('Cloudflare is in place at the first request', (tester) async {
    final (manager, services) = await open(tester, prefill: typed());
    final firstRequest = <String>[];
    XtreamSwitch.debugCheck = (server, user, password, id) async {
      firstRequest.add('${dns.choiceFor(id).name} '
          '${dns.debugPlaylistOn('provider.test') == id}');
      throw const SocketException('stays an M3U');
    };
    await choose(tester, 'Cloudflare (1.1.1.1)');
    await save(tester, 'Add Playlist');

    expect(firstRequest, ['cloudflare true']);
    expect(manager.seen, ['add cloudflare true', 'load cloudflare true']);
    final id = manager.entries.single.id;
    expect(storage.getPlaylistDns(), {id: 'cloudflare'});

    // The app's connection to that server asks Cloudflare.
    final asked = <String>[];
    await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) => r.response.close());
      dns.debugAsk = (service, host) async {
        asked.add('${service.name}:$host');
        return ([InternetAddress.loopbackIPv4], const Duration(minutes: 5));
      };
      final client = PlaylistDnsOverrides().createHttpClient(null);
      final request = await client
          .getUrl(Uri.parse('http://provider.test:${server.port}/'));
      await (await request.close()).drain<void>();
      client.close(force: true);
      await server.close(force: true);
    });
    expect(asked, ['cloudflare:provider.test']);
    await close(tester, services);
  });

  testWidgets('a failed add leaves no DNS choice behind', (tester) async {
    final (manager, services) = await open(tester, prefill: typed());
    XtreamSwitch.debugCheck =
        (server, user, password, id) async => throw const SocketException('x');
    manager.failure = 'no answer';
    await choose(tester, 'Google (8.8.8.8)');
    await save(tester, 'Add Playlist');
    expect(manager.entries, isEmpty);
    expect(storage.getPlaylistDns(), isEmpty);
    await close(tester, services);
  });

  testWidgets('an add that throws leaves no DNS choice behind', (tester) async {
    final (manager, services) = await open(tester, prefill: typed());
    XtreamSwitch.debugCheck =
        (server, user, password, id) async => throw const SocketException('x');
    manager.broken = true;
    await choose(tester, 'Google (8.8.8.8)');
    // The save's own error has nowhere to go but the zone.
    final errors = <Object>[];
    await runZonedGuarded(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Add Playlist'));
      await tester.pumpAndSettle();
    }, (error, stack) => errors.add(error));
    expect(errors.single, isA<FileSystemException>());
    expect(manager.entries, isEmpty);
    expect(storage.getPlaylistDns(), isEmpty);
    // The form is ready for another try.
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Add Playlist'))
            .onPressed,
        isNotNull);
    await close(tester, services);
  });

  testWidgets('Done on the guide field lands on the DNS picker',
      (tester) async {
    final (_, services) = await open(tester);
    await tester.tap(find.widgetWithText(TextField, 'EPG (XMLTV) URL'));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<
                DropdownButtonFormField<PlaylistDnsChoice>>(),
        isNotNull);
    await close(tester, services);
  });

  testWidgets('Edit login shows the saved DNS and keeps it', (tester) async {
    await dns.setChoice('p1', PlaylistDnsChoice.google);
    final (manager, services) = await open(tester, edit: 'p1');
    expect(find.text('Google (8.8.8.8)'), findsOneWidget);
    await save(tester, 'Save Changes');
    expect(manager.seen.first, 'update google true');
    expect(storage.getPlaylistDns(), {'p1': 'google'});
    await close(tester, services);
  });

  testWidgets('Edit login can go back to System', (tester) async {
    await dns.setChoice('p1', PlaylistDnsChoice.google);
    final (_, services) = await open(tester, edit: 'p1');
    await choose(tester, 'System');
    await save(tester, 'Save Changes');
    expect(storage.getPlaylistDns(), isEmpty);
    await close(tester, services);
  });

  testWidgets('hidden where DNS is not supported, and for a file',
      (tester) async {
    final (_, services) = await open(tester);
    expect(find.text('DNS for this provider'), findsOneWidget);
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    expect(find.text('DNS for this provider'), findsNothing);
    await close(tester, services);

    PlaylistDns.debugSupported = false;
    final (_, again) = await open(tester);
    expect(find.text('DNS for this provider'), findsNothing);
    await close(tester, again);
  });

  testWidgets('the remote reaches the pickers from the guide field',
      (tester) async {
    PlaylistWireGuard.debugSupported = true;
    PlaylistWireGuard.instance.attach(storage);
    await tester
        .runAsync(() => PlaylistWireGuard.instance.add(_tunnel, name: 'Home'));
    final (_, services) = await open(tester);

    String focused() {
      final context = FocusManager.instance.primaryFocus!.context!;
      if (context.findAncestorWidgetOfExactType<
              DropdownButtonFormField<PlaylistDnsChoice>>() !=
          null) {
        return 'dns';
      }
      if (context.findAncestorWidgetOfExactType<
              DropdownButtonFormField<String>>() !=
          null) {
        return 'tunnel';
      }
      final field = context.findAncestorWidgetOfExactType<TextField>();
      if (field != null) return field.decoration!.labelText!;
      return context.findAncestorWidgetOfExactType<FilledButton>() != null
          ? 'add'
          : 'other';
    }

    Future<String> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      return focused();
    }

    await tester.tap(find.widgetWithText(TextField, 'EPG (XMLTV) URL'));
    await tester.pumpAndSettle();
    expect(await press(LogicalKeyboardKey.arrowDown), 'dns');
    expect(await press(LogicalKeyboardKey.arrowDown), 'tunnel');
    expect(await press(LogicalKeyboardKey.arrowDown), 'add');
    await tester.tap(find.widgetWithText(TextField, 'EPG (XMLTV) URL'));
    await tester.pumpAndSettle();
    expect(await press(LogicalKeyboardKey.arrowDown), 'dns');
    expect(await press(LogicalKeyboardKey.arrowUp), 'EPG (XMLTV) URL');
    await close(tester, services);
  });
}
