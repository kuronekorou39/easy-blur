"""書き出した動画を元の動画と比べ、問題があれば一覧にして失敗で終わる。

使い方: python verify.py <samples.py と check を実行したフォルダ>
"""

import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np


def run(*args):
    return subprocess.run(args, check=True, capture_output=True).stdout


def probe(path):
    info = json.loads(run("ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", str(path)))
    streams = {s["codec_type"]: s for s in reversed(info["streams"])}
    return streams, float(info["format"]["duration"])


def frame_times(path):
    out = run("ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time",
              "-of", "csv=p=0", str(path)).decode()
    return np.array([float(line.strip(",")) for line in out.split() if line.strip(",")])


def frames(path, width, height, matrix=None):
    """表示の向きにそろえた全コマ（コマ, 縦, 横, RGB）"""
    source = f"in_color_matrix={matrix}:" if matrix else ""
    out = run("ffmpeg", "-v", "error", "-i", str(path), "-map", "0:v:0", "-fps_mode", "passthrough", "-vf",
              f"scale={width}:{height}:{source}flags=bilinear+accurate_rnd+full_chroma_int",
              "-pix_fmt", "rgb24", "-f", "rawvideo", "-")
    return np.frombuffer(out, np.uint8).reshape(-1, height, width, 3).astype(np.int16)


def beep_time(path):
    out = run("ffmpeg", "-v", "error", "-i", str(path), "-map", "0:a:0", "-af", "aresample=async=1:first_pts=0",
              "-ac", "1", "-ar", "48000", "-f", "s16le", "-")
    loud = np.flatnonzero(np.abs(np.frombuffer(out, np.int16).astype(int)) > 3000)
    return loud[0] / 48000 if len(loud) else None


def extent(counts):
    """塗りのある範囲。圧縮でにじんだだけの列や行は数えない"""
    return np.flatnonzero(counts > counts.max() * 0.3)


def check(folder, case, result):
    problems, notes = [], []

    def expect(condition, message):
        if not condition:
            problems.append(message)

    name = case["name"]
    if case.get("expect_failure"):
        expect(not result["ok"], "壊れた動画なのに成功した")
        expect(not result["leftover"], "失敗したのに途中のファイルが残っている")
        return name, problems, [result.get("error", "")[:60]]
    if not result["ok"]:
        return name, ["失敗: " + result["error"]], notes

    source, output = folder / case["input"], folder / case["output"]
    width, height = case["width"], case["height"]
    source_streams, source_duration = probe(source)
    streams, duration = probe(output)

    video = streams["video"]
    even = (width + 1) // 2 * 2, (height + 1) // 2 * 2
    expect((video["width"], video["height"]) == even, f"大きさ {video['width']}x{video['height']}")
    expect(video.get("color_primaries") == "bt709" and video.get("color_space") == "bt709",
           f"色の種類 {video.get('color_primaries')} {video.get('color_space')}")
    notes.append(f"{video['codec_name']} {int(video['bit_rate']) // 1000}kbps")

    before, after = frame_times(source), frame_times(output)
    lead = 0
    if before[0] > 0.01 and len(after) == len(before) + 1 and after[0] == 0:
        # 映像が遅れて始まる動画では、始まるまでを黒いコマで埋める
        lead, after = 1, after[1:]
    expect(len(before) == len(after), f"コマ数 {len(before)} → {len(after)}")
    if len(before) == len(after):
        gap = np.abs(before - after).max()
        expect(gap < 0.002, f"コマの時刻が最大 {gap * 1000:.1f}ms ずれた")
    expect(abs(source_duration - duration) < 0.06, f"長さ {source_duration:.3f} → {duration:.3f}")

    progress = result["progress"]
    expect(progress == sorted(progress) and progress[-1] == 1, "進み具合が戻っている")

    expect(("audio" in streams) == ("audio" in source_streams), "音声の有無が変わった")
    if "audio" in streams:
        a, b = beep_time(source), beep_time(output)
        expect(b is not None and abs(a - b) < 0.012, f"音の位置 {a} → {b}")
        audio = streams["audio"]
        notes.append(f"{audio['codec_name']} {audio['channels']}ch {audio['sample_rate']}Hz")

    # 1コマずつの絵の比較。大きい動画は縮めて見る
    scale = min(1, 640 / max(width, height))
    w, h = round(width * scale), round(height * scale)
    old = frames(source, w, h, case.get("color"))
    new = frames(output, w, h, "bt709")[lead:]
    if len(old) != len(new):
        return name, problems, notes

    red = (new[..., 0] > 150) & (new[..., 1] < 90) & (new[..., 2] < 90)
    if case.get("range"):
        shown = red.any(axis=(1, 2))
        start, end = case["range"]
        wanted = (after * 1000 >= start) & (after * 1000 <= end)
        expect((shown == wanted).all(), "表示する時間の範囲が違う")
    if case.get("color"):
        difference = np.abs(old - new).mean()
        notes.append(f"差 {difference:.2f}")
        expect(difference < 2.5, f"色が平均 {difference:.1f} 変わった")
    if case["reference"]:
        wanted = frames(folder / case["reference"], w, h, "bt709")
        rows = slice(h - 8, h)
        for x in range(32, w, 64):
            a, b = (np.median(f[5, rows, x - 8:x + 8], axis=(0, 1)).astype(int) for f in (wanted, new))
            notes.append(f"{'/'.join(map(str, a))}→{'/'.join(map(str, b))}")
            expect(np.abs(a - b).max() <= 8, f"標準の書き出しと色が違う {a} {b}")
    if case["box"]:
        worst = 0
        for image, time in zip(red, after):
            t = min(time / case["duration"], 1)
            if not image.any():
                problems.append(f"{time:.3f} 秒のコマに塗りが無い")
                break
            xs, ys = extent(image.sum(axis=0)), extent(image.sum(axis=1))
            center = np.array([(xs.min() + xs.max() + 1) / 2 / w, (ys.min() + ys.max() + 1) / 2 / h])
            size = np.array([(xs.max() + 1 - xs.min()) / w, (ys.max() + 1 - ys.min()) / h])
            worst = max(worst, np.abs((center - (0.3 + 0.4 * t)) * (w, h)).max(),
                        np.abs((size - 0.15) * (w, h)).max())
        expect(worst < 2.5, f"塗りの位置か大きさが {worst:.1f}px ずれた")

        # 塗っていない所は元のまま
        margin = np.zeros_like(red)
        for shift in range(-6, 7):
            margin |= np.roll(red, shift, axis=1) | np.roll(red, shift, axis=2)
        margin |= np.roll(margin, 6, axis=1) | np.roll(margin, -6, axis=1)
        difference = np.abs(old - new).mean(axis=3)[~margin].mean()
        notes.append(f"差 {difference:.2f}")
        expect(difference < 2.5, f"塗っていない所の色が平均 {difference:.1f} 変わった")
    return name, problems, notes


def main():
    folder = Path(sys.argv[1])
    cases = json.loads((folder / "cases.json").read_text(encoding="utf-8"))
    results = json.loads((folder / "results.json").read_text(encoding="utf-8"))
    failed = 0
    with ThreadPoolExecutor(4) as pool:
        for name, problems, notes in pool.map(lambda c: check(folder, c, results[c["name"]]), cases):
            failed += bool(problems)
            print("NG" if problems else "ok", name, " / ".join(problems + notes))
    print(f"{len(cases)} 件中 {failed} 件に問題")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
