import 'package:flutter/material.dart';
import '../utils/editor_layout.dart';
import '../utils/editor_settings.dart';
import '../utils/theme.dart';

/// 動画や画像と、その上に重ねて開閉するレイヤーパネル。
/// パネルを開いても閉じても、[canvas] の大きさと位置は変わらない
class LayerSidePanelArea extends StatelessWidget {
  final Widget canvas;

  /// パネルを使うか。false なら [canvas] と [footer] だけを出す
  final bool enabled;
  final bool isOpen;
  final ValueChanged<bool> onOpenChanged;
  final int layerCount;

  /// 顔の自動検出（対応していない場合は null でボタンを出さない）
  final VoidCallback? onDetectFaces;

  /// 下端に重ねる表示（顔検出の経過など）。パネルはこの上に収まる
  final Widget? footer;

  /// レイヤー一覧（LayerPanel）
  final Widget panel;

  const LayerSidePanelArea({
    super.key,
    required this.canvas,
    required this.enabled,
    required this.isOpen,
    required this.onOpenChanged,
    required this.layerCount,
    this.onDetectFaces,
    this.footer,
    required this.panel,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: EditorLayout.canvasPadding,
            child: canvas,
          ),
        ),
        Positioned.fill(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: enabled
                    ? ValueListenableBuilder(
                        valueListenable: EditorSettings.panelOnRight,
                        builder: (context, onRight, _) => _buildPanel(
                          EditorLayout.sidePanelWidth(
                              MediaQuery.sizeOf(context)),
                          onRight,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              ?footer,
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPanel(double width, bool onRight) => Stack(
        children: [
          if (isOpen)
            Positioned(
              left: onRight ? null : 0,
              right: onRight ? 0 : null,
              top: 0,
              bottom: EditorLayout.canvasPadding.bottom,
              width: width,
              child: LayerSidePanel(
                layerCount: layerCount,
                onRight: onRight,
                onDetectFaces: onDetectFaces,
                onSwapSide: () => EditorSettings.setPanelOnRight(!onRight),
                onClose: () => onOpenChanged(false),
                child: panel,
              ),
            )
          else
            Positioned(
              left: onRight ? null : 0,
              right: onRight ? 0 : null,
              top: 0,
              child: LayerSidePanelTab(
                layerCount: layerCount,
                onRight: onRight,
                onTap: () => onOpenChanged(true),
              ),
            ),
        ],
      );
}

/// 画面の端に接していない側の角だけを丸める
BorderRadius _innerCorners(bool onRight, double radius) => onRight
    ? BorderRadius.horizontal(left: Radius.circular(radius))
    : BorderRadius.horizontal(right: Radius.circular(radius));

/// レイヤー一覧を画面の左右どちらかへ出すパネル
class LayerSidePanel extends StatelessWidget {
  final int layerCount;
  final bool onRight;
  final VoidCallback onSwapSide;
  final VoidCallback onClose;

  /// 顔の自動検出（対応していない場合は null でボタンを出さない）
  final VoidCallback? onDetectFaces;

  /// レイヤー一覧（LayerPanel）
  final Widget child;

  const LayerSidePanel({
    super.key,
    required this.layerCount,
    this.onRight = false,
    required this.onSwapSide,
    required this.onClose,
    this.onDetectFaces,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // 閉じるボタンは、パネルが引っ込む向きが分かるよう映像側の端に置く
    final close = _HeaderButton(
      icon: onRight ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
      iconSize: 22,
      tooltip: '閉じる',
      onTap: onClose,
    );
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.sheetBackground,
        borderRadius: _innerCorners(onRight, AppTheme.radiusLarge),
        border: Border.all(
          color: AppTheme.borderLight.withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(onRight ? 4 : 12, 8, 4, 8),
            child: Row(
              children: [
                if (onRight) close,
                const Icon(
                  Icons.layers_rounded,
                  size: 16,
                  color: AppTheme.accentBright,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('$layerCount', style: AppTheme.textBodyStrong),
                  ),
                ),
                if (onDetectFaces != null)
                  DetectFacesButton(
                    onTap: onDetectFaces!,
                    showLabel: EditorLayout.isTablet(MediaQuery.sizeOf(context)),
                  ),
                _HeaderButton(
                  icon: Icons.swap_horiz_rounded,
                  iconSize: 18,
                  tooltip: onRight ? '左に移す' : '右に移す',
                  onTap: onSwapSide,
                ),
                if (!onRight) close,
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final String tooltip;
  final VoidCallback onTap;

  const _HeaderButton({
    required this.icon,
    required this.iconSize,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: iconSize, color: AppTheme.textSecondary),
          ),
        ),
      );
}

/// 閉じているパネルを開くための、画面端のつまみ
class LayerSidePanelTab extends StatelessWidget {
  final int layerCount;
  final bool onRight;
  final VoidCallback onTap;

  const LayerSidePanelTab({
    super.key,
    required this.layerCount,
    this.onRight = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 44,
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.sheetBackground,
          borderRadius: _innerCorners(onRight, AppTheme.radiusMedium),
          border: Border.all(
            color: AppTheme.borderLight.withValues(alpha: 0.6),
            width: 0.5,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.layers_rounded,
              size: 20,
              color: AppTheme.accentBright,
            ),
            const SizedBox(height: 4),
            Text(
              '$layerCount',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Icon(
              onRight
                  ? Icons.chevron_left_rounded
                  : Icons.chevron_right_rounded,
              size: 18,
              color: AppTheme.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// 顔を自動検出してレイヤーを作る操作のボタン
class DetectFacesButton extends StatelessWidget {
  final VoidCallback onTap;

  /// 幅に余裕がないとき（スマートフォンの左右のパネル）はアイコンだけにする
  final bool showLabel;

  const DetectFacesButton({
    super.key,
    required this.onTap,
    this.showLabel = true,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '顔を検出してレイヤーを追加',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: AppTheme.bgHover.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.face_rounded,
                size: 16,
                color: AppTheme.textSecondary,
              ),
              if (showLabel) ...[
                const SizedBox(width: 4),
                Text('顔検出', style: AppTheme.textCaption),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
