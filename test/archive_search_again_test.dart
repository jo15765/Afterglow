import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/archive_playback_sources.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/archive_source_drawer.dart';
import 'package:nox_iptv/widgets/archive_stream_picker.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Discord (Kal-el23, 2026-11-27): "no stream available" often in Media Hub
/// (a slow add-on past its own time limit answers with nothing), and the
/// source's Retry couldn't be reached with the remote. Now Search again has
/// the remote when nothing was found, and it asks every source that failed
/// or found nothing.
const _aio = ArchiveSource(
    manifestUrl: 'https://aio.example/manifest.json', name: 'AIOStreams');
const _comet = ArchiveSource(
    manifestUrl: 'https://comet.example/manifest.json', name: 'Comet');
const _found = ArchiveStreamOption(
    source: _aio,
    stream: ArchiveStream(url: 'https://media.example/a.mkv', name: 'AIO 4K'));

/// Two sources: AIOStreams found nothing, Comet failed (timed out).
(ArchiveStreamSession, List<String>) _nothingFound() {
  final session = ArchiveStreamSession(isCurrent: () => true);
  session.addSource(_aio.key, _aio.name);
  session.addSource(_comet.key, _comet.name);
  final asked = <String>[];
  session.retrySource = (key) async {
    asked.add(key);
    session.startRetry(key);
  };
  session.finish(_aio.key, const []);
  session.finish(_comet.key, const [], failed: true);
  return (session, asked);
}

Future<void> _pick(WidgetTester tester, ArchiveStreamSession session) async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  final hub = ArchiveService(storage);
  addTearDown(hub.dispose);
  await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: hub)
      ],
      child: MaterialApp(
          home: Scaffold(
              body: ArchiveStreamPicker(
                  options: session.options, session: session)))));
  await tester.pumpAndSettle();
}

/// The TvMenuTile the remote is on.
TvMenuTile? _focusedTile() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<TvMenuTile>();

void main() {
  group('session', () {
    test('Search again asks the sources that failed or found nothing', () {
      final (session, asked) = _nothingFound();
      expect(session.canSearchAgain, isTrue);
      expect(session.searchAgain(), isTrue);
      expect(asked, [_aio.key, _comet.key]);
      expect(session.loading, isTrue);
      expect(session.canSearchAgain, isFalse, reason: 'not while asking');
      expect(session.searchAgain(), isFalse);
      session.dispose();
    });

    test('nothing to ask again when every source found streams', () {
      final session = ArchiveStreamSession(isCurrent: () => true);
      session.addSource(_aio.key, _aio.name);
      session.retrySource = (_) async => fail('nothing to retry');
      session.finish(_aio.key, const [_found]);
      expect(session.canSearchAgain, isFalse);
      expect(session.searchAgain(), isFalse);
      session.dispose();
    });
  });

  group('stream list', () {
    testWidgets(
        'nothing found: Search again has the remote, OK asks again, '
        'the first stream that comes takes the remote', (tester) async {
      final (session, asked) = _nothingFound();
      await _pick(tester, session);
      expect(find.text('No playable stream for this title.'), findsOneWidget);
      expect(_focusedTile()?.key, const ValueKey('archive-search-again'));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(asked, [_aio.key, _comet.key]);
      expect(find.text('Looking for streams…'), findsOneWidget);
      expect(_focusedTile()?.key, const ValueKey('archive-search-again'),
          reason: 'it keeps the remote while the sources answer');

      session.finish(_aio.key, const [_found]);
      // Comet is still asking (its bar keeps moving): frames, not settle.
      await tester.pump();
      await tester.pump();
      expect(_focusedTile()?.title, 'AIO 4K');
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });

    testWidgets('a source that found nothing: its chip asks it again',
        (tester) async {
      final (session, asked) = _nothingFound();
      await _pick(tester, session);
      await tester.tap(find.text('AIOStreams · No streams'));
      await tester.pump();
      expect(asked, [_aio.key]);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });
  });

  group('player Sources drawer', () {
    Future<void> open(WidgetTester tester, ArchiveStreamSession session,
        {ArchiveStreamOption? playing}) async {
      final sources = ArchivePlaybackSources(
        load: (_) async => throw StateError('uses the session'),
        search: (_) => session,
        current: (_) => playing,
        select: (id, option) async => Channel(
            id: id,
            rawId: id,
            playlistId: 'archive',
            name: 'Movie',
            url: option.stream.url,
            group: ''),
        remember: (_, __) async {},
      );
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (ctx) => Scaffold(
                  body: TextButton(
                      onPressed: () => showArchiveSourceDrawer(ctx,
                          sources: sources, channelId: 'title'),
                      child: const Text('Sources'))))));
      await tester.tap(find.text('Sources'));
      await tester.pumpAndSettle();
    }

    testWidgets('nothing listed: OK searches again', (tester) async {
      final (session, asked) = _nothingFound();
      await open(tester, session);
      expect(find.text('OK: search again · Back: close'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(asked, [_aio.key, _comet.key]);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });

    testWidgets('Down past the last stream reaches Search again',
        (tester) async {
      final session = ArchiveStreamSession(isCurrent: () => true);
      session.addSource(_aio.key, _aio.name);
      session.addSource(_comet.key, _comet.name);
      final asked = <String>[];
      session.retrySource = (key) async {
        asked.add(key);
        session.startRetry(key);
      };
      session.finish(_aio.key, const [_found]);
      session.finish(_comet.key, const [], failed: true);
      await open(tester, session, playing: _found);
      expect(find.byKey(const ValueKey('archive-drawer-search-again')),
          findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(find.text('OK: search again · Back: close'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(asked, [_comet.key], reason: 'only the one that failed');
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });
  });
}
