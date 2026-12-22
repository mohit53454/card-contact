import Flutter
import UIKit
import Vision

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
    CardOcrBridge.register(messenger: engineBridge.applicationRegistrar.messenger())
  }
}

/// On-device card scanner. Uses Apple Vision for text and QR codes.
/// Everything runs on the phone. No network is needed.
private final class CardOcrBridge {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "card_contacts/ocr", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "scanImage" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let arguments = call.arguments as? [String: Any],
        let path = arguments["path"] as? String
      else {
        result(FlutterError(code: "BAD_ARGS", message: "Missing image path.", details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let payload = scanImage(path: path)
        DispatchQueue.main.async {
          if let error = payload["error"] as? String {
            result(FlutterError(code: "SCAN_FAILED", message: error, details: nil))
          } else {
            result(payload)
          }
        }
      }
    }
  }

  private static func scanImage(path: String) -> [String: Any] {
    guard let image = UIImage(contentsOfFile: path), let cgImage = image.cgImage else {
      return ["error": "Could not read the image."]
    }
    let handler = VNImageRequestHandler(
      cgImage: cgImage,
      orientation: CGImagePropertyOrientation(image.imageOrientation),
      options: [:]
    )
    let textRequest = VNRecognizeTextRequest()
    textRequest.recognitionLevel = .accurate
    textRequest.usesLanguageCorrection = true
    // English only, so letters are not read as look-alike Cyrillic ones.
    textRequest.recognitionLanguages = ["en-US"]
    let barcodeRequest = VNDetectBarcodesRequest()
    barcodeRequest.symbologies = [.qr]

    do {
      try handler.perform([textRequest, barcodeRequest])
    } catch {
      return ["error": error.localizedDescription]
    }

    var lines: [[String: Any]] = []
    for observation in textRequest.results ?? [] {
      guard let candidate = observation.topCandidates(1).first else { continue }
      let box = observation.boundingBox
      let line: [String: Any] = [
        "text": candidate.string,
        "left": Double(box.minX),
        "top": Double(1.0 - box.maxY),
        "right": Double(box.maxX),
        "bottom": Double(1.0 - box.minY),
        "confidence": Double(candidate.confidence),
      ]
      lines.append(line)
    }

    var barcodes: [String] = []
    for observation in barcodeRequest.results ?? [] {
      if let payload = observation.payloadStringValue, !payload.isEmpty {
        barcodes.append(payload)
      }
    }

    return ["lines": lines, "barcodes": barcodes]
  }
}

private extension CGImagePropertyOrientation {
  init(_ orientation: UIImage.Orientation) {
    switch orientation {
    case .up: self = .up
    case .upMirrored: self = .upMirrored
    case .down: self = .down
    case .downMirrored: self = .downMirrored
    case .left: self = .left
    case .leftMirrored: self = .leftMirrored
    case .right: self = .right
    case .rightMirrored: self = .rightMirrored
    @unknown default: self = .up
    }
  }
}
