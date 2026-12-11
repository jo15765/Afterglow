import 'dart:async';
import 'dart:io';

import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/widgets/wide_card_art.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {

  RecordingService.debugDownloadsSupported = false;

  debugFoldSettingsSections = false;

  WideCardArt.debugLoad = (_) async => true;
  if (Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  await testMain();
}
