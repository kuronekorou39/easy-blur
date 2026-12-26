import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 見本の動画1本ぶんの設定
class SampleVideo {
  final Size size;
  final Duration duration;
  const SampleVideo(this.size, this.duration);
}

/// 見本の動画に映る人物。顔の位置は時刻から計算で決まる
class ScenePerson {
  final double phase;
  final double speed;
  final double x;
  final double y;

  /// 顔の幅（短辺に対する比率）
  final double scale;
  final Color skin;
  final Color clothes;
  const ScenePerson(this.phase, this.speed, this.x, this.y, this.scale,
      this.skin, this.clothes);

  Rect faceAt(Size size, double seconds) {
    final unit = size.shortestSide;
    final w = unit * scale;
    final swing = math.sin(seconds * speed + phase);
    return Rect.fromCenter(
      center: Offset(
        size.width * x + swing * unit * 0.18,
        size.height * y + math.cos(seconds * speed * 0.7 + phase) * unit * 0.05,
      ),
      width: w,
      height: w * 1.25,
    );
  }
}

const people = [
  ScenePerson(0, 0.55, 0.30, 0.42, 0.20, Color(0xFFE8B898), Color(0xFF3F6FA8)),
  ScenePerson(2.1, 0.4, 0.68, 0.46, 0.16, Color(0xFFF1CBA8), Color(0xFFB65A6A)),
];

/// 見本の動画の1コマを描く。写真の代わりなので、向き・時刻・細部
/// （モザイクで消えるかを見るための文字と格子）が分かる絵にする
class ScenePainter extends CustomPainter {
  final double seconds;
  const ScenePainter(this.seconds);

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8FB9D8), Color(0xFFDCE6E4), Color(0xFFA9B08A)],
          stops: [0, 0.55, 1],
        ).createShader(bounds),
    );

    // 奥の建物と窓。極端な縦横比でも全体に模様が出るよう、短辺を単位に並べる
    final wall = Paint()..color = const Color(0xFF6E7F8D);
    final window = Paint()..color = const Color(0xFFF3E3A7);
    final step = unit * 0.42;
    for (double y = unit * 0.2; y < size.height; y += step * 1.6) {
      for (double x = -step * 0.3; x < size.width; x += step) {
        final h = step * (0.7 + 0.3 * math.sin(x + y));
        final r = Rect.fromLTWH(x, y, step * 0.72, h);
        canvas.drawRect(r, wall);
        for (int i = 0; i < 3; i++) {
          for (int j = 0; j < 3; j++) {
            canvas.drawRect(
              Rect.fromLTWH(r.left + r.width * (0.14 + i * 0.27),
                  r.top + h * (0.12 + j * 0.28), r.width * 0.15, h * 0.15),
              window,
            );
          }
        }
      }
    }

    for (final p in people) {
      _person(canvas, p, p.faceAt(size, seconds));
    }

    final clock = Duration(milliseconds: (seconds * 1000).round());
    String two(int n) => n.toString().padLeft(2, '0');
    _text(
      canvas,
      '${clock.inHours}:${two(clock.inMinutes % 60)}:${two(clock.inSeconds % 60)}'
      '.${(clock.inMilliseconds % 1000) ~/ 100}',
      Offset(unit * 0.04, unit * 0.03),
      unit * 0.07,
    );
    _text(canvas, '${size.width.round()}×${size.height.round()}',
        Offset(unit * 0.04, size.height - unit * 0.1), unit * 0.05);
    canvas.restore();
  }

  void _person(Canvas canvas, ScenePerson p, Rect face) {
    final w = face.width;
    final body = RRect.fromRectAndCorners(
      Rect.fromCenter(
          center: Offset(face.center.dx, face.bottom + w * 1.5),
          width: w * 2.1,
          height: w * 2.8),
      topLeft: Radius.circular(w * 0.7),
      topRight: Radius.circular(w * 0.7),
    );
    canvas.drawRRect(body, Paint()..color = p.clothes);
    canvas.drawOval(face.inflate(w * 0.09).shift(Offset(0, -w * 0.07)),
        Paint()..color = const Color(0xFF3A2C26));
    canvas.drawOval(face, Paint()..color = p.skin);
    final ink = Paint()..color = const Color(0xFF2B2320);
    for (final dx in [-0.2, 0.2]) {
      canvas.drawCircle(
          face.center.translate(w * dx, -w * 0.05), w * 0.055, ink);
    }
    canvas.drawArc(
      Rect.fromCenter(
          center: face.center.translate(0, w * 0.2),
          width: w * 0.42,
          height: w * 0.3),
      0.2,
      math.pi - 0.4,
      false,
      ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.04,
    );
  }

  void _text(Canvas canvas, String text, Offset at, double fontSize) {
    TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          shadows: const [Shadow(blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )
      ..layout()
      ..paint(canvas, at);
  }

  @override
  bool shouldRepaint(ScenePainter old) => old.seconds != seconds;
}
