import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../models/models.dart';

/// プロジェクトの永続化を担うストレージ。
///
/// - 保存先: `ApplicationDocumentsDirectory/projects/<id>.json`
/// - メディア: `ApplicationDocumentsDirectory/media/<id>/<元のファイル名>`
///   （v0.13.1 より前の版では `media/<id><拡張子>` に置いたことがある）
///   （ピッカーが返すキャッシュ上のコピーは OS に消されうるため、
///   取り込み時にここへ移して自前で保持する）
/// - 自動保存: `requestSave` を呼ぶとデバウンスで500ms後に書き込み
/// - 一覧: `list` で全プロジェクトを返す
/// - 削除: `delete(id)`
/// - 読み込み: `load(id)`
class ProjectStorage {
  static const _debounceMs = 500;
  static Directory? _cachedDir;
  static Directory? _cachedMediaDir;
  static final Map<String, Timer> _pendingSaves = {};

  /// プロジェクトごとの書き込みの直列化用。実行中の書き込みを保持し、
  /// 次の書き込みや [flush] がその完了を待てるようにする
  static final Map<String, Future<void>> _writes = {};

  static Future<Directory> _dir() async {
    if (_cachedDir != null) return _cachedDir!;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'projects'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedDir = dir;
    return dir;
  }

  static Future<Directory> _mediaDir() async {
    if (_cachedMediaDir != null) return _cachedMediaDir!;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'media'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedMediaDir = dir;
    return dir;
  }

  /// ピッカーが返したメディアをアプリの保存領域へ取り込み、新しいパスを返す。
  /// 元のファイル名を一覧の表示や保存時の名前に使うので、プロジェクトごとの
  /// フォルダに元の名前のまま置く。
  /// 同じストレージ内なので通常は rename（即時）で済み、できないときだけ
  /// コピーする
  static Future<String> importMedia(String sourcePath, String projectId) async {
    final dir = Directory(p.join((await _mediaDir()).path, projectId));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, p.basename(sourcePath));
    if (p.equals(sourcePath, dest)) return dest;
    final source = File(sourcePath);
    try {
      await source.rename(dest);
    } on FileSystemException {
      await source.copy(dest);
      try {
        await source.delete();
      } catch (_) {
        // キャッシュ側が消せなくても取り込みは成功している
      }
    }
    return dest;
  }

  /// 旧バージョンで作られた、キャッシュ上のメディアを指すプロジェクトを
  /// 保存領域へ移す。アプリのキャッシュ外のファイルには触れない
  static Future<void> _adoptCachedMedia(EditorProject project) async {
    final mediaDir = await _mediaDir();
    if (p.isWithin(mediaDir.path, project.mediaPath)) return;
    // iOS ではアプリの更新などで保存領域の絶対パスが変わる。保存領域の
    // 同じ場所にファイルが残っていれば、そちらを指し直す
    if (!await File(project.mediaPath).exists()) {
      final name = p.basename(project.mediaPath);
      final candidates = [
        p.join(mediaDir.path, project.id, name),
        // 旧バージョンの置き場所。ファイル名がプロジェクトの ID になっている
        if (p.basenameWithoutExtension(name) == project.id)
          p.join(mediaDir.path, name),
      ];
      for (final path in candidates) {
        if (!await File(path).exists()) continue;
        project.mediaPath = path;
        await _write(project);
        return;
      }
    }
    final cacheDir = await getTemporaryDirectory();
    if (!p.isWithin(cacheDir.path, project.mediaPath)) return;
    if (!await File(project.mediaPath).exists()) return;
    project.mediaPath = await importMedia(project.mediaPath, project.id);
    await _write(project);
  }

  /// 即時保存。同じプロジェクトへの書き込みは直列に実行する
  static Future<void> saveNow(EditorProject project) {
    project.updatedAt = DateTime.now();
    final previous = _writes[project.id] ?? Future<void>.value();
    late final Future<void> current;
    current = previous
        .catchError((_) {})
        .then((_) => _write(project))
        .whenComplete(() {
          if (identical(_writes[project.id], current)) {
            _writes.remove(project.id);
          }
        });
    _writes[project.id] = current;
    return current;
  }

  /// 一時ファイルに書いてから rename で置き換える。書き込み途中で
  /// アプリが終了しても、元のファイルが壊れた状態で残らない
  static Future<void> _write(EditorProject project) async {
    final dir = await _dir();
    final path = p.join(dir.path, '${project.id}.json');
    final tmp = File('$path.tmp');
    await tmp.writeAsString(jsonEncode(project.toJson()), flush: true);
    await tmp.rename(path);
  }

  /// デバウンス付き保存。連続呼び出しは500msで束ねられ、最後の1回だけ保存。
  static void requestSave(EditorProject project) {
    _pendingSaves[project.id]?.cancel();
    _pendingSaves[project.id] = Timer(
      const Duration(milliseconds: _debounceMs),
      () async {
        _pendingSaves.remove(project.id);
        try {
          await saveNow(project);
        } catch (_) {
          // 失敗は無視。次回保存で上書き。
        }
      },
    );
  }

  /// 保留中の保存をすぐに実行（画面を閉じる前などに呼ぶ）
  static Future<void> flush(EditorProject project) async {
    final timer = _pendingSaves.remove(project.id);
    if (timer != null) {
      timer.cancel();
      await saveNow(project);
      return;
    }
    // タイマー発火済みで書き込み中のものがあれば、その完了を待つ
    await _writes[project.id];
  }

  /// IDから読み込み。存在しない場合は null。
  static Future<EditorProject?> load(String id) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, '$id.json'));
    if (!await file.exists()) return null;
    try {
      final text = await file.readAsString();
      final json = jsonDecode(text) as Map<String, dynamic>;
      return EditorProject.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// 全プロジェクトを更新日降順でリスト
  static Future<List<EditorProject>> list() async {
    final dir = await _dir();
    if (!await dir.exists()) return [];
    final files = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.json'))
        .toList();
    final projects = <EditorProject>[];
    for (final f in files) {
      try {
        final text = await File(f.path).readAsString();
        final json = jsonDecode(text) as Map<String, dynamic>;
        final project = EditorProject.fromJson(json);
        try {
          await _adoptCachedMedia(project);
        } catch (_) {
          // 移せなくても元のパスのまま一覧には出す
        }
        projects.add(project);
      } catch (_) {
        // 壊れたファイルはスキップ（ファイル自体は消さずに残す）
      }
    }
    projects.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return projects;
  }

  /// プロジェクトと、アプリが保持しているそのメディアを削除する
  static Future<void> delete(EditorProject project) async {
    final id = project.id;
    _pendingSaves[id]?.cancel();
    _pendingSaves.remove(id);
    try {
      await _writes[id];
    } catch (_) {
      // 直前の書き込み失敗は削除には影響しない
    }
    final dir = await _dir();
    final file = File(p.join(dir.path, '$id.json'));
    if (await file.exists()) await file.delete();
    final mediaDir = await _mediaDir();
    if (p.isWithin(mediaDir.path, project.mediaPath)) {
      final media = File(project.mediaPath);
      if (await media.exists()) await media.delete();
    }
    final ownDir = Directory(p.join(mediaDir.path, id));
    if (await ownDir.exists()) await ownDir.delete(recursive: true);
  }
}
