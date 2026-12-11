// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

const bool kAlphaBuild = bool.fromEnvironment('VESPER_ALPHA');

const String kAppDisplayName =
    kAlphaBuild ? 'Afterglow TV Alpha' : 'Afterglow TV';
