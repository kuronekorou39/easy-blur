import 'dart:typed_data';

import 'package:gal/gal.dart';

/// 写真アプリに保存できなかった理由。[toString] は画面にそのまま出せる文にする
class GallerySaveException implements Exception {
  final GalExceptionType type;
  const GallerySaveException(this.type);

  @override
  String toString() => switch (type) {
        GalExceptionType.accessDenied =>
          '写真アプリへの保存が許可されていません。端末の設定で変更できます',
        GalExceptionType.notEnoughSpace => '端末の空き容量が足りません',
        GalExceptionType.notSupportedFormat => '写真アプリが対応していない形式です',
        GalExceptionType.unexpected => '写真アプリに保存できませんでした',
      };
}

/// 写真アプリへの保存。
///
/// iPhone では、アルバムに入れるには写真全体への許可が要る。許可が「追加のみ」や
/// 「選択した写真のみ」のときは、アルバムに入れずに保存する。
/// 保存できないときは [GallerySaveException] を投げる
class GallerySaver {
  static const _album = 'Easy Blur';

  /// 許可を確かめ、まだなら求める。
  /// 書き出しに時間がかかるものは、終わってから断られないように始める前に呼ぶ
  static Future<void> ensureAccess() async {
    for (final toAlbum in const [true, false]) {
      if (await Gal.requestAccess(toAlbum: toAlbum)) return;
    }
    throw const GallerySaveException(GalExceptionType.accessDenied);
  }

  /// 保存し、保存した場所の説明を返す
  static Future<String> saveVideo(String path) =>
      _save((album) => Gal.putVideo(path, album: album));

  /// 保存し、保存した場所の説明を返す
  static Future<String> saveImage(Uint8List bytes, {required String name}) =>
      _save((album) => Gal.putImageBytes(bytes, album: album, name: name));

  static Future<String> _save(Future<void> Function(String? album) put) async {
    if (await Gal.hasAccess(toAlbum: true)) {
      try {
        await put(_album);
        return '写真アプリの「$_album」アルバム';
      } on GalException catch (e) {
        // 「選択した写真のみ」では、許可があってもアルバムを作れない
        const retryable = {
          GalExceptionType.accessDenied,
          GalExceptionType.unexpected,
        };
        if (!retryable.contains(e.type)) throw GallerySaveException(e.type);
      }
    }
    try {
      await put(null);
      return '写真アプリ';
    } on GalException catch (e) {
      throw GallerySaveException(e.type);
    }
  }
}
