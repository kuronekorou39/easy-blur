import CoreVideo
import Foundation
import Metal
import simd

/// 動画の1コマにモザイクを重ねて描く（Metal）。
///
/// Android の MosaicRenderer.kt / FrameBlur.kt に当たる。見た目は編集中の表示と
/// 画像の保存（mosaic_effect_layer.dart / mosaic_painter.dart）に合わせる。
/// 効果や形を変えるときは、これらをまとめて確認する。
final class MosaicRenderer {
  // 強度の意味は Dart 側の MosaicLayer
  // （pixelBlockPerIntensity / blurSigmaPerIntensity）と揃える
  private static let pixelBlockPerIntensity = 0.5
  private static let blurSigmaPerIntensity = 3.0
  /// ノイズの粒の大きさ。mosaic_painter.dart の _drawNoise と揃える
  private static let noiseCellPerIntensity = 0.15

  private static let pixelFormat = MTLPixelFormat.bgra8Unorm

  private let queue: MTLCommandQueue
  private let basePipeline: MTLRenderPipelineState
  private let layerPipeline: MTLRenderPipelineState
  private let blur: FrameBlur
  private let textureCache: CVMetalTextureCache

  /// レイヤーの座標の基準になる、動画の大きさ
  private let layerSpace: SIMD2<Float>

  init(outputWidth: Int, outputHeight: Int, layerSpace: CGSize) throws {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
    else { throw VideoMosaicError.graphicsUnavailable }
    self.queue = queue
    self.layerSpace = SIMD2(Float(layerSpace.width), Float(layerSpace.height))

    let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
    func pipeline(_ fragment: String) throws -> MTLRenderPipelineState {
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = library.makeFunction(name: "frame_vertex")
      descriptor.fragmentFunction = library.makeFunction(name: fragment)
      descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
      return try device.makeRenderPipelineState(descriptor: descriptor)
    }
    basePipeline = try pipeline("copy_fragment")
    layerPipeline = try pipeline("layer_fragment")
    blur = FrameBlur(
      device: device,
      copyPipeline: basePipeline,
      blurPipeline: try pipeline("blur_fragment"),
      pixelFormat: Self.pixelFormat,
      width: outputWidth,
      height: outputHeight
    )

    var cache: CVMetalTextureCache?
    CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
    guard let cache = cache else { throw VideoMosaicError.graphicsUnavailable }
    textureCache = cache
  }

  /// [source] に、時刻 [timeMs] のレイヤーを重ねて [target] に描く。描き終わるまで待つ
  func render(
    source: CVPixelBuffer, target: CVPixelBuffer, layers: [MosaicLayerParams], timeMs: Double
  ) throws {
    let sourceTexture = try makeTexture(source)
    let targetTexture = try makeTexture(target)
    guard
      let frame = CVMetalTextureGetTexture(sourceTexture),
      let output = CVMetalTextureGetTexture(targetTexture),
      let commands = queue.makeCommandBuffer()
    else { throw VideoMosaicError.graphicsUnavailable }

    var encoder = try commands.makePass(to: output, load: .dontCare)
    encoder.setRenderPipelineState(basePipeline)
    encoder.setFragmentTexture(frame, index: 0)
    encoder.drawFrame()

    blur.beginFrame()
    for layer in layers where layer.isActive(atMs: timeMs) {
      guard let state = layer.state(atMs: timeMs) else { continue }

      var blurred: MTLTexture?
      if layer.effect == .blur {
        let sigma = Float(max(1, state.intensity * Self.blurSigmaPerIntensity))
        blurred = blur.cached(sigma: sigma)
        if blurred == nil {
          // ぼかしは別の描画先に作るので、いったん区切って続きから描く
          encoder.endEncoding()
          blurred = try blur.encode(into: commands, frame: frame, sigma: sigma)
          encoder = try commands.makePass(to: output, load: .load)
        }
      }

      var uniforms = makeUniforms(layer, state)
      encoder.setRenderPipelineState(layerPipeline)
      encoder.setFragmentTexture(frame, index: 0)
      encoder.setFragmentTexture(blurred ?? frame, index: 1)
      encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LayerUniforms>.stride, index: 0)
      encoder.setFragmentBytes(
        Self.heartOutline,
        length: MemoryLayout<SIMD2<Float>>.stride * Self.heartOutline.count,
        index: 1
      )
      encoder.drawFrame()
    }
    encoder.endEncoding()

    commands.commit()
    withExtendedLifetime((sourceTexture, targetTexture)) {
      commands.waitUntilCompleted()
    }
    if commands.status != .completed {
      throw commands.error ?? VideoMosaicError.graphicsUnavailable
    }
    CVBufferPropagateAttachments(source, target)
  }

  private func makeTexture(_ buffer: CVPixelBuffer) throws -> CVMetalTexture {
    var texture: CVMetalTexture?
    CVMetalTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, textureCache, buffer, nil, Self.pixelFormat,
      CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &texture
    )
    guard let result = texture else { throw VideoMosaicError.graphicsUnavailable }
    return result
  }

  // MARK: - レイヤーの値

  /// シェーダーの LayerUniforms と同じ並びにする
  private struct LayerUniforms {
    var fillColor: SIMD4<Float>
    var center: SIMD2<Float>
    var boxSize: SIMD2<Float>
    var frameSize: SIMD2<Float>
    var rotation: Float
    /// モザイクとノイズは1マスの大きさ、しまは1周期の長さ（どちらもピクセル）
    var cell: Float
    var barAngle: Float
    /// しまの位置合わせ（周期に対する割合）
    var barPhase: Float
    var effect: Int32
    var shape: Int32
    var inverted: Int32
  }

  private func makeUniforms(_ layer: MosaicLayerParams, _ state: MosaicState) -> LayerUniforms {
    let box = SIMD2(Float(state.width), Float(state.height))
    var cell: Double = 1
    var barPhase: Double = 0
    switch layer.effect {
    case .pixelate:
      cell = max(2, state.intensity * Self.pixelBlockPerIntensity)
    case .noise:
      cell = max(1, state.intensity * Self.noiseCellPerIntensity)
    case .bars:
      // 反転時は画面全体に対して並べる
      let cycles = min(max(state.intensity, 2), 60)
      cell = Double(simd_length(layer.inverted ? layerSpace : box)) / cycles
      barPhase = cycles / 2
    case .blur, .fill:
      break
    }
    func channel(_ shift: UInt32) -> Float {
      return Float((layer.fillColor >> shift) & 0xFF) / 255
    }
    return LayerUniforms(
      fillColor: SIMD4(channel(16), channel(8), channel(0), 1),
      center: SIMD2(Float(state.cx), Float(state.cy)),
      boxSize: box,
      frameSize: layerSpace,
      rotation: Float(state.rotation),
      cell: Float(cell),
      barAngle: Float(layer.barAngle),
      barPhase: Float(barPhase),
      effect: layer.effect.rawValue,
      shape: layer.shape.rawValue,
      inverted: layer.inverted ? 1 : 0
    )
  }

  /// ハートの左半分の輪郭（矩形を 0〜1 とした座標）。くぼみから下の頂点まで。
  /// shape_paths.dart の _heart と同じ曲線を折れ線にする
  private static let heartOutline: [SIMD2<Float>] = {
    let p0 = SIMD2<Float>(0.5, 0.25)
    let p1 = SIMD2<Float>(0.15, -0.05)
    let p2 = SIMD2<Float>(-0.05, 0.40)
    let p3 = SIMD2<Float>(0.5, 1)
    return (0...heartSegments).map { index in
      let t = Float(index) / Float(heartSegments)
      let u = 1 - t
      let a = p0 * (u * u * u) + p1 * (3 * u * u * t)
      let b = p2 * (3 * u * t * t) + p3 * (t * t * t)
      return a + b
    }
  }()
  private static let heartSegments = 32

  // MARK: - シェーダー

  private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Varying {
      float4 position [[position]];
      float2 uv;  // 左上原点の 0〜1
    };

    struct LayerUniforms {
      float4 fillColor;
      float2 center;
      float2 boxSize;
      float2 frameSize;
      float rotation;
      float cell;
      float barAngle;
      float barPhase;
      int effect;
      int shape;
      int inverted;
    };

    constant int heartSegments = \(heartSegments);
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);

    vertex Varying frame_vertex(uint id [[vertex_id]]) {
      float2 uv = float2(id & 1, id >> 1);
      Varying out;
      out.position = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);
      out.uv = uv;
      return out;
    }

    fragment float4 copy_fragment(
        Varying in [[stage_in]], texture2d<float> source [[texture(0)]]) {
      return float4(source.sample(linearSampler, in.uv).rgb, 1.0);
    }

    // xy は1画素ぶんの移動量（0〜1 の座標）、z は標準偏差（画素）
    fragment float4 blur_fragment(
        Varying in [[stage_in]],
        texture2d<float> source [[texture(0)]],
        constant float4 &params [[buffer(0)]]) {
      float3 sum = float3(0.0);
      float total = 0.0;
      for (int i = -15; i <= 15; i++) {
        float x = float(i);
        float weight = exp(-x * x / (2.0 * params.z * params.z));
        sum += source.sample(linearSampler, in.uv + params.xy * x).rgb * weight;
        total += weight;
      }
      return float4(sum / total, 1.0);
    }

    // p は矩形を 0〜1 とした座標（左上原点）
    static bool insideShape(float2 p, int shape, constant float2 *heart) {
      if (shape == 1) {
        float2 d = (p - 0.5) * 2.0;
        return dot(d, d) <= 1.0;
      }
      if (shape == 2) {
        return p.y >= 0.0 && p.y <= 1.0 && abs(p.x - 0.5) <= p.y * 0.5;
      }
      if (shape == 3) {
        // 左半分に折り返し、左向きの線が輪郭を横切る回数で内外を決める
        float2 q = float2(p.x > 0.5 ? 1.0 - p.x : p.x, p.y);
        bool inside = false;
        for (int i = 0; i < heartSegments; i++) {
          float2 a = heart[i];
          float2 b = heart[i + 1];
          if ((a.y > q.y) != (b.y > q.y)
              && a.x + (q.y - a.y) / (b.y - a.y) * (b.x - a.x) < q.x) {
            inside = !inside;
          }
        }
        return inside;
      }
      return all(p >= 0.0) && all(p <= 1.0);
    }

    static float2 rotated(float2 p, float angle) {
      float c = cos(angle);
      float s = sin(angle);
      return float2(p.x * c - p.y * s, p.x * s + p.y * c);
    }

    fragment float4 layer_fragment(
        Varying in [[stage_in]],
        constant LayerUniforms &u [[buffer(0)]],
        constant float2 *heart [[buffer(1)]],
        texture2d<float> frame [[texture(0)]],
        texture2d<float> blurred [[texture(1)]]) {
      float2 framePx = in.uv * u.frameSize;
      // 中心からのずれを、レイヤーの回転を打ち消した向きで表す
      float2 boxPx = rotated(framePx - u.center, -u.rotation);
      bool inside = insideShape(boxPx / u.boxSize + 0.5, u.shape, heart);
      if (inside == (u.inverted != 0)) {
        discard_fragment();
        return float4(0.0);
      }

      // 効果を並べる範囲。反転時は画面全体（回転なし）
      bool whole = u.inverted != 0;
      float2 area = whole ? u.frameSize : u.boxSize;
      float2 centered = whole ? framePx - u.frameSize * 0.5 : boxPx;
      float2 px = centered + area * 0.5;

      if (u.effect == 1) {
        return float4(blurred.sample(linearSampler, in.uv).rgb, 1.0);
      }
      if (u.effect == 2) {
        return u.fillColor;
      }
      if (u.effect == 3) {
        float2 cell = floor(px / u.cell);
        float n = fract(sin(dot(cell, float2(12.9898, 78.233))) * 43758.5453);
        return float4(float3(n), 1.0);
      }
      if (u.effect == 4) {
        float y = rotated(centered, -u.barAngle).y;
        if (fract(y / u.cell + u.barPhase) > 0.6) {
          discard_fragment();
          return float4(0.0);
        }
        return u.fillColor;
      }
      // モザイク。マスの中心の色で塗る。端で欠けるマスは、見えている部分の中心
      float2 low = floor(px / u.cell) * u.cell;
      float2 high = min(low + u.cell, area);
      float2 offset = (low + high) * 0.5 - area * 0.5;
      float2 at = whole
          ? offset + u.frameSize * 0.5
          : rotated(offset, u.rotation) + u.center;
      return float4(frame.sample(linearSampler, at / u.frameSize).rgb, 1.0);
    }
    """
}

/// 1コマ全体のガウスぼかしを作る。
///
/// 強いぼかしを原寸のまま少ない点数で行うと、元の絵がずれて重なるだけで文字などが
/// 読めてしまう。半分ずつ縮小してから、縦横2回に分けてぼかす
private final class FrameBlur {
  private static let maxLevel = 6
  /// 縮小後の標準偏差の上限。シェーダーの片側15点が 2.5σ に当たる
  private static let maxLevelSigma: Float = 6

  private let device: MTLDevice
  private let copyPipeline: MTLRenderPipelineState
  private let blurPipeline: MTLRenderPipelineState
  private let pixelFormat: MTLPixelFormat
  private let width: Int
  private let height: Int

  /// 縮小段ごとの描画先。キー k が 1/2^k の大きさ
  private var levels: [Int: MTLTexture] = [:]
  private var scratch: [Int: MTLTexture] = [:]
  private var last: (sigma: Float, texture: MTLTexture)?

  init(
    device: MTLDevice, copyPipeline: MTLRenderPipelineState, blurPipeline: MTLRenderPipelineState,
    pixelFormat: MTLPixelFormat, width: Int, height: Int
  ) {
    self.device = device
    self.copyPipeline = copyPipeline
    self.blurPipeline = blurPipeline
    self.pixelFormat = pixelFormat
    self.width = width
    self.height = height
  }

  /// 新しいコマを描き始める前に呼ぶ
  func beginFrame() {
    last = nil
  }

  /// 同じコマで直前に作ったものが使えれば返す
  func cached(sigma: Float) -> MTLTexture? {
    guard let last = last, last.sigma == sigma else { return nil }
    return last.texture
  }

  /// 標準偏差 [sigma]（出力のピクセル）でぼかしたコマを作る処理を [commands] に積む
  func encode(into commands: MTLCommandBuffer, frame: MTLTexture, sigma: Float) throws
    -> MTLTexture
  {
    var level = 1
    while level < Self.maxLevel && sigma / Float(1 << level) > Self.maxLevelSigma { level += 1 }

    var image = frame
    for k in 1...level {
      let half = try texture(&levels, level: k)
      let encoder = try commands.makePass(to: half, load: .dontCare)
      encoder.setRenderPipelineState(copyPipeline)
      encoder.setFragmentTexture(image, index: 0)
      encoder.drawFrame()
      encoder.endEncoding()
      image = half
    }

    let temp = try texture(&scratch, level: level)
    let levelSigma = sigma / Float(1 << level)
    let stepX = SIMD4<Float>(1 / Float(image.width), 0, levelSigma, 0)
    let stepY = SIMD4<Float>(0, 1 / Float(image.height), levelSigma, 0)
    for (from, to, step) in [(image, temp, stepX), (temp, image, stepY)] {
      var params = step
      let encoder = try commands.makePass(to: to, load: .dontCare)
      encoder.setRenderPipelineState(blurPipeline)
      encoder.setFragmentTexture(from, index: 0)
      encoder.setFragmentBytes(&params, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
      encoder.drawFrame()
      encoder.endEncoding()
    }

    last = (sigma, image)
    return image
  }

  private func texture(_ pool: inout [Int: MTLTexture], level: Int) throws -> MTLTexture {
    if let existing = pool[level] { return existing }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: pixelFormat,
      width: max(1, width >> level),
      height: max(1, height >> level),
      mipmapped: false
    )
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .private
    guard let created = device.makeTexture(descriptor: descriptor) else {
      throw VideoMosaicError.graphicsUnavailable
    }
    pool[level] = created
    return created
  }
}

extension MTLCommandBuffer {
  fileprivate func makePass(to texture: MTLTexture, load: MTLLoadAction) throws
    -> MTLRenderCommandEncoder
  {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = load
    pass.colorAttachments[0].storeAction = .store
    guard let encoder = makeRenderCommandEncoder(descriptor: pass) else {
      throw VideoMosaicError.graphicsUnavailable
    }
    return encoder
  }
}

extension MTLRenderCommandEncoder {
  /// 描画先いっぱいの四角形を描く
  fileprivate func drawFrame() {
    drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
  }
}
