import 'package:easy_blur_app/utils/landscape_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const landscape = Size(1920, 1080);
  const portrait = Size(1080, 1920);
  const phone = Size(844, 390);

  LandscapeLayout layout(Size media, {bool onRight = false}) => LandscapeLayout(
        screen: phone,
        padding: const EdgeInsets.fromLTRB(47, 0, 47, 21),
        media: media,
        barHeight: 52,
        onRight: onRight,
      );

  test('使うのは、スマートフォンを横にした大きさのときだけ', () {
    expect(LandscapeLayout.applies(phone), isTrue);
    expect(LandscapeLayout.applies(const Size(568, 320)), isTrue);
    expect(LandscapeLayout.applies(const Size(390, 844)), isFalse);
    // 上下に画面分割したスマートフォン
    expect(LandscapeLayout.applies(const Size(412, 400)), isFalse);
    expect(LandscapeLayout.applies(const Size(1133, 744)), isFalse);
  });

  test('パネルを開いても、映像を最大に映せる広さが残る', () {
    for (final onRight in [false, true]) {
      for (final media in [landscape, portrait, const Size(4000, 400)]) {
        final l = layout(media, onRight: onRight);
        Size fit(Rect r) =>
            applyBoxFit(BoxFit.contain, media, r.size).destination;
        final closed = fit(l.canvasRect(panelOpen: false));
        final open = fit(l.canvasRect(panelOpen: true));
        expect(open.width, closeTo(closed.width, 0.01));
        expect(open.height, closeTo(closed.height, 0.01));
      }
    }
  });

  test('横が空く縦長の映像では、パネルが映像にかからない', () {
    expect(layout(portrait).panelFitsBeside, isTrue);
    expect(layout(landscape).panelFitsBeside, isFalse);
    expect(
      layout(portrait).uncoveredCenter(panelOpen: true),
      portrait.center(Offset.zero),
    );
  });

  test('新しいレイヤーの位置は、パネルと反対側へ左右対称に寄る', () {
    final left = layout(landscape).uncoveredCenter(panelOpen: true);
    final right =
        layout(landscape, onRight: true).uncoveredCenter(panelOpen: true);
    expect(left.dx, greaterThan(landscape.width / 2));
    expect(left.dx + right.dx, closeTo(landscape.width, 0.01));
    expect(
      layout(landscape).uncoveredCenter(panelOpen: false),
      landscape.center(Offset.zero),
    );
  });
}
