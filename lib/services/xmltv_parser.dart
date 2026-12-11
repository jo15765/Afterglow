// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../models/epg_program.dart';
import '../utils/constants.dart';
import 'epg_channel_info.dart';
import 'epg_database.dart';
import 'epg_service.dart' show normalizeEpgId;

class XmltvParseSetup {
  XmltvParseSetup({
    this.knownChannelIds,
    this.skipChannelIds,
    required this.sourceUrl,
    required this.now,
    this.catchupDays = const {},
    required this.noTitle,
    this.yieldEvery = 500,
    this.shiftMinutes = 0,
  });

  final int shiftMinutes;

  final Set<String>? knownChannelIds;

  final Set<String>? skipChannelIds;

  final String sourceUrl;
  final DateTime now;

  final Map<String, int> catchupDays;

  final String noTitle;

  final int yieldEvery;

  int minStopMsFor(String normalizedId) {
    final days = catchupDays[normalizedId];
    return now
        .subtract(
            days == null ? AppConstants.epgPastRetention : Duration(days: days))
        .millisecondsSinceEpoch;
  }
}

typedef XmltvParseResult = ({
  int stored,
  Map<String, String> channelNames,
  Map<String, EpgChannelInfo> channels,
  Map<String, EpgProgram> nowPlaying,
  Set<String> filled
});

DateTime parseXmltvTime(String raw) {
  final cleaned = raw.trim();
  final datePart = cleaned.substring(0, 14);
  final year = int.parse(datePart.substring(0, 4));
  final month = int.parse(datePart.substring(4, 6));
  final day = int.parse(datePart.substring(6, 8));
  final hour = int.parse(datePart.substring(8, 10));
  final minute = int.parse(datePart.substring(10, 12));
  final second = int.parse(datePart.substring(12, 14));

  var offsetHours = 0;
  var offsetMinutes = 0;
  if (cleaned.length > 15) {
    final offsetPart = cleaned.substring(15).trim();
    final sign = offsetPart.startsWith('-') ? -1 : 1;
    final digits = offsetPart.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 4) {
      offsetHours = sign * int.parse(digits.substring(0, 2));
      offsetMinutes = sign * int.parse(digits.substring(2, 4));
    }
  }

  return DateTime.utc(year, month, day, hour, minute, second)
      .subtract(Duration(hours: offsetHours, minutes: offsetMinutes))
      .toLocal();
}

Future<XmltvParseResult> parseXmltv(
  Stream<List<int>> byteStream,
  XmltvParseSetup setup, {
  required Future<void> Function(List<EpgRow> rows) onRows,
}) async {
  final knownChannelIds = setup.knownChannelIds;
  final skipChannelIds = setup.skipChannelIds;
  final sourceUrl = setup.sourceUrl;
  const batchSize = 1000;
  var pending = <EpgRow>[];
  var stored = 0;

  final channelNames = <String, String>{};
  final channels = <String, EpgChannelInfo>{};

  final nowPlaying = <String, EpgProgram>{};

  final filled = <String>{};
  final now = setup.now;
  final minStopMs =
      now.subtract(AppConstants.epgPastRetention).millisecondsSinceEpoch;
  final catchupDays = setup.catchupDays;
  final maxStartMs =
      now.add(AppConstants.epgFutureWindow).millisecondsSinceEpoch;
  final shift = Duration(minutes: setup.shiftMinutes);

  String? channelId;
  String? startRaw;
  String? stopRaw;

  String? currentTextTag;
  String? title;
  String? desc;
  String? catalogChannelId;
  String? catalogDisplayName;
  String? catalogLogo;
  final parents = <String>[];

  void finalizeProgramme() {
    if (channelId == null || startRaw == null || stopRaw == null) return;
    try {
      final start = parseXmltvTime(startRaw).add(shift);
      final stop = parseXmltvTime(stopRaw).add(shift);
      final cleanTitle =
          title?.trim().isNotEmpty == true ? title!.trim() : setup.noTitle;
      final cleanDesc =
          (desc?.trim().isNotEmpty ?? false) ? desc!.trim() : null;
      if (!now.isBefore(start) && now.isBefore(stop)) {
        nowPlaying[channelId] = EpgProgram(
          channelId: channelId,
          title: cleanTitle,
          description: cleanDesc,
          start: start,
          stop: stop,
        );
      }
      if (knownChannelIds != null && !knownChannelIds.contains(channelId)) {
        return;
      }

      if (skipChannelIds != null && skipChannelIds.contains(channelId)) {
        return;
      }
      final startMs = start.millisecondsSinceEpoch;
      final stopMs = stop.millisecondsSinceEpoch;
      if (startMs >= maxStartMs) return;
      if (stopMs <= minStopMs &&
          (catchupDays[channelId] == null ||
              stopMs <= setup.minStopMsFor(channelId))) {
        return;
      }
      filled.add(channelId);
      pending.add((
        channelId: channelId,
        startMs: startMs,
        stopMs: stopMs,
        title: cleanTitle,
        description: cleanDesc,
      ));
    } catch (_) {

    }
  }

  Future<void> flush() async {
    if (pending.isEmpty) return;
    final rows = pending;
    pending = <EpgRow>[];
    stored += rows.length;
    await onRows(rows);
  }

  final events = byteStream
      .transform(const Utf8Decoder(allowMalformed: true))
      .toXmlEvents()
      .normalizeEvents()
      .flatten();

  var eventsSinceYield = 0;
  final yieldEvery = setup.yieldEvery;
  await for (final event in events) {
    if (yieldEvery > 0 && ++eventsSinceYield >= yieldEvery) {
      eventsSinceYield = 0;
      await Future<void>.delayed(Duration.zero);
    }
    if (event is XmlStartElementEvent) {
      final parent = parents.lastOrNull;
      if (!event.isSelfClosing) parents.add(event.name);
      if (event.name == 'programme') {
        channelId = null;
        startRaw = null;
        stopRaw = null;
        title = null;
        desc = null;
        currentTextTag = null;
        for (final attr in event.attributes) {
          switch (attr.name) {
            case 'channel':
              channelId = normalizeEpgId(attr.value);
            case 'start':
              startRaw = attr.value;
            case 'stop':
              stopRaw = attr.value;
          }
        }

        if (event.isSelfClosing) finalizeProgramme();
      } else if (event.name == 'channel') {
        catalogChannelId = null;
        catalogDisplayName = null;
        catalogLogo = null;
        currentTextTag = null;
        for (final attr in event.attributes) {
          if (attr.name == 'id') {
            catalogChannelId = normalizeEpgId(attr.value);
          }
        }
      } else if (event.name == 'icon' && parent == 'channel') {
        for (final attr in event.attributes) {
          if (attr.name == 'src' && catalogLogo == null) {
            catalogLogo = epgLogoUrl(attr.value, sourceUrl: sourceUrl);
          }
        }
      } else if ((event.name == 'title' ||
              event.name == 'desc' ||
              event.name == 'display-name') &&
          !event.isSelfClosing) {

        currentTextTag = event.name;
      }
    } else if (event is XmlTextEvent) {
      if (currentTextTag == 'title') {
        title = (title ?? '') + event.value;
      } else if (currentTextTag == 'desc') {
        desc = (desc ?? '') + event.value;
      } else if (currentTextTag == 'display-name' &&
          catalogDisplayName == null) {

        catalogDisplayName = event.value;
      }
    } else if (event is XmlEndElementEvent) {
      if (event.name == 'title' || event.name == 'desc') {
        currentTextTag = null;
      } else if (event.name == 'display-name') {
        currentTextTag = null;
      } else if (event.name == 'programme') {
        finalizeProgramme();
      } else if (event.name == 'channel') {
        final id = catalogChannelId;
        if (id != null) {
          channels.putIfAbsent(
              id,
              () => EpgChannelInfo(
                  id,
                  catalogDisplayName?.trim().isNotEmpty == true
                      ? catalogDisplayName!.trim()
                      : id,
                  catalogLogo));
        }
        if (id != null && catalogDisplayName != null) {
          channelNames.putIfAbsent(id, () => catalogDisplayName!.trim());
        }
      }
      if (parents.isNotEmpty) parents.removeLast();
    }
    if (pending.length >= batchSize) await flush();
  }
  await flush();

  return (
    stored: stored,
    channelNames: channelNames,
    channels: channels,
    nowPlaying: nowPlaying,
    filled: filled
  );
}

Future<XmltvParseResult> parseXmltvInIsolate(
  Stream<List<int>> byteStream,
  XmltvParseSetup setup, {
  required Future<void> Function(List<EpgRow> rows) onRows,
}) async {
  final fromReader = ReceivePort('xmltv-reader');
  final input = StreamIterator(byteStream);
  Isolate? reader;
  try {
    reader = await Isolate.spawn(
        _readerMain, (fromReader.sendPort, setup.withoutYields()),
        onExit: fromReader.sendPort,
        onError: fromReader.sendPort,
        debugName: 'xmltv-reader');
    SendPort? toReader;
    await for (final message in fromReader) {
      switch (message) {
        case SendPort port:
          toReader = port;
        case 'more':
          final has = await input.moveNext();
          final chunk = has ? input.current : null;
          toReader!.send((
            'chunk',
            chunk == null
                ? null
                : TransferableTypedData.fromList(
                    [chunk is Uint8List ? chunk : Uint8List.fromList(chunk)])
          ));
        case ('rows', final List<EpgRow> rows):
          await onRows(rows);
          toReader!.send('ack');
        case ('done', final XmltvParseResult result):
          return result;
        case ('error', final String text):
          throw XmltvReadError(text);
        case [final Object? error, final Object? _]:
          throw XmltvReadError('$error');
        case null:
          throw XmltvReadError('the guide reader stopped');
      }
    }
    throw XmltvReadError('the guide reader stopped');
  } finally {
    reader?.kill(priority: Isolate.immediate);
    fromReader.close();
    unawaited(input.cancel().catchError((Object _) {}));
  }
}

class XmltvReadError implements Exception {
  XmltvReadError(this.message);
  final String message;
  @override
  String toString() => 'Guide not readable: $message';
}

extension on XmltvParseSetup {
  XmltvParseSetup withoutYields() => XmltvParseSetup(
      knownChannelIds: knownChannelIds,
      skipChannelIds: skipChannelIds,
      sourceUrl: sourceUrl,
      now: now,
      catchupDays: catchupDays,
      noTitle: noTitle,
      yieldEvery: 0,
      shiftMinutes: shiftMinutes);
}

Future<void> _readerMain((SendPort, XmltvParseSetup) start) async {
  final (out, setup) = start;
  final inbox = ReceivePort('xmltv-reader-inbox');
  out.send(inbox.sendPort);

  Completer<TransferableTypedData?>? chunkWaiter;
  Completer<void>? ackWaiter;
  inbox.listen((message) {
    switch (message) {
      case ('chunk', final TransferableTypedData? data):
        final w = chunkWaiter;
        chunkWaiter = null;
        w?.complete(data);
      case 'ack':
        final w = ackWaiter;
        ackWaiter = null;
        w?.complete();
    }
  });
  Stream<List<int>> bytes() async* {
    while (true) {
      final waiter = chunkWaiter = Completer<TransferableTypedData?>();
      out.send('more');
      final data = await waiter.future;
      if (data == null) return;
      yield data.materialize().asUint8List();
    }
  }

  try {
    final result = await parseXmltv(bytes(), setup, onRows: (rows) {
      final waiter = ackWaiter = Completer<void>();
      out.send(('rows', rows));
      return waiter.future;
    });
    out.send(('done', result));
  } catch (e) {
    out.send(('error', '$e'));
  } finally {
    inbox.close();
  }
}
