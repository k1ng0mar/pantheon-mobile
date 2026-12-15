import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerNativeChannel(engineBridge)
  }

  /// Native channel `dev.pantheon/native`, mirroring Android:
  /// share out (system sheet) and alternate app icons. There is no
  /// iOS share extension yet, so getInitialShare answers nil and
  /// onShare never fires here.
  private func registerNativeChannel(_ engineBridge: FlutterImplicitEngineBridge) {
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PantheonNative")
    let channel = FlutterMethodChannel(
      name: "dev.pantheon/native", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "getInitialShare":
        result(nil)
      case "shareText":
        let text = args["text"] as? String ?? ""
        self.presentShare(items: [text], result: result)
      case "shareFile":
        guard let path = args["path"] as? String,
          FileManager.default.fileExists(atPath: path)
        else {
          result(false)
          return
        }
        self.presentShare(items: [URL(fileURLWithPath: path)], result: result)
      case "setAppIcon":
        let name = args["name"] as? String ?? "default"
        let iconName: String?
        switch name {
        case "black": iconName = "AppIconBlack"
        case "white": iconName = "AppIconWhite"
        default: iconName = nil
        }
        guard UIApplication.shared.supportsAlternateIcons else {
          result(false)
          return
        }
        UIApplication.shared.setAlternateIconName(iconName) { error in
          result(error == nil)
        }
      case "getAppIcon":
        switch UIApplication.shared.alternateIconName {
        case "AppIconBlack": result("black")
        case "AppIconWhite": result("white")
        default: result("default")
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func presentShare(items: [Any], result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
        let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
      else {
        result(false)
        return
      }
      var presenter = root
      while let presented = presenter.presentedViewController {
        presenter = presented
      }
      let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
      // iPad popover anchor, without it the sheet crashes on iPad.
      sheet.popoverPresentationController?.sourceView = presenter.view
      sheet.popoverPresentationController?.sourceRect = CGRect(
        x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
      presenter.present(sheet, animated: true)
      result(true)
    }
  }
}
