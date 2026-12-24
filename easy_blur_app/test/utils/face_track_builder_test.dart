import 'dart:ui';

import 'package:easy_blur_app/models/models.dart';
import 'package:easy_blur_app/utils/face_track_builder.dart';
import 'package:flutter_test/flutter_test.dart';

const _videoSize = Size(1920, 1080);
const _interval = Duration(milliseconds: 200);

/// 同じ軌跡として繋がる、連続した検出抜けの数の上限
final _maxMissed =
    FaceTrackBuilder.maxGap.inMicroseconds ~/ _interval.inMicroseconds - 1;
const _videoDuration = Duration(seconds: 10);

Rect _face(double cx, double cy, {double w = 100, double h = 120}) =>
    Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);

FaceSample _sample(int index, List<Rect> faces) =>
    FaceSample(time: _interval * index, faces: faces);

List<MosaicLayer> _build(
  List<FaceSample> samples, {
  Size videoSize = _videoSize,
  Duration videoDuration = _videoDuration,
}) =>
    FaceTrackBuilder.build(
      samples: samples,
      videoSize: videoSize,
      videoDuration: videoDuration,
    );

void main() {
  group('FaceTrackBuilder.build', () {
    test('検出が無ければレイヤーを作らない', () {
      expect(_build([]), isEmpty);
      expect(_build([for (int i = 0; i < 5; i++) _sample(i, [])]), isEmpty);
    });

    test('1人が動く: 1レイヤーになり、経路が顔の中心を通る', () {
      // 右へ進み、途中で下へ折れる
      final centers = [
        for (int i = 0; i <= 5; i++) Offset(300.0 + i * 40, 400),
        for (int i = 1; i <= 5; i++) Offset(500, 400.0 + i * 40),
      ];
      final layers = _build([
        for (int i = 0; i < centers.length; i++)
          _sample(i + 5, [_face(centers[i].dx, centers[i].dy)]),
      ]);

      expect(layers, hasLength(1));
      final layer = layers.single;
      expect(layer.name, '顔 1');
      expect(layer.type, MosaicType.pixelate);
      expect(layer.shape, MosaicShape.ellipse);
      expect(layer.styleKeyframes, hasLength(1));
      expect(layer.hasContent, isTrue);

      // 等速の直線2本なので、間引き後は始点・折れ点・終点だけが残る
      expect(layer.pathKeyframes, hasLength(3));
      for (int i = 0; i < centers.length; i++) {
        final actual = layer.positionAt(_interval * (i + 5));
        expect((actual - centers[i]).distance, lessThan(0.001));
      }
    });

    test('2人が同時に映る: 別々のレイヤーになる', () {
      final layers = _build([
        for (int i = 0; i < 10; i++)
          _sample(i, [
            _face(300.0 + i * 20, 300),
            _face(1500.0 - i * 20, 700),
          ]),
      ]);

      expect(layers, hasLength(2));
      expect(layers.map((l) => l.name), ['顔 1', '顔 2']);
      expect(layers.map((l) => l.id).toSet(), hasLength(2));

      final last = _interval * 9;
      final ends = layers.map((l) => l.positionAt(last)).toList();
      expect(ends, containsAll([const Offset(480, 300), const Offset(1320, 700)]));
      // それぞれの軌跡が相手側へ飛んでいない
      for (final layer in layers) {
        final startY = layer.positionAt(Duration.zero).dy;
        expect(layer.positionAt(last).dy, startY);
      }
    });

    test('検出順が入れ替わっても人物ごとに繋がる', () {
      final layers = _build([
        for (int i = 0; i < 6; i++)
          _sample(i, [
            if (i.isEven) ...[_face(300, 300), _face(1500, 700)],
            if (i.isOdd) ...[_face(1500, 700), _face(300, 300)],
          ]),
      ]);

      expect(layers, hasLength(2));
      for (final layer in layers) {
        // 動いていないので1点（始点と終点）に間引かれ、位置は一定
        expect(layer.positionAt(Duration.zero),
            layer.positionAt(_interval * 5));
      }
    });

    test('途中で数サンプル検出が抜けても同じ軌跡として繋ぐ', () {
      final missed = {4, 5, 6};
      expect(missed.length, _maxMissed);
      final layers = _build([
        for (int i = 0; i < 12; i++)
          _sample(i, [if (!missed.contains(i)) _face(400.0 + i * 10, 500)]),
      ]);

      expect(layers, hasLength(1));
      final layer = layers.single;
      expect(layer.startTime, Duration.zero);
      expect(layer.endTime, _interval * 12);
      // 抜けた区間は前後の検出から補間される
      expect(layer.positionAt(_interval * 5).dx, closeTo(450, 0.001));
    });

    test('許容数を超えて検出が抜けたら別の軌跡にする', () {
      final layers = _build([
        for (int i = 0; i < 4; i++) _sample(i, [_face(400, 500)]),
        for (int i = 4; i < 4 + _maxMissed + 1; i++)
          _sample(i, []),
        for (int i = 8; i < 12; i++) _sample(i, [_face(400, 500)]),
      ]);

      expect(layers, hasLength(2));
      expect(layers[0].endTime, _interval * 4);
      expect(layers[1].startTime, _interval * 7);
    });

    test('単発の誤検出は捨てる', () {
      final layers = _build([
        for (int i = 0; i < 10; i++)
          _sample(i, [
            _face(400, 500),
            // 離れた場所に、最小検出回数に満たない回数だけ現れる
            if (i >= 3 && i < 3 + FaceTrackBuilder.minDetections - 1)
              _face(1600, 200),
          ]),
      ]);

      expect(layers, hasLength(1));
      expect(layers.single.positionAt(_interval * 3), const Offset(400, 500));
    });

    test('大きさが違いすぎる近くの検出は同じ顔にしない', () {
      final layers = _build([
        for (int i = 0; i < 6; i++) _sample(i, [_face(400, 500)]),
        // 同じ位置だが面積が大きく違う
        _sample(6, [_face(400, 500, w: 20, h: 24)]),
      ]);

      expect(layers, hasLength(1));
      expect(layers.single.endTime, _interval * 6);
    });

    test('サイズは軌跡中の最大値に余白を掛けた値になる', () {
      final layers = _build([
        _sample(0, [_face(500, 500, w: 100, h: 120)]),
        _sample(1, [_face(500, 500, w: 140, h: 130)]),
        _sample(2, [_face(500, 500, w: 120, h: 160)]),
        _sample(3, [_face(500, 500, w: 110, h: 125)]),
      ]);

      final size = layers.single.styleKeyframes.single.size;
      expect(size.width, closeTo(140 * FaceTrackBuilder.sizeMargin, 0.001));
      expect(size.height, closeTo(160 * FaceTrackBuilder.sizeMargin, 0.001));
    });

    test('粗さは顔の大きさに合わせる', () {
      MosaicLayer build(double faceWidth) => _build(
            [
              for (int i = 0; i < 4; i++)
                _sample(i, [_face(960, 540, w: faceWidth, h: faceWidth)]),
            ],
          ).single;
      double block(MosaicLayer layer) =>
          layer.styleKeyframes.single.intensity *
          MosaicLayer.pixelBlockPerIntensity;

      for (final width in [120.0, 300.0, 1000.0]) {
        expect(width / block(build(width)),
            closeTo(FaceTrackBuilder.blocksPerFace, 0.001));
      }
      // 小さい顔でも、手で追加したときの初期値より細かくしない
      expect(build(30).styleKeyframes.single.intensity,
          StylePoint.defaultIntensity);
    });

    test('サンプルの間に顔の幅より大きく動いても繋ぐ', () {
      final layers = _build([
        for (int i = 0; i < 5; i++) _sample(i, [_face(300.0 + i * 180, 500)]),
      ]);

      expect(layers, hasLength(1));
      expect(layers.single.positionAt(_interval * 4), const Offset(1020, 500));
    });

    test('サイズは動画サイズに対する上限を超えない', () {
      const small = Size(320, 240);
      final layers = _build(
        [
          for (int i = 0; i < 4; i++)
            _sample(i, [_face(160, 120, w: 400, h: 300)]),
        ],
        videoSize: small,
      );

      expect(layers.single.styleKeyframes.single.size,
          small * FaceTrackBuilder.maxSizeRatio);
    });

    test('時間範囲は最初と最後の検出に余白の時間を足した範囲', () {
      final layers = _build([
        for (int i = 0; i < 20; i++)
          _sample(i, [if (i >= 5 && i <= 10) _face(500, 500)]),
      ]);

      final layer = layers.single;
      expect(layer.startTime, _interval * 4);
      expect(layer.endTime, _interval * 11);
    });

    test('時間範囲は 0〜動画の長さに収める', () {
      const duration = Duration(milliseconds: 900);
      final layers = _build(
        [for (int i = 0; i < 5; i++) _sample(i, [_face(500, 500)])],
        videoDuration: duration,
      );

      final layer = layers.single;
      expect(layer.startTime, Duration.zero);
      expect(layer.endTime, duration);
    });

    test('レイヤーは出現順に並ぶ', () {
      final layers = _build([
        for (int i = 0; i < 12; i++)
          _sample(i, [
            if (i >= 6) _face(1500, 700),
            if (i >= 2 && i < 8) _face(300, 300),
          ]),
      ]);

      expect(layers, hasLength(2));
      expect(layers[0].positionAt(Duration.zero), const Offset(300, 300));
      expect(layers[1].positionAt(Duration.zero), const Offset(1500, 700));
    });

    test('同時に映る顔は、粗いモザイクほど後ろ（上）に並ぶ', () {
      final layers = _build([
        for (int i = 0; i < 20; i++)
          _sample(i, [
            if (i < 8) _face(500, 500, w: 600, h: 600),
            if (i >= 4 && i < 12) _face(1500, 300, w: 200, h: 200),
            // 大きい顔が消えてから現れる
            if (i >= 14) _face(300, 900),
          ]),
      ]);

      expect(layers.map((l) => l.positionAt(l.startTime)), const [
        Offset(1500, 300),
        Offset(500, 500),
        Offset(300, 900),
      ]);
    });

    test('時刻順でないサンプルも時刻順に処理する', () {
      final samples = [
        for (int i = 0; i < 6; i++) _sample(i, [_face(300.0 + i * 30, 300)]),
      ];
      final layers = _build(samples.reversed.toList());

      expect(layers, hasLength(1));
      expect(layers.single.positionAt(Duration.zero), const Offset(300, 300));
      expect(layers.single.positionAt(_interval * 5), const Offset(450, 300));
    });
  });
}
