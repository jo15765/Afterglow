import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/xtream_bulk_list.dart';

/// Update Content's whole lists in one request (owner, 2026-11-27: his
/// Tuliprox answered 445 movie categories in ~20 min one by one, the whole
/// list in 5.3 s): saved to a file, indexed by category, each category read
/// back as a per-category answer would give it.
void main() {
  late Directory temp;

  setUp(() async {
    HttpOverrides.global = null; // the test binding fakes HTTP otherwise
    temp = await Directory.systemTemp.createTemp('vesper-list-');
  });

  tearDown(() => temp.delete(recursive: true));

  Future<String> write(String text) async {
    final file = File('${temp.path}/list.json');
    await file.writeAsString(text);
    return file.path;
  }

  Map<String, dynamic> movie(int id, Object category,
          {String name = 'Movie', List<Object>? ids}) =>
      {
        'stream_id': id,
        'name': '$name $id',
        'category_id': category,
        if (ids != null) 'category_ids': ids,
      };

  group('index', () {
    test('categories, counts and their entries back in order', () async {
      final list = [
        movie(1, '10'),
        movie(2, '10'),
        movie(3, 20),
        movie(4, '10'),
        movie(5, '30', ids: [30, 40]),
      ];
      final path = await write(jsonEncode(list));
      final scan = XtreamBulkList.index(path);
      expect(scan.isList, isTrue);
      expect(scan.entries, 5);
      expect(scan.counts, {'10': 3, '20': 1, '30': 1, '40': 1});
      List<int> ids(String category) =>
          XtreamBulkList.readEntries(path, scan.runs[category]!, 'utf-8')
              .map((m) => m['stream_id'] as int)
              .toList();
      expect(ids('10'), [1, 2, 4]);
      expect(ids('20'), [3]);
      // In two categories: in both, as two per-category answers list it.
      expect(ids('30'), [5]);
      expect(ids('40'), [5]);
      // 1 and 2 are next to each other: one range; 4 its own.
      expect(scan.runs['10']!.length, 4);
    });

    test('braces, brackets and quotes inside names do not confuse it',
        () async {
      final list = [
        {
          'stream_id': 1,
          'name': r'Tricky } { ] [ "quoted" \ back',
          'category_id': '7',
          'backdrop_path': ['a', 'b'],
          'info': {
            'nested': {'category_id': '99'}
          },
        },
        movie(2, '7', name: 'Ünïcödé — 東京'),
      ];
      final path =
          await write(const JsonEncoder.withIndent('  ').convert(list));
      final scan = XtreamBulkList.index(path);
      expect(scan.counts, {'7': 2});
      final back = XtreamBulkList.readEntries(path, scan.runs['7']!, 'utf-8');
      expect(back.map((m) => m['name']),
          [r'Tricky } { ] [ "quoted" \ back', 'Ünïcödé — 東京 2']);
    });

    test('entries split across the 1 MB reading buffer', () async {
      final list = [
        for (var i = 0; i < 15000; i++)
          movie(i, '${i % 3}', name: 'A long enough movie title number')
      ];
      final text = jsonEncode(list);
      expect(text.length, greaterThan(1 << 20));
      final path = await write(text);
      final scan = XtreamBulkList.index(path);
      expect(scan.entries, 15000);
      expect(scan.counts, {'0': 5000, '1': 5000, '2': 5000});
      final back = XtreamBulkList.readEntries(path, scan.runs['1']!, 'utf-8');
      expect(back.map((m) => m['stream_id']),
          [for (var i = 1; i < 15000; i += 3) i]);
    });

    test('the same entries give the same signature, a change another one',
        () async {
      final a = XtreamBulkList.index(
          await write(jsonEncode([movie(1, '1'), movie(2, '2')])));
      final b = XtreamBulkList.index(
          await write(jsonEncode([movie(1, '1'), movie(2, '2')])));
      final c = XtreamBulkList.index(await write(
          jsonEncode([movie(1, '1'), movie(2, '2', name: 'Renamed')])));
      expect(a.sigs['1'], b.sigs['1']);
      expect(a.sigs['2'], b.sigs['2']);
      expect(c.sigs['1'], a.sigs['1']);
      expect(c.sigs['2'], isNot(a.sigs['2']));
    });

    test('not a list: an error object or nothing', () async {
      expect(
          XtreamBulkList.index(await write('{"user_info":{"auth":0}}')).isList,
          isFalse);
      expect(XtreamBulkList.index(await write('')).isList, isFalse);
      final empty = XtreamBulkList.index(await write(' [ ] '));
      expect(empty.isList, isTrue);
      expect(empty.entries, 0);
    });
  });

  group('categoryIdsOf', () {
    List<String> of(String json) =>
        XtreamBulkList.categoryIdsOf(Uint8List.fromList(utf8.encode(json)));

    test('category_ids first, then category_id, numbers or strings', () {
      expect(of('{"category_ids":[3, "4"],"category_id":"3"}'), ['3', '4']);
      expect(of('{"category_id": 12}'), ['12']);
      expect(of('{"category_id":"12"}'), ['12']);
      expect(of('{"category_ids":[],"category_id":"5"}'), ['5']);
      expect(of('{"category_id":null}'), isEmpty);
    });

    test('the key text inside a value is not the key', () {
      expect(of(r'{"name":"x \"category_id\":9","category_id":"2"}'), ['2']);
    });
  });

  test('charsets as package:http decodes a body', () {
    expect(XtreamBulkList.charsetOf('application/json'), 'utf-8');
    expect(
        XtreamBulkList.charsetOf('application/json; charset=utf-8'), 'utf-8');
    expect(XtreamBulkList.charsetOf('text/html'), 'iso-8859-1');
    expect(XtreamBulkList.charsetOf(null), 'iso-8859-1');
    expect(XtreamBulkList.charsetOf('text/html; charset="UTF-8"'), 'UTF-8');
  });

  group('download', () {
    late HttpServer server;
    var status = 200;
    var body = '[]';

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..autoCompress = true;
      server.listen((request) {
        request.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(body)
          ..close();
      });
    });

    tearDown(() => server.close(force: true));

    Uri uri() => Uri.parse('http://127.0.0.1:${server.port}/player_api.php');

    test('a list: saved, indexed, the file removed on dispose', () async {
      status = 200;
      body = jsonEncode([movie(1, '1'), movie(2, '1'), movie(3, '2')]);
      final list =
          await XtreamBulkList.download(uri(), name: 'vod', directory: temp);
      expect(list.entries, 3);
      expect(list.countOf('1'), 2);
      expect(list.countOf('9'), 0);
      expect(list.charset, 'utf-8');
      expect(File(list.path).existsSync(), isTrue);
      await list.dispose();
      expect(File(list.path).existsSync(), isFalse);
    });

    test('an error status, an error object or an empty list: unavailable',
        () async {
      for (final (s, b) in [
        (500, '[]'),
        (200, '{"user_info":{"auth":0}}'),
        (200, '[]'),
      ]) {
        status = s;
        body = b;
        await expectLater(
            XtreamBulkList.download(uri(), name: 'vod', directory: temp),
            throwsA(isA<XtreamListUnavailable>()));
      }
      expect(temp.listSync(), isEmpty, reason: 'no file left behind');
    });

    test('stopped while it downloads', () async {
      status = 200;
      body = jsonEncode([movie(1, '1')]);
      await expectLater(
          XtreamBulkList.download(uri(),
              name: 'vod', directory: temp, stop: () => true),
          throwsA(isA<XtreamListStopped>()));
      expect(temp.listSync(), isEmpty);
    });
  });
}
