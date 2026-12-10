// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../l10n/l10n.dart';
import '../utils/constants.dart';
import 'archive_stream_session.dart';

/// The Media Hub add-on stream entries VesperTV leaves out and says so:
/// torrent links (it plays direct links only) and usenet streams on a device
/// without the usenet engine (`UsenetStreams.supported`: Android only).
/// Only reached behind `kAppStoreBinary` (lib/utils/app_store.dart): an App
/// Store build has no add-ons and none of this in its binary.
ArchiveLeftOut? leftOutLinks({required int torrents, required int usenet}) {
  if (usenet > 0) {
    return ArchiveLeftOut(
        chip: () => tr('Usenet only'), message: usenetOnlyMessage, rank: 1);
  }
  if (torrents > 0) {
    return ArchiveLeftOut(
        chip: () => tr('Torrents only'), message: torrentsOnlyMessage);
  }
  return null;
}

/// Shown when a title's sources found torrent links only (Torrentio and the
/// like without a debrid service in their settings): VesperTV plays direct
/// links, never torrents.
String torrentsOnlyMessage() => tr(
    "Only torrent links were found, and {app} can't play torrents. Turn on a "
    "debrid service (Real-Debrid, TorBox…) in the add-on's settings so it "
    'sends direct links.',
    {'app': AppConstants.appName});

/// Shown when a title's sources found usenet streams only on a device that
/// can't play them (`UsenetStreams.supported`: Android only for now).
String usenetOnlyMessage() => tr(
    "Only usenet streams were found, and {app} plays usenet on Android only "
    "for now. Here, set the add-on to a usenet service that sends links "
    "(TorBox, Easynews, NzbDAV…).",
    {'app': AppConstants.appName});
