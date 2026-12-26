import 'package:easy_blur_app/utils/editor_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const landscape = Size(1920, 1080);
  const portrait = Size(1080, 1920);
  // 上部のボタン・再生バー・画面端の余白のおおよその高さ
  const reserved = 216.0;

  PanelPlacement place(Size screen, Size media) =>
      EditorLayout.placementFor(
        screen: screen,
        media: media,
        reservedHeight: reserved,
      );

  group('スマートフォン', () {
    const phone = Size(390, 844);

    test('横長は下のシート、下が空かなければ映像に重ねる', () {
      expect(place(phone, landscape), PanelPlacement.sheet);
      expect(place(const Size(375, 667), landscape), PanelPlacement.sheet);
      expect(place(phone, portrait), PanelPlacement.overlay);
      expect(place(phone, const Size(1080, 1350)), PanelPlacement.overlay);
    });

    test('シートを開いても、映像は余白を除いた幅いっぱいのまま', () {
      for (final screen in const [Size(375, 667), phone, Size(412, 923)]) {
        for (final media in const [landscape, Size(4000, 400)]) {
          final panel = EditorLayout.bottomPanelHeight(
            screen: screen,
            media: media,
            reservedHeight: reserved,
          );
          final canvas = EditorLayout.canvasPadding.deflateSize(
            Size(screen.width, screen.height - reserved - panel),
          );
          expect(canvas.height, greaterThanOrEqualTo(
              canvas.width * media.height / media.width - 0.01));
        }
      }
    });

    test('横向きの低い画面では、映像に重ねる', () {
      expect(place(const Size(844, 390), landscape), PanelPlacement.overlay);
    });
  });

  group('タブレット', () {
    const portraitScreens = [Size(744, 1133), Size(1024, 1366)];
    const landscapeScreens = [Size(1133, 744), Size(1366, 1024)];

    test('縦向きで横長の動画なら、下の空きに置く', () {
      for (final screen in portraitScreens) {
        expect(place(screen, landscape), PanelPlacement.bottom);
      }
    });

    test('下に置き切れる空きが無ければ、動画に重ねる', () {
      for (final screen in portraitScreens) {
        expect(place(screen, portrait), PanelPlacement.overlay);
      }
      for (final screen in landscapeScreens) {
        expect(place(screen, landscape), PanelPlacement.overlay);
        expect(place(screen, portrait), PanelPlacement.overlay);
      }
    });

    test('下に置くときも、動画は画面の幅いっぱいのまま', () {
      for (final screen in portraitScreens) {
        for (final media in const [landscape, Size(1600, 1200), Size(4000, 400)]) {
          final panel = EditorLayout.bottomPanelHeight(
            screen: screen,
            media: media,
            reservedHeight: reserved,
          );
          final canvas = EditorLayout.canvasPadding.deflateSize(
            Size(screen.width, screen.height - reserved - panel),
          );
          expect(canvas.height, greaterThanOrEqualTo(
              canvas.width * media.height / media.width - 0.01));
        }
      }
    });

    test('横の空きに収まるときだけ、映像を隠さないと判断する', () {
      bool fits(Size screen, Size media) => EditorLayout.sidePanelFitsBeside(
            screen: screen,
            media: media,
            reservedHeight: reserved,
          );
      expect(fits(const Size(1194, 834), portrait), isTrue);
      expect(fits(const Size(1194, 834), landscape), isFalse);
      expect(fits(const Size(834, 1194), portrait), isFalse);
      expect(fits(const Size(390, 844), portrait), isFalse);
    });

    test('画面分割で狭いときはスマートフォンと同じ', () {
      expect(place(const Size(507, 1366), landscape), PanelPlacement.sheet);
    });
  });

  group('隠れていない部分の中央', () {
    Offset center(Size screen, Size media, {bool right = false}) =>
        EditorLayout.uncoveredCenter(
          screen: screen,
          media: media,
          reservedHeight: reserved,
          panelOnRight: right,
        );

    test('パネルと反対側へ、左右対称に寄る', () {
      const phone = Size(390, 844);
      final left = center(phone, portrait);
      final right = center(phone, portrait, right: true);
      expect(left.dx, greaterThan(portrait.width / 2));
      expect(left.dx + right.dx, closeTo(portrait.width, 0.01));
      expect(left.dy, portrait.height / 2);
    });

    test('パネルが映像にかからないときは、映像の中央', () {
      expect(
        center(const Size(1194, 834), portrait),
        portrait.center(Offset.zero),
      );
    });
  });

  test('重ねるパネルの幅は、画面の大きさに応じて決まった範囲に収まる', () {
    expect(EditorLayout.sidePanelWidth(const Size(320, 1024)), 204);
    expect(EditorLayout.sidePanelWidth(const Size(390, 844)), closeTo(214.5, 0.01));
    expect(EditorLayout.sidePanelWidth(const Size(744, 1133)), 368);
    expect(EditorLayout.sidePanelWidth(const Size(1366, 1024)), 400);
  });
}
