import 'dart:io';

import 'package:flutter/foundation.dart';

bool get appStoreBuild =>
    kAppStoreBinary || (debugAppStoreBuild ?? Platform.isIOS);

const bool kAppStoreBinary = bool.fromEnvironment('VESPER_APPSTORE');

@visibleForTesting
bool? debugAppStoreBuild;
