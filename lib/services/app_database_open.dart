import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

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
