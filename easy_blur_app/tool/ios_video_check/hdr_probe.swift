// HDR → SDR の変換方法を見比べる一時的な実験（決まったら消す）
import AVFoundation
import CoreImage
import Foundation
import VideoToolbox

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let context = CIContext(options: [.cacheIntermediates: false])
let sdr = CGColorSpace(name: CGColorSpace.itur_709)!

func bgra(_ w: Int, _ h: Int) -> CVPixelBuffer {
  var b: CVPixelBuffer?
  CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
    [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
  return b!
}
func values(_ b: CVPixelBuffer) -> String {
  CVPixelBufferLockBaseAddress(b, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
  let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
  let row = CVPixelBufferGetBytesPerRow(b), w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
  return (0..<12).map { i in
    let o = h / 2 * row + (i * w / 12 + w / 24) * 4
    return "\(p[o + 2]),\(p[o + 1]),\(p[o])"
  }.joined(separator: " | ")
}
func rendered(_ image: CIImage) -> String {
  let b = bgra(Int(image.extent.width), Int(image.extent.height))
  context.render(image, to: b, bounds: image.extent, colorSpace: sdr)
  return values(b)
}
func firstTrackFrame(_ asset: AVAsset, _ settings: [String: Any]) -> CVPixelBuffer? {
  let reader = try! AVAssetReader(asset: asset)
  let output = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .video)[0], outputSettings: settings)
  reader.add(output)
  reader.startReading()
  return output.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer)
}
func composed(_ asset: AVAsset, _ format: OSType, tag: Bool) -> CVPixelBuffer? {
  let track = asset.tracks(withMediaType: .video)[0]
  let reader = try! AVAssetReader(asset: asset)
  let c = AVMutableVideoComposition(propertiesOf: asset)
  if tag {
    c.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    c.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    c.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
  }
  let o = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
  o.videoComposition = c
  reader.add(o)
  reader.startReading()
  return o.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer)
}
func attachments(_ b: CVPixelBuffer) -> String {
  let a = CVBufferCopyAttachments(b, .shouldPropagate) as? [String: Any] ?? [:]
  return ["CVImageBufferColorPrimaries", "CVImageBufferTransferFunction", "CVImageBufferYCbCrMatrix"].map { "\(a[$0] ?? "-")" }.joined(separator: "/")
}

for name in ["probe_hlg.mp4", "probe_pq.mp4", "probe_sdr.mp4"] {
  let asset = AVURLAsset(url: folder.appendingPathComponent(name))
  print("=== \(name)")
  if let b = composed(asset, kCVPixelFormatType_32BGRA, tag: true) { print("合成(709指定,BGRA)     ", values(b), attachments(b)) }
  if let b = composed(asset, kCVPixelFormatType_32BGRA, tag: false) { print("合成(指定なし,BGRA)    ", values(b), attachments(b)) }
  if let b = composed(asset, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, tag: true) { print("合成(709指定,420v)→CI  ", rendered(CIImage(cvPixelBuffer: b)), attachments(b)) }
  if let b = composed(asset, kCVPixelFormatType_64RGBAHalf, tag: false) { print("合成(指定なし,half)→CI ", rendered(CIImage(cvPixelBuffer: b)), attachments(b)) }
  if let b = firstTrackFrame(asset, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]) { print("トラック(BGRA)         ", values(b), attachments(b)) }
  if let b = firstTrackFrame(asset, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]) {
    print("トラック(10bit)→CI     ", rendered(CIImage(cvPixelBuffer: b)), attachments(b))
    print("トラック(10bit)→CI変換 ", rendered(CIImage(cvPixelBuffer: b, options: [.toneMapHDRtoSDR: true])))
  }
  if let b = firstTrackFrame(asset, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]) {
    var s: VTPixelTransferSession?
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &s)
    let codes = [
      VTSessionSetProperty(s!, key: kVTPixelTransferPropertyKey_DestinationColorPrimaries, value: kCVImageBufferColorPrimaries_ITU_R_709_2),
      VTSessionSetProperty(s!, key: kVTPixelTransferPropertyKey_DestinationTransferFunction, value: kCVImageBufferTransferFunction_ITU_R_709_2),
      VTSessionSetProperty(s!, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, value: kCVImageBufferYCbCrMatrix_ITU_R_709_2),
    ]
    let d = bgra(CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b))
    let r = VTPixelTransferSessionTransferImage(s!, from: b, to: d)
    print("VT変換                 ", values(d), codes, r, attachments(d))
  }
  if let b = firstTrackFrame(asset, [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    AVVideoColorPropertiesKey: [
      AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
      AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
      AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ],
  ]) { print("トラック(709指定,BGRA) ", values(b), attachments(b)) }
  let g = AVAssetImageGenerator(asset: asset)
  if let i = try? g.copyCGImage(at: .zero, actualTime: nil) { print("画像取得(既定)         ", rendered(CIImage(cgImage: i)), i.colorSpace?.name as String? ?? "-") }
  g.dynamicRangePolicy = .forceSDR
  if let i = try? g.copyCGImage(at: .zero, actualTime: nil) { print("画像取得(SDR指定)      ", rendered(CIImage(cgImage: i)), i.colorSpace?.name as String? ?? "-") }
  for preset in [AVAssetExportPresetHighestQuality, AVAssetExportPreset1280x720] {
    let out = folder.appendingPathComponent("export_\(preset)_\(name)")
    try? FileManager.default.removeItem(at: out)
    let e = AVAssetExportSession(asset: asset, presetName: preset)!
    e.outputURL = out
    e.outputFileType = .mp4
    let done = DispatchSemaphore(value: 0)
    e.exportAsynchronously { done.signal() }
    done.wait()
    if let b = firstTrackFrame(AVURLAsset(url: out), [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]) {
      print("書き出し(\(preset))", values(b), attachments(b))
    } else { print("書き出し失敗", preset, e.error as Any) }
  }
}
