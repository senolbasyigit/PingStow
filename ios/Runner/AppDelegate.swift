import AppIntents
import Flutter
import PingStowKit
import UIKit

/// Makes the "Bildirimi Kaydet" action from PingStowKit visible to Shortcuts.
struct RunnerIntents: AppIntentsPackage {
  static var includedPackages: [any AppIntentsPackage.Type] { [PingStowIntents.self] }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let service = ArchiveService()
  private var channel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    NotificationCenter.default.addObserver(
      self, selector: #selector(leftScreen), name: UIApplication.didEnterBackgroundNotification, object: nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  @objc private func leftScreen() {
    service.relock()
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PingStowArchive") else { return }
    let channel = FlutterMethodChannel(name: "pingstow/archive", binaryMessenger: registrar.messenger())
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      if call.method == "shortcuts" {
        if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
        result(nil)
        return
      }
      let method = call.method
      let arguments = call.arguments
      Task { @MainActor in
        do {
          let value = try await self.service.handle(method, arguments)
          if let data = value as? Data {
            result(FlutterStandardTypedData(bytes: data))
          } else {
            result(value)
          }
        } catch let error as ServiceError {
          if error.code == "unsupported" {
            result(FlutterMethodNotImplemented)
          } else {
            result(FlutterError(code: error.code, message: error.message, details: nil))
          }
        } catch {
          result(FlutterError(code: "action", message: "İşlem başlatılamadı.", details: nil))
        }
      }
    }
  }
}
