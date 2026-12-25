import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  /// 結束前要等資料庫關好（見 Dart 端的 shutDownDatabaseForExit），剛開 App 時
  /// 可能要好幾秒；先把視窗收起來，看起來才是馬上關掉
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    sender.hide(nil)
    return super.applicationShouldTerminate(sender)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
