import Cocoa
import FlutterMacOS
import Quartz
import UserNotifications

class MainFlutterWindow: NSWindow, QLPreviewPanelDataSource {
  private var previewURL: NSURL?
  private var channel: FlutterMethodChannel?
  private let folderGrants = FolderGrants()

  override func awakeFromNib() {
    let controller = FlutterViewController()
    contentViewController = controller
    contentMinSize = NSSize(width: 830, height: 575)
    setContentSize(NSSize(width: 1120, height: 740))
    center()
    title = "Echo"
    RegisterGeneratedPlugins(registry: controller)
    channel = FlutterMethodChannel(name: "echo/files", binaryMessenger: controller.engine.binaryMessenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      if ["rememberFolders", "accessFolders", "releaseFolders"].contains(call.method),
         let grants = self?.folderGrants {
        grants.handle(call, result: result)
        return
      }
      guard let self, let path = call.arguments as? String else {
        result(FlutterError(code: "invalid", message: "File unavailable", details: nil))
        return
      }
      let url = URL(fileURLWithPath: path)
      switch call.method {
      case "requestNotices":
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { allowed, _ in
          DispatchQueue.main.async { result(allowed) }
        }
        return
      case "notice":
        let content = UNMutableNotificationContent()
        content.title = "Echo scan complete"
        content.body = path
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
          DispatchQueue.main.async {
            if let error {
              result(FlutterError(code: "notice", message: error.localizedDescription, details: nil))
            } else { result(nil) }
          }
        }
        return
      case "reveal": NSWorkspace.shared.activateFileViewerSelecting([url])
      case "code":
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode"),
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
          result(FlutterError(code: "code", message: "VS Code or folder unavailable", details: nil))
          return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, error in
          DispatchQueue.main.async {
            if let error {
              result(FlutterError(code: "code", message: error.localizedDescription, details: nil))
            } else { result(nil) }
          }
        }
        return
      case "open":
        guard NSWorkspace.shared.open(url) else {
          result(FlutterError(code: "open", message: "Unable to open this file", details: nil))
          return
        }
      case "preview":
        self.previewURL = url as NSURL
        guard let panel = QLPreviewPanel.shared() else {
          result(FlutterError(code: "preview", message: "Quick Look unavailable", details: nil))
          return
        }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
      default: result(FlutterMethodNotImplemented); return
      }
      result(nil)
    }
    super.awakeFromNib()
  }

  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    return previewURL
  }
}

// Profile bookmarks are opt-in, read-only and resolved only when using that
// profile. A moved folder must be selected again, never followed silently.
private final class FolderGrants {
  private let queue = DispatchQueue(label: "dev.echoapp.echo.profile-access")
  private var active: [String: [URL]] = [:]

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    queue.async {
      do {
        let reply: Any?
        switch call.method {
        case "rememberFolders":
          guard let roots = call.arguments as? [String], !roots.isEmpty else {
            throw CocoaError(.fileReadInvalidFileName)
          }
          var saved: [String: String] = [:]
          for root in roots {
            let url = URL(fileURLWithPath: root, isDirectory: true)
            let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
            saved[root] = data.base64EncodedString()
          }
          reply = saved
        case "accessFolders":
          guard let args = call.arguments as? [String: Any], let name = args["name"] as? String,
                let roots = args["roots"] as? [String], let saved = args["saved"] as? [String: String],
                !roots.isEmpty, Set(roots) == Set(saved.keys) else {
            throw CocoaError(.fileReadInvalidFileName)
          }
          var opened: [URL] = []
          do {
            for root in roots {
              guard let encoded = saved[root], let data = Data(base64Encoded: encoded) else {
                throw CocoaError(.fileReadCorruptFile)
              }
              var stale = false
              let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                relativeTo: nil, bookmarkDataIsStale: &stale)
              guard !stale, url.isFileURL,
                    url.standardizedFileURL.path == URL(fileURLWithPath: root).standardizedFileURL.path,
                    url.startAccessingSecurityScopedResource() else {
                throw CocoaError(.fileReadNoPermission)
              }
              opened.append(url)
              guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw CocoaError(.fileReadNoSuchFile)
              }
            }
          } catch {
            opened.forEach { $0.stopAccessingSecurityScopedResource() }
            throw error
          }
          self.active.updateValue(opened, forKey: name)?.forEach { $0.stopAccessingSecurityScopedResource() }
          reply = nil
        default:
          if let name = call.arguments as? String {
            self.active.removeValue(forKey: name)?.forEach { $0.stopAccessingSecurityScopedResource() }
          }
          reply = nil
        }
        DispatchQueue.main.async { result(reply) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "folder_access", message: "Reconnect the drive and choose the folders again.", details: nil))
        }
      }
    }
  }

  deinit { active.values.joined().forEach { $0.stopAccessingSecurityScopedResource() } }
}
