"""画面で使う文字だけを含む書体を fonts/ に作る（外部から書体を取得させないため）"""
import pathlib, sys
from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

here = pathlib.Path(__file__).parent
SOURCE = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "C:/Windows/Fonts/NotoSansJP-VF.ttf")
if not SOURCE.exists():
    sys.exit(f"日本語の書体が見つかりません: {SOURCE}\n引数で Noto Sans JP の可変フォントを指定してください")

chars = set(map(chr, range(0x20, 0x7F))) | set(map(chr, range(0x3040, 0x3100)))
for root in (here.parent.parent / "lib", here / "lib"):
    for f in root.rglob("*.dart"):
        chars |= {c for c in f.read_text(encoding="utf-8") if ord(c) > 0x7F}

(here / "fonts").mkdir(exist_ok=True)
for weight in (400, 700, 900):
    font = TTFont(SOURCE)
    s = subset.Subsetter(subset.Options(layout_features=["*"], notdef_outline=True))
    s.populate(text="".join(chars))
    s.subset(font)
    instancer.instantiateVariableFont(font, {"wght": weight}, inplace=True)
    font.save(here / "fonts" / f"jp-{weight}.ttf")
print("fonts:", len(chars), "文字")
