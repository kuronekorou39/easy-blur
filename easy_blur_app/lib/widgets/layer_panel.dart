import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../utils/theme.dart';

/// 展開式レイヤーパネル
/// - 選択状態と展開状態は完全に独立
/// - 新規追加されたレイヤーは自動的に展開
/// - 展開はユーザーが矢印ボタンで自由に切り替え可能
class LayerPanel extends StatefulWidget {
  final List<MosaicLayer> layers;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;
  final ValueChanged<int> onDelete;
  final ValueChanged<int> onToggleVisibility;
  final ValueChanged<int> onToggleLocked;
  final void Function(int oldIndex, int newIndex) onReorder;
  final ValueChanged<MosaicType> onTypeChanged;
  final ValueChanged<MosaicShape> onShapeChanged;
  final ValueChanged<bool> onInvertedChanged;
  final ValueChanged<int> onFillColorChanged;
  final ValueChanged<double> onIntensityChanged;
  final ValueChanged<double> onRotationChanged;
  final ValueChanged<double> onBarAngleChanged;

  // 動画用: 時間範囲編集
  final bool showTimeRange;
  final Duration? currentTime;
  final Duration? totalDuration;
  final ValueChanged<int>? onSetStart;
  final ValueChanged<int>? onSetEnd;
  final ValueChanged<Duration>? onSeekTo;
  final ValueChanged<int>? onClearMotionAfter;
  final ValueChanged<int>? onClearMotion;

  /// 動きの軌跡をキャンバスに表示するか
  final bool showPath;
  final ValueChanged<bool>? onShowPathChanged;

  const LayerPanel({
    super.key,
    required this.layers,
    required this.selectedIndex,
    required this.onSelect,
    required this.onAdd,
    required this.onDelete,
    required this.onToggleVisibility,
    required this.onToggleLocked,
    required this.onReorder,
    required this.onTypeChanged,
    required this.onShapeChanged,
    required this.onInvertedChanged,
    required this.onFillColorChanged,
    required this.onIntensityChanged,
    required this.onRotationChanged,
    required this.onBarAngleChanged,
    this.showTimeRange = false,
    this.currentTime,
    this.totalDuration,
    this.onSetStart,
    this.onSetEnd,
    this.onSeekTo,
    this.onClearMotionAfter,
    this.onClearMotion,
    this.showPath = false,
    this.onShowPathChanged,
  });

  @override
  State<LayerPanel> createState() => _LayerPanelState();
}

class _LayerPanelState extends State<LayerPanel> {
  /// 詳細（形・回転・時間など）を開いているレイヤーID。
  /// 開いて見えるのは選択中のレイヤーだけで、まず基本の項目
  ///（効果・強度）を出し、詳細は必要なときに開く
  final Set<String> _detailIds = {};

  /// 「タイム」タブを表示中のレイヤーID（動画のみ。含まれなければ「形」タブ）
  final Set<String> _timeTabIds = {};

  @override
  void didUpdateWidget(covariant LayerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 削除されたレイヤーの状態は捨てる
    final currentIds = widget.layers.map((l) => l.id).toSet();
    _detailIds.retainAll(currentIds);
    _timeTabIds.retainAll(currentIds);
  }

  void _setTimeTab(String id, bool isTimeTab) {
    setState(() {
      if (isTimeTab) {
        _timeTabIds.add(id);
      } else {
        _timeTabIds.remove(id);
      }
    });
  }

  void _toggleDetail(String id) {
    setState(() {
      if (!_detailIds.remove(id)) _detailIds.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.maxHeight.isFinite;
        return Column(
          mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (bounded)
              Expanded(
                child: widget.layers.isEmpty
                    ? _buildEmptyState()
                    : _buildLayerList(bounded: true),
              )
            else
              widget.layers.isEmpty
                  ? SizedBox(height: 160, child: _buildEmptyState())
                  : _buildLayerList(bounded: false),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppTheme.bgTertiary,
              borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
            ),
            child: Icon(
              Icons.layers_outlined,
              size: 32,
              color: AppTheme.textMuted.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: AppTheme.spaceLg),
          Text('レイヤーがありません', style: AppTheme.textBodyStrong),
          const SizedBox(height: 4),
          Text('右上の「追加」ボタンからモザイクを作成', style: AppTheme.textCaption),
        ],
      ),
    );
  }

  Widget _buildLayerList({required bool bounded}) {
    return Theme(
      data: ThemeData.dark().copyWith(canvasColor: Colors.transparent),
      child: ReorderableListView.builder(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.spaceSm,
          0,
          AppTheme.spaceSm,
          AppTheme.spaceLg,
        ),
        buildDefaultDragHandles: false,
        shrinkWrap: !bounded,
        physics: bounded ? null : const ClampingScrollPhysics(),
        itemCount: widget.layers.length,
        onReorderItem: widget.onReorder,
        proxyDecorator: (child, index, animation) {
          return AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final t = Curves.easeOutCubic.transform(animation.value);
              return Material(
                color: Colors.transparent,
                elevation: 10 * t,
                shadowColor: Colors.black87,
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: Transform.scale(scale: 1.0 + 0.03 * t, child: child),
              );
            },
            child: child,
          );
        },
        itemBuilder: (context, index) {
          final layer = widget.layers[index];
          final isSelected = index == widget.selectedIndex;
          return _LayerTile(
            key: ValueKey(layer.id),
            index: index,
            layer: layer,
            isSelected: isSelected,
            isDetailOpen: _detailIds.contains(layer.id),
            onDetailToggle: () => _toggleDetail(layer.id),
            isTimeTab: _timeTabIds.contains(layer.id),
            onTimeTabChanged: (v) => _setTimeTab(layer.id, v),
            // 選択中のレイヤーだけが開く。もう一度押すと選択を外して閉じる
            onTap: () => widget.onSelect(isSelected ? -1 : index),
            onToggleVisibility: () => widget.onToggleVisibility(index),
            onToggleLocked: () => widget.onToggleLocked(index),
            onDelete: () => widget.onDelete(index),
            onTypeChanged: (t) {
              widget.onSelect(index);
              widget.onTypeChanged(t);
            },
            onShapeChanged: (s) {
              widget.onSelect(index);
              widget.onShapeChanged(s);
            },
            onInvertedChanged: (v) {
              widget.onSelect(index);
              widget.onInvertedChanged(v);
            },
            onFillColorChanged: (c) {
              widget.onSelect(index);
              widget.onFillColorChanged(c);
            },
            onIntensityChanged: (v) {
              widget.onSelect(index);
              widget.onIntensityChanged(v);
            },
            onRotationChanged: (v) {
              widget.onSelect(index);
              widget.onRotationChanged(v);
            },
            onBarAngleChanged: (v) {
              widget.onSelect(index);
              widget.onBarAngleChanged(v);
            },
            showTimeRange: widget.showTimeRange,
            currentTime: widget.currentTime,
            totalDuration: widget.totalDuration,
            onSetStart: widget.onSetStart == null
                ? null
                : () => widget.onSetStart!(index),
            onSetEnd: widget.onSetEnd == null
                ? null
                : () => widget.onSetEnd!(index),
            onSeekTo: widget.onSeekTo,
            onClearMotionAfter: widget.onClearMotionAfter == null
                ? null
                : () => widget.onClearMotionAfter!(index),
            onClearMotion: widget.onClearMotion == null
                ? null
                : () => widget.onClearMotion!(index),
            showPath: widget.showPath,
            onShowPathChanged: widget.onShowPathChanged,
          );
        },
      ),
    );
  }
}

class _LayerTile extends StatelessWidget {
  final int index;
  final MosaicLayer layer;
  final bool isSelected;
  final bool isDetailOpen;
  final VoidCallback onDetailToggle;
  final bool isTimeTab;
  final ValueChanged<bool> onTimeTabChanged;
  final VoidCallback onTap;
  final VoidCallback onToggleVisibility;
  final VoidCallback onToggleLocked;
  final VoidCallback onDelete;
  final ValueChanged<MosaicType> onTypeChanged;
  final ValueChanged<MosaicShape> onShapeChanged;
  final ValueChanged<bool> onInvertedChanged;
  final ValueChanged<int> onFillColorChanged;
  final ValueChanged<double> onIntensityChanged;
  final ValueChanged<double> onRotationChanged;
  final ValueChanged<double> onBarAngleChanged;

  // 動画用
  final bool showTimeRange;
  final Duration? currentTime;
  final Duration? totalDuration;
  final VoidCallback? onSetStart;
  final VoidCallback? onSetEnd;
  final ValueChanged<Duration>? onSeekTo;
  final VoidCallback? onClearMotionAfter;
  final VoidCallback? onClearMotion;

  /// 動きの軌跡をキャンバスに表示するか
  final bool showPath;
  final ValueChanged<bool>? onShowPathChanged;

  const _LayerTile({
    super.key,
    required this.index,
    required this.layer,
    required this.isSelected,
    required this.isDetailOpen,
    required this.onDetailToggle,
    required this.isTimeTab,
    required this.onTimeTabChanged,
    required this.onTap,
    required this.onToggleVisibility,
    required this.onToggleLocked,
    required this.onDelete,
    required this.onTypeChanged,
    required this.onShapeChanged,
    required this.onInvertedChanged,
    required this.onFillColorChanged,
    required this.onIntensityChanged,
    required this.onRotationChanged,
    required this.onBarAngleChanged,
    this.showTimeRange = false,
    this.currentTime,
    this.totalDuration,
    this.onSetStart,
    this.onSetEnd,
    this.onSeekTo,
    this.onClearMotionAfter,
    this.onClearMotion,
    this.showPath = false,
    this.onShowPathChanged,
  });

  IconData get _typeIcon {
    switch (layer.type) {
      case MosaicType.pixelate:
        return Icons.grid_on_rounded;
      case MosaicType.blur:
        return Icons.blur_on_rounded;
      case MosaicType.fill:
        return Icons.format_color_fill_rounded;
      case MosaicType.noise:
        return Icons.grain_rounded;
      case MosaicType.bars:
        return Icons.view_stream_rounded;
    }
  }

  String get _typeLabel {
    switch (layer.type) {
      case MosaicType.pixelate:
        return 'モザイク';
      case MosaicType.blur:
        return 'ぼかし';
      case MosaicType.fill:
        return 'バケツ';
      case MosaicType.noise:
        return 'ノイズ';
      case MosaicType.bars:
        return '黒のり';
    }
  }

  String get _shapeLabel {
    switch (layer.shape) {
      case MosaicShape.rectangle:
        return '矩形';
      case MosaicShape.ellipse:
        return '楕円';
      case MosaicShape.triangle:
        return '三角';
      case MosaicShape.heart:
        return 'ハート';
    }
  }

  @override
  Widget build(BuildContext context) {
    // 表示値は現在時刻の補間状態（画像は時刻ゼロ固定）
    final state = layer.getStateAt(currentTime ?? Duration.zero);
    final intensity = state.intensity.round();

    return Padding(
      key: ValueKey('pad_${layer.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: Colors.transparent,
        child: AnimatedContainer(
          duration: AppTheme.animFast,
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: isSelected
                ? AppTheme.accent.withValues(alpha: 0.12)
                : AppTheme.bgTertiary.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
            border: Border.all(
              color: isSelected
                  ? AppTheme.accent.withValues(alpha: 0.7)
                  : AppTheme.borderColor.withValues(alpha: 0.4),
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(intensity),
              AnimatedSize(
                duration: AppTheme.animNormal,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: isSelected
                    ? _buildExpandedProperties(state)
                    : const SizedBox(width: double.infinity, height: 0),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// これより狭いとき（左パネル）は、ヘッダーの効果アイコンを省く
  static const double _headerIconMinWidth = 280;

  Widget _buildHeader(int intensity) {
    return LayoutBuilder(
      builder: (context, constraints) => _buildHeaderRow(
        intensity,
        showIcon: constraints.maxWidth >= _headerIconMinWidth,
      ),
    );
  }

  Widget _buildHeaderRow(int intensity, {required bool showIcon}) {
    return Row(
      children: [
        // ドラッグハンドル
        ReorderableDragStartListener(
          index: index,
          child: Container(
            width: 32,
            height: 48,
            alignment: Alignment.center,
            child: Icon(
              Icons.drag_indicator_rounded,
              size: 18,
              color: AppTheme.textMuted.withValues(alpha: 0.7),
            ),
          ),
        ),
        // タップ可能な中央領域（選択のみ、展開しない）
        Expanded(
          child: GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  if (showIcon) ...[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.accent.withValues(alpha: 0.3)
                            : AppTheme.bgHover,
                        borderRadius: BorderRadius.circular(
                          AppTheme.radiusSmall,
                        ),
                      ),
                      child: Icon(
                        _typeIcon,
                        size: 18,
                        color: isSelected
                            ? AppTheme.accentBright
                            : AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(width: AppTheme.spaceMd),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          layer.locked ? '${layer.name}（ロック中）' : layer.name,
                          style: TextStyle(
                            fontSize: 14,
                            color: layer.visible
                                ? AppTheme.textPrimary
                                : AppTheme.textMuted,
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '$_typeLabel · $_shapeLabel · $intensity',
                                style: AppTheme.textCaption.copyWith(
                                  fontSize: 11,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            // 動画: 現在時刻が表示範囲外なら明示
                            if (showTimeRange &&
                                currentTime != null &&
                                !layer.isStrictlyActiveAt(currentTime!)) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.warning.withValues(
                                    alpha: 0.18,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppTheme.warning.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  '範囲外',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.warning,
                                    height: 1.3,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 表示/非表示
        _IconAction(
          icon: layer.visible
              ? Icons.visibility_rounded
              : Icons.visibility_off_rounded,
          color: layer.visible ? AppTheme.textSecondary : AppTheme.danger,
          tooltip: layer.visible ? '非表示' : '表示',
          onTap: onToggleVisibility,
        ),
        _ExpandToggle(isExpanded: isSelected, onTap: onTap),
        const SizedBox(width: 4),
      ],
    );
  }

  String _shapeName(MosaicShape s) {
    switch (s) {
      case MosaicShape.rectangle:
        return '矩形';
      case MosaicShape.ellipse:
        return '楕円';
      case MosaicShape.triangle:
        return '三角';
      case MosaicShape.heart:
        return 'ハート';
    }
  }

  IconData _shapeIconOf(MosaicShape s) {
    switch (s) {
      case MosaicShape.rectangle:
        return Icons.crop_square_rounded;
      case MosaicShape.ellipse:
        return Icons.circle_outlined;
      case MosaicShape.triangle:
        return Icons.change_history_rounded;
      case MosaicShape.heart:
        return Icons.favorite_outline_rounded;
    }
  }

  /// 黒のり用：バーの角度（-90°〜+90°）
  Widget _buildBarAngleSection() {
    final rad = layer.barAngle;
    final deg = (rad * 180 / 3.14159265358979).round().clamp(-90, 90);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('バー角度', style: AppTheme.textLabel),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.accent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Text(
                '$deg°',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.accentBright,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => onBarAngleChanged(0.0),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.bgHover.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  border: Border.all(
                    color: AppTheme.borderColor.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.refresh_rounded,
                      size: 12,
                      color: AppTheme.textMuted,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      'リセット',
                      style: AppTheme.textCaption.copyWith(fontSize: 10),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            _SliderButton(
              icon: Icons.remove_rounded,
              onTap: () => onBarAngleChanged(
                ((deg - 1).clamp(-90, 90)) * 3.14159265358979 / 180,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Slider(
                value: deg.toDouble().clamp(-90, 90),
                min: -90,
                max: 90,
                divisions: 180,
                onChanged: (v) => onBarAngleChanged(v * 3.14159265358979 / 180),
              ),
            ),
            const SizedBox(width: 4),
            _SliderButton(
              icon: Icons.add_rounded,
              onTap: () => onBarAngleChanged(
                ((deg + 1).clamp(-90, 90)) * 3.14159265358979 / 180,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRotationSection(double rotationRad) {
    // ラジアン → 度
    final deg = (rotationRad * 180 / 3.14159265358979).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('回転', style: AppTheme.textLabel),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.accent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Text(
                '$deg°',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.accentBright,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => onRotationChanged(0.0),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.bgHover.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  border: Border.all(
                    color: AppTheme.borderColor.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.refresh_rounded,
                      size: 12,
                      color: AppTheme.textMuted,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      'リセット',
                      style: AppTheme.textCaption.copyWith(fontSize: 10),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            _SliderButton(
              icon: Icons.remove_rounded,
              onTap: () => onRotationChanged(
                ((deg - 1).clamp(-180, 180)) * 3.14159265358979 / 180,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Slider(
                value: deg.toDouble().clamp(-180, 180),
                min: -180,
                max: 180,
                divisions: 360,
                onChanged: (v) => onRotationChanged(v * 3.14159265358979 / 180),
              ),
            ),
            const SizedBox(width: 4),
            _SliderButton(
              icon: Icons.add_rounded,
              onTap: () => onRotationChanged(
                ((deg + 1).clamp(-180, 180)) * 3.14159265358979 / 180,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// バケツ用色プリセット（システムカラー風 8色）
  static const List<int> _colorPresets = [
    0xFF000000, // 黒
    0xFFFFFFFF, // 白
    0xFFFF3B30, // 赤
    0xFFFF9500, // オレンジ
    0xFFFFCC00, // 黄
    0xFF34C759, // 緑
    0xFF007AFF, // 青
    0xFFAF52DE, // 紫
  ];

  Widget _buildColorPalette() {
    return Row(
      children: [
        for (int i = 0; i < _colorPresets.length; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: GestureDetector(
              onTap: () => onFillColorChanged(_colorPresets[i]),
              behavior: HitTestBehavior.opaque,
              child: AspectRatio(
                aspectRatio: 1,
                child: AnimatedContainer(
                  duration: AppTheme.animFast,
                  decoration: BoxDecoration(
                    color: Color(_colorPresets[i]),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    border: Border.all(
                      color: layer.fillColor == _colorPresets[i]
                          ? AppTheme.accentBright
                          : Colors.white.withValues(alpha: 0.15),
                      width: layer.fillColor == _colorPresets[i] ? 2.5 : 1,
                    ),
                    boxShadow: layer.fillColor == _colorPresets[i]
                        ? [
                            BoxShadow(
                              color: AppTheme.accent.withValues(alpha: 0.4),
                              blurRadius: 6,
                              spreadRadius: -1,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 効果の選択。幅が狭いとき（左パネル）はラベルを省いてアイコンだけにする
  Widget _buildTypeGrid() {
    const types = MosaicType.values;
    return LayoutBuilder(
      builder: (context, constraints) {
        final showLabel = constraints.maxWidth >= _typeLabelMinWidth;
        return Row(
          children: [
            for (int i = 0; i < types.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _OptionChip(
                  label: _labelForType(types[i]),
                  icon: _iconForType(types[i]),
                  showLabel: showLabel,
                  isSelected: layer.type == types[i],
                  onTap: () => onTypeChanged(types[i]),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// 効果のチップ5つにラベルを付けて並べられる最小の幅
  static const double _typeLabelMinWidth = 300;

  Widget _buildExpandedProperties(LayerState state) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 1,
            color: AppTheme.borderColor.withValues(alpha: 0.6),
          ),
          const SizedBox(height: AppTheme.spaceMd),
          _buildBasicProperties(state),
          const SizedBox(height: AppTheme.spaceSm),
          _DetailToggle(isOpen: isDetailOpen, onTap: onDetailToggle),
          if (isDetailOpen) ...[
            const SizedBox(height: AppTheme.spaceMd),
            _buildDetailProperties(state),
          ],
        ],
      ),
    );
  }

  double get _intensityRange =>
      MosaicLayer.maxIntensityOf(layer.type) - MosaicLayer.minIntensity;

  /// スライダーの目盛りの偏り。上限の大きいモザイクでは、よく使う細かい側を
  /// 調整しやすいように、右へ行くほど大きく変わるようにする
  double get _intensityCurve => layer.type == MosaicType.pixelate ? 2 : 1;

  double _intensityToSlider(double intensity) => math
      .pow(
          ((intensity - MosaicLayer.minIntensity) / _intensityRange)
              .clamp(0.0, 1.0),
          1 / _intensityCurve)
      .toDouble();

  double _sliderToIntensity(double value) =>
      MosaicLayer.minIntensity +
      _intensityRange * math.pow(value, _intensityCurve);

  /// 基本の項目: 効果・（塗り系の）色・強度
  Widget _buildBasicProperties(LayerState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTypeGrid(),
        // バケツ・黒のり選択時に色プリセットを表示
        if (layer.type == MosaicType.fill || layer.type == MosaicType.bars) ...[
          const SizedBox(height: AppTheme.spaceMd),
          _buildColorPalette(),
        ],
        const SizedBox(height: AppTheme.spaceSm),
        Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                '強度 ${state.intensity.round()}',
                style: AppTheme.textLabel,
              ),
            ),
            Expanded(
              child: Slider(
                value: _intensityToSlider(state.intensity),
                onChanged: (v) => onIntensityChanged(_sliderToIntensity(v)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 詳細: 形・回転と、動画では表示範囲・動き。末尾にロックと削除
  Widget _buildDetailProperties(LayerState state) {
    final hasTimeTab =
        showTimeRange && totalDuration != null && currentTime != null;
    final showTimeContent = hasTimeTab && isTimeTab;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasTimeTab) ...[
          _PropTabSwitcher(
            isTimeTab: isTimeTab,
            hasMotion: layer.hasMotion,
            onChanged: onTimeTabChanged,
          ),
          const SizedBox(height: AppTheme.spaceMd),
        ],
        if (showTimeContent)
          _TimeRangeControl(
            startTime: layer.startTime,
            endTime: _effectiveEnd(layer.endTime, totalDuration!),
            currentTime: currentTime!,
            totalDuration: totalDuration!,
            motionRange: layer.hasMotion
                ? (
                    layer.pathKeyframes.first.time,
                    layer.pathKeyframes.last.time,
                  )
                : null,
            onSetStart: onSetStart,
            onSetEnd: onSetEnd,
            onSeekTo: onSeekTo,
            onClearMotionAfter: onClearMotionAfter,
            onClearMotion: onClearMotion,
            showPath: showPath,
            onShowPathChanged: onShowPathChanged,
            isActive: layer.isStrictlyActiveAt(currentTime!),
          )
        else
          _buildShapeProperties(state),
        const SizedBox(height: AppTheme.spaceMd),
        Row(
          children: [
            Expanded(
              child: _LayerActionButton(
                icon: layer.locked
                    ? Icons.lock_rounded
                    : Icons.lock_open_rounded,
                label: layer.locked ? 'ロック解除' : 'ロック',
                color: layer.locked
                    ? AppTheme.accentBright
                    : AppTheme.textSecondary,
                onTap: onToggleLocked,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _LayerActionButton(
                icon: Icons.delete_outline_rounded,
                label: '削除',
                color: AppTheme.danger,
                onTap: onDelete,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 「形」タブ: 形状・内外の反転・回転・（黒のりの）バー角度
  Widget _buildShapeProperties(LayerState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 形状ヘッダー（右端に内側/外側トグル）
        Row(
          children: [
            Text('形状', style: AppTheme.textLabel),
            const Spacer(),
            _InvertToggle(
              isInverted: layer.inverted,
              onTap: () => onInvertedChanged(!layer.inverted),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (int i = 0; i < MosaicShape.values.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _OptionChip(
                  label: _shapeName(MosaicShape.values[i]),
                  icon: _shapeIconOf(MosaicShape.values[i]),
                  isSelected: layer.shape == MosaicShape.values[i],
                  onTap: () => onShapeChanged(MosaicShape.values[i]),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: AppTheme.spaceMd),
        _buildRotationSection(state.rotation),
        // 黒のり選択時はバー角度スライダー
        if (layer.type == MosaicType.bars) ...[
          const SizedBox(height: AppTheme.spaceMd),
          _buildBarAngleSection(),
        ],
      ],
    );
  }

  Duration _effectiveEnd(Duration layerEnd, Duration totalDuration) {
    // endTime の初期値が days: 1 の場合は、動画の終端に丸める
    return layerEnd > totalDuration ? totalDuration : layerEnd;
  }

  String _labelForType(MosaicType t) {
    switch (t) {
      case MosaicType.pixelate:
        return 'モザイク';
      case MosaicType.blur:
        return 'ぼかし';
      case MosaicType.fill:
        return 'バケツ';
      case MosaicType.noise:
        return 'ノイズ';
      case MosaicType.bars:
        return '黒のり';
    }
  }

  IconData _iconForType(MosaicType t) {
    switch (t) {
      case MosaicType.pixelate:
        return Icons.grid_on_rounded;
      case MosaicType.blur:
        return Icons.blur_on_rounded;
      case MosaicType.fill:
        return Icons.format_color_fill_rounded;
      case MosaicType.noise:
        return Icons.grain_rounded;
      case MosaicType.bars:
        return Icons.view_stream_rounded;
    }
  }
}

class _IconAction extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String? tooltip;
  final VoidCallback onTap;

  const _IconAction({
    required this.icon,
    required this.color,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final btn = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 38,
        height: 40,
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: color),
      ),
    );
    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

/// 詳細の開閉ボタン
class _DetailToggle extends StatelessWidget {
  final bool isOpen;
  final VoidCallback onTap;

  const _DetailToggle({required this.isOpen, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.bgHover.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isOpen ? '詳細を閉じる' : '詳細（形・時間・動き）',
              style: AppTheme.textCaption.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              isOpen
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: AppTheme.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// レイヤーそのものへの操作（ロック・削除）のボタン
class _LayerActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _LayerActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpandToggle extends StatelessWidget {
  final bool isExpanded;
  final VoidCallback onTap;

  const _ExpandToggle({required this.isExpanded, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: isExpanded ? 'プロパティを閉じる' : 'プロパティを開く',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: 36,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isExpanded
                ? AppTheme.accent.withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          ),
          child: AnimatedRotation(
            duration: AppTheme.animFast,
            turns: isExpanded ? 0.5 : 0.0,
            child: Icon(
              Icons.expand_more_rounded,
              size: 22,
              color: isExpanded ? AppTheme.accentBright : AppTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// 動画専用: 展開プロパティの「見た目 / タイム」タブ切替
class _PropTabSwitcher extends StatelessWidget {
  final bool isTimeTab;
  final bool hasMotion;
  final ValueChanged<bool> onChanged;

  const _PropTabSwitcher({
    required this.isTimeTab,
    required this.hasMotion,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppTheme.bgTertiary.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall + 3),
        border: Border.all(color: AppTheme.borderColor.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _PropTabSegment(
              icon: Icons.crop_square_rounded,
              label: '形',
              isSelected: !isTimeTab,
              onTap: () => onChanged(false),
            ),
          ),
          Expanded(
            child: _PropTabSegment(
              icon: Icons.schedule_rounded,
              label: '時間',
              badge: hasMotion ? '動き' : null,
              isSelected: isTimeTab,
              onTap: () => onChanged(true),
            ),
          ),
        ],
      ),
    );
  }
}

class _PropTabSegment extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? badge;
  final bool isSelected;
  final VoidCallback onTap;

  const _PropTabSegment({
    required this.icon,
    required this.label,
    this.badge,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: AppTheme.animFast,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.accent.withValues(alpha: 0.3)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: isSelected
                ? AppTheme.accent.withValues(alpha: 0.7)
                : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 14,
              color: isSelected ? AppTheme.accentBright : AppTheme.textMuted,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected
                      ? AppTheme.textPrimary
                      : AppTheme.textSecondary,
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppTheme.accent.withValues(alpha: 0.4)
                      : AppTheme.bgHover,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  badge!,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: isSelected
                        ? AppTheme.textPrimary
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 動画専用の「タイム」タブ: 表示範囲と、記録した動きの管理。
/// 時間で変わるのは位置だけなので、点単位の編集は持たず
/// 「記録する・なぞり直す・消す」に絞っている
class _TimeRangeControl extends StatelessWidget {
  final Duration startTime;
  final Duration endTime;
  final Duration currentTime;
  final Duration totalDuration;

  /// 動きを記録済みの区間（記録がなければ null）
  final (Duration, Duration)? motionRange;
  final VoidCallback? onSetStart;
  final VoidCallback? onSetEnd;
  final ValueChanged<Duration>? onSeekTo;
  final VoidCallback? onClearMotionAfter;
  final VoidCallback? onClearMotion;
  final bool showPath;
  final ValueChanged<bool>? onShowPathChanged;
  final bool isActive;

  const _TimeRangeControl({
    required this.startTime,
    required this.endTime,
    required this.currentTime,
    required this.totalDuration,
    required this.motionRange,
    required this.onSetStart,
    required this.onSetEnd,
    required this.onSeekTo,
    required this.onClearMotionAfter,
    required this.onClearMotion,
    required this.showPath,
    required this.onShowPathChanged,
    required this.isActive,
  });

  static String _fmtTime(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    final tenths = (d.inMilliseconds % 1000) ~/ 100;
    return '$m:${s.toString().padLeft(2, '0')}.$tenths';
  }

  @override
  Widget build(BuildContext context) {
    final motion = motionRange;
    final hasMotion = motion != null;
    final hasMotionAhead = hasMotion && currentTime < motion.$2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('表示範囲', style: AppTheme.textLabel),
            const SizedBox(width: 6),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: isActive
                    ? AppTheme.success
                    : AppTheme.textMuted.withValues(alpha: 0.5),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              isActive ? '表示中' : '非表示',
              style: AppTheme.textCaption.copyWith(
                fontSize: 10,
                color: isActive ? AppTheme.success : AppTheme.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _RangeBar(
          startTime: startTime,
          endTime: endTime,
          currentTime: currentTime,
          totalDuration: totalDuration,
          motionRange: motion,
          onSeekTo: onSeekTo,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: _TimeBlock(
                label: '開始',
                time: startTime,
                color: AppTheme.accent,
                onSetHere: onSetStart,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _TimeBlock(
                label: '終了',
                time: endTime,
                color: AppTheme.accentBright,
                onSetHere: onSetEnd,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.spaceMd),
        Container(
          height: 1,
          color: AppTheme.borderColor.withValues(alpha: 0.4),
        ),
        const SizedBox(height: AppTheme.spaceMd),
        Row(
          children: [
            Text('動き', style: AppTheme.textLabel),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                hasMotion
                    ? '記録済み ${_fmtTime(motion.$1)} 〜 ${_fmtTime(motion.$2)}'
                    : 'なし（同じ位置に固定）',
                style: AppTheme.textCaption.copyWith(
                  fontSize: 11,
                  color: hasMotion ? AppTheme.accentBright : AppTheme.textMuted,
                ),
              ),
            ),
          ],
        ),
        if (onShowPathChanged != null) ...[
          const SizedBox(height: 6),
          _PathVisibilityToggle(
            shown: showPath,
            enabled: hasMotion,
            onChanged: onShowPathChanged!,
          ),
        ],
        const SizedBox(height: 6),
        Text(
          '再生しながらモザイクをドラッグすると動きを記録します。'
          'ずれた所は、もう一度なぞるか、止めてドラッグすると直せます。',
          style: AppTheme.textCaption.copyWith(fontSize: 11, height: 1.4),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _MotionActionButton(
                icon: Icons.content_cut_rounded,
                label: 'ここから先を消す',
                enabled: hasMotionAhead && onClearMotionAfter != null,
                onTap: onClearMotionAfter,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _MotionActionButton(
                icon: Icons.delete_sweep_rounded,
                label: '動きを全部消す',
                enabled: hasMotion && onClearMotion != null,
                onTap: onClearMotion,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 動きの軌跡（線）をキャンバスに表示するかの切替
class _PathVisibilityToggle extends StatelessWidget {
  final bool shown;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _PathVisibilityToggle({
    required this.shown,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final color = shown ? AppTheme.accentBright : AppTheme.textMuted;
    return GestureDetector(
      onTap: enabled ? () => onChanged(!shown) : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        duration: AppTheme.animFast,
        opacity: enabled ? 1.0 : 0.35,
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: shown ? 0.18 : 0.08),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                shown ? Icons.timeline_rounded : Icons.visibility_off_rounded,
                size: 14,
                color: color,
              ),
              const SizedBox(width: 4),
              Text(
                shown ? '軌跡を表示中' : '軌跡を表示',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 動きを消す操作のボタン（Undo で戻せるため確認は挟まない）
class _MotionActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback? onTap;

  const _MotionActionButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const color = AppTheme.danger;
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        duration: AppTheme.animFast,
        opacity: enabled ? 1.0 : 0.35,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: enabled ? 0.18 : 0.1),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(
              color: color.withValues(alpha: enabled ? 0.55 : 0.25),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// レイヤーの表示範囲（太い帯）と、動きを記録済みの区間（細い線）を
/// 動画全体に対して示すバー。タップ・ドラッグでその時刻へ移動する
class _RangeBar extends StatelessWidget {
  final Duration startTime;
  final Duration endTime;
  final Duration currentTime;
  final Duration totalDuration;
  final (Duration, Duration)? motionRange;
  final ValueChanged<Duration>? onSeekTo;

  const _RangeBar({
    required this.startTime,
    required this.endTime,
    required this.currentTime,
    required this.totalDuration,
    required this.motionRange,
    required this.onSeekTo,
  });

  /// タップしやすいよう、帯よりずっと高い領域全体で操作を受ける
  static const double _height = 44;

  @override
  Widget build(BuildContext context) {
    final total = totalDuration.inMilliseconds.toDouble();
    if (total <= 0) return const SizedBox(height: _height);

    double pct(Duration d) => (d.inMilliseconds / total).clamp(0.0, 1.0);
    final motion = motionRange;

    return SizedBox(
      height: _height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          void seekAt(double dx) {
            final r = (dx / w).clamp(0.0, 1.0);
            onSeekTo?.call(Duration(milliseconds: (r * total).round()));
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: onSeekTo == null
                ? null
                : (d) => seekAt(d.localPosition.dx),
            onHorizontalDragUpdate: onSeekTo == null
                ? null
                : (d) => seekAt(d.localPosition.dx),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 動画全体のトラック
                Positioned(
                  left: 0,
                  right: 0,
                  top: 15,
                  child: Container(
                    height: 6,
                    decoration: BoxDecoration(
                      color: AppTheme.bgHover,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                // 表示範囲
                Positioned(
                  left: pct(startTime) * w,
                  top: 13,
                  child: Container(
                    width: ((pct(endTime) - pct(startTime)) * w).clamp(0.0, w),
                    height: 10,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [AppTheme.accent, AppTheme.accentBright],
                      ),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
                // 動きを記録済みの区間
                if (motion != null)
                  Positioned(
                    left: pct(motion.$1) * w,
                    top: 28,
                    child: Container(
                      width: ((pct(motion.$2) - pct(motion.$1)) * w).clamp(
                        2.0,
                        w,
                      ),
                      height: 3,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
                  ),
                // 現在位置
                Positioned(
                  left: pct(currentTime) * w - 1.5,
                  top: 6,
                  child: Container(
                    width: 3,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TimeBlock extends StatelessWidget {
  final String label;
  final Duration time;
  final Color color;
  final VoidCallback? onSetHere;

  const _TimeBlock({
    required this.label,
    required this.time,
    required this.color,
    required this.onSetHere,
  });

  String _format(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    final ms = (d.inMilliseconds % 1000) ~/ 100;
    return '$m:${s.toString().padLeft(2, '0')}.$ms';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spaceSm),
      decoration: BoxDecoration(
        color: AppTheme.bgTertiary.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(color: AppTheme.borderColor.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
              Text(label, style: AppTheme.textCaption.copyWith(fontSize: 10)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _format(time),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 6),
          GestureDetector(
            onTap: onSetHere,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                border: Border.all(color: color.withValues(alpha: 0.5)),
              ),
              // 幅が足りないとき（左パネル）は縮めて収める
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.my_location_rounded, size: 12, color: color),
                    const SizedBox(width: 4),
                    Text(
                      '今ここ',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SliderButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _SliderButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: AppTheme.bgTertiary,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: AppTheme.borderColor.withValues(alpha: 0.5),
          ),
        ),
        child: Icon(icon, size: 17, color: AppTheme.textSecondary),
      ),
    );
  }
}

/// 「内側 ⇄ 外側」を切り替える小さなトグルチップ
class _InvertToggle extends StatelessWidget {
  final bool isInverted;
  final VoidCallback onTap;

  const _InvertToggle({required this.isInverted, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = isInverted ? '外側' : '内側';
    final icon = isInverted
        ? Icons.filter_center_focus_rounded
        : Icons.center_focus_strong_rounded;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Tooltip(
        message: 'タップで内側⇄外側を切替',
        child: AnimatedContainer(
          duration: AppTheme.animFast,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: isInverted
                ? AppTheme.accent.withValues(alpha: 0.2)
                : AppTheme.bgHover.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(
              color: isInverted
                  ? AppTheme.accent.withValues(alpha: 0.6)
                  : AppTheme.borderColor.withValues(alpha: 0.5),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13,
                color: isInverted ? AppTheme.accentBright : AppTheme.textMuted,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: isInverted
                      ? AppTheme.accentBright
                      : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isSelected;
  final bool showLabel;
  final VoidCallback onTap;

  const _OptionChip({
    required this.label,
    required this.icon,
    this.showLabel = true,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: AppTheme.animFast,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.accent.withValues(alpha: 0.25)
              : AppTheme.bgTertiary,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: isSelected
                ? AppTheme.accent
                : AppTheme.borderColor.withValues(alpha: 0.5),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              size: 20,
              color: isSelected
                  ? AppTheme.accentBright
                  : AppTheme.textSecondary,
            ),
            if (showLabel) ...[
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? AppTheme.textPrimary
                      : AppTheme.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
