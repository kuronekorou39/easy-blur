import 'dart:convert';
import 'dart:io';
import 'dart:js_interop';

import 'package:easy_blur_app/main.dart';
import 'package:easy_blur_app/screens/image_editor_screen.dart';
import 'package:easy_blur_app/screens/video_editor_screen.dart';
import 'package:easy_blur_app/utils/editor_settings.dart';
import 'package:easy_blur_app/utils/project_storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:web/web.dart' as web;

import 'fakes.dart';
import 'samples.dart';

/// 端末の画面端の余白（時計やホームバーの領域）。外側のページから届く
final _insets = ValueNotifier(EdgeInsets.zero);

Future<void> main() async {
  setUrlStrategy(null);
  PreviewBinding();
  IOOverrides.global = MemoryFiles();
  await Directory(cachePath).create(recursive: true);
  PathProviderPlatform.instance = FakePathProvider();
  VideoPlayerPlatform.instance = FakeVideoPlayer();
  FilePicker.platform = FakeFilePicker();
  ImagePickerPlatform.instance =
      FakeImagePicker(await renderScene(const Size(1600, 1200)));
  // 端末から取る代わりに、アプリの pubspec の版を表示させる
  // ignore: invalid_use_of_visible_for_testing_member
  PackageInfo.setMockInitialValues(
    appName: 'Easy Blur',
    packageName: 'preview',
    version: const String.fromEnvironment('APP_VERSION'),
    buildNumber: '0',
    buildSignature: '',
  );
  await createSamples();
  await EditorSettings.load();

  web.window.addEventListener(
    'message',
    ((web.MessageEvent event) {
      final data = event.data;
      if (!data.isA<JSString>()) return;
      _onCommand(jsonDecode((data as JSString).toDart) as Map<String, dynamic>);
    }).toJS,
  );
  runApp(const _Preview());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    web.window.parent?.postMessage('ready'.toJS, '*'.toJS);
  });
}

void _onCommand(Map<String, dynamic> command) {
  switch (command['type']) {
    case 'insets':
      _insets.value = EdgeInsets.only(
        left: (command['left'] as num).toDouble(),
        top: (command['top'] as num).toDouble(),
        right: (command['right'] as num).toDouble(),
        bottom: (command['bottom'] as num).toDouble(),
      );
    case 'open':
      _open(command['id'] as String);
  }
}

/// ホームの上に [id] の編集画面を開く。空なら ホームに戻る
Future<void> _open(String id) async {
  final navigator = _findNavigator();
  if (navigator == null) return;
  navigator.popUntil((route) => route.isFirst);
  if (id.isEmpty) return;
  final project = await ProjectStorage.load(id);
  if (project == null) return;
  navigator.push(PageRouteBuilder<void>(
    pageBuilder: (_, _, _) => project.isVideo
        ? VideoEditorScreen(project: project)
        : ImageEditorScreen(project: project),
  ));
}

NavigatorState? _findNavigator() {
  NavigatorState? found;
  void visit(Element element) {
    if (found != null) return;
    if (element is StatefulElement && element.state is NavigatorState) {
      found = element.state as NavigatorState;
      return;
    }
    element.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return found;
}

class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _insets,
        child: const EasyBlurApp(),
        builder: (context, insets, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(padding: insets, viewPadding: insets),
          child: child!,
        ),
      );
}
