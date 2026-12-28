import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    // Dart 端在 lib/app/screen_awake.dart
    if let registrar = registrar(forPlugin: "ScreenAwake") {
      FlutterMethodChannel(name: "daredevil/screen", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "keepOn" else {
            result(FlutterMethodNotImplemented)
            return
          }
          application.isIdleTimerDisabled = call.arguments as? Bool ?? false
          result(nil)
        }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
