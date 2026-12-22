import Cocoa
import FlutterMacOS
import Quartz

class MainFlutterWindow: NSWindow, QLPreviewPanelDataSource {
  private var previewURL: NSURL?
  private var channel: FlutterMethodChannel?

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
      guard let self, let path = call.arguments as? String else {
        result(FlutterError(code: "invalid", message: "File unavailable", details: nil))
        return
      }
      let url = URL(fileURLWithPath: path)
      switch call.method {
      case "reveal": NSWorkspace.shared.activateFileViewerSelecting([url])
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
