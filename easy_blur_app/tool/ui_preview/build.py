"""アプリの画面をブラウザーで確認するための HTML を1つのファイルにまとめて作る。

使い方: python tool/ui_preview/build.py
出力:   build/ui_preview.html（ダブルクリックで開ける。通信はしない）
"""
import base64, gzip, json, pathlib, re, shutil, subprocess, sys

here = pathlib.Path(__file__).resolve().parent
app = here.parent.parent
web = here / "build" / "web"
flutter = shutil.which("flutter") or sys.exit("flutter が見つかりません")

# 画面の文言が変わると必要な文字も変わるので、毎回作り直す
subprocess.run([sys.executable, here / "fonts.py"], check=True)
version = re.search(r"^version: ([\d.]+)", (app / "pubspec.yaml").read_text(encoding="utf-8"), re.M)[1]
subprocess.run(
    [flutter, "build", "web", "--release", "--no-web-resources-cdn", f"--dart-define=APP_VERSION={version}"],
    cwd=here, check=True)

files = {
    "main.dart.js": (web / "main.dart.js").read_bytes(),
    # モジュールとして読み込めない（file:// で開くため）ので、普通のスクリプトに直す
    "canvaskit.js": (web / "canvaskit" / "canvaskit.js").read_text(encoding="utf-8")
        .replace("import.meta.url", "document.baseURI")
        .replace("export default CanvasKitInit;", "window.CanvasKitInit = CanvasKitInit;").encode(),
    "canvaskit.wasm": (web / "canvaskit" / "canvaskit.wasm").read_bytes(),
}
for f in (web / "assets").rglob("*"):
    if f.is_file() and f.name != "NOTICES":
        files[f.relative_to(web).as_posix()] = f.read_bytes()

packed = {name: base64.b64encode(gzip.compress(data, 9)).decode() for name, data in files.items()}
html = (here / "shell.html").read_text(encoding="utf-8")
html = html.replace("/*__FILES__*/", "const FILES = " + json.dumps(packed, separators=(",", ":")) + ";")
out = app / "build" / "ui_preview.html"
out.parent.mkdir(exist_ok=True)
out.write_text(html, encoding="utf-8")
print(f"{out} ({out.stat().st_size / 1e6:.1f} MB)")
