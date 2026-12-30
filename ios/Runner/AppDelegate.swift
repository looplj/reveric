import Flutter
import os
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ComposeVideoTextures") {
      _ = ComposeVideoTextures(registrar)
    }
    registerDirectorStorage(engineBridge)
    registerSystemUi(engineBridge)
  }

  private func registerDirectorStorage(_ engineBridge: FlutterImplicitEngineBridge) {
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DirectorStorage") else { return }
    let channel = FlutterMethodChannel(name: "ai.reveric.director/storage", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "availableBytes", let args = call.arguments as? [String: Any], let path = args["path"] as? String else { result(FlutterMethodNotImplemented); return }
      do {
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: path)
        guard let bytes = attrs[.systemFreeSize] as? NSNumber else { throw NSError(domain: "storage_probe_failed", code: 1) }
        result(bytes.int64Value)
      } catch { result(FlutterError(code: "storage_probe_failed", message: "Unable to query private volume", details: nil)) }
    }
  }

  private func registerSystemUi(_ engineBridge: FlutterImplicitEngineBridge) {
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RevericSystemUi") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "reveric/system_ui",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "snapToDeviceOrientation":
        SystemUiOrientation.snapToDevice()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

// Flutter #13238：横屏锁解除后，按物理设备方向强制一次界面旋转。
// .agents/rules/flutter-workarounds.md
private enum SystemUiOrientation {
  private static let log = Logger(subsystem: "ai.reveric", category: "SystemUi")

  static func snapToDevice() {
    DispatchQueue.main.async {
      guard let scene = foregroundScene() else {
        return
      }
      let mask = targetMask()
      let interface = currentInterfaceOrientation(of: scene)
      if interfaceOrientation(for: mask) == interface {
        return
      }
      if #available(iOS 16.0, *) {
        requestGeometry(scene: scene, mask: mask, retry: true)
      } else {
        forceLegacyRotation(mask)
      }
    }
  }

  private static func foregroundScene() -> UIWindowScene? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
  }

  /// UIDevice 与 UIInterface 的横屏左右是相反的。
  private static func targetMask() -> UIInterfaceOrientationMask {
    let mask: UIInterfaceOrientationMask
    switch UIDevice.current.orientation {
    case .portrait:
      mask = .portrait
    case .portraitUpsideDown:
      mask = .portraitUpsideDown
    case .landscapeLeft:
      mask = .landscapeRight
    case .landscapeRight:
      mask = .landscapeLeft
    default:
      mask = .portrait
    }
    if UIDevice.current.userInterfaceIdiom != .pad && mask == .portraitUpsideDown {
      return .portrait
    }
    return mask
  }

  private static func currentInterfaceOrientation(of scene: UIWindowScene) -> UIInterfaceOrientation {
    if #available(iOS 16.0, *) {
      return scene.effectiveGeometry.interfaceOrientation
    }
    return scene.interfaceOrientation
  }

  private static func interfaceOrientation(for mask: UIInterfaceOrientationMask) -> UIInterfaceOrientation {
    if mask == .portrait {
      return .portrait
    }
    if mask == .portraitUpsideDown {
      return .portraitUpsideDown
    }
    if mask == .landscapeLeft {
      return .landscapeLeft
    }
    if mask == .landscapeRight {
      return .landscapeRight
    }
    return .unknown
  }

  @available(iOS 16.0, *)
  private static func requestGeometry(
    scene: UIWindowScene,
    mask: UIInterfaceOrientationMask,
    retry: Bool
  ) {
    updateSupportedOrientations(in: scene)
    let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
    scene.requestGeometryUpdate(preferences) { error in
      guard retry else {
        log.error(
          "Failed to restore interface orientation: \(error.localizedDescription, privacy: .public)"
        )
        return
      }
      DispatchQueue.main.async {
        requestGeometry(scene: scene, mask: mask, retry: false)
      }
    }
  }

  @available(iOS 16.0, *)
  private static func updateSupportedOrientations(in scene: UIWindowScene) {
    let root = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController
    var pending: [UIViewController] = root.map { [$0] } ?? []
    while let controller = pending.popLast() {
      controller.setNeedsUpdateOfSupportedInterfaceOrientations()
      pending.append(contentsOf: controller.children)
      if let presented = controller.presentedViewController {
        pending.append(presented)
      }
    }
  }

  private static func forceLegacyRotation(_ mask: UIInterfaceOrientationMask) {
    let orientation = interfaceOrientation(for: mask)
    guard orientation != .unknown else {
      return
    }
    UIDevice.current.setValue(NSNumber(value: orientation.rawValue), forKey: "orientation")
    UIViewController.attemptRotationToDeviceOrientation()
  }
}
