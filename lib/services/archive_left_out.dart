// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../l10n/l10n.dart';
import '../utils/constants.dart';
import 'archive_stream_session.dart';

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

String torrentsOnlyMessage() => tr(
    "Only torrent links were found, and {app} can't play torrents. Turn on a "
    "debrid service (Real-Debrid, TorBox…) in the add-on's settings so it "
    'sends direct links.',
    {'app': AppConstants.appName});

String usenetOnlyMessage() => tr(
    "Only usenet streams were found, and {app} plays usenet on Android only "
    "for now. Here, set the add-on to a usenet service that sends links "
    "(TorBox, Easynews, NzbDAV…).",
    {'app': AppConstants.appName});
