// 画面全体のテストの共通部分
import 'dart:io';

import 'package:easy_blur_app/screens/image_editor_screen.dart';
import 'package:easy_blur_app/screens/video_editor_screen.dart';
import 'package:easy_blur_app/utils/project_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:ui_preview/fakes.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// 各テストの main の最初に呼ぶ
void setUpPreview() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 実際の文字幅で測るため、アプリが使う書体名に日本語の書体を割り当てる
    final fonts = [
      for (final w in [400, 700, 900])
        File('fonts/jp-$w.ttf').readAsBytesSync(),
    ];
    for (final family in ['Roboto', 'CupertinoSystemText']) {
      final loader = FontLoader(family);
      for (final f in fonts) {
        loader.addFont(Future.value(ByteData.sublistView(f)));
      }
      await loader.load();
    }
    PackageInfo.setMockInitialValues(
      appName: 'Easy Blur',
      packageName: 'preview',
      version: '1.0.0',
      buildNumber: '0',
      buildSignature: '',
    );
    PathProviderPlatform.instance = FakePathProvider();
    VideoPlayerPlatform.instance = FakeVideoPlayer();
    IOOverrides.global = MemoryFiles();
  });
}

Future<void> resize(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  // スマートフォンを横にすると、カメラの切り欠きが左右のどちらかに来る
  final padding = size.height < 500
      ? const FakeViewPadding(left: 47, right: 47, bottom: 21)
      : const FakeViewPadding(top: 24, bottom: 20);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(tester.view.reset);
}

// 再生時計などが動き続けるため pumpAndSettle は使えない
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> open(WidgetTester tester, String id) async {
  final project = await ProjectStorage.load(id);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: project!.isVideo
          ? VideoEditorScreen(project: project)
          : ImageEditorScreen(project: project),
    ),
  );
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await settle(tester);
}

Future<void> close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}
