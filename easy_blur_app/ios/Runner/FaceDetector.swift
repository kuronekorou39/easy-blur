import CoreVideo
import Foundation
import Vision

/// 1枚の画像から顔を探す。
///
/// Vision は、渡した画像の長辺の約 3% より小さい顔を見つけられない（画像を大きくしても
/// 変わらない）。引きの映像でも見つけられるよう、全体を調べた後、重なりを持たせて
/// 分けた部分ごとにも調べる
final class FaceDetector {
  /// 部分の一辺の上限（画像の長辺に対する比率）。小さいほど小さな顔を拾えるが遅くなる。
  /// この値で、幅が長辺の 2.2% ほどの顔は毎回、1.8% ほどの顔はときどき抜けながら見つかる
  private static let maxTileRatio = 0.31
  /// 部分どうしの重なり（画像の長辺に対する比率）。
  /// これより大きい顔は、どの部分にも収まらないことがあるが、全体を調べたときに見つかる
  private static let overlapRatio = 0.05
  /// 部分の切れ目にこれだけ近い枠は、途中で切れた顔とみなす（部分の一辺に対する比率）
  private static let cutMarginRatio = 0.01
  /// 失敗した部分を取り直すとき、上下左右に広げる幅（部分の一辺に対する比率）
  private static let retryMarginRatio = 0.25
  /// 小さいほうの面積のこれだけが重なる枠は、同じ顔とみなす
  private static let sameFaceOverlap = 0.5
  /// Vision の枠は眉の辺りからあごまでなので、額も入るように上へ広げる（枠の高さに対する
  /// 比率）。Android（ML Kit）の枠とほぼ同じ範囲になる
  private static let foreheadRatio = 0.2

  private let request = VNDetectFaceRectanglesRequest()

  /// [image] は BGRA。返す枠は、左上を原点とし、画像の幅と高さをそれぞれ 1 とする
  func detect(_ image: CVPixelBuffer) throws -> [CGRect] {
    let bounds = CGRect(
      x: 0, y: 0, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }

    var faces: [CGRect] = []
    var failure: Error?
    var succeeded = false
    for region in [bounds] + Self.tiles(width: Int(bounds.width), height: Int(bounds.height)) {
      do {
        for face in try detect(image, bounds: bounds, region: region)
        where !faces.contains(where: { Self.isSame($0, face) }) {
          faces.append(face)
        }
        succeeded = true
      } catch {
        failure = error
      }
    }
    // 一部だけの失敗なら、前後のコマで補える。どこも調べられなければ、検出が使えていない
    if let failure = failure, !succeeded { throw failure }

    return faces.map { face in
      let forehead = face.height * CGFloat(Self.foreheadRatio)
      return CGRect(
        x: face.minX / bounds.width, y: (face.minY - forehead) / bounds.height,
        width: face.width / bounds.width, height: (face.height + forehead) / bounds.height)
    }
  }

  /// [image] のうち [region] を調べる。返す枠は [image] の座標（px、左上が原点）
  private func detect(_ image: CVPixelBuffer, bounds: CGRect, region: CGRect) throws -> [CGRect] {
    do {
      let part = region == bounds ? image : try Self.crop(image, bounds: bounds, to: region)
      return try find(in: part, at: region, bounds: bounds)
    } catch {
      // Vision は、端で切れた顔があると、まれに内部の回転で失敗する。同じ画像では何度でも
      // 失敗するので、周りを広げて取り直す
      let wider = region.insetBy(
        dx: -(region.width * CGFloat(Self.retryMarginRatio)).rounded(),
        dy: -(region.height * CGFloat(Self.retryMarginRatio)).rounded())
      return try find(
        in: Self.crop(image, bounds: bounds, to: wider), at: wider, bounds: bounds)
    }
  }

  /// [region] を写した画像 [part] を Vision に渡す。返す枠は元の画像の座標
  private func find(in part: CVPixelBuffer, at region: CGRect, bounds: CGRect) throws -> [CGRect] {
    try VNImageRequestHandler(cvPixelBuffer: part, orientation: .up).perform([request])
    return (request.results ?? []).map { face -> CGRect in
      // Vision の座標は左下が原点で、幅と高さをそれぞれ 1 とする
      let box = face.boundingBox
      return CGRect(
        x: region.minX + box.minX * region.width, y: region.minY + (1 - box.maxY) * region.height,
        width: box.width * region.width, height: box.height * region.height)
    }
    // 切れた顔は、隣の部分か全体のほうに全部が写っている
    .filter { !Self.isCut($0, by: region, bounds: bounds) }
  }

  private static func tiles(width: Int, height: Int) -> [CGRect] {
    let long = Double(max(width, height))
    let maxSide = Int(long * maxTileRatio)
    let overlap = Int(long * overlapRatio)
    // 端から端までを、できるだけ少ない数の、同じ長さの部分で覆う
    func spans(_ length: Int) -> [(start: Int, length: Int)] {
      guard length > maxSide, maxSide > overlap else { return [(0, length)] }
      let count = Int((Double(length - overlap) / Double(maxSide - overlap)).rounded(.up))
      let side = (length + (count - 1) * overlap + count - 1) / count
      return (0..<count).map { ((length - side) * $0 / (count - 1), side) }
    }
    let columns = spans(width)
    return spans(height).flatMap { row in
      columns.map { column in
        CGRect(x: column.start, y: row.start, width: column.length, height: row.length)
      }
    }
  }

  /// [image] の [region] を写した画像。[image] の外にはみ出す所は灰色にする。
  /// [image] をロックしてから呼ぶこと
  private static func crop(_ image: CVPixelBuffer, bounds: CGRect, to region: CGRect) throws
    -> CVPixelBuffer
  {
    let bytesPerPixel = 4
    let gray: Int32 = 0x80
    var part: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()] as CFDictionary
    CVPixelBufferCreate(
      nil, Int(region.width), Int(region.height), kCVPixelFormatType_32BGRA, attributes, &part)
    guard let result = part else { throw VideoError.graphicsUnavailable }
    CVPixelBufferLockBaseAddress(result, [])
    defer { CVPixelBufferUnlockBaseAddress(result, []) }
    guard let source = CVPixelBufferGetBaseAddress(image),
      let target = CVPixelBufferGetBaseAddress(result)
    else { throw VideoError.graphicsUnavailable }

    let sourceRow = CVPixelBufferGetBytesPerRow(image)
    let targetRow = CVPixelBufferGetBytesPerRow(result)
    let copied = region.intersection(bounds)
    if copied != region { memset(target, gray, targetRow * Int(region.height)) }
    let left = Int(copied.minX - region.minX) * bytesPerPixel
    for y in Int(copied.minY)..<Int(copied.maxY) {
      memcpy(
        target + (y - Int(region.minY)) * targetRow + left,
        source + y * sourceRow + Int(copied.minX) * bytesPerPixel,
        Int(copied.width) * bytesPerPixel)
    }
    return result
  }

  /// 画像の途中にある [region] の切れ目に接しているか
  private static func isCut(_ face: CGRect, by region: CGRect, bounds: CGRect) -> Bool {
    let margin = max(region.width, region.height) * CGFloat(cutMarginRatio)
    return (region.minX > bounds.minX && face.minX < region.minX + margin)
      || (region.minY > bounds.minY && face.minY < region.minY + margin)
      || (region.maxX < bounds.maxX && face.maxX > region.maxX - margin)
      || (region.maxY < bounds.maxY && face.maxY > region.maxY - margin)
  }

  private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
    let shared = a.intersection(b)
    guard !shared.isNull else { return false }
    let smaller = min(a.width * a.height, b.width * b.height)
    return shared.width * shared.height > smaller * CGFloat(sameFaceOverlap)
  }
}
