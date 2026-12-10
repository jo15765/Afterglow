import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// Every VesperTV database opens through this.
///
/// On Android the database itself lives in the app's process, not in the
/// Flutter engine. When the screen closes (Exit VesperTV, the system
/// finishing the activity) while a write is between its BEGIN and COMMIT,
/// the engine dies but the process and the open database stay. The next
/// launch gets that same database back, still inside the dead engine's
/// write, and every read and write queues behind it forever: the owner's
/// Homatics, 2026-11-28, exited during a guide refresh, reopened, and every
/// guide call waited (`MainStall ... epg=>30s` for minutes, the guide
/// never updated) until the process was killed.
///
/// sqflite rolls such a write back on open only in debug builds
/// (`rollbackActiveTransactionOnOpen` defaults to `isDebug` since
/// sqflite_common 2.5.8), so release builds never did. Rolling back loses
/// only that unfinished write: a guide refresh or a catalog save runs again.
Future<Database> openAppDatabase(
  String path, {
  int? version,
  OnDatabaseConfigureFn? onConfigure,
  OnDatabaseCreateFn? onCreate,
  OnDatabaseVersionChangeFn? onUpgrade,
  @visibleForTesting DatabaseFactory? factory,
}) =>
    (factory ?? databaseFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: onConfigure,
        onCreate: onCreate,
        onUpgrade: onUpgrade,
        rollbackActiveTransactionOnOpen: true,
      ),
    );
