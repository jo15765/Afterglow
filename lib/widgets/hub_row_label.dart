// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../l10n/l10n.dart';
import '../services/archive_service.dart';

String hubRowLabel(ArchiveRow row) {
  if (row.customTitle != null) return row.customTitle!;
  if (row.continuations != null) return tr(row.title);
  if (row.isHistory) return tr('Recently watched');
  if (row.isFavorites) return tr('Favourites');
  return row.source.streamOnly || row.source.tracker != null
      ? tr(row.title)
      : row.title;
}
