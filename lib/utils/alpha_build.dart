// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The alpha build installed beside VesperTV for the alpha testers (owner,
/// 2026-12-04): app id com.nox.nox_iptv.alpha, its own data, name, icon and
/// link scheme. Built with
/// `--android-project-arg=vesperAlpha=true --dart-define=VESPER_ALPHA=true`.
/// It never offers the regular app's updates (they would install the other
/// app); new alpha builds come through the alpha group.
const bool kAlphaBuild = bool.fromEnvironment('VESPER_ALPHA');

/// The name the app shows for itself. Afterglow TV is a fork of VesperTV
/// (see FORK.md); the alpha build installs beside the regular fork build.
const String kAppDisplayName =
    kAlphaBuild ? 'Afterglow TV Alpha' : 'Afterglow TV';
