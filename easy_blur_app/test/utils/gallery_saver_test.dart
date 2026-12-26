import 'package:easy_blur_app/utils/gallery_saver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 写真アプリの代わり。許可の状態と、アルバムへの保存の失敗を再現する
class _FakeGallery {
  final bool album;
  final bool addOnly;
  final String? albumError;
  final saved = <String?>[];

  _FakeGallery({
    this.album = false,
    this.addOnly = false,
    this.albumError,
  });

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map;
    switch (call.method) {
      case 'hasAccess':
      case 'requestAccess':
        return args['toAlbum'] as bool ? album : addOnly;
      case 'putVideo':
        final name = args['album'] as String?;
        if (name != null && albumError != null) {
          throw PlatformException(code: albumError!);
        }
        saved.add(name);
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _FakeGallery use(_FakeGallery gallery) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('gal'), gallery.handle);
    return gallery;
  }

  test('写真全体の許可があれば、アルバムに入れる', () async {
    final gallery = use(_FakeGallery(album: true));
    await GallerySaver.ensureAccess();
    expect(await GallerySaver.saveVideo('a.mp4'), '写真アプリの「Easy Blur」アルバム');
    expect(gallery.saved, ['Easy Blur']);
  });

  test('追加だけの許可なら、アルバムに入れずに保存する', () async {
    final gallery = use(_FakeGallery(addOnly: true));
    await GallerySaver.ensureAccess();
    expect(await GallerySaver.saveVideo('a.mp4'), '写真アプリ');
    expect(gallery.saved, [null]);
  });

  test('アルバムを作れなければ、アルバムに入れずに保存する', () async {
    final gallery = use(_FakeGallery(album: true, albumError: 'ACCESS_DENIED'));
    expect(await GallerySaver.saveVideo('a.mp4'), '写真アプリ');
    expect(gallery.saved, [null]);
  });

  test('どちらの許可も無ければ、始める前に理由を伝える', () async {
    use(_FakeGallery());
    await expectLater(
      GallerySaver.ensureAccess(),
      throwsA(isA<GallerySaveException>().having(
        (e) => '$e',
        '理由',
        contains('許可されていません'),
      )),
    );
  });

  test('空き容量が足りないときは、やり直さずに理由を伝える', () async {
    final gallery =
        use(_FakeGallery(album: true, albumError: 'NOT_ENOUGH_SPACE'));
    await expectLater(
      GallerySaver.saveVideo('a.mp4'),
      throwsA(isA<GallerySaveException>().having(
        (e) => '$e',
        '理由',
        contains('空き容量'),
      )),
    );
    expect(gallery.saved, isEmpty);
  });
}
