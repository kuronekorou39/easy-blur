import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 編集画面でレイヤーパネルを置く場所
enum PanelPlacement {
  /// 動画や画像の下に空いた場所へ、下から開閉する（スマートフォン）
  sheet,

  /// 動画や画像の左右どちらかに重ねて開閉する
  overlay,

  /// 動画や画像の下に空いた場所へ、開いたまま置く（タブレット）
  bottom,
}

/// 画面の大きさに応じた配置の決まり。
///
/// 端末の種類ではなく、アプリに割り当てられた大きさで判断する。
/// iPad でも画面分割で幅が狭いときは、スマートフォンと同じ配置になる。
///
/// レイヤーパネルのために動画や画像を小さくしない。
/// 最大に映したときに下が十分に空くならそこへ置き、空かなければ重ねる
class EditorLayout {
  /// これ以上の幅と高さがあればタブレット用の配置にする
  static const double tabletMinWidth = 700;
  static const double tabletMinHeight = 500;

  /// 動画や画像のまわりに空ける余白
  static const EdgeInsets canvasPadding = EdgeInsets.fromLTRB(12, 0, 12, 8);

  /// 重ねるパネルの幅（画面幅に対する比率と、下限・上限）。
  /// タブレットの下限は、効果のボタンに名前を添えられる幅
  static const double _sidePanelWidthRatio = 0.32;
  static const double _sidePanelMinWidth = 368;
  static const double _sidePanelMaxWidth = 400;
  static const double _phoneSidePanelWidthRatio = 0.55;
  static const double _phoneSidePanelMinWidth = 204;
  static const double _phoneSidePanelMaxWidth = 300;

  /// 下に置くパネルの高さの下限。スマートフォンでは、選んだレイヤーの
  /// 主な操作が見える高さがあればよいことにする
  static const double _bottomPanelMinHeight = 320;
  static const double _sheetMinHeight = 240;

  /// 下に置くパネルの高さの上限（タブレットは使える高さ、スマートフォンは
  /// 画面の高さに対する比率）。横に細長い動画でも、顔検出の経過などを
  /// 重ねて出せる高さが残るようにする
  static const double _bottomPanelMaxRatio = 0.6;
  static const double _sheetMaxRatio = 0.5;

  /// 横に広い画面で、操作部品や一覧を広げすぎないための幅の上限
  static const double contentMaxWidth = 720;

  /// 短いお知らせや経過表示の幅の上限
  static const double noticeMaxWidth = 560;

  static bool isTablet(Size screen) =>
      screen.width >= tabletMinWidth && screen.height >= tabletMinHeight;

  static double sidePanelWidth(Size screen) => isTablet(screen)
      ? (screen.width * _sidePanelWidthRatio)
          .clamp(_sidePanelMinWidth, _sidePanelMaxWidth)
      : (screen.width * _phoneSidePanelWidthRatio)
          .clamp(_phoneSidePanelMinWidth, _phoneSidePanelMaxWidth);

  /// レイヤーパネルの置き場所を決める。
  ///
  /// [reservedHeight] は、上部のボタンや再生バーなど、パネルの位置に
  /// よらず使う高さ
  static PanelPlacement placementFor({
    required Size screen,
    required Size media,
    required double reservedHeight,
  }) {
    final tablet = isTablet(screen);
    final below = _heightBelow(screen, media, reservedHeight);
    if (below < (tablet ? _bottomPanelMinHeight : _sheetMinHeight)) {
      return PanelPlacement.overlay;
    }
    return tablet ? PanelPlacement.bottom : PanelPlacement.sheet;
  }

  /// 下に置くパネルの高さ（画面下端の余白を除く）。
  /// [media] を最大に映した残りを使う
  static double bottomPanelHeight({
    required Size screen,
    required Size media,
    required double reservedHeight,
  }) {
    final limit = isTablet(screen)
        ? math.max(
            _bottomPanelMinHeight,
            (screen.height - reservedHeight) * _bottomPanelMaxRatio,
          )
        : screen.height * _sheetMaxRatio;
    return math.min(_heightBelow(screen, media, reservedHeight), limit);
  }

  /// 重ねるパネルが、[media] の横の空きに収まるか（映像を隠さないか）
  static bool sidePanelFitsBeside({
    required Size screen,
    required Size media,
    required double reservedHeight,
  }) {
    final width = _fit(screen, media, reservedHeight).width;
    return (screen.width - width) / 2 >= sidePanelWidth(screen);
  }

  /// 重ねるパネルを開いているときに、[media] の見えている部分の中央
  /// （[media] の座標）。新しいレイヤーを隠れない場所に出すために使う
  static Offset uncoveredCenter({
    required Size screen,
    required Size media,
    required double reservedHeight,
    required bool panelOnRight,
  }) {
    final center = media.center(Offset.zero);
    final width = _fit(screen, media, reservedHeight).width;
    final covered = sidePanelWidth(screen) - (screen.width - width) / 2;
    if (covered <= 0 || covered >= width) return center;
    final shift = covered / 2 / width * media.width;
    return center.translate(panelOnRight ? -shift : shift, 0);
  }

  /// 画面下部に浮かせて出すお知らせの余白。広い画面では中央に寄せる
  static EdgeInsets noticeMargin(Size screen) {
    final side = math.max(16.0, (screen.width - noticeMaxWidth) / 2);
    return EdgeInsets.fromLTRB(side, 0, side, screen.height * 0.12);
  }

  /// パネルを出さないときに映せる、最大の [media] の大きさ
  static Size _fit(Size screen, Size media, double reservedHeight) {
    final area = canvasPadding.deflateSize(
      Size(screen.width, screen.height - reservedHeight),
    );
    return applyBoxFit(BoxFit.contain, media, area).destination;
  }

  /// [media] を最大に映して上に寄せたとき、その下に残る高さ
  static double _heightBelow(Size screen, Size media, double reservedHeight) =>
      screen.height -
      reservedHeight -
      canvasPadding.vertical -
      _fit(screen, media, reservedHeight).height;
}
