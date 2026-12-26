import 'package:flutter/material.dart';

import '../utils/editor_settings.dart';
import '../utils/landscape_layout.dart';
import '../utils/theme.dart';
import 'layer_side_panel.dart';

/// スマートフォンを横にしたときの編集画面
class LandscapeEditor extends StatelessWidget {
  final LandscapeLayout layout;
  final Widget canvas;

  /// 端に縦に並べるボタン
  final Widget rail;

  /// 1段の再生バー（動画のみ）
  final Widget? playbackBar;

  final bool isPanelOpen;
  final ValueChanged<bool> onPanelOpenChanged;
  final int layerCount;

  /// 顔の自動検出（対応していない場合は null でボタンを出さない）
  final VoidCallback? onDetectFaces;

  /// 下端に重ねる表示（顔検出の経過など）
  final Widget? footer;

  /// レイヤー一覧（LayerPanel）
  final Widget panel;

  const LandscapeEditor({
    super.key,
    required this.layout,
    required this.canvas,
    required this.rail,
    this.playbackBar,
    required this.isPanelOpen,
    required this.onPanelOpenChanged,
    required this.layerCount,
    this.onDetectFaces,
    this.footer,
    required this.panel,
  });

  @override
  Widget build(BuildContext context) {
    final onRight = layout.onRight;
    return Stack(
      children: [
        AnimatedPositioned.fromRect(
          duration: AppTheme.animFast,
          curve: Curves.easeOutCubic,
          rect: layout.canvasRect(panelOpen: isPanelOpen),
          child: canvas,
        ),
        if (playbackBar != null)
          Positioned(
            left: layout.left,
            right: layout.right,
            bottom: 0,
            child: playbackBar!,
          ),
        if (isPanelOpen)
          Positioned(
            left: onRight ? null : layout.left,
            right: onRight ? layout.right : null,
            top: layout.padding.top,
            bottom: layout.bottom,
            width: layout.panelWidth,
            child: LayerSidePanel(
              layerCount: layerCount,
              onRight: onRight,
              onDetectFaces: onDetectFaces,
              onSwapSide: () => EditorSettings.setPanelOnRight(!onRight),
              onClose: () => onPanelOpenChanged(false),
              child: panel,
            ),
          ),
        if (footer != null)
          Positioned(
            left: layout.left + (isPanelOpen && !onRight ? layout.panelWidth : 0),
            right:
                layout.right + (isPanelOpen && onRight ? layout.panelWidth : 0),
            bottom: layout.bottom,
            child: footer!,
          ),
        Positioned(
          left: onRight ? null : layout.padding.left,
          right: onRight ? layout.padding.right : null,
          top: layout.padding.top,
          bottom: layout.padding.bottom,
          width: LandscapeLayout.railWidth,
          child: rail,
        ),
      ],
    );
  }
}
