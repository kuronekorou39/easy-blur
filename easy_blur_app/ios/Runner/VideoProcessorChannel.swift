import Flutter
import UIKit

/// Dart 側からの動画の書き出し（VideoExporter）と顔検出（FaceScanner）を受けるチャンネル。
/// メソッド名と引数は Android の MainActivity.kt と共通
final class VideoProcessorChannel {
  private let channel: FlutterMethodChannel

  /// 実行中の書き出し。メインスレッドからのみ読み書きする
  private var processor: VideoMosaicProcessor? {
    didSet { updateIdleTimer() }
  }

  /// 実行中の顔検出。メインスレッドからのみ読み書きする
  private var faceScanner: FaceScanner? {
    didSet { updateIdleTimer() }
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.easyblur.easy_blur_app/video_processor", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "processVideo":
        self?.processVideo(call.arguments, result)
      case "scanFaces":
        self?.scanFaces(call.arguments, result)
      case "cancelFaceScan":
        self?.faceScanner?.cancel()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(didEnterBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(willEnterForeground),
      name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  /// 裏に回ると描画も変換も止められる。書き出しは途中から続けられないので、待たずに
  /// 中断して理由を伝える。顔検出は休ませ、戻ったら続きから調べる
  @objc private func didEnterBackground() {
    processor?.interrupt()
    faceScanner?.suspend()
  }

  @objc private func willEnterForeground() {
    faceScanner?.resume()
  }

  /// 自動ロックでアプリが止まると処理も止まるため、終わるまで画面を点けておく
  private func updateIdleTimer() {
    UIApplication.shared.isIdleTimerDisabled = processor != nil || faceScanner != nil
  }

  private func processVideo(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard processor == nil else {
      result(FlutterError(code: "PROCESS_BUSY", message: "別の動画を保存中です", details: nil))
      return
    }
    guard
      let map = arguments as? [String: Any],
      let inputPath = map["inputPath"] as? String,
      let outputPath = map["outputPath"] as? String,
      let layersJson = map["layersJson"] as? String,
      let width = map["videoWidth"] as? Int,
      let height = map["videoHeight"] as? Int
    else {
      result(FlutterError(code: "PROCESS_ERROR", message: "引数が正しくありません", details: nil))
      return
    }

    let processor: VideoMosaicProcessor
    do {
      processor = VideoMosaicProcessor(
        inputURL: URL(fileURLWithPath: inputPath),
        outputURL: URL(fileURLWithPath: outputPath),
        layers: try MosaicLayerParams.parse(json: layersJson),
        videoSize: CGSize(width: width, height: height),
        onProgress: { [weak self] progress in
          DispatchQueue.main.async {
            self?.channel.invokeMethod("onProgress", arguments: progress)
          }
        })
    } catch {
      result(Self.flutterError(error))
      return
    }

    self.processor = processor
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let outcome = Result { try processor.run() }
      DispatchQueue.main.async {
        self?.processor = nil
        switch outcome {
        case .success: result(outputPath)
        case .failure(let error): result(Self.flutterError(error))
        }
      }
    }
  }

  private func scanFaces(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard faceScanner == nil else {
      result(FlutterError(code: "FACE_SCAN_BUSY", message: "顔検出はすでに実行中です", details: nil))
      return
    }
    guard
      let map = arguments as? [String: Any],
      let inputPath = map["inputPath"] as? String,
      let intervalMs = map["intervalMs"] as? Int,
      let width = map["videoWidth"] as? Int,
      let height = map["videoHeight"] as? Int
    else {
      result(FlutterError(code: "FACE_SCAN_ERROR", message: "引数が正しくありません", details: nil))
      return
    }

    let scanner = FaceScanner(
      inputURL: URL(fileURLWithPath: inputPath), intervalMs: intervalMs,
      videoSize: CGSize(width: width, height: height),
      onProgress: { [weak self] sample, processed, total in
        DispatchQueue.main.async {
          self?.channel.invokeMethod(
            "onFaceScanProgress",
            arguments: [
              "processed": processed, "total": total,
              "timeMs": sample.timeMs, "faceCount": sample.faces.count,
            ])
        }
      })
    faceScanner = scanner
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let outcome = Result { try scanner.run().map(Self.encode) }
      DispatchQueue.main.async {
        self?.faceScanner = nil
        switch outcome {
        case .success(let samples): result(samples)
        case .failure(is FaceScanCancelled):
          result(
            FlutterError(code: "FACE_SCAN_CANCELLED", message: "顔検出はキャンセルされました", details: nil))
        case .failure(let error): result(Self.flutterError(error, code: "FACE_SCAN_ERROR"))
        }
      }
    }
  }

  private static func encode(_ sample: FaceScanner.Sample) -> [String: Any] {
    return [
      "timeMs": sample.timeMs,
      "faces": sample.faces.map {
        [
          "cx": Double($0.midX), "cy": Double($0.midY),
          "w": Double($0.width), "h": Double($0.height),
        ]
      },
    ]
  }

  private static func flutterError(_ error: Error, code: String = "PROCESS_ERROR") -> FlutterError {
    return FlutterError(
      code: code, message: error.localizedDescription, details: "\(error as NSError)")
  }
}
