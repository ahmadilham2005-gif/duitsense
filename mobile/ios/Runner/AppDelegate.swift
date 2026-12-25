import CryptoKit
import CommonCrypto
import Vision
import ImageIO
import PDFKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let localPhotos = LocalPhotos()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DuitSenseReceipts") else { return }
    localPhotos.register(registrar.messenger())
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

private final class LocalPhotos: NSObject, UIDocumentPickerDelegate {
  enum Failure: Error { case invalid }
  private var reply: FlutterResult?
  private var exportData: Data?
  private let queue = DispatchQueue(label: "DuitSense.LocalPhotos")

  func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "duitsense/local-receipts", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any] ?? [:]
      if call.method == "export" || call.method == "import" {
        self.select(args, result)
        return
      }
      self.queue.async {
        do {
          let value = try self.perform(call.method, args)
          DispatchQueue.main.async { result(value) }
        } catch {
          DispatchQueue.main.async { result(self.failure()) }
        }
      }
    }
  }

  private func failure() -> FlutterError {
    FlutterError(code: "storage", message: "Local receipt operation failed", details: nil)
  }

  private func perform(_ method: String, _ args: [String: Any]) throws -> Any {
    let fm = FileManager.default
    var url = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("phone-receipts", isDirectory: true)
    if method == "directory" || method == "free" {
      try fm.createDirectory(at: url, withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.complete])
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try url.setResourceValues(values)
      if method == "directory" { return url.path }
      return try fm.attributesOfFileSystem(forPath: url.path)[.systemFreeSize] as? NSNumber ?? 0
    }
    func bytes(_ key: String) throws -> Data {
      guard let value = args[key] as? FlutterStandardTypedData else { throw Failure.invalid }
      return value.data
    }
    if method == "derive" {
      guard let password = args["password"] as? String else { throw Failure.invalid }
      let pass = Data(password.utf8).base64EncodedString()
      let salt = [UInt8](try bytes("salt"))
      var key = [UInt8](repeating: 0, count: 32)
      let code = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass, pass.utf8.count,
        salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600000, &key, 32)
      guard code == kCCSuccess else { throw Failure.invalid }
      return FlutterStandardTypedData(bytes: Data(key))
    }
    let key = SymmetricKey(data: try bytes("key"))
    let input = try bytes("data")
    guard let label = args["aad"] as? String, key.bitCount == 256 else { throw Failure.invalid }
    let aad = Data(label.utf8)
    if method == "seal" {
      guard let data = try AES.GCM.seal(input, using: key, authenticating: aad).combined else { throw Failure.invalid }
      return FlutterStandardTypedData(bytes: data)
    }
    guard method == "open" else { throw Failure.invalid }
    let box = try AES.GCM.SealedBox(combined: input)
    return FlutterStandardTypedData(bytes: try AES.GCM.open(box, using: key, authenticating: aad))
  }

  private func select(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard reply == nil, var top = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
      .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController else {
      result(failure()); return
    }
    while let next = top.presentedViewController { top = next }
    exportData = (args["data"] as? FlutterStandardTypedData)?.data
    reply = result
    let picker = UIDocumentPickerViewController(documentTypes: [exportData == nil ? "public.data" : "public.folder"], in: .open)
    picker.delegate = self
    top.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    reply?(nil); reply = nil; exportData = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let respond = reply else { return }
    let output = exportData
    reply = nil; exportData = nil
    queue.async {
      do {
        guard let url = urls.first, url.isFileURL, url.startAccessingSecurityScopedResource() else { throw Failure.invalid }
        defer { url.stopAccessingSecurityScopedResource() }
        let info = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .fileSizeKey, .volumeIsLocalKey])
        guard info.isUbiquitousItem != true, info.volumeIsLocal == true else { throw Failure.invalid }
        if let data = output {
          let destination = url.appendingPathComponent("DuitSense-\(UUID().uuidString).dsrbackup")
          try data.write(to: destination, options: [.atomic, .completeFileProtection])
          DispatchQueue.main.async { respond(true) }
        } else {
          guard let size = info.fileSize, size <= 16777264 else { throw Failure.invalid }
          let data = try Data(contentsOf: url)
          DispatchQueue.main.async { respond(FlutterStandardTypedData(bytes: data)) }
        }
      } catch { DispatchQueue.main.async { respond(self.failure()) } }
    }
  }
}
