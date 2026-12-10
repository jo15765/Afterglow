// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// The app side of the AetherEngine player (third_party/vesper_aether/README.md).
// The SAME file is in ios/Classes and tvos/Classes (test/aether_plugin_sources_test.dart
// keeps them equal): change both.
//
// - Loads VesperAetherEngine.framework (AetherEngine + its bridge, built for
//   iOS / tvOS 18 on CI) at run time, only on iOS / tvOS 18 or newer. The app
//   embeds it without linking it, so older systems never load it and keep
//   mpv. Without the framework (a local build, a failed CI step) `available`
//   says why and the app stays on mpv.
// - Channel `vesper/aether`: the Dart side is lib/services/aether/.
// - The picture: each player's view sits behind the transparent Flutter view
//   (like the Apple TV mpv plane, VesperVideoPlane.swift), placed where Flutter
//   leaves a hole (`frame`), hidden when no hole shows (`hide`).

#if canImport(Flutter)
  import Flutter
#endif
import UIKit

/// The bridge's methods (VesperAetherBridge.swift in the engine framework).
/// The selectors must match the bridge's exactly.
@objc protocol VesperAetherCalls: NSObjectProtocol {
  @objc(versionString) func versionString() -> String
  @objc(setLogSink:) func setLogSink(_ sink: @escaping ([String]) -> Void)
  @objc(create:events:) func create(_ id: Int, events: @escaping ([String: Any]) -> Void)
    -> UIView?
  @objc(call:method:args:reply:) func call(
    _ id: Int, method: String, args: [String: Any], reply: @escaping (Any?) -> Void)
  @objc(dispose:) func dispose(_ id: Int)
}

public class VesperAetherPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "vesper/aether", binaryMessenger: registrar.messenger())
    let instance = VesperAetherPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  private let channel: FlutterMethodChannel
  private var bridge: VesperAetherCalls?
  private var checked = false
  private var why = "not checked"
  private var version = ""
  private var views: [Int: UIView] = [:]

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  /// Loads the engine framework once. Nil with [why] when it can't be used.
  private func loadBridge() -> VesperAetherCalls? {
    if checked { return bridge }
    checked = true
    guard #available(iOS 18.0, tvOS 18.0, *) else {
      why = "needs iOS / tvOS 18 (this is \(UIDevice.current.systemVersion))"
      return nil
    }
    guard let dir = Bundle.main.privateFrameworksPath else {
      why = "no Frameworks folder"
      return nil
    }
    let path = (dir as NSString).appendingPathComponent("VesperAetherEngine.framework")
    guard FileManager.default.fileExists(atPath: path) else {
      why = "not in this build"
      return nil
    }
    guard let bundle = Bundle(path: path) else {
      why = "the framework can't be read"
      return nil
    }
    do {
      try bundle.loadAndReturnError()
    } catch {
      why = "did not load: \(error.localizedDescription)"
      return nil
    }
    guard let type = NSClassFromString("VesperAetherBridge") as? NSObject.Type else {
      why = "no VesperAetherBridge in the framework"
      return nil
    }
    let object = type.init()
    for name in ["versionString", "setLogSink:", "create:events:", "call:method:args:reply:", "dispose:"]
    where !object.responds(to: NSSelectorFromString(name)) {
      why = "the bridge has no \(name)"
      return nil
    }
    let calls = unsafeBitCast(object, to: VesperAetherCalls.self)
    version = calls.versionString()
    calls.setLogSink { [weak self] lines in
      self?.channel.invokeMethod("log", arguments: lines)
    }
    bridge = calls
    why = "ok"
    return calls
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let id = args["id"] as? Int ?? 0
    switch call.method {
    case "available":
      let ok = loadBridge() != nil
      result(["ok": ok, "why": why, "version": version, "os": UIDevice.current.systemVersion])
    case "create":
      guard let bridge = loadBridge() else {
        result(["ok": false, "why": why])
        return
      }
      let view = bridge.create(id) { [weak self] event in
        var payload = event
        payload["id"] = id
        self?.channel.invokeMethod("event", arguments: payload)
      }
      if let view {
        views[id]?.removeFromSuperview()
        views[id] = view
        view.isHidden = true
      }
      result(["ok": view != nil, "why": view == nil ? "the engine did not start" : "ok"])
    case "dispose":
      views.removeValue(forKey: id)?.removeFromSuperview()
      bridge?.dispose(id)
      AetherPlane.shared.refresh()
      result(nil)
    case "frame":
      guard let view = views[id] else {
        result(nil)
        return
      }
      let rect = CGRect(
        x: args["x"] as? Double ?? 0, y: args["y"] as? Double ?? 0,
        width: args["w"] as? Double ?? 0, height: args["h"] as? Double ?? 0)
      AetherPlane.shared.show(view, at: rect)
      result(nil)
    case "hide":
      if let view = views[id] { AetherPlane.shared.hide(view) }
      result(nil)
    default:
      guard let bridge = bridge else {
        result(["ok": false, "kind": "unavailable", "message": why])
        return
      }
      bridge.call(id, method: call.method, args: args) { answer in result(answer) }
    }
  }
}

/// Where the players' pictures show: one container behind every other view
/// of the window, the Flutter view see-through only while a picture shows.
final class AetherPlane {
  static let shared = AetherPlane()
  static let identifier = "VesperAetherPlane"

  private var container: UIView?

  private static func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }

  private func ensureContainer(in window: UIWindow) -> UIView {
    let view = container ?? {
      let made = UIView(frame: window.bounds)
      made.backgroundColor = .black
      made.isUserInteractionEnabled = false
      made.clipsToBounds = true
      made.accessibilityIdentifier = AetherPlane.identifier
      container = made
      return made
    }()
    if view.superview !== window || window.subviews.first !== view {
      view.removeFromSuperview()
      window.insertSubview(view, at: 0)
    }
    if view.frame != window.bounds { view.frame = window.bounds }
    return view
  }

  /// [view] at [rect] (window points: where Flutter's hole is).
  func show(_ view: UIView, at rect: CGRect) {
    guard let window = AetherPlane.keyWindow(), rect.width > 0, rect.height > 0 else { return }
    window.backgroundColor = .black
    let box = ensureContainer(in: window)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if view.superview !== box {
      view.removeFromSuperview()
      box.addSubview(view)
    }
    for other in box.subviews where other !== view { other.isHidden = true }
    view.frame = rect
    view.isHidden = false
    box.isHidden = false
    CATransaction.commit()
    AetherPlane.setFlutterOpaque(false)
  }

  func hide(_ view: UIView) {
    guard !view.isHidden else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.isHidden = true
    CATransaction.commit()
    refresh()
  }

  /// No picture shows: the container hides and the Flutter view is opaque
  /// again (cheaper for every frame drawn meanwhile).
  func refresh() {
    guard let box = container else { return }
    let showing = box.subviews.contains { !$0.isHidden && $0.superview === box }
    if showing { return }
    box.isHidden = true
    AetherPlane.setFlutterOpaque(true)
  }

  /// FlutterViewController's own switch, else the view and its layer. Never
  /// opaque while the Apple TV mpv plane (VesperVideoPlane, same window)
  /// still shows a picture.
  static func setFlutterOpaque(_ opaque: Bool) {
    guard let window = keyWindow(), let root = window.rootViewController,
      let flutterView = root.view
    else { return }
    if opaque,
      window.subviews.contains(where: {
        $0.accessibilityIdentifier == "VesperVideoPlane" && !$0.isHidden
      })
    {
      return
    }
    guard flutterView.layer.isOpaque != opaque else { return }
    if root.responds(to: NSSelectorFromString("setViewOpaque:")) {
      root.setValue(opaque, forKey: "viewOpaque")
    }
    flutterView.isOpaque = opaque
    flutterView.layer.isOpaque = opaque
    flutterView.backgroundColor = opaque ? nil : .clear
  }
}
