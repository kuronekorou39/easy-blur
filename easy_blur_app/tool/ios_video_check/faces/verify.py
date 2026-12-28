"""検出した顔の位置と時刻を正しい値と比べ、問題があれば失敗で終わる。

使い方: python verify.py <samples.py と check_faces を実行したフォルダ>
"""

import json
import math
import subprocess
import sys
from pathlib import Path

INTERVAL_MS = 67
EARLY_MS = 10
# レイヤーを作るときに顔の大きさに掛ける余白（lib/utils/face_track_builder.dart の sizeMargin）
SIZE_MARGIN = 1.3


def frame_times(path):
    """コマの時刻（ms）。映像が遅れて始まる動画では、始まるまでを埋める黒いコマが先頭に入る"""
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time", "-of", "csv=p=0",
         str(path)], check=True, capture_output=True, text=True).stdout
    times = [float(line.strip(",")) * 1000 for line in out.split() if line.strip(",")]
    return times if times[0] < 10 else [0.0, *times]


def wanted_times(times):
    """アプリが調べるはずのコマの時刻"""
    chosen, target = [], 0
    for time in times:
        if time >= target - EARLY_MS:
            chosen.append(time)
            while target - EARLY_MS <= time:
                target += INTERVAL_MS
    return chosen


def truth(face, person, seconds):
    size = person["size"]
    return (person["x"] + person["vx"] * seconds + face["cx"] * size,
            person["y"] + person["vy"] * seconds + face["cy"] * size, face["w"] * size, face["h"] * size)


def covered(face, found):
    """顔の縁のうち、余白を足した楕円のモザイクに入る割合"""
    cx, cy, w, h = found
    inside = 0
    for i in range(72):
        angle = math.tau * i / 72
        x, y = face[0] + math.cos(angle) * face[2] / 2, face[1] + math.sin(angle) * face[3] / 2
        inside += ((x - cx) / (w * SIZE_MARGIN / 2)) ** 2 + ((y - cy) / (h * SIZE_MARGIN / 2)) ** 2 <= 1
    return inside / 72


def check(folder, face, case, result):
    problems = []

    def expect(condition, message):
        if not condition:
            problems.append(message)

    if case.get("expectFailure"):
        expect("samples" not in result, "壊れた動画なのに成功した")
        return problems, result.get("error", "")[:60]
    if "cancelAt" in case:
        expect(result.get("error") == "cancelled", f"中止にならない {result.get('error')}")
        expect(len(result["progress"]) == case["cancelAt"], "中止した後も調べている")
        return problems, ""
    if "samples" not in result:
        return ["失敗: " + result["error"]], ""

    samples = result["samples"]
    times = [s["timeMs"] for s in samples]
    wanted = wanted_times(frame_times(folder / case["input"]))
    expect(len(times) == len(wanted), f"調べたコマの数 {len(wanted)} → {len(times)}")
    if len(times) == len(wanted):
        gap = max(abs(a - b) for a, b in zip(times, wanted))
        expect(gap <= 2, f"コマの時刻が最大 {gap:.1f}ms ずれた")
    counts = [p[0] for p in result["progress"]]
    expect(counts == sorted(set(counts)) and counts[-1] <= result["progress"][-1][1], "進み具合がおかしい")

    # 正しい位置と、いちばん近い検出を組にする
    missed = extra = 0
    errors, ratios, covers = [], [], []
    for sample in samples:
        seconds = sample["timeMs"] / 1000 - case["offset"]
        rest = list(sample["faces"])
        for person in case["people"] if seconds >= 0 else []:
            face_box = truth(face, person, seconds)
            if not (0 <= face_box[0] <= case["width"] and 0 <= face_box[1] <= case["height"]):
                rest = [f for f in rest if math.dist(f[:2], face_box[:2]) > face_box[2]]
                continue
            near = [f for f in rest if math.dist(f[:2], face_box[:2]) < face_box[2]]
            if not near:
                missed += 1
                continue
            best = min(near, key=lambda f: math.dist(f[:2], face_box[:2]))
            rest.remove(best)
            errors.append(((best[0] - face_box[0]) / face_box[2], (best[1] - face_box[1]) / face_box[3]))
            ratios.append((best[2] / face_box[2], best[3] / face_box[3]))
            covers.append(covered(face_box, best))
        extra += len(rest)
    total = len(errors) + missed
    expect(missed <= total * 0.05, f"{total} 回のうち {missed} 回見落とした")
    expect(extra == 0, f"顔でないものを {extra} 回拾った")
    note = f"{result['seconds']:.2f} 秒"
    if errors:
        dx, dy = ([e[i] for e in errors] for i in (0, 1))
        rw, rh = ([r[i] for r in ratios] for i in (0, 1))
        note += (f" 横ずれ {min(dx):+.2f}〜{max(dx):+.2f} 縦ずれ {min(dy):+.2f}〜{max(dy):+.2f}"
                 f" 幅 {min(rw):.2f}〜{max(rw):.2f} 高さ {min(rh):.2f}〜{max(rh):.2f} 覆い {min(covers):.0%}")
        expect(max(map(abs, dx)) < 0.12, "横の位置がずれた")
        expect(max(map(abs, dy)) < 0.2, "縦の位置がずれた")
        expect(min(covers) >= 0.95, "モザイクから顔がはみ出す")
    return problems, note


def main():
    folder = Path(sys.argv[1])
    data = json.loads((folder / "cases.json").read_text(encoding="utf-8"))
    results = json.loads((folder / "results.json").read_text(encoding="utf-8"))
    failed = 0
    for case in data["cases"]:
        problems, note = check(folder, data["face"], case, results[case["name"]])
        failed += bool(problems)
        print("NG" if problems else "ok", case["name"], " / ".join([*problems, note]))
    print(f"{len(data['cases'])} 件中 {failed} 件に問題")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
