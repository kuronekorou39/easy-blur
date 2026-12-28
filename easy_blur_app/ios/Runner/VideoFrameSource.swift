import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox

enum VideoError: LocalizedError {
  case noVideoTrack
  case unsupportedVideo
  case invalidLayers
  case graphicsUnavailable
  case diskFull
  /// アプリが裏に回った。iOS はその間、描画と動画の変換を止める
  case interrupted

  var errorDescription: String? {
    switch self {
    case .noVideoTrack: return "映像が見つかりません"
    case .unsupportedVideo: return "この動画の形式には対応していません"
    case .invalidLayers: return "モザイクの情報を読み取れませんでした"
    case .graphicsUnavailable: return "描画の準備に失敗しました"
    case .diskFull: return "端末の空き容量が足りません"
    case .interrupted: return "アプリを切り替えたため中断しました"
    }
  }
}

/// 動画のコマを、表示の向きに直し、指定の大きさと標準の色（BT.709）にして順に出す。
/// 書き出しと顔検出で共通の読み取り口
final class VideoFrameSource {
  private static let baseFrameRate = 30.0

  let frameRate: Double
  private let output: AVAssetReaderVideoCompositionOutput
  private let hdr: HDRConverter?

  /// [reader] に読み取り口を足す。読み取りの開始と終わりの確認は呼び出し元で行う
  init(asset: AVAsset, reader: AVAssetReader, width: Int, height: Int) throws {
    guard let track = Self.mainTrack(of: asset, .video) else { throw VideoError.noVideoTrack }
    let nominalRate = Double(track.nominalFrameRate)
    let frameRate = nominalRate > 0 ? nominalRate : Self.baseFrameRate
    let hdr = HDRConverter(track: track, width: width, height: height)
    let output = Self.makeOutput(
      track, asset: asset, width: width, height: height, frameRate: frameRate, hdr: hdr)
    guard reader.canAdd(output) else { throw VideoError.unsupportedVideo }
    reader.add(output)
    self.frameRate = frameRate
    self.hdr = hdr
    self.output = output
  }

  static func mainTrack(of asset: AVAsset, _ type: AVMediaType) -> AVAssetTrack? {
    let tracks = asset.tracks(withMediaType: type)
    return tracks.first { $0.isEnabled } ?? tracks.first
  }

  /// 次のコマと、その時刻。読み終えたか、読み取りに失敗したら nil。
  /// 使わないコマで色の変換をしないよう、色は [standardColor] で直す
  func next() -> (image: CVPixelBuffer, time: CMTime)? {
    while let sample = output.copyNextSampleBuffer() {
      if let image = CMSampleBufferGetImageBuffer(sample) {
        return (image, CMSampleBufferGetPresentationTimeStamp(sample))
      }
    }
    return nil
  }

  /// 標準の色にしたコマ。使い回すことがあるので、次に呼ぶまでに使い終えること
  func standardColor(_ image: CVPixelBuffer) throws -> CVPixelBuffer {
    return try hdr?.convert(image) ?? image
  }

  /// コマの時刻は元の動画のまま（間隔が一定でない動画でも増減しない）。
  /// 色は BT.709 にそろえるが、HDR だけは変換されないので元のまま出し、[hdr] に任せる
  private static func makeOutput(
    _ track: AVAssetTrack, asset: AVAsset, width: Int, height: Int, frameRate: Double,
    hdr: HDRConverter?
  ) -> AVAssetReaderVideoCompositionOutput {
    let displayed = CGRect(origin: .zero, size: track.naturalSize)
      .applying(track.preferredTransform)
    let transform = track.preferredTransform
      .concatenating(CGAffineTransform(translationX: -displayed.minX, y: -displayed.minY))
      .concatenating(
        CGAffineTransform(
          scaleX: CGFloat(width) / displayed.width, y: CGFloat(height) / displayed.height))

    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(transform, at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
    instruction.layerInstructions = [layer]

    let composition = AVMutableVideoComposition()
    composition.renderSize = CGSize(width: width, height: height)
    composition.frameDuration = CMTime(seconds: 1 / frameRate, preferredTimescale: 60000)
    composition.sourceTrackIDForFrameTiming = track.trackID
    composition.instructions = [instruction]
    composition.colorPrimaries =
      hdr == nil ? AVVideoColorPrimaries_ITU_R_709_2 : AVVideoColorPrimaries_ITU_R_2020
    composition.colorTransferFunction =
      hdr?.transferFunction ?? AVVideoTransferFunction_ITU_R_709_2
    composition.colorYCbCrMatrix =
      hdr == nil ? AVVideoYCbCrMatrix_ITU_R_709_2 : AVVideoYCbCrMatrix_ITU_R_2020

    let output = AVAssetReaderVideoCompositionOutput(
      videoTracks: [track],
      videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: hdr == nil
          ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
        kCVPixelBufferMetalCompatibilityKey as String: true,
      ])
    output.videoComposition = composition
    output.alwaysCopiesSampleData = false
    return output
  }
}

/// HDR（HLG・PQ）のコマを、標準の色（BT.709）に変換する。
/// iOS 標準の動画の書き出しと同じ変換を使う
private final class HDRConverter {
  /// 元の動画の明るさの決まり（AVVideoTransferFunctionKey の値）
  let transferFunction: String

  /// 変換して [converted] に入れる処理（iOS 16 からの型を、宣言に出さないため関数で持つ）
  private let transfer: (CVPixelBuffer) -> OSStatus
  private let converted: CVPixelBuffer

  /// [track] が HDR でなければ nil。変換が無い iOS 15 以前でも nil にし、元の値のまま扱う
  init?(track: AVAssetTrack, width: Int, height: Int) {
    guard #available(iOS 16.0, *),
      track.hasMediaCharacteristic(.containsHDRVideo),
      let format = (track.formatDescriptions as? [CMFormatDescription])?.first,
      let transferFunction = CMFormatDescriptionGetExtension(
        format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
    else { return nil }

    var session: VTPixelTransferSession?
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
    var buffer: CVPixelBuffer?
    let attributes: [CFString: Any] = [
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
    ]
    CVPixelBufferCreate(
      nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
    guard let session = session, let buffer = buffer else { return nil }

    for (key, value) in [
      (kVTPixelTransferPropertyKey_DestinationColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2),
      (kVTPixelTransferPropertyKey_DestinationTransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2),
      (kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
    ] {
      VTSessionSetProperty(session, key: key, value: value)
    }
    self.transferFunction = transferFunction
    transfer = { VTPixelTransferSessionTransferImage(session, from: $0, to: buffer) }
    converted = buffer
  }

  /// 返すコマは使い回すので、次に呼ぶまでに使い終えること
  func convert(_ source: CVPixelBuffer) throws -> CVPixelBuffer {
    let status = transfer(source)
    guard status == noErr else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return converted
  }
}
