import Flutter
import UIKit

/// Dart 側（VideoExporter）からの動画の書き出しを受けるチャンネル。
/// メソッド名と引数は Android の MainActivity.kt と共通
final class VideoProcessorChannel {
  private let channel: FlutterMethodChannel

  /// 実行中の書き出し。メインスレッドからのみ読み書きする
  private var processor: VideoMosaicProcessor?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.easyblur.easy_blur_app/video_processor", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "processVideo":
        self?.processVideo(call.arguments, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(didEnterBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  /// 裏に回ると描画も変換も止められるので、待たずに中断して理由を伝える
  @objc private func didEnterBackground() {
    processor?.interrupt()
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
    // 自動ロックでアプリが止まると書き出しも止まるため、終わるまで画面を点けておく
    UIApplication.shared.isIdleTimerDisabled = true
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let outcome = Result { try processor.run() }
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = false
        self?.processor = nil
        switch outcome {
        case .success: result(outputPath)
        case .failure(let error): result(Self.flutterError(error))
        }
      }
    }
  }

  private static func flutterError(_ error: Error) -> FlutterError {
    return FlutterError(
      code: "PROCESS_ERROR", message: error.localizedDescription, details: "\(error as NSError)")
  }
}
