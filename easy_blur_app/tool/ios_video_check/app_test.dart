// iOS シミュレーターで本物のアプリを動かし、保存ボタンから写真アプリへの保存までと、
// 顔の検出、途中で別のアプリに切り替えたときの動きを確かめる。
// CI（.github/workflows/ios-video-check.yml）が integration_test/ に写してアプリに組み込み、
// run_app.sh が写真への許可を変えながら起動する
import 'dart:convert';
import 'dart:io';

import 'package:easy_blur_app/models/models.dart';
import 'package:easy_blur_app/screens/video_editor_screen.dart';
import 'package:easy_blur_app/utils/face_scanner.dart';
import 'package:easy_blur_app/utils/face_track_builder.dart';
import 'package:easy_blur_app/utils/theme.dart';
import 'package:easy_blur_app/utils/video_exporter.dart';
import 'package:easy_blur_app/widgets/layer_side_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/common.dart';
import 'package:integration_test/integration_test.dart';

/// 見本の動画があるフォルダ（シミュレーターからは Mac のファイルが見える）
const samples = String.fromEnvironment('SAMPLES');

/// faces/samples.py が作る long.mp4 の長さ
const longFaceVideo = Duration(seconds: 60);

EditorProject project(String file, Size size) => EditorProject(
      mediaPath: '$samples/$file',
      mediaType: MediaType.video,
      layers: [
        for (final (i, type) in MosaicType.values.indexed)
          MosaicLayer(
            id: 'layer$i',
            name: 'モザイク$i',
            type: type,
            shape: MosaicShape.values[i % MosaicShape.values.length],
            pathKeyframes: [
              PathPoint(
                time: Duration.zero,
                position: Offset(size.width * (0.15 + i * 0.17), size.height / 2),
              ),
            ],
            styleKeyframes: [
              StylePoint(
                time: Duration.zero,
                size: Size(size.width * 0.15, size.height * 0.4),
              ),
            ],
          ),
      ],
    );

/// 印のファイルを置く。見つけた run_app.sh が、設定アプリを前面に出してから戻す
void requestSwitch() => File('$samples/switch_now').writeAsStringSync('');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // テストの途中で iOS がアクセシビリティを有効にすると、後始末の漏れと数えられて失敗する
  binding.platformDispatcher.onSemanticsEnabledChanged = null;
  final access = File('$samples/access').readAsStringSync().trim();
  var shown = <String?>[];
  // 結果は run_app.sh がファイルで受け取る
  tearDownAll(() {
    File('$samples/result_$access.json').writeAsStringSync(jsonEncode({
      'tests': {
        for (final MapEntry(:key, :value) in binding.results.entries)
          key: value is Failure ? value.details : value,
      },
      'shown': shown,
    }));
  });

  testWidgets('保存ボタンから写真アプリに保存できる', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: VideoEditorScreen(project: project('base.mp4', const Size(640, 360))),
    ));
    await _pumpUntil(tester, () => find.byTooltip('保存').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byTooltip('保存'));
    await _pumpUntil(
      tester,
      () =>
          find.text('動画を保存しました').evaluate().isNotEmpty ||
          find.text('保存に失敗しました').evaluate().isNotEmpty,
    );
    shown = [
      for (final e in find.byType(Text).evaluate()) (e.widget as Text).data,
    ];
    expect(find.text('動画を保存しました'), findsOneWidget, reason: '$shown');
    // 「追加のみ」の許可では、アルバムを扱えない
    expect(
      find.text(access == 'add' ? '写真アプリ' : '写真アプリの「Easy Blur」アルバム'),
      findsOneWidget,
      reason: '$shown',
    );
  });

  // 写真への許可には関係しないので、1回だけ確かめる
  if (access != 'full') return;

  testWidgets('途中で別のアプリに切り替えると、理由を伝えて止まる', (tester) async {
    var requested = false;
    Object? error;
    var last = 0.0;
    await tester.runAsync(() async {
      try {
        await VideoExporter.export(
          project: project('long.mp4', const Size(1920, 1080)),
          videoSize: const Size(1920, 1080),
          rotationDegrees: 0,
          onProgress: (p) {
            last = p;
            if (!requested) requestSwitch();
            requested = true;
          },
        );
      } catch (e) {
        error = e;
      }
    });
    debugPrint('中断時の進み具合 $last、理由: $error');
    expect('$error', 'アプリを切り替えたため中断しました');
  });

  testWidgets('顔を検出して、人ごとのレイヤーを追加できる', (tester) async {
    final target = EditorProject(
      mediaPath: '$samples/faces/two.mp4',
      mediaType: MediaType.video,
      layers: [],
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: VideoEditorScreen(project: target),
    ));
    await _pumpUntil(
        tester, () => find.byType(DetectFacesButton).evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byType(DetectFacesButton));
    await _pumpUntil(
      tester,
      () =>
          find.textContaining('件追加しました').evaluate().isNotEmpty ||
          find.text('顔は見つかりませんでした').evaluate().isNotEmpty ||
          find.text('顔の検出に失敗しました').evaluate().isNotEmpty,
    );
    final texts = [
      for (final e in find.byType(Text).evaluate()) (e.widget as Text).data,
    ];
    expect(target.layers.map((l) => l.name), ['顔 1', '顔 2'],
        reason: '$texts');
    expect(target.layers.every((l) => l.hasMotion), isTrue);
  });

  testWidgets('顔の検出中に別のアプリに切り替えても、戻ると続きから調べる', (tester) async {
    var requested = false;
    var previous = DateTime.now();
    var longestPause = Duration.zero;
    late final List<FaceSample> found;
    await tester.runAsync(() async {
      found = await FaceScanner.scan(
        videoPath: '$samples/faces/long.mp4',
        videoSize: const Size(1920, 1080),
        onProgress: (p) {
          final now = DateTime.now();
          final pause = now.difference(previous);
          if (pause > longestPause) longestPause = pause;
          previous = now;
          if (!requested) requestSwitch();
          requested = true;
        },
      );
    });
    debugPrint('いちばん長い休み $longestPause、${found.length} コマ');
    // 設定アプリが前面に出ているのは 5 秒
    expect(longestPause, greaterThan(const Duration(seconds: 3)));
    final times = [for (final s in found) s.time.inMilliseconds];
    for (int i = 1; i < times.length; i++) {
      expect(times[i] - times[i - 1], inInclusiveRange(33, 100));
    }
    expect(times.last, greaterThan(longFaceVideo.inMilliseconds - 100));
    expect(found.where((s) => s.faces.length != 1), isEmpty);
  });
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  final limit = DateTime.now().add(const Duration(minutes: 2));
  while (!done()) {
    if (DateTime.now().isAfter(limit)) fail('時間内に終わりませんでした');
    await tester.pump(const Duration(milliseconds: 100));
  }
}
