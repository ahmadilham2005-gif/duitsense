import PDFKit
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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DuitSenseReceipts") else { return }
    let channel = FlutterMethodChannel(name: "duitsense/receipts", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "clientId":
        let info = Bundle.main.infoDictionary ?? [:]
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard let id = info["GIDClientID"] as? String,
              schemes.contains(id.split(separator: ".").reversed().joined(separator: ".")) else {
          result(nil)
          return
        }
        result(id)
      case "pdf":
        guard let input = call.arguments as? FlutterStandardTypedData,
              input.data.count <= 2_000_000 else { result(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
          let document = PDFDocument(data: input.data)
          let text = (0..<min(document?.pageCount ?? 0, 5)).compactMap {
            document?.page(at: $0)?.string
          }.joined(separator: "\n")
          DispatchQueue.main.async { result(text) }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}
