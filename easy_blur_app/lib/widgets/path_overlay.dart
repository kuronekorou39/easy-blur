import 'package:flutter/material.dart';
import '../models/models.dart';
import '../utils/theme.dart';

/// 選択中レイヤーの記録済みの動きを線で表示するオーバーレイ（表示のみ）。
/// 現在時刻より過去は薄く、未来は濃く描く。
/// 修正は点単位ではなく、その時刻へ移動してモザイクをドラッグし直す
class PathOverlay extends StatelessWidget {
  final List<PathPoint> pathKeyframes;
  final Rect videoRect;
  final double scale;
  final Duration currentTime;

  const PathOverlay({
    super.key,
    required this.pathKeyframes,
    required this.videoRect,
    required this.scale,
    required this.currentTime,
  });

  Offset _toCanvas(Offset videoPos) => Offset(
        videoRect.left + videoPos.dx * scale,
        videoRect.top + videoPos.dy * scale,
      );

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          size: Size.infinite,
          painter: _PathPainter(
            points: pathKeyframes.map((p) => _toCanvas(p.position)).toList(),
            times: pathKeyframes.map((p) => p.time).toList(),
            currentTime: currentTime,
          ),
        ),
      ),
    );
  }
}

/// 経路の折れ線。現在時刻より過去の区間は薄く描画する
class _PathPainter extends CustomPainter {
  final List<Offset> points;
  final List<Duration> times;
  final Duration currentTime;

  _PathPainter({
    required this.points,
    required this.times,
    required this.currentTime,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    final pastPaint = Paint()
      ..color = AppTheme.accent.withValues(alpha: 0.35)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final futurePaint = Paint()
      ..color = AppTheme.accentBright.withValues(alpha: 0.75)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (int i = 0; i < points.length - 1; i++) {
      final aMs = times[i].inMilliseconds;
      final bMs = times[i + 1].inMilliseconds;
      final curMs = currentTime.inMilliseconds;
      if (bMs <= curMs) {
        // 全区間が過去
        canvas.drawLine(points[i], points[i + 1], pastPaint);
      } else if (aMs >= curMs) {
        // 全区間が未来
        canvas.drawLine(points[i], points[i + 1], futurePaint);
      } else {
        // 現在時刻をまたぐ区間は分割して描画
        final t = bMs == aMs ? 0.0 : (curMs - aMs) / (bMs - aMs);
        final mid = Offset.lerp(points[i], points[i + 1], t)!;
        canvas.drawLine(points[i], mid, pastPaint);
        canvas.drawLine(mid, points[i + 1], futurePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PathPainter old) =>
      old.points != points ||
      old.times != times ||
      old.currentTime != currentTime;
}
