import 'dart:io';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;

bool get isDesktop =>
    Platform.isWindows || Platform.isMacOS || Platform.isLinux;

bool get isDesktopTarget =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.linux;

bool get usesMediaKit =>
    isDesktop || (Platform.isIOS && (!isAppleTv || appleTvMediaKitReady));

bool appleTvMediaKitReady = false;

bool get usesMediaKitTarget =>
    isDesktopTarget ||
    (defaultTargetPlatform == TargetPlatform.iOS &&
        (!isAppleTv || appleTvMediaKitReady));

bool get isIosTarget =>
    defaultTargetPlatform == TargetPlatform.iOS && !isAppleTv;

bool get isAppleTv => Platform.operatingSystem == 'tvos';

bool get mediaKitPausesInBackground => !isIosTarget;

bool get needsBackArrow => isDesktop || (Platform.isIOS && !isAppleTv);
