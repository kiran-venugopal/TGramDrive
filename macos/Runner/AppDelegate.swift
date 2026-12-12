import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var shareChannel: FlutterMethodChannel?
  private var appLinkChannel: FlutterMethodChannel?

  private var pendingSharedPaths: [String] = []
  private var pendingAppLinks: [String] = []

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      let messenger = controller.engine.binaryMessenger
      shareChannel = FlutterMethodChannel(name: "com.tgramdrive/share", binaryMessenger: messenger)
      shareChannel?.setMethodCallHandler { [weak self] call, result in
        guard let self else { return }
        if call.method == "consumeSharedFiles" {
          let paths = self.pendingSharedPaths
          self.pendingSharedPaths.removeAll()
          result(paths)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }

      appLinkChannel = FlutterMethodChannel(name: "com.tgramdrive/app_links", binaryMessenger: messenger)
      appLinkChannel?.setMethodCallHandler { [weak self] call, result in
        guard let self else { return }
        if call.method == "consumeAppLinks" {
          let links = self.pendingAppLinks
          self.pendingAppLinks.removeAll()
          result(links)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    var filePaths: [String] = []
    for url in urls {
      if url.isFileURL {
        filePaths.append(url.path)
      } else {
        let link = url.absoluteString
        if !link.isEmpty {
          pendingAppLinks.append(link)
          appLinkChannel?.invokeMethod("onAppLink", arguments: link)
        }
      }
    }
    if !filePaths.isEmpty {
      pendingSharedPaths.append(contentsOf: filePaths)
      shareChannel?.invokeMethod("onSharedFiles", arguments: filePaths)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
