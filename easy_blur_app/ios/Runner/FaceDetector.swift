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
  /// この値で、長辺の 1.3% ほどの顔まで見つかり、Android とほぼそろう
  private static let maxTileRatio = 0.31
  /// 部分どうしの重なり（画像の長辺に対する比率）。
  /// これより大きい顔は、どの部分にも収まらないことがあるが、全体を調べたときに見つかる
  private static let overlapRatio = 0.05
  /// 部分の切れ目にこれだけ近い枠は、途中で切れた顔とみなす（部分の一辺に対する比率）
  private static let cutMarginRatio = 0.01
  /// 小さいほうの面積のこれだけが重なる枠は、同じ顔とみなす
  private static let sameFaceOverlap = 0.5
  /// Vision の枠は眉の辺りからあごまでなので、額も入るように上へ広げる（枠の高さに対する
  /// 比率）。Android（ML Kit）の枠とほぼ同じ範囲になる
  private static let foreheadRatio = 0.2

  private let request = VNDetectFaceRectanglesRequest()

  /// [image] は BGRA。返す枠は、左上を原点とし、画像の幅と高さをそれぞれ 1 とする
  func detect(_ image: CVPixelBuffer) throws -> [CGRect] {
    let width = CVPixelBufferGetWidth(image)
    let height = CVPixelBufferGetHeight(image)
    var faces = try detectOnce(image)

    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    for tile in Self.tiles(width: width, height: height) {
      let origin = tile.origin
      for face in try detectOnce(Self.crop(image, to: tile)) {
        let face = face.offsetBy(dx: origin.x, dy: origin.y)
        // 切れた顔は、隣の部分か全体のほうに全部が写っている
        if Self.isCut(face, by: tile, width: width, height: height) { continue }
        if faces.contains(where: { Self.isSame($0, face) }) { continue }
        faces.append(face)
      }
    }
    return faces.map { face in
      let forehead = face.height * CGFloat(Self.foreheadRatio)
      return CGRect(
        x: face.minX / CGFloat(width), y: (face.minY - forehead) / CGFloat(height),
        width: face.width / CGFloat(width), height: (face.height + forehead) / CGFloat(height))
    }
  }

  /// [image] をそのまま Vision に渡す。返す枠は px で、左上が原点
  private func detectOnce(_ image: CVPixelBuffer) throws -> [CGRect] {
    try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
    let width = CGFloat(CVPixelBufferGetWidth(image))
    let height = CGFloat(CVPixelBufferGetHeight(image))
    return (request.results ?? []).map { face in
      // Vision の座標は左下が原点で、幅と高さをそれぞれ 1 とする
      let box = face.boundingBox
      return CGRect(
        x: box.minX * width, y: (1 - box.maxY) * height,
        width: box.width * width, height: box.height * height)
    }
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

  /// [image] の一部を、写さずにそのまま指す画像。使い終えるまで [image] をロックしておくこと
  private static func crop(_ image: CVPixelBuffer, to tile: CGRect) throws -> CVPixelBuffer {
    let bytesPerPixel = 4
    let bytesPerRow = CVPixelBufferGetBytesPerRow(image)
    var part: CVPixelBuffer?
    if let base = CVPixelBufferGetBaseAddress(image) {
      CVPixelBufferCreateWithBytes(
        nil, Int(tile.width), Int(tile.height), kCVPixelFormatType_32BGRA,
        base + Int(tile.minY) * bytesPerRow + Int(tile.minX) * bytesPerPixel, bytesPerRow,
        nil, nil, nil, &part)
    }
    guard let result = part else { throw VideoError.graphicsUnavailable }
    return result
  }

  private static func isCut(_ face: CGRect, by tile: CGRect, width: Int, height: Int) -> Bool {
    let margin = max(tile.width, tile.height) * CGFloat(cutMarginRatio)
    return (tile.minX > 0 && face.minX < tile.minX + margin)
      || (tile.minY > 0 && face.minY < tile.minY + margin)
      || (tile.maxX < CGFloat(width) && face.maxX > tile.maxX - margin)
      || (tile.maxY < CGFloat(height) && face.maxY > tile.maxY - margin)
  }

  private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
    let shared = a.intersection(b)
    guard !shared.isNull else { return false }
    let smaller = min(a.width * a.height, b.width * b.height)
    return shared.width * shared.height > smaller * CGFloat(sameFaceOverlap)
  }
}
