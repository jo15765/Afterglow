// swift-tools-version: 6.1
// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// VesperAetherEngine: AetherEngine (LGPL-3.0 with an App Store exception,
// github.com/superuser404notfound/AetherEngine) behind a small Objective-C
// facing bridge, built as ONE dynamic framework for iOS / tvOS 18.
//
// The app keeps its iOS 15 / tvOS 15 minimum: this framework is embedded but
// never linked (the Podfiles strip the link flag), and the vesper_aether
// plugin loads it at run time only on iOS / tvOS 18 or newer. Older systems
// never load it and keep mpv. Built on CI by tools/apple/build_aether_engine.sh;
// third_party/vesper_aether/README.md.

import PackageDescription

let package = Package(
    name: "VesperAetherEngine",
    platforms: [
        .iOS(.v18),
        .tvOS(.v18),
    ],
    products: [
        .library(
            name: "VesperAetherEngine",
            type: .dynamic,
            targets: ["VesperAetherEngine"]
        )
    ],
    dependencies: [
        // Exact: the CI cache key and what was checked are this version.
        // Traits (owner, 2026-12-03, "Atmos with heights"): TrueHD Atmos and
        // DTS:X rendered with their heights (objectAudioRendering in the
        // bridge). LibTrueHD (MIT + Apache-2.0) comes in with the first; its
        // license travels inside the framework (build_aether_engine.sh). The
        // engine's docs: these may be subject to third-party patent
        // licensing, the app shipping them is responsible.
        .package(
            url: "https://github.com/superuser404notfound/AetherEngine",
            exact: "7.78.0",
            traits: ["TrueHDObjectAudio", "DTSXObjectAudio"]
        )
    ],
    targets: [
        .target(
            name: "VesperAetherEngine",
            dependencies: [
                .product(name: "AetherEngine", package: "AetherEngine")
            ],
            path: "Sources/VesperAetherEngine",
            swiftSettings: [
                // The bridge is called on the main thread only (Flutter's
                // platform thread); Swift 5 mode keeps the strict Swift 6
                // checks out of a file whose every entry is @MainActor.
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
