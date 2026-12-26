"""iOS の動画の書き出しを確かめるための見本の動画と、かけるモザイクを作る。

使い方: python samples.py <出力フォルダ>
"""

import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

RED = 0xFFFF0000
FLASH_AT = 1.0

# 白黒の模様に、FLASH_AT 秒から 0.1 秒だけ左上を白くする。塗りの赤い色と、音と映像の
# ずれを見分けるため
PATTERN = (
    "testsrc2=size={size}:rate={rate}:duration={duration},hue=s=0,"
    "drawbox=x=0:y=0:w=iw/8:h=ih/8:color=black:t=fill,"
    f"drawbox=x=0:y=0:w=iw/8:h=ih/8:color=white:t=fill:enable='between(t,{FLASH_AT},{FLASH_AT + 0.09})'"
)
BEEP = (
    f"aevalsrc=exprs='if(between(t,{FLASH_AT},{FLASH_AT + 0.1}),0.5*sin(2*PI*1000*t),0)'"
    ":s={rate}:d={duration}"
)
H264 = ["-c:v", "libx264", "-preset", "ultrafast", "-bf", "2", "-crf", "12", "-pix_fmt", "yuv420p",
        "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
AAC = ["-c:a", "aac"]


def pattern(size="640x360", rate="30", duration=2):
    return ["-f", "lavfi", "-i", PATTERN.format(size=size, rate=rate, duration=duration)]


def beep(rate=48000, duration=2):
    return ["-f", "lavfi", "-i", BEEP.format(rate=rate, duration=duration)]


def layer(kind, shape, keyframes, start=0, end=86400000, **extra):
    keys = [
        dict(zip(("timeMs", "cx", "cy", "w", "h", "intensity", "rotation"), k)) for k in keyframes
    ]
    return {
        "type": kind, "shape": shape, "inverted": False, "fillColor": RED, "barAngle": 0.0,
        "startMs": start, "endMs": end, "keyframes": keys, **extra,
    }


def moving_box(width, height, duration):
    """左上寄りから右下寄りへ動く赤い四角"""
    w, h = width * 0.15, height * 0.15
    return layer("fill", "rectangle", [
        (0, width * 0.3, height * 0.3, w, h, 20.0, 0.0),
        (int(duration * 1000), width * 0.7, height * 0.7, w, h, 20.0, 0.0),
    ])


def effects_sheet():
    """効果と形の組み合わせを1枚に並べる（横に効果、縦に形）"""
    layers = []
    kinds = [("pixelate", 40.0), ("blur", 10.0), ("fill", 20.0), ("noise", 40.0), ("bars", 9.0)]
    shapes = ["rectangle", "ellipse", "triangle", "heart"]
    for x, (kind, intensity) in enumerate(kinds):
        for y, shape in enumerate(shapes):
            layers.append(layer(
                kind, shape,
                [(0, 128 + x * 256, 90 + y * 180, 190, 130, intensity, 0.0 if y < 2 else 0.35)],
                fillColor=0xFF2060E0, barAngle=0.5 if y % 2 else 0.0,
            ))
    return layers


def inverted(kind, intensity):
    return [layer(kind, "heart", [(0, 320, 180, 260, 240, intensity, 0.3)],
                  inverted=True, fillColor=0xFF2060E0, barAngle=0.4)]


def build(folder: Path):
    base_layers = lambda w, h, d: [moving_box(w, h, d)]
    cases = []

    def add(name, args, width, height, duration=2, ext="mp4", layers=None, **info):
        cases.append({
            "name": name, "input": f"{name}.{ext}", "output": f"{name}_out.mp4",
            "width": width, "height": height, "duration": duration, "args": args,
            "layers": json.dumps(layers or base_layers(width, height, duration)),
            "box": layers is None, "reference": None, **info,
        })

    av = pattern() + beep()
    add("base", av + H264 + AAC, 640, 360)
    add("still", pattern(size="1280x720", duration=1) + H264, 1280, 720, 1, layers=effects_sheet())
    for kind, intensity in (("pixelate", 40.0), ("blur", 10.0), ("bars", 9.0)):
        add(f"inverted_{kind}", pattern(duration=1) + H264, 640, 360, 1, layers=inverted(kind, intensity))
    # 表示する時間の範囲。0.5〜1.5 秒だけ赤くなる
    add("timed", av + H264 + AAC, 640, 360,
        layers=[layer("fill", "rectangle", [(0, 320, 180, 96, 54, 20.0, 0.0)], 500, 1500)], range=[500, 1500])

    # コマの間隔。vfr は間引いて不規則にする
    add("vfr", av + ["-vf", "select='if(lt(t,0.7),1,if(lt(t,1.3),not(mod(n,2)),not(mod(n,3))))'",
                     "-fps_mode", "vfr"] + H264 + AAC, 640, 360)
    add("fps23976", pattern(rate="24000/1001") + beep() + H264 + AAC, 640, 360)
    add("fps240", pattern(rate="240") + beep() + H264 + AAC, 640, 360)

    # 音声の形式
    add("pcm24", av + H264 + ["-c:a", "pcm_s24le"], 640, 360, ext="mov")
    add("pcm96mono", pattern() + beep(rate=96000) + H264 + ["-c:a", "pcm_s16le"], 640, 360, ext="mov")
    add("alac", av + H264 + ["-c:a", "alac"], 640, 360, ext="mov")
    add("ac3_51", av + H264 + ["-c:a", "ac3", "-ac", "6"], 640, 360)
    add("aac_51", av + H264 + AAC + ["-ac", "6"], 640, 360)
    add("aac22mono", pattern() + beep(rate=22050) + H264 + AAC, 640, 360)
    add("opus", av + H264 + ["-c:a", "libopus"], 640, 360)
    add("noaudio", pattern() + H264, 640, 360)

    # 映像と音声の長さや始まりが違う
    add("late_video", ["-itsoffset", "0.5"] + pattern() + beep(duration=3) + H264 + AAC, 640, 360, 2.5,
        flash=FLASH_AT + 0.5)
    add("long_audio", pattern() + beep(duration=3) + H264 + AAC, 640, 360)
    add("short_audio", pattern(duration=3) + beep(duration=2) + H264 + AAC, 640, 360, 3)

    # 色と大きさ
    # HDR は、iOS 標準の書き出し（reference）と同じ色になるかを見る
    patches = ["000000", "404040", "808080", "bfbfbf", "ffffff",
               "bf1a1a", "1abf1a", "1a1abf", "9e806b", "664c40"]
    boxes = ",".join(f"drawbox=x={i * 64}:y=0:w=64:h=360:color=0x{c}:t=fill" for i, c in enumerate(patches))
    for name, curve in (("hlg", "arib-std-b67"), ("pq", "smpte2084")):
        add(name, ["-f", "lavfi", "-i", f"color=black:size=640x360:rate=30:duration=1,format=gbrp10le,{boxes},"
                   "scale=out_color_matrix=bt2020:out_range=tv,format=yuv420p10le,setparams="
                   f"color_primaries=bt2020:color_trc={curve}:colorspace=bt2020nc:range=tv",
                   "-c:v", "libx265", "-tag:v", "hvc1", "-x265-params",
                   f"log-level=error:colorprim=bt2020:transfer={curve}:colormatrix=bt2020nc"],
            640, 360, 1, box=False, reference=f"{name}_ref.mp4")
    # 色の見本には何も重ねず、全体の色を比べる
    hidden = [layer("fill", "rectangle", [(0, 0, 0, 1, 1, 20.0, 0.0)], 86400000)]
    for name, matrix, tag, span in (
        ("color709", "bt709", "bt709", "tv"),
        ("color601", "bt601", "smpte170m", "tv"),
        ("fullrange", "bt709", "bt709", "pc"),
    ):
        add(name, ["-f", "lavfi", "-i", "smptehdbars=size=640x480:rate=30:duration=1", "-vf",
                   f"scale=out_color_matrix={matrix}:out_range={span},format=yuv420p,setparams="
                   f"color_primaries=bt709:color_trc=bt709:colorspace={tag}:range={span}",
                   "-c:v", "libx264", "-preset", "ultrafast", "-crf", "12"],
            640, 480, 1, layers=hidden, color=matrix)
    add("anamorphic", pattern(size="720x480") + ["-vf", "setsar=32/27"] + H264, 853, 480)
    add("uhd", pattern(size="3840x2160", duration=1) + H264, 3840, 2160, 1)
    add("tiny", pattern(size="128x96", duration=1) + H264, 128, 96, 1)

    folder.mkdir(parents=True, exist_ok=True)

    def ffmpeg(args, name):
        subprocess.run(["ffmpeg", "-y", "-v", "error", *args, str(folder / name)], check=True)

    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda c: ffmpeg(c.pop("args"), c["input"]), cases))

    # 向きの情報だけを付け替えた動画
    copy = ["-i", str(folder / "base.mp4"), "-c", "copy"]
    for name, options, size in (
        ("rotate90", ["-display_rotation:v:0", "90"], (360, 640)),
        ("rotate180", ["-display_rotation:v:0", "180"], (640, 360)),
        ("rotate270", ["-display_rotation:v:0", "270"], (360, 640)),
        ("mirror90", ["-display_rotation:v:0", "90", "-display_hflip:v:0"], (360, 640)),
    ):
        add(name, None, *size)
        cases[-1].pop("args")
        ffmpeg(options + copy, cases[-1]["input"])

    # 途中で切れたファイル。成功として扱わないこと
    ffmpeg(copy + ["-movflags", "+faststart"], "faststart.mp4")
    data = (folder / "faststart.mp4").read_bytes()
    (folder / "broken.mp4").write_bytes(data[: len(data) // 2])
    add("broken", None, 640, 360, expect_failure=True)
    cases[-1].pop("args")

    (folder / "cases.json").write_text(json.dumps(cases, indent=1), encoding="utf-8")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
