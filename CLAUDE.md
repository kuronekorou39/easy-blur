# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## このリポジトリについて

画像・動画にモザイク/ぼかしをかけるツール集。

- **`easy_blur_app/`** — メインプロダクト。Flutter製のモザイク・ぼかしエディターアプリ（Android / iPhone・iPad）。画像/動画の両方に対応し、レイヤー・キーフレーム・Undo/Redo・自動保存を備える。編集はすべてデバイス内で処理される。
- **ルート直下の Web ツール**（`index.html` / `app.js` / `style.css`, `combine.html` / `combine.js` / `combine.css`）— ブラウザで直接開くだけで動く簡易ツール（モザイク、画像結合）。Flutter アプリとは独立しており依存関係はない。ビルド不要。

以降のセクションは `easy_blur_app/` について記載する。

## 開発コマンド

```bash
cd easy_blur_app
flutter pub get                     # 依存関係取得
flutter run                         # 実機/エミュレータで実行
flutter analyze                     # 静的解析（flutter_lints）
flutter test                        # テスト実行
flutter test test/widget_test.dart  # 単一テストファイルの実行
dart run flutter_launcher_icons     # assets/icon/ の PNG からランチャーアイコンを再生成
python tool/ui_preview/build.py     # 画面をブラウザーで確認する HTML を build/ui_preview.html に作る
(cd tool/ui_preview && flutter test) # 端末の大きさごとに全画面のはみ出しとパネルの動きを調べる（build.py を一度実行してから）
```

テストは `test/models/`・`test/utils/`（モデルとロジック）と `test/widget_test.dart`（起動）にある。

### 画面の確認（`tool/ui_preview/`）

アプリの画面コードをそのまま Web 用にビルドし、1つの HTML にまとめる開発用の別パッケージ。端末の大きさ・向き・見本の動画や画像を切り替えて、レイアウトと操作の流れを確かめられる。アプリ本体の依存関係には影響しない。

- 動画の再生・ファイル・顔検出・保存は `lib/fakes.dart` の見本に差し替えている。ネイティブ側の処理、実際のモザイクの焼き込み、性能は確認できない。
- アプリに新しいプラグインや MethodChannel を足したときは、`fakes.dart` にも見本の応答を足す。
- 書体は `fonts.py` が PC の Noto Sans JP から作る（git 管理外）。実機の書体とは字の幅が少し違う。

### iOS の動画の書き出しと顔検出の確認（`tool/ios_video_check/`）

手元に Mac が無くても iOS の書き出しと顔検出（Swift）を確かめられるように、GitHub の Mac で動かす。`ios/Runner/*.swift` かこのフォルダを変えて push すると `.github/workflows/ios-video-check.yml` が走る。

- `convert`: `samples.py` が変則的な動画（向き・コマの間隔・音声の形式・色など）を作り、`main.swift` が書き出し処理を直接通し、`verify.py` がコマ数・時刻・音声・色・モザイクの位置を元の動画と比べる。書き出した動画は Artifacts から取れる。
- `faces`: `faces/samples.py` が顔写真を決まった速さで動かした動画を作り、`faces/main.swift` が顔検出を直接通し、`faces/verify.py` が位置・時刻・見落とし・モザイクで覆えるかを正しい値と比べる。Vision の失敗のしかたが Mac と iOS で違うため、シミュレーターでも同じことをする。
- `app`: `app_test.dart` がシミュレーターで本物のアプリを操作し、写真アプリへの保存（写真への許可が、すべて・選択した写真のみ・追加のみの3通り）、顔の検出、途中で別のアプリに切り替えたときの動きを確かめる。
- 実機のカメラの Dolby Vision 動画、速さ、発熱、実際の動画での顔の見つかりやすさは確かめられない。

## リリース手順

1. `easy_blur_app/pubspec.yaml` の `version` を上げる
2. タグ `vX.Y.Z` を push すると GitHub Actions（`.github/workflows/release.yml`）が署名済み APK（arm64）をビルドしてリリースを作成
   ```bash
   git tag v0.7.0
   git push origin v0.7.0
   ```
   APK のバージョン名はタグから自動注入されるため、タグと pubspec がずれてもタグが優先される。
3. CI の Flutter バージョンはローカル開発環境と合わせて `3.44.6` 固定（`release.yml` 参照、変更時は両方揃える）

## アーキテクチャ

### データモデル（`lib/models/`）

- `EditorProject`: 1メディア（画像 or 動画）= 1プロジェクト。複数の `MosaicLayer` を持つ。
- `MosaicLayer`: 1つのモザイク/ぼかし効果。時間で変わるのは位置だけ。**経路**（`PathPoint` — 位置のキーフレーム列）を `positionAt(time)` で線形補間し、見た目（サイズ・回転・強度）はレイヤーごとに1つの**基準**（`StylePoint`、`styleKeyframes` の先頭要素）で持つ。動きは「再生しながらドラッグ」で記録し、点単位の編集UIは持たない（なぞり直しで上書き、記録後に自動で間引く）。
- 旧フォーマット（`blackout`/`whiteout` タイプ、位置とスタイルが同居した単一 `keyframes` 配列）からの自動移行と、複数あった基準を先頭1つへ集約する処理が `MosaicLayer.fromJson` にある。互換性のため保存データを読む際は必ずこの経路を通る。

### 永続化・履歴（`lib/utils/`）

- `ProjectStorage`: `ApplicationDocumentsDirectory/projects/<id>.json` にJSON保存。`requestSave` は500msデバウンス、画面を閉じる際は `flush` で即時反映してから遷移する必要がある。
- `ProjectHistory`: Undo/Redo。差分ではなく、プロジェクト全体をJSONスナップショットとしてスタックに積む方式（上限50段）。

### 描画：プレビューと書き出しは別実装

- 編集中のプレビューは `lib/painters/mosaic_painter.dart`（`CustomPainter`）が Flutter 側で描画する。
- 実際の動画書き出しは `lib/utils/video_exporter.dart` が `MethodChannel`（`com.easyblur.easy_blur_app/video_processor`）経由でネイティブ側に処理を委譲する。
  - Android: `android/app/src/main/kotlin/com/easyblur/easy_blur_app/`（`VideoMosaicProcessor.kt` が MediaCodec + OpenGL でモザイクを焼き込み、`MosaicRenderer.kt` / `FrameBlur.kt` / `InputSurface.kt` / `OutputSurface.kt` がその補助）。
  - iOS: `ios/Runner/`（`VideoMosaicProcessor.swift` が AVFoundation で読み書きし、`MosaicRenderer.swift` が Metal でモザイクを重ねる。受け口は `VideoProcessorChannel.swift`）。HDR の動画は、iOS 標準の書き出しと同じ変換で SDR（BT.709）にして保存する。裏に回ると iOS が描画を止めるため、中断して理由を伝える。
- 顔の自動検出は、ネイティブ側が動画を先頭から1回通して読みながら調べ、`lib/utils/face_track_builder.dart` が結果を人物ごとのレイヤーにまとめる。
  - Android: `FaceScanner.kt`（ML Kit）が `VideoFrameSampler.kt` で読む。動画の読み取りは書き出しと共通の `VideoDecoders.kt` を通す（iPhone の Dolby Vision 動画を HEVC として読む処理がある）。
  - iOS: `FaceScanner.swift`（Vision）が、書き出しと共通の `VideoFrameSource.swift` で読む。裏に回ると休み、戻ると続きから調べる。Vision は小さい顔に弱く、枠に額が入らないため、`FaceDetector.swift` が画像を分割して調べ、枠を上に広げて Android とそろえている。
- レイヤーは一覧の順に描かれ、後のものほど上に来る。どれも元の映像から作るため、粗いモザイクの上に細かいモザイクを重ねると、そこだけ細かく見える。
- **プレビュー・Android・iOS は独立した実装**なので、モザイクの見た目やエフェクトの種類（`MosaicType`/`MosaicShape`）を変更する際は、Dart側の `MosaicPainter` / `MosaicEffectLayer` と、ネイティブ側の `MosaicRenderer.kt` / `MosaicRenderer.swift` をすべて確認・同期する必要がある。

### 画面構成（`lib/screens/`, `lib/widgets/`）

- `HomeScreen`（プロジェクト一覧・新規作成）→ `ImageEditorScreen` / `VideoEditorScreen` にメディア種別で分岐。
- `VideoEditorScreen`（約1800行）と `LayerPanel`（約1900行、`lib/widgets/`）が最も規模が大きく、レイヤー管理・動きの記録・シークバー・再生制御などの中心的なロジックを持つ。
- 画面の大きさに応じた配置は `lib/utils/editor_layout.dart` で決める。幅700・高さ500以上ならタブレット用、それ未満はスマートフォン用。端末の種類では判断しないので、iPad の画面分割で狭いときはスマートフォン用になる。
- **レイヤーパネルのために動画・画像を小さくしない**。最大に映したとき下に十分な空きがあれば、そこに収まる高さで置く（`EditorBottomSheet`。スマートフォンでは開閉、タブレットでは開いたまま）。空きが無ければ、動画・画像に重ねて左右どちらかから開閉する（`LayerSidePanelArea`）。左右の選択は `EditorSettings`（`settings.json`）に覚える。
- 画面の向きは固定せず、端末の回転に任せる。スマートフォンを横にしたとき（幅560以上・高さ500未満）は専用の配置にする（計算は `lib/utils/landscape_layout.dart`、組み立ては `lib/widgets/landscape_editor.dart`）。ボタンを端の列に、再生の操作を下の1段にまとめ、残りを映像に使う。Android ではその間だけ画面上端の帯を隠す（`main.dart` の `_StatusBarPolicy`）。
- 編集UI部品（`CompactPlaybackBar`、`MosaicOverlay`、`PathOverlay` など）は `lib/widgets/` に配置し、画像/動画両編集画面から共有される。

## 守るべきルール

- コード内コメント・コミットメッセージは日本語（既存の慣習）。
- Web ツール（ルート直下）と Flutter アプリ（`easy_blur_app/`）は独立しているため、一方の変更でもう一方への影響を心配する必要はない。
