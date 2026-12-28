"""iOS の顔検出を確かめるための見本の動画を作る。

使い方: python samples.py <出力フォルダ>
顔写真（NASA の宇宙飛行士の写真。公有）を、決まった速さで動かした動画にする。
顔の正しい位置が計算で分かるので、検出した位置と比べられる。
"""

import json
import subprocess
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PHOTO = "https://raw.githubusercontent.com/scikit-image/scikit-image/v0.25.0/skimage/data/astronaut.png"
# 写真の中の顔（髪の生え際からあご、左右の頬まで）。写真の幅と高さを 1 とする
FACE = {"cx": 225 / 512, "cy": 133 / 512, "w": 106 / 512, "h": 116 / 512}

H264 = ["-c:v", "libx264", "-preset", "ultrafast", "-crf", "16", "-pix_fmt", "yuv420p",
        "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
HLG = ["-pix_fmt", "yuv420p10le", "-c:v", "libx265", "-preset", "ultrafast", "-tag:v", "hvc1",
       "-colorspace", "bt2020nc", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67",
       "-x265-params", "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc"]


def person(size, x, y, vx=0.0, vy=0.0):
    """大きさ [size] の写真。左上が (x, y) から毎秒 (vx, vy) 動く"""
    return {"size": size, "x": x, "y": y, "vx": vx, "vy": vy}


def scene(photo, people, size, rate, duration):
    """灰色の背景に [people] を置いた映像を作る ffmpeg の引数"""
    args = ["-f", "lavfi", "-i", f"color=0x606870:size={size[0]}x{size[1]}:rate={rate}:duration={duration}"]
    graph, last = "", "0:v"
    for i, p in enumerate(people):
        args += ["-i", str(photo)]
        graph += (f"[{i + 1}:v]scale={p['size']}:{p['size']}:flags=area[p{i}];"
                  f"[{last}][p{i}]overlay=x='{p['x']}+({p['vx']})*t':y='{p['y']}+({p['vy']})*t':format=rgb[v{i}];")
        last = f"v{i}"
    return args, graph, last


def build(folder: Path):
    folder.mkdir(parents=True, exist_ok=True)
    photo = folder / "photo.png"
    if not photo.exists():
        urllib.request.urlretrieve(PHOTO, photo)

    cases, commands = [], []

    def add(name, people, size=(1280, 720), rate="30", duration=1, codec=H264, filters="null", before=(),
            extra=(), start=0.0, check=True, **info):
        args, graph, last = scene(photo, people, size, rate, duration)
        file = f"{name}.mp4"
        if check:
            cases.append({"name": name, "input": file, "width": size[0], "height": size[1],
                          "people": people, "start": start, **info})
        commands.append(["ffmpeg", "-y", "-v", "error", *before, *args, "-filter_complex",
                         f"{graph}[{last}]{filters}[out]", "-map", "[out]", *extra, *codec, str(folder / file)])

    one = [person(480, 40, 60, 330, 60)]
    # 速く動く顔。コマの時刻がずれていれば、位置のずれとして見える
    add("fast", [person(480, -40, 100, 420, 0)])
    # 2人目は、顔が切れた状態で画面の右から入ってくる
    add("two", [person(560, 20, 80, 60, 0), person(320, 1240, 300, -330, 40)], duration=2)
    # 引きの映像の小さい顔。幅は約 62・41・34px（長辺の 3.2・2.2・1.8%）。
    # 34px は見つけられる限界に近く、ときどき抜ける（FaceDetector.swift の maxTileRatio）
    add("small", [person(300, 200, 200, 200, 60), person(200, 1500, 500, -200, 0), {**person(165, 700, 800, 150, -40), "faint": True}],
        size=(1920, 1080))
    add("close", [person(1500, -100, -120, 60, 0)], duration=0.5)
    # 顔が画面の端で切れた状態から入ってくる
    add("edge", [person(480, -200, 60, 120, 0)])
    add("nobody", [], duration=0.5)
    add("vfr", one, filters="select='if(lt(t,0.7),1,if(lt(t,1.3),not(mod(n,2)),not(mod(n,5))))'",
        extra=["-fps_mode", "vfr"], duration=2)
    add("fps23976", one, rate="24000/1001")
    add("fps240", one, rate="240", duration=0.5)
    add("fps10", one, rate="10")
    add("hlg", one, codec=HLG, duration=0.5)
    add("uhd", [person(1440, 120, 180, 990, 180)], size=(3840, 2160), duration=0.5)
    add("tiny", [person(200, 10, 5, 40, 0)], size=(320, 180), duration=0.5)
    add("late", one, before=["-itsoffset", "0.5"], start=0.5)
    # アプリでの確認（app_test.dart）で、調べている間に別のアプリへ切り替えるための長い動画
    add("long", [person(480, 400, 300, 10, 2)], size=(1920, 1080), duration=4, check=False)
    # 途中で裏に回って戻った場合。続きから読んで、同じ結果になること
    add("suspended", one, duration=2.5, suspendAt=[7, 20])
    add("cancelled", one, cancelAt=5)

    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda c: subprocess.run(c, check=True), commands))

    # 向きの情報だけを付け替えた動画。中の絵が横倒しなので、正しく直せば顔が起き上がる
    for name, turn, tag, size in (
        ("rotate90", "transpose=clock", "90", (720, 1280)),
        ("rotate180", "hflip,vflip", "180", (720, 1280)),
        ("rotate270", "transpose=cclock", "270", (720, 1280)),
    ):
        people = [person(480, 40, 200, 120, 240)]
        args, graph, last = scene(photo, people, size, "30", 0.5)
        turned = folder / f"{name}_raw.mp4"
        subprocess.run(["ffmpeg", "-y", "-v", "error", *args, "-filter_complex",
                        f"{graph}[{last}]{turn}[out]", "-map", "[out]", *H264, str(turned)], check=True)
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-display_rotation:v:0", tag, "-i", str(turned),
                        "-c", "copy", str(folder / f"{name}.mp4")], check=True)
        cases.append({"name": name, "input": f"{name}.mp4", "width": size[0], "height": size[1],
                      "people": people, "start": 0.0})

    # 途中で切れたファイル。途中までの結果を成功として扱わないこと
    whole = folder / "faststart.mp4"
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(folder / "fast.mp4"), "-c", "copy",
                    "-movflags", "+faststart", str(whole)], check=True)
    data = whole.read_bytes()
    (folder / "broken.mp4").write_bytes(data[: len(data) // 2])
    cases.append({"name": "broken", "input": "broken.mp4", "width": 1280, "height": 720,
                  "people": [], "start": 0.0, "expectFailure": True})

    (folder / "cases.json").write_text(json.dumps({"face": FACE, "cases": cases}, indent=1), encoding="utf-8")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
