// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// VesperTV addition (not part of media_kit_video): the native video plane.

import QuartzCore
import UIKit

/// A CAMetalLayer that ignores the 1x1 drawable size MoltenVK sets for a
/// moment while it builds its swapchain (a black flicker otherwise; mpv
/// PR #13651, MPVKit's demo `MetalLayer.swift`, NuvioTVOS `MPVMetalLayer`).
final class VesperMetalLayer: CAMetalLayer {
  override var drawableSize: CGSize {
    get { super.drawableSize }
    set {
      if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
        super.drawableSize = newValue
      }
    }
  }
}

/// Apple TV: the guide's player drawn by mpv itself (`vo=gpu-next`, Vulkan
/// through MoltenVK) into this Metal layer, which sits *behind* the
/// transparent Flutter view, instead of a Flutter texture. mpv presents
/// each frame in step with the screen, and 10-bit HDR stays 10-bit: the
/// texture path judders at 1080p60, softens the picture and drops 4K60 HDR
/// frames (owner's box test, 2026-11-28; NuvioTVOS and MPVKit's tvOS demo
/// draw this way).
///
/// Dart (lib/services/apple_tv_video_plane.dart) asks for the layer
/// (`VesperPlane.Show`) and sets mpv's `wid` to it, then places the plane
/// where Flutter leaves a hole for the picture (`VesperPlane.Frame`: full
/// screen, the guide's preview, Home's or Sports Trak's mini player) and
/// hides it when no hole shows (`VesperPlane.Hide`). mpv always draws the
/// screen's full size: moving between places only changes the layer's
/// frame (Core Animation scales the picture), so mpv never rebuilds its
/// output (1067: every switch between the plane and the texture restarted
/// the decoder, a spinner at each step).
final class VesperVideoPlane {
  static let shared = VesperVideoPlane()

  private var plane: UIView?
  private let layer = VesperMetalLayer()

  static func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }

  /// The layer's address for mpv's `wid`; the plane stays hidden until
  /// [frame] places it. Nil when there is no window yet.
  func show() -> Int64? {
    guard let window = VesperVideoPlane.keyWindow() else { return nil }
    window.backgroundColor = .black

    if plane == nil {
      let view = UIView(frame: window.bounds)
      view.backgroundColor = .black
      view.isUserInteractionEnabled = false
      view.layer.masksToBounds = true
      view.isHidden = true
      // Found by the AetherEngine player's plane (vesper_aether), which
      // keeps the Flutter view see-through while either picture shows.
      view.accessibilityIdentifier = "VesperVideoPlane"
      // mpv does the letterboxing / cropping (keepaspect, video-scale-x / y);
      // the layer only scales its drawable to its frame.
      layer.contentsGravity = .resize
      layer.framebufferOnly = true
      layer.backgroundColor = UIColor.black.cgColor
      layer.frame = view.bounds
      view.layer.addSublayer(layer)
      plane = view
    }
    guard let view = plane else { return nil }
    // Behind every other view of the window (the Flutter view may sit in a
    // container view rather than straight in the window).
    if view.superview !== window || window.subviews.first !== view {
      view.removeFromSuperview()
      window.insertSubview(view, at: 0)
    }
    fixDrawable(window)
    return Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
  }

  /// The drawable stays the screen's real pixels (4K on a 4K TV) whatever
  /// the frame: mpv's output keeps one size.
  private func fixDrawable(_ window: UIWindow) {
    let size = window.bounds.size
    guard size.width > 1, size.height > 1 else { return }
    let scale = UIScreen.main.nativeScale
    let drawable = CGSize(
      width: (size.width * scale).rounded(.toNearestOrAwayFromZero),
      height: (size.height * scale).rounded(.toNearestOrAwayFromZero))
    layer.contentsScale = scale
    if layer.drawableSize != drawable {
      layer.drawableSize = drawable
    }
  }

  /// The Flutter view lets the plane show through where it paints nothing
  /// (the holes) only while the plane shows: a see-through Flutter view is
  /// blended over what's behind it on every frame, and 1066 / 1067 left it
  /// so for the rest of the run once the plane had been used (owner: hold
  /// menus slow again, Multiview "more laggy"). FlutterViewController's own
  /// switch when the engine has it, else the view and its layer.
  private func setFlutterOpaque(_ opaque: Bool) {
    guard let window = VesperVideoPlane.keyWindow(),
      let root = window.rootViewController,
      let flutterView = root.view, flutterView.layer.isOpaque != opaque
    else { return }
    // The AetherEngine player's picture (vesper_aether) still shows.
    if opaque,
      window.subviews.contains(where: {
        $0.accessibilityIdentifier == "VesperAetherPlane" && !$0.isHidden
      })
    {
      return
    }
    if root.responds(to: NSSelectorFromString("setViewOpaque:")) {
      root.setValue(opaque, forKey: "viewOpaque")
    }
    flutterView.isOpaque = opaque
    flutterView.layer.isOpaque = opaque
    flutterView.backgroundColor = opaque ? nil : .clear
  }

  /// Shows the plane at [rect] (window points, where Flutter's hole is).
  /// The plane keeps the window's size and the Metal layer its bounds: a
  /// transform scales and moves it there. 1068 resized the layer itself:
  /// MoltenVK takes the layer's bounds as the surface size, so mpv's
  /// swapchain was rebuilt at the guide preview's size and, back in full
  /// screen, drew the picture preview-sized in the top-left corner of a 4K
  /// drawable, rebuilding over and over (owner's photo: "the mini player
  /// does not expand", ESPN 4K dropping 160 frames per 10 s). [radius] is
  /// unused (Flutter's clip rounds the hole).
  func frame(_ rect: CGRect, radius: CGFloat) {
    guard let view = plane, let window = view.superview as? UIWindow else { return }
    let full = window.bounds
    guard full.width > 1, full.height > 1, rect.width > 0, rect.height > 0 else { return }
    setFlutterOpaque(false)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if view.bounds.size != full.size {
      view.transform = .identity
      view.frame = full
      layer.frame = view.bounds
      fixDrawable(window)
    }
    view.transform = CGAffineTransform(
      translationX: rect.midX - full.midX, y: rect.midY - full.midY
    ).scaledBy(x: rect.width / full.width, y: rect.height / full.height)
    view.isHidden = false
    CATransaction.commit()
  }

  /// No hole shows the picture: the Flutter view opaque again.
  func hide() {
    guard let view = plane, !view.isHidden else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.isHidden = true
    CATransaction.commit()
    setFlutterOpaque(true)
  }

  /// Send log: what the plane is (Dart logs it).
  func describe() -> String {
    let d = layer.drawableSize
    let flutterLayer = VesperVideoPlane.keyWindow()?.rootViewController?.view.layer
    let opaque = flutterLayer.map { $0.isOpaque ? "opaque" : "clear" } ?? "none"
    return "drawable \(Int(d.width))x\(Int(d.height)) scale \(layer.contentsScale), "
      + "Flutter view \(opaque)"
  }
}
