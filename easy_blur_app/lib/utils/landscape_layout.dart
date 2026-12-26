import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'editor_layout.dart';

/// スマートフォンを横にしたときの、編集画面の配置。
///
/// 高さが足りないので、ボタンは端の列に、再生の操作は下の1段にまとめ、
/// 残りを映像に使う。レイヤーパネルは列の隣から映像に重ねて開く
class LandscapeLayout {
  /// ボタンを並べる端の列の幅
  static const double railWidth = 56;

  /// この配置にする最小の幅。画面分割などで幅も高さも小さいときは、
  /// 列とパネルを横に並べる余地が無いので使わない
  static const double _minWidth = 560;

  final Size screen;
  final EdgeInsets padding;
  final Size media;

  /// 1段の再生バーの高さ。画像の編集では 0
  final double barHeight;

  /// 列とパネルを右に置くか
  final bool onRight;

  const LandscapeLayout({
    required this.screen,
    required this.padding,
    required this.media,
    required this.onRight,
    this.barHeight = 0,
  });

  static bool applies(Size screen) =>
      screen.width >= _minWidth && screen.height < EditorLayout.tabletMinHeight;

  double get panelWidth => EditorLayout.sidePanelWidth(screen);

  /// 列を除いた、左右の端の余白
  double get left => padding.left + (onRight ? 0 : railWidth);
  double get right => padding.right + (onRight ? railWidth : 0);

  /// 再生バーと画面下端の余白を合わせた高さ
  double get bottom => barHeight + padding.bottom;

  /// 映像に使える範囲
  Rect get area => Rect.fromLTRB(
        left,
        padding.top,
        screen.width - right,
        screen.height - bottom,
      );

  Size get _mediaSize =>
      applyBoxFit(BoxFit.contain, media, area.size).destination;

  /// 映像を最大に映したときの、横の空き
  double get _spare => area.width - _mediaSize.width;

  /// パネルを映像に重ねずに開けるか
  bool get panelFitsBeside => _spare >= panelWidth;

  /// 映像を中央に置く範囲。パネルを開いている間は、映像の大きさを
  /// 変えずに済む分だけパネルをよける
  Rect canvasRect({required bool panelOpen}) {
    final shift = panelOpen ? math.min(_spare, panelWidth) : 0.0;
    return onRight
        ? Rect.fromLTRB(area.left, area.top, area.right - shift, area.bottom)
        : Rect.fromLTRB(area.left + shift, area.top, area.right, area.bottom);
  }

  /// 映像の見えている部分の中央（[media] の座標）
  Offset uncoveredCenter({required bool panelOpen}) {
    final center = media.center(Offset.zero);
    final covered = panelOpen ? panelWidth - math.min(_spare, panelWidth) : 0.0;
    final width = _mediaSize.width;
    if (covered <= 0 || covered >= width) return center;
    final shift = covered / 2 / width * media.width;
    return center.translate(onRight ? -shift : shift, 0);
  }
}
