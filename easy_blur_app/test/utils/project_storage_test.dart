import 'dart:convert';
import 'dart:io';

import 'package:easy_blur_app/models/models.dart';
import 'package:easy_blur_app/utils/project_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late String documents;

  // ProjectStorage は保存先を静的に保持するので、テスト全体で1つを使い回す
  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('project_storage_test');
    documents = p.join(root.path, 'documents');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method == 'getTemporaryDirectory'
          ? p.join(root.path, 'cache')
          : documents,
    );
  });

  tearDownAll(() => root.delete(recursive: true));

  Future<EditorProject> listed(String id, String mediaPath) async {
    final json = File(p.join(documents, 'projects', '$id.json'));
    await json.create(recursive: true);
    await json.writeAsString(jsonEncode(EditorProject(
      id: id,
      mediaPath: mediaPath,
      mediaType: MediaType.video,
    ).toJson()));
    return (await ProjectStorage.list()).firstWhere((e) => e.id == id);
  }

  Future<String> putMedia(List<String> parts) async {
    final file = File(p.joinAll([documents, 'media', ...parts]));
    await file.create(recursive: true);
    return file.path;
  }

  // アプリの更新で保存領域の絶対パスが変わった状態を表す
  String oldPath(List<String> parts) =>
      p.joinAll([root.path, 'old_container', 'media', ...parts]);

  test('保存領域のパスが変わっても、プロジェクトのフォルダから見つける', () async {
    final actual = await putMedia(['proj_1', 'movie.mov']);
    final project = await listed('proj_1', oldPath(['proj_1', 'movie.mov']));
    expect(project.mediaPath, actual);
  });

  test('旧バージョンの置き場所（media 直下）からも見つけ、保存し直す', () async {
    final actual = await putMedia(['proj_2.mov']);
    final project = await listed('proj_2', oldPath(['proj_2.mov']));
    expect(project.mediaPath, actual);
    expect((await ProjectStorage.load('proj_2'))?.mediaPath, actual);
  });

  test('どこにも無ければ元のパスのまま一覧に出す', () async {
    final missing = oldPath(['proj_3.mov']);
    final project = await listed('proj_3', missing);
    expect(project.mediaPath, missing);
  });
}
