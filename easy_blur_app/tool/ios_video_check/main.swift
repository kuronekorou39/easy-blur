// iOS の動画の書き出し処理を Mac 上で動かす確認用のコマンド。
// 使い方: check <samples.py が作ったフォルダ>
import AVFoundation
import Foundation

struct Case: Decodable {
  let name: String
  let input: String
  let output: String
  let width: Int
  let height: Int
  let layers: String
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let cases = try JSONDecoder().decode(
  [Case].self, from: Data(contentsOf: folder.appendingPathComponent("cases.json")))

var results: [String: [String: Any]] = [:]
for item in cases {
  let started = Date()
  var progress: [Double] = []
  var result: [String: Any] = [:]
  do {
    try VideoMosaicProcessor(
      inputURL: folder.appendingPathComponent(item.input),
      outputURL: folder.appendingPathComponent(item.output),
      layers: try MosaicLayerParams.parse(json: item.layers),
      videoSize: CGSize(width: item.width, height: item.height),
      onProgress: { progress.append($0) }
    ).run()
    result["ok"] = true
  } catch {
    result["ok"] = false
    result["error"] = "\(error.localizedDescription) / \(error as NSError)"
  }
  result["seconds"] = Date().timeIntervalSince(started)
  result["progress"] = progress
  result["leftover"] = FileManager.default.fileExists(
    atPath: folder.appendingPathComponent(item.output).path)
  results[item.name] = result
  print(item.name, result["ok"]!, String(format: "%.2f 秒", result["seconds"] as! Double),
    result["error"] ?? "")
}
try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
  .write(to: folder.appendingPathComponent("results.json"))
