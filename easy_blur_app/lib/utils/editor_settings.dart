import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 編集画面の表示の好み。プロジェクトごとではなく、アプリ全体で1つ覚える
class EditorSettings {
  static const _panelOnRightKey = 'panelOnRight';

  /// 重ねて出すレイヤーパネルを右側に置くか
  static final ValueNotifier<bool> panelOnRight = ValueNotifier(false);

  static Future<File> _file() async => File(
      p.join((await getApplicationDocumentsDirectory()).path, 'settings.json'));

  /// 起動時に読み込む。無い・壊れているときは初期値のまま使う
  static Future<void> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return;
      panelOnRight.value = json[_panelOnRightKey] == true;
    } catch (e) {
      debugPrint('設定を読み込めませんでした: $e');
    }
  }

  static Future<void> setPanelOnRight(bool value) async {
    panelOnRight.value = value;
    try {
      final file = await _file();
      await file.writeAsString(jsonEncode({_panelOnRightKey: value}));
    } catch (e) {
      // 覚えられなくても、今の表示には影響しない
      debugPrint('設定を保存できませんでした: $e');
    }
  }
}
