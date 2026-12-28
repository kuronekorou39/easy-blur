// iOS の顔検出を Mac 上やシミュレーター上で動かす確認用のコマンド。
// 使い方: check_faces <samples.py が作ったフォルダ> <結果のファイル名>
import Foundation

struct Case: Decodable {
  let name: String
  let input: String
  let width: Int
  let height: Int
  /// この数のコマを調べたら、裏に回ったことにして休ませ、少し後に戻す
  let suspendAt: [Int]?
  /// この数のコマを調べたら中止する
  let cancelAt: Int?
}

struct Cases: Decodable { let cases: [Case] }

/// アプリが使っている間隔（lib/utils/face_scanner.dart の defaultInterval）
let intervalMs = 67

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let cases = try JSONDecoder().decode(
  Cases.self, from: Data(contentsOf: folder.appendingPathComponent("cases.json"))
).cases

var results: [String: [String: Any]] = [:]
for item in cases {
  var result: [String: Any] = [:]
  var progress: [[Int]] = []
  let started = Date()
  var scanner: FaceScanner!
  scanner = FaceScanner(
    inputURL: folder.appendingPathComponent(item.input), intervalMs: intervalMs,
    videoSize: CGSize(width: item.width, height: item.height),
    onProgress: { sample, processed, total in
      progress.append([processed, total, sample.timeMs, sample.faces.count])
      if item.suspendAt?.contains(processed) == true {
        scanner.suspend()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { scanner.resume() }
      }
      if item.cancelAt == processed { scanner.cancel() }
    })
  do {
    let samples = try scanner.run()
    result["samples"] = samples.map { sample -> [String: Any] in
      [
        "timeMs": sample.timeMs,
        "faces": sample.faces.map { [$0.midX, $0.midY, $0.width, $0.height].map(Double.init) },
      ]
    }
  } catch is FaceScanCancelled {
    result["error"] = "cancelled"
  } catch {
    result["error"] = "\(error.localizedDescription) / \(error as NSError)"
  }
  result["seconds"] = Date().timeIntervalSince(started)
  result["progress"] = progress
  results[item.name] = result
  print(item.name, progress.count, "コマ", String(format: "%.2f 秒", result["seconds"] as! Double),
    result["error"] ?? "")
}
try JSONSerialization.data(withJSONObject: results, options: [.sortedKeys])
  .write(to: folder.appendingPathComponent(CommandLine.arguments[2]))
