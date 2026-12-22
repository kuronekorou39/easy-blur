import 'package:flutter/material.dart';
import '../utils/theme.dart';

/// 縦長の動画用に、レイヤー一覧を画面の左側へ出すパネル。
/// 下から出すと動画の高さが削られて小さくなるため、縦長のときは
/// 横の余白を使う
class LayerSidePanel extends StatelessWidget {
  final int layerCount;
  final VoidCallback onAdd;
  final VoidCallback onClose;

  /// 顔の自動検出（対応していない場合は null でボタンを出さない）
  final VoidCallback? onDetectFaces;

  /// レイヤー一覧（LayerPanel）
  final Widget child;

  const LayerSidePanel({
    super.key,
    required this.layerCount,
    required this.onAdd,
    required this.onClose,
    this.onDetectFaces,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.sheetBackground,
        borderRadius: const BorderRadius.horizontal(
          right: Radius.circular(AppTheme.radiusLarge),
        ),
        border: Border.all(
          color: AppTheme.borderLight.withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.layers_rounded,
                  size: 16,
                  color: AppTheme.accentBright,
                ),
                const SizedBox(width: 6),
                Text('$layerCount', style: AppTheme.textBodyStrong),
                const Spacer(),
                if (onDetectFaces != null) ...[
                  DetectFacesButton(onTap: onDetectFaces!, showLabel: false),
                  const SizedBox(width: 6),
                ],
                GestureDetector(
                  onTap: onAdd,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.accent,
                      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 16, color: Colors.white),
                        SizedBox(width: 4),
                        Text(
                          '追加',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: onClose,
                  behavior: HitTestBehavior.opaque,
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.chevron_left_rounded,
                      size: 22,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// 閉じているパネルを開くための、画面左端のつまみ
class LayerSidePanelTab extends StatelessWidget {
  final int layerCount;
  final VoidCallback onTap;

  const LayerSidePanelTab({
    super.key,
    required this.layerCount,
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
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(AppTheme.radiusMedium),
          ),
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
            const Icon(
              Icons.chevron_right_rounded,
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

  /// 幅に余裕がないとき（左パネル）はアイコンだけにする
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
