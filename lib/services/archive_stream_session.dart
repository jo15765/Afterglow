import 'dart:async';
import 'package:flutter/foundation.dart';
import 'archive_service.dart';

enum ArchiveSourceStatus { loading, ready, empty, failed }

class ArchiveLeftOut {
  const ArchiveLeftOut(
      {required this.chip, required this.message, this.rank = 0});
  final String Function() chip;
  final String Function() message;

  final int rank;
}

class ArchiveStreamSession extends ChangeNotifier {
  ArchiveStreamSession({required this.isCurrent});
  final bool Function() isCurrent;
  final Map<String, ArchiveSourceStatus> statuses = {};
  final Map<String, String> names = {};

  final Map<String, ArchiveLeftOut> leftOut = {};

  ArchiveLeftOut? get onlyLeftOut {
    if (loading ||
        leftOut.isEmpty ||
        statuses.values.any((s) => s == ArchiveSourceStatus.ready)) {
      return null;
    }
    return leftOut.values.reduce((a, b) => b.rank > a.rank ? b : a);
  }

  final Map<String, List<ArchiveStreamOption>> _results = {};
  final Set<String> _excluded = {};
  String _id(ArchiveStreamOption o) => '${o.source.key}|${o.stream.identity}';
  Completer<void> _done = Completer<void>();
  Future<void> get done => _done.future;
  Future<void> Function(String)? retrySource;
  DateTime? completedAt;
  bool _disposed = false;
  bool get active => !_disposed && isCurrent();
  bool get loading => statuses.values.contains(ArchiveSourceStatus.loading);
  bool get complete => completedAt != null;
  List<ArchiveStreamOption> get options {
    if (!active) return const [];
    final seen = <String>{};
    return [
      for (final key in statuses.keys)
        for (final option in _results[key] ?? const <ArchiveStreamOption>[])
          if (!_excluded.contains(_id(option)) && seen.add(_id(option))) option,
    ];
  }

  void addSource(String key, String name) {
    statuses[key] = ArchiveSourceStatus.loading;
    names[key] = name;
  }

  void exclude(ArchiveStreamOption option) {
    if (!active || !_excluded.add(_id(option))) return;
    final key = option.source.key;
    if ((_results[key] ?? const []).every((o) => _excluded.contains(_id(o)))) {
      statuses[key] = ArchiveSourceStatus.failed;
    }
    notifyListeners();
  }

  bool get canSearchAgain =>
      retrySource != null &&
      active &&
      !loading &&
      statuses.values.any((s) =>
          s == ArchiveSourceStatus.failed || s == ArchiveSourceStatus.empty);

  bool searchAgain() {
    final retry = retrySource;
    if (retry == null || !canSearchAgain) return false;
    final keys = [
      for (final e in statuses.entries)
        if (e.value == ArchiveSourceStatus.failed ||
            e.value == ArchiveSourceStatus.empty)
          e.key
    ];
    debugPrint('ArchiveStreams: search again sources=${keys.length}');
    for (final key in keys) {
      unawaited(retry(key));
    }
    return true;
  }

  void startRetry(String key) {
    if (!active) return;
    completedAt = null;
    if (_done.isCompleted) _done = Completer<void>();
    statuses[key] = ArchiveSourceStatus.loading;
    leftOut.remove(key);
    _results.remove(key);
    _excluded.removeWhere((id) => id.startsWith('$key|'));
    notifyListeners();
  }

  void finish(String key, List<ArchiveStreamOption> result,
      {bool failed = false, ArchiveLeftOut? leftOut}) {
    if (!active) {
      if (!_done.isCompleted) _done.complete();
      if (!_disposed) {
        completedAt = DateTime.now();
        for (final key in statuses.keys.toList()) {
          if (statuses[key] == ArchiveSourceStatus.loading) {
            statuses[key] = ArchiveSourceStatus.failed;
          }
        }
        notifyListeners();
      }
      return;
    }
    _results[key] = result;
    final left = failed || result.isNotEmpty ? null : leftOut;
    if (left != null) {
      this.leftOut[key] = left;
    } else {
      this.leftOut.remove(key);
    }
    statuses[key] = failed
        ? ArchiveSourceStatus.failed
        : result.isEmpty
            ? ArchiveSourceStatus.empty
            : ArchiveSourceStatus.ready;
    if (!loading) {
      completedAt = DateTime.now();
      if (!_done.isCompleted) _done.complete();
    }
    notifyListeners();
  }

  void finishEmpty() {
    completedAt = DateTime.now();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_done.isCompleted) _done.complete();
    super.dispose();
  }
}
