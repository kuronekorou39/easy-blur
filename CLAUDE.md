# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## このリポジトリについて

画像・動画にモザイク/ぼかしをかけるツール集。

- **`easy_blur_app/`** — メインプロダクト。Flutter製・Android向けのモザイク・ぼかしエディターアプリ。画像/動画の両方に対応し、レイヤー・キーフレーム・Undo/Redo・自動保存を備える。編集はすべてデバイス内で処理される。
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
```

テストは現状 `test/widget_test.dart`（デフォルトのウィジェット起動テストのみ）で、ロジックに対する単体テストは無い。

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
- `MosaicLayer`: 1つのモザイク/ぼかし効果。**経路**（`PathPoint` — 位置のみのキーフレーム列）と**基準**（`StylePoint` — サイズ・回転・強度のキーフレーム列）を独立したキーフレーム列として持ち、`getStateAt(time)` でそれぞれ線形補間して合成する。この分離により、位置は細かく動かしつつサイズ・強度は少ない点で制御する、といった編集がしやすくなっている。
- 旧フォーマット（`blackout`/`whiteout` タイプ、位置とスタイルが同居した単一 `keyframes` 配列）からの自動移行ロジックが `MosaicLayer.fromJson` にある。互換性のため保存データを読む際は必ずこの経路を通る。

### 永続化・履歴（`lib/utils/`）

- `ProjectStorage`: `ApplicationDocumentsDirectory/projects/<id>.json` にJSON保存。`requestSave` は500msデバウンス、画面を閉じる際は `flush` で即時反映してから遷移する必要がある。
- `ProjectHistory`: Undo/Redo。差分ではなく、プロジェクト全体をJSONスナップショットとしてスタックに積む方式（上限50段）。

### 描画：プレビューと書き出しは別実装

- 編集中のプレビューは `lib/painters/mosaic_painter.dart`（`CustomPainter`）が Flutter 側で描画する。
- 実際の動画書き出しは `lib/utils/video_exporter.dart` が `MethodChannel`（`com.easyblur.easy_blur_app/video_processor`）経由で Android ネイティブ側に処理を委譲する。ネイティブ実装は `android/app/src/main/kotlin/com/easyblur/easy_blur_app/`（`VideoMosaicProcessor.kt` が MediaCodec + OpenGL でモザイクを焼き込み、`MosaicRenderer.kt` / `InputSurface.kt` / `OutputSurface.kt` がその補助）。
- **この2系統は独立した実装**なので、モザイクの見た目やエフェクトの種類（`MosaicType`/`MosaicShape`）を変更する際は、Dart側の `MosaicPainter` とネイティブ側の `MosaicRenderer` の両方を確認・同期する必要がある。

### 画面構成（`lib/screens/`, `lib/widgets/`）

- `HomeScreen`（プロジェクト一覧・新規作成）→ `ImageEditorScreen` / `VideoEditorScreen` にメディア種別で分岐。
- `VideoEditorScreen`（約1800行）と `LayerPanel`（約3000行、`lib/widgets/`）が最も規模が大きく、レイヤー管理・キーフレーム編集・シークバー・再生制御などの中心的なロジックを持つ。
- 編集UI部品（`CompactPlaybackBar`、`MosaicOverlay`、`PathEditOverlay` など）は `lib/widgets/` に配置し、画像/動画両編集画面から共有される。

## 守るべきルール

- コード内コメント・コミットメッセージは日本語（既存の慣習）。
- Web ツール（ルート直下）と Flutter アプリ（`easy_blur_app/`）は独立しているため、一方の変更でもう一方への影響を心配する必要はない。
