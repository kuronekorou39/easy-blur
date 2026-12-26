// 端末の大きさごとに実際の画面を開き、はみ出しや例外が無いことを確かめる

import 'package:easy_blur_app/main.dart';
import 'package:easy_blur_app/widgets/layer_side_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_preview/samples.dart';
import 'support.dart';

const screens = [
  'portrait',
  'landscape',
  'image',
  'image_tall',
  'many',
  'long',
  'tall',
  'wide',
];

/// [devices] の大きさごとに、全画面を順に開くテストを登録する
void testDevices(Map<String, Size> devices) {
  setUpPreview();

  /// 出た例外を、画面の名前と原因の部品の位置をつけて集める。
  /// 最初の1件で止めず、まとめて知るため
  final problems = <String>{};
  String where = '';
  void collect(FlutterErrorDetails details) {
    final source = RegExp(
      r'\w+\.dart:\d+',
    ).firstMatch(details.toString().split('error-causing widget was').last);
    problems.add(
      '$where: ${details.exceptionAsString().split('\n').first}'
      ' (${source?.group(0)})',
    );
  }

  for (final MapEntry(key: name, value: size) in devices.entries) {
    for (final (turn, s) in [('縦', size), ('横', size.flipped)]) {
      testWidgets('$name $turn', (tester) async {
        await tester.runAsync(createSamples);
        await resize(tester, s);
        problems.clear();
        where = 'ホーム';
        final original = FlutterError.onError;
        FlutterError.onError = collect;
        await tester.pumpWidget(const EasyBlurApp());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await settle(tester);
        await close(tester);

        for (final id in screens) {
          where = id;
          await open(tester, id);
          where = '$id の詳細';
          // パネルを開き、レイヤーを選んで詳細まで出す
          final tab = find.byType(LayerSidePanelTab);
          if (tab.evaluate().isNotEmpty) await tester.tap(tab);
          final layers = find.byTooltip('レイヤー');
          if (layers.evaluate().isNotEmpty &&
              find.byType(LayerSidePanel).evaluate().isEmpty) {
            await tester.tap(layers);
          }
          final sheet = find.text('開く');
          if (sheet.evaluate().isNotEmpty) await tester.tap(sheet);
          await settle(tester);
          final layer = find.textContaining(RegExp(r'^(顔|レイヤー) \d+$'));
          expect(layer, findsWidgets, reason: '$id の一覧');
          await tester.tap(layer.first, warnIfMissed: false);
          await settle(tester);
          final detail = find.text('詳細（形・時間・動き）');
          if (detail.evaluate().isNotEmpty) {
            await tester.tap(detail.first, warnIfMissed: false);
            await settle(tester);
          }
          await close(tester);
        }
        FlutterError.onError = original;
        expect(problems, isEmpty);
      });
    }
  }
}
