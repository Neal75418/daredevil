import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // 設定最小視窗尺寸，防止佈局溢出
    self.minSize = NSSize(width: 400, height: 600)

    // 記住視窗的大小與位置：設名稱時會套用上次存的（要在設完最小尺寸之後）
    self.setFrameAutosaveName("MainFlutterWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
