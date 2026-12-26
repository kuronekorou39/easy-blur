// レイヤーパネルの開閉・入れ替え・追加の動きを確かめる

import 'dart:async';

import 'package:easy_blur_app/utils/editor_settings.dart';
import 'package:easy_blur_app/utils/video_processor_channel.dart';
import 'package:easy_blur_app/widgets/add_layer_tile.dart';
import 'package:easy_blur_app/widgets/editor_bottom_sheet.dart';
import 'package:easy_blur_app/widgets/face_scan_card.dart';
import 'package:easy_blur_app/widgets/layer_side_panel.dart';
import 'package:easy_blur_app/widgets/mosaic_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_preview/samples.dart';
import 'package:video_player/video_player.dart';

import 'support.dart';

void main() {
  setUpPreview();

  testWidgets('開いたパネルは、回転しても詳細まで開いたまま', (tester) async {
    await tester.runAsync(createSamples);
    await resize(tester, const Size(834, 1194));
    await open(tester, 'portrait');
    await tester.tap(find.byType(LayerSidePanelTab));
    await settle(tester);
    await tester.tap(find.text('顔 1').first);
    await settle(tester);
    await tester.tap(find.text('詳細（形・時間・動き）'));
    await settle(tester);
    expect(find.text('詳細を閉じる'), findsOneWidget);

    tester.view.physicalSize = const Size(1194, 834);
    await settle(tester);
    expect(find.byType(LayerSidePanel), findsOneWidget);
    expect(find.text('詳細を閉じる'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('回転で下から重ねる形に変わっても、選んだレイヤーは変わらない', (tester) async {
    await tester.runAsync(createSamples);
    await resize(tester, const Size(834, 1194));
    await open(tester, 'landscape');
    expect(find.byType(EditorBottomSheet), findsOneWidget);
    await tester.tap(find.text('顔 1').first);
    await settle(tester);

    tester.view.physicalSize = const Size(1194, 834);
    await settle(tester);
    expect(find.byType(EditorBottomSheet), findsNothing);
    await tester.tap(find.byType(LayerSidePanelTab));
    await settle(tester);
    // 選択中のレイヤーだけが開いて見える
    expect(find.text('詳細（形・時間・動き）'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  // 端末の種類は Android（顔検出のボタンが出る）として動く
  for (final (name, size, id) in [
    ('iPad 縦に縦動画', const Size(834, 1194), 'portrait'),
    ('iPad 横に横動画', const Size(1194, 834), 'landscape'),
    ('iPad 横に縦動画', const Size(1194, 834), 'portrait'),
    ('iPad 縦に横動画', const Size(834, 1194), 'landscape'),
    ('スマートフォンに縦動画', const Size(390, 844), 'portrait'),
  ]) {
    testWidgets('$name: パネルの開閉・入れ替え・顔検出で映像が動かない', (tester) async {
      await tester.runAsync(createSamples);
      await resize(tester, size);
      await open(tester, id);
      final video = tester.getRect(find.byType(VideoPlayer));
      void expectSame(String when) =>
          expect(tester.getRect(find.byType(VideoPlayer)), video, reason: when);

      final tab = find.byType(LayerSidePanelTab);
      final panel = find.byType(LayerSidePanel);
      if (find.byType(LayerSidePanelArea).evaluate().isNotEmpty &&
          find.byType(EditorBottomSheet).evaluate().isEmpty) {
        // 開いて始まるのは、映像を隠さないときだけ
        if (panel.evaluate().isNotEmpty) {
          expect(tester.getRect(panel).overlaps(video), isFalse);
          await tester.tap(find.byTooltip('閉じる'));
          await settle(tester);
          expectSame('閉じた後');
        }
        await tester.tap(tab);
        await settle(tester);
        expectSame('開いた後');
        expect(tester.getRect(panel).left, 0);
        await tester.tap(find.byTooltip('右に移す'));
        await settle(tester);
        expectSame('右に移した後');
        expect(tester.getRect(panel).right, size.width);
        await tester.tap(find.byTooltip('左に移す'));
        await settle(tester);
        expect(tester.getRect(panel).left, 0);
      }

      final before = find.textContaining(RegExp(r'^(顔|レイヤー) \d+$'));
      await tester.tap(find.byType(AddLayerTile));
      await settle(tester);
      expect(before, findsWidgets);
      expectSame('追加した後');

      await close(tester);
    });
  }

  for (final (name, size, id) in [
    ('iPhone SE に横動画', const Size(375, 667), 'landscape'),
    ('iPhone 12 に横動画', const Size(390, 844), 'landscape'),
    ('Pixel 9a に横動画', const Size(412, 923), 'landscape'),
    ('iPhone 12 に横に細長い動画', const Size(390, 844), 'wide'),
  ]) {
    testWidgets('$name: シートの開閉で映像の大きさが変わらない', (tester) async {
      await tester.runAsync(createSamples);
      await resize(tester, size);
      await open(tester, id);
      final video = tester.getRect(find.byType(VideoPlayer));
      expect(video.width, closeTo(size.width - 24, 0.1));

      await tester.tap(find.text('開く'));
      await settle(tester);
      final opened = tester.getRect(find.byType(VideoPlayer));
      expect(opened.width, closeTo(video.width, 0.1));
      expect(opened.height, closeTo(video.height, 0.1));
      final sheet = tester.getRect(find.byType(EditorBottomSheet));
      expect(opened.bottom, lessThan(sheet.top));
      // 追加の操作がシートの中に見えている
      expect(
        tester.getRect(find.byType(AddLayerTile)).bottom,
        lessThanOrEqualTo(sheet.bottom),
      );

      await tester.tap(find.text('閉じる'));
      await settle(tester);
      expect(tester.getRect(find.byType(VideoPlayer)), video);
      await close(tester);
    });
  }

  for (final (name, size, id) in [
    ('スマートフォンに縦動画', const Size(390, 844), 'portrait'),
    ('iPhone SE に縦動画', const Size(375, 667), 'portrait'),
    ('iPhone SE に縦長の画像', const Size(375, 667), 'image_tall'),
    ('iPad 縦に縦動画', const Size(834, 1194), 'portrait'),
    ('iPad 横に横動画', const Size(1194, 834), 'landscape'),
  ]) {
    testWidgets('$name: 追加したモザイクがパネルに隠れない', (tester) async {
      await tester.runAsync(createSamples);
      await resize(tester, size);
      await open(tester, id);
      final tab = find.byType(LayerSidePanelTab);
      if (tab.evaluate().isNotEmpty) await tester.tap(tab);
      await settle(tester);

      for (final side in ['右に移す', '左に移す']) {
        await tester.tap(find.byTooltip(side));
        await settle(tester);
        await tester.tap(find.byType(AddLayerTile));
        await settle(tester);
        final added = tester
            .widgetList<MosaicOverlay>(find.byType(MosaicOverlay))
            .last
            .canvasRect
            .shift(
              tester.getTopLeft(find.byType(LayerSidePanelArea)) +
                  const Offset(12, 0),
            );
        final panel = tester.getRect(find.byType(LayerSidePanel));
        expect(added.overlaps(panel), isFalse, reason: '$side $added $panel');
      }
      await close(tester);
    });
  }

  for (final (id, size) in [
    ('landscape', const Size(375, 667)),
    ('wide', const Size(375, 667)),
    ('landscape', const Size(667, 375)),
    ('wide', const Size(667, 375)),
  ]) {
    testWidgets('パネルを開いたまま保存・顔検出しても、映像の大きさは変わらない'
        ' ($id ${size.width.toInt()})', (tester) async {
      await tester.runAsync(createSamples);
      await resize(tester, size);
      await open(tester, id);
      await tester.tap(
        size.width > size.height ? find.byTooltip('レイヤー') : find.text('開く'),
      );
      await settle(tester);
      final video = tester.getRect(find.byType(VideoPlayer));

      // 結果の受け取りの後始末は、テスト用の時計では進まない
      Future<void> finishNative() => tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      // 終わらせるまで、検出中・保存中のままにする
      var native = Completer<Object?>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        VideoProcessorChannel.channel,
        (call) => call.method == 'cancelFaceScan'
            ? Future.value()
            : native.future,
      );

      // 保存を始める前に、写真アプリへの許可を確かめる
      const gallery = MethodChannel('gal');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        gallery,
        (_) => Future.value(true),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(gallery, null),
      );

      await tester.tap(find.byType(DetectFacesButton));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FaceScanCard), findsOneWidget);
      expect(tester.getRect(find.byType(VideoPlayer)), video);
      expect(tester.takeException(), isNull);
      native.complete(<Object?>[]);
      await finishNative();
      await settle(tester);

      native = Completer();
      await tester.tap(find.byIcon(Icons.download_rounded));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('動画を書き出し中'), findsOneWidget);
      expect(tester.getRect(find.byType(VideoPlayer)), video);
      expect(tester.takeException(), isNull);
      native.completeError(PlatformException(code: 'TEST'));
      await finishNative();
      await settle(tester);
      await close(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        VideoProcessorChannel.channel,
        null,
      );
    });
  }

  for (final (name, size, id) in [
    ('iPhone SE に横動画', const Size(667, 375), 'landscape'),
    ('iPhone 12 に横動画', const Size(844, 390), 'landscape'),
    ('iPhone 12 に縦動画', const Size(844, 390), 'portrait'),
    ('iPhone 12 に横に細長い動画', const Size(844, 390), 'wide'),
    ('iPhone 12 に横の写真', const Size(844, 390), 'image'),
  ]) {
    testWidgets('横向きの$name: パネルで映像を縮めず、追加したものも隠れない', (tester) async {
      await tester.runAsync(createSamples);
      await resize(tester, size);
      await open(tester, id);
      final canvas = find.byType(
        id == 'image' ? CustomPaint : VideoPlayer,
      );
      Size media() => id == 'image' ? Size.zero : tester.getSize(canvas);
      final before = media();
      void expectSame() {
        expect(media().width, closeTo(before.width, 0.1));
        expect(media().height, closeTo(before.height, 0.1));
      }

      final panel = find.byType(LayerSidePanel);
      // 開いて始まるのは、映像を隠さないときだけ
      if (panel.evaluate().isEmpty) {
        await tester.tap(find.byTooltip('レイヤー'));
        await settle(tester);
      }
      expectSame();

      for (final side in ['右に移す', '左に移す']) {
        await tester.tap(find.byTooltip(side));
        await settle(tester);
        expectSame();
        await tester.tap(find.byType(AddLayerTile));
        await settle(tester);
        final overlay = find.byType(MosaicOverlay).last;
        final added = tester.widget<MosaicOverlay>(overlay).canvasRect.shift(
          tester.getTopLeft(
            find.ancestor(of: overlay, matching: find.byType(Stack)).first,
          ),
        );
        expect(added.overlaps(tester.getRect(panel)), isFalse,
            reason: '$side $added ${tester.getRect(panel)}');
      }
      await tester.tap(find.byTooltip('レイヤー'));
      await settle(tester);
      expect(panel, findsNothing);
      expectSame();
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }

  testWidgets('出力プレビュー中の戻る操作は、プレビューだけを閉じる', (tester) async {
    await tester.runAsync(createSamples);
    await resize(tester, const Size(844, 390));
    await open(tester, 'landscape');
    await tester.tap(find.byTooltip('出力プレビュー'));
    await settle(tester);
    expect(find.text('出力プレビュー'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('出力プレビュー'), findsNothing);
    expect(find.byTooltip('レイヤー'), findsOneWidget);
    await close(tester);
  });

  testWidgets('パネルの左右は、開き直しても覚えている', (tester) async {
    await tester.runAsync(createSamples);
    await resize(tester, const Size(1194, 834));
    await open(tester, 'portrait');
    await tester.tap(find.byTooltip('右に移す'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await close(tester);

    // 起動し直した状態にして、保存した内容から読み込む
    EditorSettings.panelOnRight.value = false;
    await tester.runAsync(EditorSettings.load);
    await open(tester, 'portrait');
    expect(tester.getRect(find.byType(LayerSidePanel)).right, 1194);
    await tester.runAsync(() => EditorSettings.setPanelOnRight(false));
    await close(tester);
  });

  testWidgets('一覧が長くても、追加ボタンが見えていて、追加したものまで送る', (tester) async {
    await tester.runAsync(createSamples);
    await resize(tester, const Size(1194, 834));
    await open(tester, 'many');
    final add = find.byType(AddLayerTile);
    final panel = tester.getRect(find.byType(LayerSidePanel));
    expect(tester.getRect(add).bottom, lessThanOrEqualTo(panel.bottom));
    // 見えている分だけを組み立てている（長い動画で数が増えても重くならない）
    expect(
      find.textContaining(RegExp(r'^顔 \d+$')).evaluate().length,
      lessThan(30),
    );

    await tester.tap(add);
    await settle(tester);
    // 追加したものが選ばれて開いた状態で、追加ボタンのすぐ上に見える
    final detail = find.text('詳細（形・時間・動き）');
    expect(detail, findsOneWidget);
    expect(tester.getRect(detail).bottom, lessThan(tester.getRect(add).top));
    expect(
      tester.getRect(detail).bottom,
      greaterThan(tester.getRect(add).top - 60),
    );
    await close(tester);
  });
}
