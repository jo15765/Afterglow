import 'dart:async';

class WideArtQueue {
  WideArtQueue._();
  static final WideArtQueue instance = WideArtQueue._();

  static const dwell = Duration(milliseconds: 450);
  static const _parallel = 2;

  final _waiting = <String, _Job>{};
  final Map<String, Future<String?>> _running = {};

  final Set<String> _none = {};
  int _active = 0;

  Future<String?>? request(String id, Future<String?> Function() load) {
    if (_none.contains(id)) return null;
    final running = _running[id];
    if (running != null) return running;
    final waiting = _waiting.remove(id);

    final job = waiting ?? _Job(load);
    _waiting[id] = job;
    _pump();
    return job.done.future;
  }

  void cancel(String id) {
    final job = _waiting.remove(id);
    if (job != null && !job.done.isCompleted) job.done.complete(null);
  }

  void _pump() {
    while (_active < _parallel && _waiting.isNotEmpty) {
      final id = _waiting.keys.last;
      final job = _waiting.remove(id)!;
      _active++;
      final future = () async {
        try {
          return await job.load();
        } catch (_) {
          return null;
        }
      }();
      _running[id] = future;
      unawaited(
        future.then((url) {
          if (url == null || url.isEmpty) _none.add(id);
          if (!job.done.isCompleted) job.done.complete(url);
        }).whenComplete(() {
          _running.remove(id);
          _active--;
          _pump();
        }),
      );
    }
  }
}

class _Job {
  _Job(this.load);
  final Future<String?> Function() load;
  final done = Completer<String?>();
}
