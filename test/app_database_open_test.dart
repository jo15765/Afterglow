import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_database_open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Records the options every open asks for, then opens in memory.
class _RecordingFactory implements DatabaseFactory {
  _RecordingFactory(this._real);
  final DatabaseFactory _real;
  final opened = <OpenDatabaseOptions?>[];

  @override
  Future<Database> openDatabase(String path, {OpenDatabaseOptions? options}) {
    opened.add(options);
    return _real.openDatabase(inMemoryDatabasePath, options: options);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  sqfliteFfiInit();

  test(
      'every app database rolls back a write the previous engine left open '
      '(release builds did not: the guide hung after Exit mid-refresh)',
      () async {
    final recording = _RecordingFactory(databaseFactoryFfiNoIsolate);
    var created = false;
    final db = await openAppDatabase('vesper_test.db',
        version: 2,
        onCreate: (db, v) async => created = true,
        factory: recording);
    expect(created, isTrue);
    expect(await db.getVersion(), 2);
    final options = recording.opened.single as dynamic;
    expect(options.rollbackActiveTransactionOnOpen, isTrue);
    expect(options.singleInstance, isTrue);
    await db.close();
  });
}
