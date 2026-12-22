import Flutter
import UIKit

final class IncomingRouterBridge {
  static let shared = IncomingRouterBridge()

  private var shareChannel: FlutterMethodChannel?
  private var appLinkChannel: FlutterMethodChannel?

  private var pendingSharedPaths: [String] = []
  private var pendingAppLinks: [String] = []

  private init() {}

  func register(with messenger: FlutterBinaryMessenger) {
    let share = FlutterMethodChannel(name: "com.tgramdrive/share", binaryMessenger: messenger)
    share.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      if call.method == "consumeSharedFiles" {
        let paths = self.pendingSharedPaths
        self.pendingSharedPaths.removeAll()
        result(paths)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.shareChannel = share

    let links = FlutterMethodChannel(name: "com.tgramdrive/app_links", binaryMessenger: messenger)
    links.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      if call.method == "consumeAppLinks" {
        let items = self.pendingAppLinks
        self.pendingAppLinks.removeAll()
        result(items)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.appLinkChannel = links
  }

  func handleIncomingURL(_ url: URL) {
    if url.isFileURL {
      if let copied = copyFileToShareCache(url) {
        pendingSharedPaths.append(copied)
        shareChannel?.invokeMethod("onSharedFiles", arguments: [copied])
      }
      return
    }
    let str = url.absoluteString
    if !str.isEmpty {
      pendingAppLinks.append(str)
      appLinkChannel?.invokeMethod("onAppLink", arguments: str)
    }
  }

  func handleUserActivity(_ userActivity: NSUserActivity) -> Bool {
    guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
          let url = userActivity.webpageURL else {
      return false
    }
    handleIncomingURL(url)
    return true
  }

  private func isPrivateAppFile(_ url: URL) -> Bool {
    let resolved = url.standardizedFileURL.resolvingSymlinksInPath().path
    let homeURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let protectedDirs = [
      homeURL.appendingPathComponent("Library", isDirectory: true).path,
      homeURL.appendingPathComponent("Documents", isDirectory: true).path,
    ]
    return protectedDirs.contains { resolved == $0 || resolved.hasPrefix($0 + "/") }
  }

  private func copyFileToShareCache(_ url: URL) -> String? {
    guard url.isFileURL, !isPrivateAppFile(url) else {
      return nil
    }
    let hasAccess = url.startAccessingSecurityScopedResource()
    defer {
      if hasAccess {
        url.stopAccessingSecurityScopedResource()
      }
    }

    let fm = FileManager.default
    let batchDir = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("incoming_shares", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
      try fm.createDirectory(at: batchDir, withIntermediateDirectories: true)
      let rawName = url.lastPathComponent
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "\\", with: "_")
        .replacingOccurrences(of: "\u{0}", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let name = (rawName.isEmpty || rawName == "." || rawName == "..")
        ? "shared_\(Int(Date().timeIntervalSince1970))"
        : rawName
      let dest = batchDir.appendingPathComponent(name).standardizedFileURL
      let batchPrefix = batchDir.standardizedFileURL.path + "/"
      guard dest.path.hasPrefix(batchPrefix) else {
        try? fm.removeItem(at: batchDir)
        return nil
      }
      if fm.fileExists(atPath: dest.path) {
        try fm.removeItem(at: dest)
      }
      try fm.copyItem(at: url, to: dest)
      return dest.path
    } catch {
      try? fm.removeItem(at: batchDir)
      return nil
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[.url] as? URL {
      IncomingRouterBridge.shared.handleIncomingURL(url)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    IncomingRouterBridge.shared.handleIncomingURL(url)
    return true
  }

  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    if IncomingRouterBridge.shared.handleUserActivity(userActivity) {
      return true
    }
    return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    IncomingRouterBridge.shared.register(with: engineBridge.applicationRegistrar.messenger())
  }
}
