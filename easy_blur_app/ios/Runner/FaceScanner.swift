import AVFoundation
import CoreVideo
import Foundation
import Vision

/// 顔検出がキャンセルされたことを表す
struct FaceScanCancelled: Error {}

/// 裏に回ったので読み取りをやめたことを表す。[FaceScanner] の中だけで使う
private struct FaceScanSuspended: Error {}

/// 動画を一定間隔で調べ、各コマの顔の位置を検出する。Android の FaceScanner.kt に当たる。
/// 検出は iOS に入っている Vision で行い、コマは端末の外へ送らない。
///
/// 裏に回ると iOS が動画の読み取りも検出も止めるので、[suspend] で休み、
/// [resume] で続きから読み直す
final class FaceScanner {
  /// 1つの時刻で見つかった顔。矩形は表示サイズの座標系（左上原点・px）
  struct Sample {
    let timeMs: Int
    let faces: [CGRect]
  }

  /// 目標の時刻よりこれだけ早いコマまでは、その時刻のコマとして採用する（秒）
  private static let earlyTolerance = 0.010
  /// 休んだ後、続きの時刻よりどれだけ手前から読み直すか（秒）
  private static let resumeMargin = 0.5

  private let inputURL: URL
  private let interval: Double
  private let videoSize: CGSize
  private let detectLongSide: Double
  private let onProgress: (_ sample: Sample, _ processed: Int, _ total: Int) -> Void
  private let request: VNDetectFaceRectanglesRequest

  private let state = NSCondition()
  private var cancelled = false
  private var suspended = false
  /// 休んだ回数。読み取りの途中で休んだかどうかを見分ける
  private var suspendCount = 0

  /// [videoSize] は回転補正後の大きさ
  init(
    inputURL: URL, intervalMs: Int, videoSize: CGSize, detectLongSide: Double = 1280,
    revision: Int? = nil,
    onProgress: @escaping (_ sample: Sample, _ processed: Int, _ total: Int) -> Void
  ) {
    self.inputURL = inputURL
    interval = Double(intervalMs) / 1000
    self.videoSize = videoSize
    self.detectLongSide = detectLongSide
    self.onProgress = onProgress
    request = VNDetectFaceRectanglesRequest()
    if let revision = revision { request.revision = revision }
  }

  // MARK: - どのスレッドから呼んでもよい操作

  /// 実行中の [run] を中断させる
  func cancel() {
    change { cancelled = true }
  }

  func suspend() {
    change {
      suspended = true
      suspendCount += 1
    }
  }

  func resume() {
    change { suspended = false }
  }

  private func change(_ body: () -> Void) {
    state.lock()
    body()
    state.broadcast()
    state.unlock()
  }

  /// 休んでいれば戻るまで待つ。返すのは、それまでに休んだ回数
  private func waitUntilActive() throws -> Int {
    state.lock()
    defer { state.unlock() }
    while suspended && !cancelled { state.wait() }
    if cancelled { throw FaceScanCancelled() }
    return suspendCount
  }

  /// [count] 回目の休みの後に、また休んでいたら投げる
  private func checkActive(since count: Int) throws {
    state.lock()
    defer { state.unlock() }
    if cancelled { throw FaceScanCancelled() }
    if suspendCount != count { throw FaceScanSuspended() }
  }

  // MARK: - 検出

  private var samples: [Sample] = []
  /// 次に調べる時刻（秒）
  private var next = 0.0

  /// 終わるまで戻らない。顔が無い時刻も、空の結果として含める
  func run() throws -> [Sample] {
    let asset = AVURLAsset(
      url: inputURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let duration = asset.duration.seconds
    guard interval > 0, videoSize.width > 0, videoSize.height > 0, duration > 0 else {
      throw VideoError.unsupportedVideo
    }
    // 0, interval, 2*interval, ... のうち動画の長さ未満の時刻を調べる
    let total = max(1, Int((duration / interval).rounded(.up)))

    while true {
      let count = try waitUntilActive()
      do {
        try readRest(of: asset, total: total, suspendCount: count)
        break
      } catch {
        // 休んだせいで止まったなら（iOS が読み取りや検出を失敗させた場合も含む）、
        // 戻ってから続きを読む
        guard try waitUntilActive() != count else { throw error }
      }
    }
    // 1コマも読めないまま「顔が無い」という結果にしない
    guard !samples.isEmpty else { throw VideoError.unsupportedVideo }
    return samples
  }

  /// [next] から動画の終わりまでを調べる
  private func readRest(of asset: AVAsset, total: Int, suspendCount: Int) throws {
    let reader = try AVAssetReader(asset: asset)
    let scale = min(1, detectLongSide / Double(max(videoSize.width, videoSize.height)))
    let frames = try VideoFrameSource(
      asset: asset, reader: reader, width: Self.even(videoSize.width * scale),
      height: Self.even(videoSize.height * scale))
    if next > 0 {
      // 読み始めのコマは、時刻が読み始めの時刻に書き換わる。それを調べないよう手前から読む
      reader.timeRange = CMTimeRange(
        start: CMTime(seconds: max(0, next - Self.resumeMargin), preferredTimescale: 60000),
        duration: .positiveInfinity)
    }
    guard reader.startReading() else { throw reader.error ?? VideoError.unsupportedVideo }
    defer { reader.cancelReading() }

    var finished = false
    while !finished {
      try checkActive(since: suspendCount)
      try autoreleasepool {
        guard let (image, time) = frames.next() else {
          finished = true
          return
        }
        let seconds = time.seconds
        guard seconds >= next - Self.earlyTolerance else { return }
        let sample = Sample(
          timeMs: Int((seconds * 1000).rounded()),
          faces: try detect(frames.standardColor(image)))
        samples.append(sample)
        while next - Self.earlyTolerance <= seconds { next += interval }
        onProgress(sample, min(samples.count, total), total)
      }
    }
    // 読み取りの失敗でもコマは終わる。途中までの結果を成功として扱わない
    guard reader.status == .completed else {
      throw reader.error ?? VideoError.unsupportedVideo
    }
  }

  private static func even(_ value: Double) -> Int {
    return max(2, Int((value / 2).rounded()) * 2)
  }

  /// 検出し、表示サイズの座標系へ換算して返す
  private func detect(_ image: CVPixelBuffer) throws -> [CGRect] {
    try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
    return (request.results ?? []).map { face in
      // Vision の座標は左下が原点で、幅と高さをそれぞれ 1 とする
      let box = face.boundingBox
      return CGRect(
        x: box.minX * videoSize.width, y: (1 - box.maxY) * videoSize.height,
        width: box.width * videoSize.width, height: box.height * videoSize.height)
    }
  }
}
