import 'dart:ui';
import 'package:flutter/material.dart';
import '../utils/editor_layout.dart';
import '../utils/theme.dart';
import 'layer_side_panel.dart';

/// レイヤー一覧を画面の下に出すシート
/// - 折りたたみ時: ヘッダー（レイヤー数、追加ボタン）のみ
/// - 展開時: レイヤーリスト表示（追加はリスト末尾のボタンで行う）
class EditorBottomSheet extends StatefulWidget {
  final int layerCount;
  final VoidCallback onAdd;

  /// 顔の自動検出（対応していない場合は null でボタンを出さない）
  final VoidCallback? onDetectFaces;

  /// 開いているときの高さ（画面下端の余白を除く）
  final double openHeight;

  /// 開いたまま固定するか（タブレット）。false なら開閉できるシート
  final bool docked;

  /// レイヤー一覧（LayerPanel）
  final Widget child;

  const EditorBottomSheet({
    super.key,
    required this.layerCount,
    required this.onAdd,
    this.onDetectFaces,
    required this.openHeight,
    this.docked = false,
    required this.child,
  });

  @override
  State<EditorBottomSheet> createState() => _EditorBottomSheetState();
}

class _EditorBottomSheetState extends State<EditorBottomSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expandCtrl;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
      vsync: this,
      duration: AppTheme.animNormal,
      value: 0,
    );
  }

  @override
  void dispose() {
    _expandCtrl.dispose();
    super.dispose();
  }

  bool get _docked => widget.docked;

  /// 横に広い画面で、一覧が間延びしないようにする
  Widget _limitWidth(Widget child) => Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: EditorLayout.contentMaxWidth),
          child: child,
        ),
      );

  void _toggleExpand() {
    setState(() {
      _expanded = !_expanded;
      if (_expanded) {
        _expandCtrl.forward();
      } else {
        _expandCtrl.reverse();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final collapsedHeight = 68.0 + bottomInset;
    final expandedHeight = widget.openHeight + bottomInset;

    return AnimatedBuilder(
      animation: _expandCtrl,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_expandCtrl.value);
        final height = _docked
            ? expandedHeight
            : collapsedHeight + (expandedHeight - collapsedHeight) * t;
        return SizedBox(
          height: height,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppTheme.sheetRadius),
            ),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: Container(
                decoration: BoxDecoration(
                  color: AppTheme.sheetBackground.withValues(alpha: 0.94),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(AppTheme.sheetRadius),
                  ),
                  border: Border(
                    top: BorderSide(
                      color: AppTheme.borderLight.withValues(alpha: 0.6),
                      width: 0.5,
                    ),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.4),
                      blurRadius: 28,
                      offset: const Offset(0, -8),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    if (_docked)
                      const SizedBox(height: AppTheme.spaceMd)
                    else
                      _buildHandle(),
                    _limitWidth(_buildHeader()),
                    if (_docked || _expanded)
                      Expanded(
                        // 開閉の途中でも開ききったときの高さで組み、
                        // はみ出す分は隠す
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final contentHeight =
                                constraints.maxHeight + expandedHeight - height;
                            return ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topCenter,
                                minHeight: contentHeight,
                                maxHeight: contentHeight,
                                child: _limitWidth(widget.child),
                              ),
                            );
                          },
                        ),
                      ),
                    SizedBox(height: bottomInset > 0 ? bottomInset : 0),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHandle() {
    return GestureDetector(
      onTap: _toggleExpand,
      onVerticalDragUpdate: (details) {
        if (details.primaryDelta != null) {
          if (details.primaryDelta! > 5 && _expanded) {
            _toggleExpand();
          } else if (details.primaryDelta! < -5 && !_expanded) {
            _toggleExpand();
          }
        }
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppTheme.textMuted.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spaceLg,
        2,
        AppTheme.spaceSm,
        AppTheme.spaceSm,
      ),
      child: SizedBox(
        // 開閉でボタンが入れ替わっても高さを変えない
        height: 36,
        child: Row(
          children: [
            Icon(
              Icons.layers_rounded,
              size: 16,
              color: widget.layerCount == 0
                  ? AppTheme.textMuted
                  : AppTheme.accentBright,
            ),
            const SizedBox(width: 6),
            if (widget.layerCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.bgHover,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${widget.layerCount}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
            const Spacer(),
            if (!_docked && (_expanded || widget.layerCount > 0))
              GestureDetector(
                onTap: _toggleExpand,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.bgHover.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_expanded ? '閉じる' : '開く', style: AppTheme.textCaption),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        duration: AppTheme.animFast,
                        turns: _expanded ? 0.5 : 0.0,
                        child: Icon(
                          Icons.keyboard_arrow_up_rounded,
                          size: 16,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(width: 6),
            if (widget.onDetectFaces != null) ...[
              DetectFacesButton(onTap: widget.onDetectFaces!),
              const SizedBox(width: 6),
            ],
            // リストが見えないときだけ、ここから追加できるようにする
            if (!_docked && !_expanded) _AddButton(onTap: widget.onAdd),
          ],
        ),
      ),
    );
  }
}

class _AddButton extends StatefulWidget {
  final VoidCallback onTap;
  const _AddButton({required this.onTap});

  @override
  State<_AddButton> createState() => _AddButtonState();
}

class _AddButtonState extends State<_AddButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
    );
    _scale = Tween(
      begin: 1.0,
      end: 0.9,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _ctrl.forward(),
      onTapUp: (_) {
        _ctrl.reverse();
        widget.onTap();
      },
      onTapCancel: () => _ctrl.reverse(),
      child: ScaleTransition(
        scale: _scale,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.accent,
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            boxShadow: [
              BoxShadow(
                color: AppTheme.accent.withValues(alpha: 0.45),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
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
    );
  }
}
