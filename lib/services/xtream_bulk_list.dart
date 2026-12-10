import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// One Xtream list in one request (`get_vod_streams` / `get_series` without
/// a category), kept in a temporary file and indexed by category.
///
/// Update Content asked for each category on its own. On the owner's
/// Tuliprox (an account with 1 connection, 2026-11-27) that is 445 movie
/// categories at ~2.7 s each (20 min) and 382 show categories (~13 min),
/// while the whole lists came in 5.3 s (188,424 movies, 7.5 MB gzipped,
/// 74 MB of JSON) and 4.3 s (50,626 shows). The list goes to a file as it
/// arrives: parsed whole, 74 MB of JSON needs several times that in memory,
/// too much for a 2 GB box. [index] reads the file once on a background
/// isolate for where each category's entries are; each category is then
/// decoded on its own ([readEntries]), like a per-category answer.
///
/// Anything wrong (an error status, not a list, nothing in it) =
/// [XtreamListUnavailable]: the caller goes back to one request per category.
class XtreamBulkList {
  XtreamBulkList._(this.path, this._runs, this._counts, this._sigs,
      this.entries, this.bytes, this.charset);

  /// The temporary file ([dispose] deletes it).
  final String path;

  /// How the text is decoded: as package:http decodes a per-category
  /// answer (`application/json` without a charset = UTF-8, a charset =
  /// that one, else Latin-1), so both ways give the same titles.
  final String charset;

  /// Category id -> its entries' byte ranges, flattened start/end pairs.
  /// Entries next to each other in the list share one range (`{..},{..}`).
  final Map<String, Int64List> _runs;
  final Map<String, int> _counts;

  /// Category id -> MD5 of its entries' bytes in order: the same answer
  /// twice means the same rows.
  final Map<String, String> _sigs;

  /// Entries in the list (an entry in two categories counts once).
  final int entries;

  /// Size of the list's JSON.
  final int bytes;

  int countOf(String categoryId) => _counts[categoryId] ?? 0;

  String? sigOf(String categoryId) => _sigs[categoryId];

  /// The category's ranges for [readEntries] (empty when it has none).
  Int64List runsOf(String categoryId) => _runs[categoryId] ?? Int64List(0);

  /// Categories with entries.
  int get categories => _counts.length;

  /// Tests: where the list files go (no path_provider there).
  @visibleForTesting
  static Directory? debugDirectory;

  /// Downloads [uri] to a temporary file and indexes it. [stop] is asked
  /// for each piece that arrives ([XtreamListStopped]); [progress] gets the
  /// bytes so far. [firstByte]: how long the server may take to start
  /// answering (it builds the whole list first); [idle]: the longest pause
  /// between two pieces. [headers]: the playlist's User-Agent
  /// (`PlaylistUserAgent`).
  static Future<XtreamBulkList> download(
    Uri uri, {
    required String name,
    Map<String, String> headers = const {},
    bool Function()? stop,
    void Function(int bytes)? progress,
    void Function(int received, int? total, int items)? detail,
    Duration firstByte = const Duration(seconds: 120),
    Duration idle = const Duration(seconds: 60),
    Directory? directory,
  }) async {
    final Directory dir;
    try {
      dir = directory ?? debugDirectory ?? await getTemporaryDirectory();
    } catch (e) {
      // No place for the file (no path_provider): one request per category.
      throw XtreamListUnavailable('no folder (${e.runtimeType})');
    }
    _removeLeftovers(dir);
    final file = File('${dir.path}/vesper_list_${name}_'
        '${DateTime.now().microsecondsSinceEpoch}.json');
    final client = http.Client();
    IOSink? sink;
    try {
      final response = await client
          .send(http.Request('GET', uri)..headers.addAll(headers))
          .timeout(firstByte);
      if (response.statusCode != 200) {
        throw XtreamListUnavailable('HTTP ${response.statusCode}');
      }
      final charset = charsetOf(response.headers['content-type']);
      final total = int.tryParse(response.headers['content-length'] ?? '');
      sink = file.openWrite();
      var size = 0;
      var separators = 0;
      var hold = const <int>[];
      await for (final piece in response.stream.timeout(idle)) {
        if (stop?.call() ?? false) throw const XtreamListStopped();
        sink.add(piece);
        size += piece.length;
        final counted = _countJsonItems(hold, piece);
        separators += counted.separators;
        hold = counted.hold;
        progress?.call(size);
        detail?.call(size, total, separators == 0 ? 0 : separators + 1);
      }
      await sink.close();
      sink = null;
      final scan = await compute(index, file.path);
      if (!scan.isList) throw const XtreamListUnavailable('not a list');
      if (scan.entries == 0) throw const XtreamListUnavailable('empty');
      return XtreamBulkList._(file.path, scan.runs, scan.counts, scan.sigs,
          scan.entries, size, charset);
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      if (e is XtreamListStopped || e is XtreamListUnavailable) rethrow;
      // Timeouts, a dropped connection, a full disk: no URL in the reason
      // (it carries the account).
      throw XtreamListUnavailable(e.runtimeType.toString());
    } finally {
      client.close();
    }
  }

  /// Top-level objects seen in [piece] (`},{` between them). [hold] is the
  /// unmatched tail of the previous piece so a marker split across two
  /// pieces is counted once. Bytes only: decoding each piece into a string
  /// copied a movie or show list (tens of MB) onto the UI isolate.
  static ({int separators, List<int> hold}) _countJsonItems(
      List<int> hold, List<int> piece) {
    final n = hold.length + piece.length;
    int at(int i) => i < hold.length ? hold[i] : piece[i - hold.length];
    var separators = 0;
    for (var i = 0; i + 2 < n; i++) {
      if (at(i) == 0x7D && at(i + 1) == 0x2C && at(i + 2) == 0x7D) {
        separators++;
        i += 2;
      }
    }
    return (
      separators: separators,
      hold: n < 2
          ? [for (var i = 0; i < n; i++) at(i)]
          : [at(n - 2), at(n - 1)],
    );
  }

  /// package:http's rule for a response body (see [charset]).
  @visibleForTesting
  static String charsetOf(String? contentType) {
    if (contentType == null) return 'iso-8859-1';
    final parts = contentType.split(';').map((p) => p.trim()).toList();
    for (final p in parts.skip(1)) {
      final eq = p.indexOf('=');
      if (eq > 0 && p.substring(0, eq).trim().toLowerCase() == 'charset') {
        final name = p.substring(eq + 1).trim().replaceAll('"', '');
        return Encoding.getByName(name) != null ? name : 'iso-8859-1';
      }
    }
    return parts.first.toLowerCase() == 'application/json'
        ? 'utf-8'
        : 'iso-8859-1';
  }

  /// Lists an update left behind when the app was ended mid-way (70 MB and
  /// more each): an hour old = nobody is reading them.
  static void _removeLeftovers(Directory dir) {
    try {
      final hourAgo = DateTime.now().subtract(const Duration(hours: 1));
      for (final f in dir.listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (name.startsWith('vesper_list_') &&
            f.statSync().modified.isBefore(hourAgo)) {
          f.deleteSync();
        }
      }
    } catch (_) {}
  }

  Future<void> dispose() async {
    try {
      final file = File(path);
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  /// Reads the list file once: where each category's entries are, how many,
  /// and an MD5 of their bytes. Runs on a background isolate ([compute]).
  /// Top-level entries are found byte by byte (strings and escapes
  /// followed); an entry's category comes from its `category_ids` list or
  /// its `category_id` (an entry in several categories goes in each, as a
  /// per-category answer would list it).
  @visibleForTesting
  static ListScan index(String path) {
    final raf = File(path).openSync();
    try {
      final buffer = Uint8List(1 << 20);
      final runs = <String, List<int>>{};
      final counts = <String, int>{};
      final hashers = <String, _Md5>{};
      // The last entry each category got (its number in the list), so an
      // entry right after it extends that category's range.
      final lastEntry = <String, int>{};
      var started = false;
      var depth = 0;
      var inString = false;
      var escape = false;
      var entryStart = -1;
      var entryNumber = 0;
      final entry = BytesBuilder();
      var offset = 0;
      while (true) {
        final read = raf.readIntoSync(buffer);
        if (read <= 0) break;
        var segmentStart = entryStart >= 0 ? 0 : -1;
        for (var i = 0; i < read; i++) {
          final b = buffer[i];
          if (inString) {
            if (escape) {
              escape = false;
            } else if (b == 0x5C) {
              escape = true;
            } else if (b == 0x22) {
              inString = false;
            }
            continue;
          }
          if (!started) {
            if (b == 0x5B) {
              started = true;
              depth = 1;
              continue;
            }
            if (b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09) continue;
            // UTF-8 byte order mark.
            if (offset + i < 3 && (b == 0xEF || b == 0xBB || b == 0xBF)) {
              continue;
            }
            return const ListScan.notAList();
          }
          switch (b) {
            case 0x22:
              inString = true;
            case 0x7B: // {
              depth++;
              if (depth == 2) {
                entryStart = offset + i;
                segmentStart = i;
              }
            case 0x5B: // [
              depth++;
            case 0x7D: // }
              depth--;
              if (depth == 1 && entryStart >= 0) {
                entry.add(Uint8List.sublistView(buffer, segmentStart, i + 1));
                final bytes = entry.takeBytes();
                final end = offset + i + 1;
                for (final id in categoryIdsOf(bytes)) {
                  counts[id] = (counts[id] ?? 0) + 1;
                  (hashers[id] ??= _Md5()).add(bytes);
                  final spans = runs[id] ??= <int>[];
                  if (lastEntry[id] == entryNumber - 1 && spans.isNotEmpty) {
                    spans[spans.length - 1] = end;
                  } else {
                    spans
                      ..add(entryStart)
                      ..add(end);
                  }
                  lastEntry[id] = entryNumber;
                }
                entryNumber++;
                entryStart = -1;
                segmentStart = -1;
              }
            case 0x5D: // ]
              depth--;
          }
          if (depth == 0) break;
        }
        if (entryStart >= 0 && segmentStart >= 0) {
          entry.add(Uint8List.sublistView(buffer, segmentStart, read));
        }
        offset += read;
        if (depth == 0 && started) break;
      }
      if (!started) return const ListScan.notAList();
      return ListScan(
        runs: {
          for (final e in runs.entries) e.key: Int64List.fromList(e.value)
        },
        counts: counts,
        sigs: {for (final e in hashers.entries) e.key: e.value.close()},
        entries: entryNumber,
      );
    } finally {
      raf.closeSync();
    }
  }

  /// One entry's categories: `category_ids` (newer panels, Tuliprox) or
  /// `category_id`, read from the raw bytes (a full decode of every entry
  /// doubled the work on a weak box); decoded only when neither key is
  /// there in the plain form.
  @visibleForTesting
  static List<String> categoryIdsOf(Uint8List entry) {
    final many = _valueAfterKey(entry, _categoryIdsKey);
    if (many != null && many < entry.length && entry[many] == 0x5B) {
      final ids = <String>[];
      var i = many + 1;
      while (i < entry.length) {
        final b = entry[i];
        if (b == 0x5D) break;
        if (b == 0x2C || _space(b)) {
          i++;
          continue;
        }
        final (value, next) = _scalar(entry, i);
        if (value == null) break;
        if (value.isNotEmpty && !ids.contains(value)) ids.add(value);
        i = next;
      }
      if (ids.isNotEmpty) return ids;
    }
    final one = _valueAfterKey(entry, _categoryIdKey);
    if (one != null) {
      final (value, _) = _scalar(entry, one);
      if (value != null && value.isNotEmpty) return [value];
      if (value != null) return const [];
    }
    try {
      final map = jsonDecode(utf8.decode(entry, allowMalformed: true));
      if (map is Map) {
        final list = map['category_ids'];
        if (list is List && list.isNotEmpty) {
          return {for (final id in list) '$id'}.toList();
        }
        final id = map['category_id'];
        if (id != null && '$id'.isNotEmpty) return ['$id'];
      }
    } catch (_) {}
    return const [];
  }

  static final _categoryIdsKey = utf8.encode('"category_ids"');
  static final _categoryIdKey = utf8.encode('"category_id"');

  static bool _space(int b) => b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09;

  /// Where [key]'s value starts in [entry]: the key as an object key (after
  /// `{` or `,`), then `:`. Null when it isn't there.
  static int? _valueAfterKey(Uint8List entry, List<int> key) {
    outer:
    for (var i = 0; i + key.length <= entry.length; i++) {
      for (var k = 0; k < key.length; k++) {
        if (entry[i + k] != key[k]) continue outer;
      }
      // A key, not text inside a value: the byte before (spaces skipped) is
      // `{` or `,`.
      var before = i - 1;
      while (before >= 0 && _space(entry[before])) {
        before--;
      }
      if (before < 0 || (entry[before] != 0x7B && entry[before] != 0x2C)) {
        continue;
      }
      var j = i + key.length;
      while (j < entry.length && _space(entry[j])) {
        j++;
      }
      if (j >= entry.length || entry[j] != 0x3A) continue;
      j++;
      while (j < entry.length && _space(entry[j])) {
        j++;
      }
      return j;
    }
    return null;
  }

  /// A number or a plain string at [at] (`12`, `"12"`) and where it ends;
  /// `null` -> '' ; anything else -> null.
  static (String?, int) _scalar(Uint8List entry, int at) {
    if (at >= entry.length) return (null, at);
    final b = entry[at];
    if (b == 0x22) {
      final end = entry.indexOf(0x22, at + 1);
      if (end < 0) return (null, at);
      final text = latin1.decode(entry.sublist(at + 1, end));
      if (text.contains('\\')) return (null, at);
      return (text, end + 1);
    }
    var end = at;
    while (end < entry.length &&
        ((entry[end] >= 0x30 && entry[end] <= 0x39) || entry[end] == 0x2D)) {
      end++;
    }
    if (end > at) return (latin1.decode(entry.sublist(at, end)), end);
    if (entry.length >= at + 4 &&
        entry[at] == 0x6E &&
        entry[at + 1] == 0x75 &&
        entry[at + 2] == 0x6C &&
        entry[at + 3] == 0x6C) {
      return ('', at + 4);
    }
    return (null, at);
  }

  /// A category's entries from the list file ([runs] = [runsOf]), as the
  /// decoded JSON a per-category answer gives. Synchronous: call it on a
  /// background isolate.
  static List<Map<String, dynamic>> readEntries(
      String path, Int64List runs, String charset) {
    if (runs.isEmpty) return const [];
    final raf = File(path).openSync();
    try {
      final out = BytesBuilder(copy: false)..addByte(0x5B);
      for (var i = 0; i < runs.length; i += 2) {
        if (i > 0) out.addByte(0x2C);
        raf.setPositionSync(runs[i]);
        out.add(raf.readSync(runs[i + 1] - runs[i]));
      }
      out.addByte(0x5D);
      final bytes = out.takeBytes();
      final encoding = Encoding.getByName(charset) ?? latin1;
      final decoded = jsonDecode(encoding == utf8
          ? utf8.decode(bytes, allowMalformed: true)
          : encoding.decode(bytes));
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map<String, dynamic>) item
      ];
    } finally {
      raf.closeSync();
    }
  }
}

/// What [XtreamBulkList.index] found.
@visibleForTesting
class ListScan {
  const ListScan({
    required this.runs,
    required this.counts,
    required this.sigs,
    required this.entries,
  }) : isList = true;

  const ListScan.notAList()
      : runs = const {},
        counts = const {},
        sigs = const {},
        entries = 0,
        isList = false;

  final Map<String, Int64List> runs;
  final Map<String, int> counts;
  final Map<String, String> sigs;
  final int entries;
  final bool isList;
}

/// The one-request list can't be used here: one request per category.
class XtreamListUnavailable implements Exception {
  const XtreamListUnavailable(this.reason);
  final String reason;

  @override
  String toString() => 'list unavailable ($reason)';
}

/// [XtreamBulkList.download]'s stop check said stop.
class XtreamListStopped implements Exception {
  const XtreamListStopped();
}

/// An MD5 fed piece by piece.
class _Md5 {
  _Md5() {
    _input = md5.startChunkedConversion(_out);
  }

  final _out = _DigestSink();
  late final ByteConversionSink _input;

  void add(List<int> bytes) => _input.add(bytes);

  String close() {
    _input.close();
    return _out.value.toString();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
