import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox

enum VideoMosaicError: LocalizedError {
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

/// 動画にモザイクを焼き込んで書き出す。Android の VideoMosaicProcessor.kt に当たる。
///
/// 1. AVAssetReader が、向きを直したコマを順に出す。HDR なら標準の色（BT.709）に変換する
/// 2. MosaicRenderer がモザイクを重ねる
/// 3. AVAssetWriter が H.264 の mp4 にする
/// 4. 音声は AAC ならそのまま写し、それ以外は AAC に変換する
final class VideoMosaicProcessor {
  private static let bitsPerPixel = 0.15
  private static let baseFrameRate = 30.0
  /// H.264 で書き出せる上限（レベル 5.2）。超える動画は HEVC にする
  private static let h264MaxSide = 4096
  private static let h264MaxPixelsPerSecond = 4096.0 * 2304.0 * 60.0

  private let inputURL: URL
  private let outputURL: URL
  private let layers: [MosaicLayerParams]
  private let videoSize: CGSize
  private let onProgress: (Double) -> Void

  private let lock = NSLock()
  private var interruption: VideoMosaicError?

  /// [videoSize] は回転補正後の大きさで、レイヤーの座標の基準になる
  init(
    inputURL: URL, outputURL: URL, layers: [MosaicLayerParams], videoSize: CGSize,
    onProgress: @escaping (Double) -> Void
  ) {
    self.inputURL = inputURL
    self.outputURL = outputURL
    self.layers = layers
    self.videoSize = videoSize
    self.onProgress = onProgress
  }

  /// 実行中の [run] を中断させる。どのスレッドから呼んでもよい
  func interrupt() {
    lock.lock()
    interruption = .interrupted
    lock.unlock()
  }

  private func checkInterruption() throws {
    lock.lock()
    defer { lock.unlock() }
    if let interruption = interruption { throw interruption }
  }

  /// 書き出しが終わるまで戻らない。失敗したら途中のファイルを消して投げる
  func run() throws {
    try? FileManager.default.removeItem(at: outputURL)
    do {
      try process()
    } catch {
      try? FileManager.default.removeItem(at: outputURL)
      // 中断のせいで起きた失敗は、中断として伝える
      try checkInterruption()
      throw Self.readable(error)
    }
  }

  private static func readable(_ error: Error) -> Error {
    let error = error as NSError
    let isDiskFull =
      (error.domain == AVFoundationErrorDomain && error.code == AVError.diskFull.rawValue)
      || (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError)
    return isDiskFull ? VideoMosaicError.diskFull : error
  }

  private func process() throws {
    let asset = AVURLAsset(
      url: inputURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    guard let videoTrack = Self.mainTrack(of: asset, .video) else {
      throw VideoMosaicError.noVideoTrack
    }
    // エンコーダーは偶数の大きさしか受け付けない
    let width = Self.even(videoSize.width)
    let height = Self.even(videoSize.height)

    let reader = try AVAssetReader(asset: asset)
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

    let hdr = HDRConverter(track: videoTrack, width: width, height: height)
    let videoOutput = Self.videoOutput(
      videoTrack, asset: asset, width: width, height: height, hdr: hdr)
    guard reader.canAdd(videoOutput) else { throw VideoMosaicError.unsupportedVideo }
    reader.add(videoOutput)

    let videoSettings = Self.videoSettings(videoTrack, width: width, height: height)
    guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
      throw VideoMosaicError.unsupportedVideo
    }
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferMetalCompatibilityKey as String: true,
      ])
    writer.add(videoInput)

    let audio = Self.audio(asset, reader: reader, writer: writer)

    let renderer = try MosaicRenderer(
      outputWidth: width, outputHeight: height, layerSpace: videoSize)

    guard reader.startReading() else { throw reader.error ?? VideoMosaicError.unsupportedVideo }
    guard writer.startWriting() else { throw writer.error ?? VideoMosaicError.unsupportedVideo }
    writer.startSession(atSourceTime: .zero)

    let durationSeconds = asset.duration.seconds
    var reported = 0.0
    var videoDone = false
    var audioDone = audio == nil

    do {
      while !videoDone || !audioDone {
        try checkInterruption()
        guard writer.status == .writing else {
          throw writer.error ?? VideoMosaicError.unsupportedVideo
        }
        var progressed = false

        if !videoDone && videoInput.isReadyForMoreMediaData {
          progressed = true
          try autoreleasepool {
            guard let sample = videoOutput.copyNextSampleBuffer() else {
              videoInput.markAsFinished()
              videoDone = true
              return
            }
            guard var source = CMSampleBufferGetImageBuffer(sample) else { return }
            if let hdr = hdr { source = try hdr.convert(source) }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            let target = try Self.makeBuffer(adaptor)
            try renderer.render(
              source: source, target: target, layers: layers, timeMs: time.seconds * 1000)
            guard adaptor.append(target, withPresentationTime: time) else {
              throw writer.error ?? VideoMosaicError.unsupportedVideo
            }
            let progress = durationSeconds > 0 ? min(time.seconds / durationSeconds, 1) : 0
            if progress - reported >= 0.005 {
              reported = progress
              onProgress(progress)
            }
          }
        }

        if let audio = audio, !audioDone, audio.input.isReadyForMoreMediaData {
          progressed = true
          try autoreleasepool {
            guard let sample = audio.output.copyNextSampleBuffer() else {
              audio.input.markAsFinished()
              audioDone = true
              return
            }
            guard audio.input.append(sample) else {
              throw writer.error ?? VideoMosaicError.unsupportedVideo
            }
          }
        }

        // 書き出し側が追いつくのを待つ
        if !progressed { Thread.sleep(forTimeInterval: 0.002) }
      }

      // 読み取りの失敗でもコマは終わる。途中までの動画を成功として扱わない
      guard reader.status == .completed else {
        throw reader.error ?? VideoMosaicError.unsupportedVideo
      }
    } catch {
      reader.cancelReading()
      writer.cancelWriting()
      throw error
    }

    writer.endSession(atSourceTime: asset.duration)
    let finished = DispatchSemaphore(value: 0)
    writer.finishWriting { finished.signal() }
    finished.wait()
    guard writer.status == .completed else {
      throw writer.error ?? VideoMosaicError.unsupportedVideo
    }
    onProgress(1)
  }

  // MARK: - 映像

  private static func mainTrack(of asset: AVAsset, _ type: AVMediaType) -> AVAssetTrack? {
    let tracks = asset.tracks(withMediaType: type)
    return tracks.first { $0.isEnabled } ?? tracks.first
  }

  private static func even(_ value: CGFloat) -> Int {
    return max(2, (Int(value.rounded()) + 1) / 2 * 2)
  }

  /// 表示の向きに直したコマを出す読み取り口。
  /// コマの時刻は元の動画のまま（間隔が一定でない動画でも増減しない）。
  /// 色は BT.709 にそろえるが、HDR だけは変換されないので元のまま出し、[hdr] に任せる
  private static func videoOutput(
    _ track: AVAssetTrack, asset: AVAsset, width: Int, height: Int, hdr: HDRConverter?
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
    composition.frameDuration = CMTime(
      seconds: 1 / frameRate(of: track), preferredTimescale: 60000)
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

  private static func frameRate(of track: AVAssetTrack) -> Double {
    let rate = Double(track.nominalFrameRate)
    return rate > 0 ? rate : baseFrameRate
  }

  private static func videoSettings(_ track: AVAssetTrack, width: Int, height: Int)
    -> [String: Any]
  {
    let rate = frameRate(of: track)
    let pixels = Double(width * height)
    let useHEVC =
      max(width, height) > h264MaxSide || pixels * rate > h264MaxPixelsPerSecond

    // コマ数が多い動画は1コマあたりの変化が小さいので、比例ではなく緩やかに増やす
    let rateFactor = max(1, (rate / baseFrameRate).squareRoot())
    let bitRate = max(2_000_000, pixels * baseFrameRate * bitsPerPixel * rateFactor)

    var compression: [String: Any] = [
      AVVideoAverageBitRateKey: Int(bitRate),
      AVVideoMaxKeyFrameIntervalDurationKey: 1,
      AVVideoExpectedSourceFrameRateKey: Int(rate.rounded(.up)),
    ]
    if !useHEVC {
      compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
    }
    return [
      AVVideoCodecKey: useHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
      AVVideoCompressionPropertiesKey: compression,
    ]
  }

  private static func makeBuffer(_ adaptor: AVAssetWriterInputPixelBufferAdaptor) throws
    -> CVPixelBuffer
  {
    guard let pool = adaptor.pixelBufferPool else { throw VideoMosaicError.graphicsUnavailable }
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    guard let result = buffer else { throw VideoMosaicError.graphicsUnavailable }
    return result
  }

  // MARK: - 音声

  private static let aacSampleRates: Set<Double> = [
    8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000,
  ]

  /// 音声の読み取り口と書き出し口。音声が無いか、再生できない形式なら nil
  private static func audio(_ asset: AVAsset, reader: AVAssetReader, writer: AVAssetWriter)
    -> (output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)?
  {
    guard let track = mainTrack(of: asset, .audio), track.isDecodable,
      let formats = track.formatDescriptions as? [CMAudioFormatDescription],
      let format = formats.first,
      let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
    else { return nil }

    let output: AVAssetReaderTrackOutput
    let input: AVAssetWriterInput
    if description.mFormatID == kAudioFormatMPEG4AAC && formats.count == 1 {
      output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
    } else {
      let sampleRate =
        aacSampleRates.contains(description.mSampleRate) ? description.mSampleRate : 48000
      let channels = min(max(Int(description.mChannelsPerFrame), 1), 2)
      output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM,
          AVSampleRateKey: sampleRate,
          AVNumberOfChannelsKey: channels,
          AVLinearPCMBitDepthKey: 16,
          AVLinearPCMIsFloatKey: false,
          AVLinearPCMIsBigEndianKey: false,
          AVLinearPCMIsNonInterleaved: false,
        ])
      input = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVSampleRateKey: sampleRate,
          AVNumberOfChannelsKey: channels,
        ])
    }
    input.expectsMediaDataInRealTime = false
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output), writer.canAdd(input) else { return nil }
    reader.add(output)
    writer.add(input)
    return (output, input)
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
