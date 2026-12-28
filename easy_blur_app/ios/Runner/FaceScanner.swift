import AVFoundation
import CoreVideo
import Foundation

/// 顔検出がキャンセルされたことを表す
struct FaceScanCancelled: Error {}

/// 裏に回ったので読み取りをやめたことを表す。[FaceScanner] の中だけで使う
private struct FaceScanSuspended: Error {}

/// 動画を一定間隔で調べ、各コマの顔の位置を検出する。Android の FaceScanner.kt に当たる。
/// 検出は iOS に入っている Vision で行い（FaceDetector）、コマは端末の外へ送らない。
///
/// 裏に回ると iOS が動画の読み取りも検出も止めるので、[suspend] で休み、
/// [resume] で続きから読み直す
final class FaceScanner {
  /// 1つの時刻で見つかった顔。矩形は表示サイズの座標系（左上原点・px）
  struct Sample {
    let timeMs: Int
    let faces: [CGRect]
  }

  /// 検出にかける画像の長辺 (px)
  private static let detectLongSide = 1280.0

  // 時刻はミリ秒で持つ。秒で持つと、間隔を足すうちに端数の誤差で選ぶコマが変わる
  /// 目標の時刻よりこれだけ早いコマまでは、その時刻のコマとして採用する
  private static let earlyToleranceMs = 10.0
  /// 休んだ後、続きの時刻よりどれだけ手前から読み直すか
  private static let resumeMarginMs = 500.0

  private let inputURL: URL
  private let intervalMs: Double
  private let videoSize: CGSize
  private let onProgress: (_ sample: Sample, _ processed: Int, _ total: Int) -> Void
  private let detector = FaceDetector()

  private let state = NSCondition()
  private var cancelled = false
  private var suspended = false
  /// 休んだ回数。読み取りの途中で休んだかどうかを見分ける
  private var suspendCount = 0

  /// [videoSize] は回転補正後の大きさ
  init(
    inputURL: URL, intervalMs: Int, videoSize: CGSize,
    onProgress: @escaping (_ sample: Sample, _ processed: Int, _ total: Int) -> Void
  ) {
    self.inputURL = inputURL
    self.intervalMs = Double(intervalMs)
    self.videoSize = videoSize
    self.onProgress = onProgress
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
  /// 次に調べる時刻
  private var nextMs = 0.0

  /// 終わるまで戻らない。顔が無い時刻も、空の結果として含める
  func run() throws -> [Sample] {
    let asset = AVURLAsset(
      url: inputURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let durationMs = asset.duration.seconds * 1000
    guard intervalMs > 0, videoSize.width > 0, videoSize.height > 0, durationMs > 0 else {
      throw VideoError.unsupportedVideo
    }
    // 0, intervalMs, 2*intervalMs, ... のうち動画の長さ未満の時刻を調べる
    let total = max(1, Int((durationMs / intervalMs).rounded(.up)))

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

  /// [nextMs] から動画の終わりまでを調べる
  private func readRest(of asset: AVAsset, total: Int, suspendCount: Int) throws {
    let reader = try AVAssetReader(asset: asset)
    let scale = min(1, Self.detectLongSide / Double(max(videoSize.width, videoSize.height)))
    let frames = try VideoFrameSource(
      asset: asset, reader: reader, width: Self.even(videoSize.width * scale),
      height: Self.even(videoSize.height * scale))
    if nextMs > 0 {
      // 読み始めのコマは、時刻が読み始めの時刻に書き換わる。それを調べないよう手前から読む
      reader.timeRange = CMTimeRange(
        start: CMTime(
          seconds: max(0, nextMs - Self.resumeMarginMs) / 1000, preferredTimescale: 60000),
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
        let timeMs = time.seconds * 1000
        guard timeMs >= nextMs - Self.earlyToleranceMs else { return }
        let faces = try detector.detect(frames.standardColor(image)).map {
          CGRect(
            x: $0.minX * videoSize.width, y: $0.minY * videoSize.height,
            width: $0.width * videoSize.width, height: $0.height * videoSize.height)
        }
        // 途中で裏に回ると一部だけ調べ損ねることがあるので、戻ってから同じコマを調べ直す
        try checkActive(since: suspendCount)
        let sample = Sample(timeMs: Int(timeMs.rounded()), faces: faces)
        samples.append(sample)
        while nextMs - Self.earlyToleranceMs <= timeMs { nextMs += intervalMs }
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
}
