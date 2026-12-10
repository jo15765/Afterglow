import 'dart:io';

import 'package:flutter/foundation.dart';

/// A build that follows the App Store's rules: every iPhone/iPad build, or
/// an Android build made with `--dart-define=VESPER_APPSTORE=true` to
/// preview one on a box.
///
/// It leaves out what App Review objects to (dev-notes/apple-platforms.md):
/// the in-app updater (Apple installs updates), Debrid accounts and their
/// torrent-hash Ready check, and text that points at debrid services. Media
/// Hub add-ons the user adds still play as before: a debrid add-on resolves
/// its links itself, and the Ready tag falls back to asking the stream link
/// again (`ArchiveReadyWatch`).
///
/// Also (App Review, 2026-11-14): no Support VesperTV row (donation links
/// outside Apple's in-app purchase), no betting odds (gambling content), no
/// Remote tips (a TV-box remote guide that names other platforms) and no
/// other platform's name in what an iPhone shows.
///
/// And (owner, 2026-11-14) no Stremio-style add-ons at all: the Media Hub
/// is the viewer's own Jellyfin / Emby / Plex server (AIOStreams can serve
/// add-ons as one) and Trakt / Simkl lists. Add-ons saved on the device
/// (a Transfer from an Android box) stay saved but never show or play
/// ([ArchiveService.sources], [AddonService.addons]); no subtitle add-ons,
/// no Discord or donation links. Collections stay, worded as the viewer's
/// own collections for their server (its libraries fill the tiles), with no
/// community pack and no From phone (they are on their phone).
bool get appStoreBuild =>
    kAppStoreBinary || (debugAppStoreBuild ?? Platform.isIOS);

/// The iPhone / Apple TV builds made for the App Store (ios-build.yml,
/// tvos-build.yml: `--dart-define=VESPER_APPSTORE=true`). App Review
/// rejected Apple TV 921 and 929 (Guideline 2.5.19, 2026-11-24) for code in
/// the binary: torrent / debrid streaming that [appStoreBuild] only hid.
/// Code behind this constant is left out of the build by the compiler, not
/// hidden: debrid accounts, torrent / usenet stream handling, Stremio
/// add-ons and their import, Cinemeta, YouTube's own trailer files, and the
/// texts that name them (`kFrStreams` etc. in lib/l10n). Gate such code with
/// `if (!kAppStoreBinary)` or `kAppStoreBinary ? .. : ..` on this constant
/// itself (a getter that reads it is not enough for the compiler), and keep
/// those words out of code an Apple build keeps:
/// tools/appstore/check_binary.py fails the CI build when App.framework
/// names one (dev-notes/apple-platforms.md "App Store binary").
const bool kAppStoreBinary = bool.fromEnvironment('VESPER_APPSTORE');

/// Tests: act as an Apple (App Store) build, or not; null = the real build.
@visibleForTesting
bool? debugAppStoreBuild;
