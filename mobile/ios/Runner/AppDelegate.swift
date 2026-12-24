import Vision
import ImageIO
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
      case "pdf", "image":
        guard let input = call.arguments as? FlutterStandardTypedData,
              input.data.count <= 2_000_000 else { result(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let text = try Self.read(input.data, pdf: call.method == "pdf")
            guard text.count <= 64000 else { throw ReadError.invalid }
            DispatchQueue.main.async { result(text) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "unreadable", message: "Unreadable attachment", details: nil))
            }
          }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
  private enum ReadError: Error { case invalid }

  private static func recognize(_ image: CGImage?) throws -> String {
    guard let image = image else { throw ReadError.invalid }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
      .joined(separator: "\n")
  }

  private static func read(_ data: Data, pdf: Bool) throws -> String {
    if !pdf {
      guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ReadError.invalid }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048
      ]
      return try recognize(CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary))
    }
    guard let document = PDFDocument(data: data), (1...5).contains(document.pageCount) else {
      throw ReadError.invalid
    }
    return try (0..<document.pageCount).map { index -> String in
      guard let page = document.page(at: index) else { throw ReadError.invalid }
      if let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return text
      }
      return try recognize(page.thumbnail(of: CGSize(width: 1600, height: 1600), for: .mediaBox).cgImage)
    }.joined(separator: "\n")
  }
}
