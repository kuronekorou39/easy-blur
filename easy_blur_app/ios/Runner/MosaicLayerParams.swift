import CoreGraphics
import Foundation

/// 番号はシェーダー（MosaicRenderer）側の判定と揃える
enum MosaicEffect: Int32 {
  case pixelate = 0
  case blur = 1
  case fill = 2
  case noise = 3
  case bars = 4
}

/// 番号はシェーダー（MosaicRenderer）側の判定と揃える
enum MosaicShape: Int32 {
  case rectangle = 0
  case ellipse = 1
  case triangle = 2
  case heart = 3
}

/// ある時刻でのレイヤーの状態。位置と大きさは、回転補正後の動画のピクセル（左上原点）
struct MosaicState {
  var cx: Double
  var cy: Double
  var width: Double
  var height: Double
  var intensity: Double
  var rotation: Double
}

struct MosaicKeyframe {
  let timeMs: Double
  let state: MosaicState
}

/// Dart 側（VideoExporter）が JSON で渡すレイヤー1つぶん
struct MosaicLayerParams {
  let effect: MosaicEffect
  let shape: MosaicShape
  let inverted: Bool
  /// ARGB
  let fillColor: UInt32
  let barAngle: Double
  let startMs: Double
  let endMs: Double
  let keyframes: [MosaicKeyframe]

  func isActive(atMs ms: Double) -> Bool {
    return ms >= startMs && ms <= endMs
  }

  /// 前後のキーフレームから線形補間した状態。範囲の外では端の値を使う
  func state(atMs ms: Double) -> MosaicState? {
    guard let first = keyframes.first, let last = keyframes.last else { return nil }
    if ms <= first.timeMs { return first.state }
    if ms >= last.timeMs { return last.state }

    // 時刻が ms を超える最初のキーフレームを二分探索で求める
    var low = 0
    var high = keyframes.count - 1
    while low < high {
      let mid = (low + high) / 2
      if keyframes[mid].timeMs > ms { high = mid } else { low = mid + 1 }
    }
    let a = keyframes[low - 1]
    let b = keyframes[low]
    let t = (ms - a.timeMs) / (b.timeMs - a.timeMs)
    func mix(_ from: Double, _ to: Double) -> Double { return from + (to - from) * t }
    return MosaicState(
      cx: mix(a.state.cx, b.state.cx),
      cy: mix(a.state.cy, b.state.cy),
      width: mix(a.state.width, b.state.width),
      height: mix(a.state.height, b.state.height),
      intensity: mix(a.state.intensity, b.state.intensity),
      rotation: mix(a.state.rotation, b.state.rotation)
    )
  }
}

extension MosaicLayerParams {
  /// JSON の読み取り。知らない種類や欠けた値があれば、モザイクが抜けた動画を
  /// 作らないように失敗させる
  static func parse(json: String) throws -> [MosaicLayerParams] {
    let root = try JSONSerialization.jsonObject(with: Data(json.utf8))
    guard let list = root as? [[String: Any]] else { throw VideoMosaicError.invalidLayers }
    return try list.map(parseLayer)
  }

  private static func parseLayer(_ map: [String: Any]) throws -> MosaicLayerParams {
    func number(_ source: [String: Any], _ key: String) throws -> Double {
      guard let value = source[key] as? NSNumber else { throw VideoMosaicError.invalidLayers }
      return value.doubleValue
    }

    let effects: [String: MosaicEffect] = [
      "pixelate": .pixelate, "blur": .blur, "fill": .fill, "noise": .noise, "bars": .bars,
    ]
    let shapes: [String: MosaicShape] = [
      "rectangle": .rectangle, "ellipse": .ellipse, "triangle": .triangle, "heart": .heart,
    ]
    guard
      let effect = effects[map["type"] as? String ?? ""],
      let shape = shapes[map["shape"] as? String ?? ""],
      let inverted = map["inverted"] as? Bool,
      let fillColor = map["fillColor"] as? NSNumber,
      let keyframes = map["keyframes"] as? [[String: Any]]
    else { throw VideoMosaicError.invalidLayers }

    return MosaicLayerParams(
      effect: effect,
      shape: shape,
      inverted: inverted,
      fillColor: UInt32(truncatingIfNeeded: fillColor.int64Value),
      barAngle: try number(map, "barAngle"),
      startMs: try number(map, "startMs"),
      endMs: try number(map, "endMs"),
      keyframes: try keyframes.map { key in
        MosaicKeyframe(
          timeMs: try number(key, "timeMs"),
          state: MosaicState(
            cx: try number(key, "cx"),
            cy: try number(key, "cy"),
            width: try number(key, "w"),
            height: try number(key, "h"),
            intensity: try number(key, "intensity"),
            rotation: try number(key, "rotation")
          )
        )
      }
    )
  }
}
