import 'package:flutter/material.dart';
import '../utils/theme.dart';

/// レイヤー一覧の末尾に置く、点線の追加ボタン。
/// 新しいレイヤーは一覧の末尾に入るので、押した場所に現れる
class AddLayerTile extends StatelessWidget {
  final VoidCallback onTap;

  const AddLayerTile({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: CustomPaint(
          painter: _DashedBorderPainter(
            color: AppTheme.accentBright.withValues(alpha: 0.55),
            radius: AppTheme.radiusMedium,
          ),
          child: const SizedBox(
            height: 52,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.add_rounded, size: 18, color: AppTheme.accentBright),
                SizedBox(width: 6),
                Text(
                  '追加',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.accentBright,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  static const double _dash = 5;
  static const double _gap = 4;
  static const double _strokeWidth = 1.2;

  final Color color;
  final double radius;

  const _DashedBorderPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth;
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(_strokeWidth / 2),
        Radius.circular(radius),
      ));
    for (final metric in outline.computeMetrics()) {
      for (double d = 0; d < metric.length; d += _dash + _gap) {
        canvas.drawPath(metric.extractPath(d, d + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}
