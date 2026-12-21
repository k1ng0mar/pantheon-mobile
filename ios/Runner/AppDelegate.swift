import Contacts
import CoreLocation
import EventKit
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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PantheonNative")
    else { return }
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
      case "readDeviceData":
        self.readDeviceData(
          category: args["category"] as? String ?? "", result: result)
      case "writeDeviceData":
        self.writeDeviceData(
          category: args["category"] as? String ?? "",
          action: args["action"] as? String ?? "",
          params: args["params"] as? [String: Any] ?? [:],
          result: result)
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

  /// Device-data readers for the consented sharing categories.
  /// Dart gates on server consent and asks the OS permission first;
  /// authorization is re-checked here. Health has no reader (no
  /// HealthKit entitlement in this build) and answers nil.
  private func readDeviceData(category: String, result: @escaping FlutterResult) {
    switch category {
    case "calendar":
      let store = EKEventStore()
      let status = EKEventStore.authorizationStatus(for: .event)
      let granted: Bool
      if #available(iOS 17.0, *) {
        granted = status == .fullAccess || status == .authorized
      } else {
        granted = status == .authorized
      }
      guard granted else {
        result(["error": "permission_denied"])
        return
      }
      let now = Date()
      let predicate = store.predicateForEvents(
        withStart: now, end: now.addingTimeInterval(30 * 86_400), calendars: nil)
      let items = store.events(matching: predicate).prefix(200).map { event in
        [
          "title": event.title ?? "",
          "begin_ms": Int(event.startDate.timeIntervalSince1970 * 1000),
          "end_ms": Int(event.endDate.timeIntervalSince1970 * 1000),
          "location": event.location ?? "",
          "all_day": event.isAllDay,
        ] as [String: Any]
      }
      result(["items": Array(items)])
    case "contacts":
      guard CNContactStore.authorizationStatus(for: .contacts) == .authorized
      else {
        result(["error": "permission_denied"])
        return
      }
      let store = CNContactStore()
      let request = CNContactFetchRequest(keysToFetch: [
        CNContactGivenNameKey as CNKeyDescriptor,
        CNContactFamilyNameKey as CNKeyDescriptor,
        CNContactPhoneNumbersKey as CNKeyDescriptor,
      ])
      var items: [[String: Any]] = []
      do {
        try store.enumerateContacts(with: request) { contact, stop in
          let name = [contact.givenName, contact.familyName]
            .filter { !$0.isEmpty }.joined(separator: " ")
          for phone in contact.phoneNumbers {
            items.append(["name": name, "phone": phone.value.stringValue])
            if items.count >= 500 { stop.pointee = true; return }
          }
        }
        result(["items": items])
      } catch {
        result(["error": "read_failed"])
      }
    case "location":
      let manager = CLLocationManager()
      let status = manager.authorizationStatus
      guard status == .authorizedWhenInUse || status == .authorizedAlways
      else {
        result(["error": "permission_denied"])
        return
      }
      // Last known fix only; no background tracking is started here.
      guard let fix = manager.location else {
        result(["error": "no_fix"])
        return
      }
      result([
        "latitude": fix.coordinate.latitude,
        "longitude": fix.coordinate.longitude,
        "accuracy_m": fix.horizontalAccuracy,
        "fix_ms": Int(fix.timestamp.timeIntervalSince1970 * 1000),
      ])
    default:
      result(nil)
    }
  }

  /// Write one queued device-data command: calendar add_event only.
  /// Dart asks for access first; authorization is re-checked here and
  /// reported, never requested, because this runs off the UI path.
  /// Answers ["ok": true] or ["ok": false, "error": ...], so no normal
  /// failure throws across the channel.
  private func writeDeviceData(
    category: String, action: String, params: [String: Any],
    result: @escaping FlutterResult
  ) {
    guard category == "calendar", action == "add_event" else {
      result(["ok": false, "error": "unsupported"])
      return
    }
    let status = EKEventStore.authorizationStatus(for: .event)
    let granted: Bool
    if #available(iOS 17.0, *) {
      granted = status == .fullAccess || status == .authorized
    } else {
      granted = status == .authorized
    }
    guard granted else {
      result(["ok": false, "error": "permission_denied"])
      return
    }
    let beginMs = (params["begin_ms"] as? NSNumber)?.int64Value ?? 0
    let endMs = (params["end_ms"] as? NSNumber)?.int64Value ?? 0
    let store = EKEventStore()
    let event = EKEvent(eventStore: store)
    event.title = params["title"] as? String ?? ""
    event.startDate = Date(timeIntervalSince1970: TimeInterval(beginMs) / 1000)
    event.endDate = Date(timeIntervalSince1970: TimeInterval(endMs) / 1000)
    event.isAllDay = (params["all_day"] as? NSNumber)?.boolValue ?? false
    event.location = params["location"] as? String
    do {
      try store.save(event, span: .thisEvent, commit: true)
      result(["ok": true])
    } catch {
      result(["ok": false, "error": error.localizedDescription])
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
