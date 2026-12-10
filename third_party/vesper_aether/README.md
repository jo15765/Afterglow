# vesper_aether: the AetherEngine player on Apple

VesperTV plays with mpv (media_kit) on computers, iPhone and Apple TV. On
**iOS / tvOS 18 and newer**, full-screen playback can use
[AetherEngine](https://github.com/superuser404notfound/AetherEngine) instead:
FFmpeg opens the stream, VideoToolbox decodes it and Apple's own player shows
it, so Dolby Vision / HDR switch the TV's mode for real and Dolby Atmos passes
through to a receiver (mpv tone-maps and has no passthrough on Apple).
Settings > Playback > Video player: Automatic / AetherEngine / mpv.

Notes for people working on it: dev-notes/aether-engine.md.

## Pieces

- `engine/`: a Swift package, product `VesperAetherEngine` (dynamic), that
  wraps AetherEngine (pinned exactly in `Package.swift`) behind
  `VesperAetherBridge`, an Objective-C class taking and giving dictionaries.
  Built on CI by `tools/apple/build_aether_engine.sh` into
  `ios/Frameworks` / `tvos/Frameworks` as xcframeworks (not committed).
- `ios/` + `tvos/`: the Flutter plugin (`VesperAetherPlugin.swift`, the same
  file in both). It loads the engine framework at run time on 18+ only,
  forwards the `vesper/aether` channel to the bridge, and shows each player's
  picture behind the transparent Flutter view where Dart leaves a hole.
- Dart: `lib/services/aether/` in the app (`AetherPlayer` is a media_kit
  `PlatformPlayer`, so the player screen keeps using media_kit's `Player`).

## Why embedded and not linked

AetherEngine needs iOS / tvOS 18; the app supports 15. A framework linked by
the app is loaded at launch, and its iOS 18 symbols would stop the app on an
older system. So the Podfiles' `post_integrate` removes the `-framework` flags
CocoaPods adds for this pod's frameworks: they are copied into the app and
signed, and only `VesperAetherPlugin` loads them, after checking the system.
