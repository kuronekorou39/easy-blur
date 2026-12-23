import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:easy_blur_app/models/mosaic_layer.dart';

void main() {
  test('getStateAt は経路・基準のキーフレームを時刻で線形補間する', () {
    final layer = MosaicLayer(
      id: 'test',
      name: 'テストレイヤー',
    );
    layer.addPathKeyframe(
      PathPoint(time: Duration.zero, position: const Offset(0, 0)),
    );
    layer.addPathKeyframe(
      PathPoint(
          time: const Duration(seconds: 1), position: const Offset(100, 100)),
    );
    layer.addStyleKeyframe(
      StylePoint(
        time: Duration.zero,
        size: const Size(10, 10),
        rotation: 0.0,
        intensity: 10.0,
      ),
    );
    layer.addStyleKeyframe(
      StylePoint(
        time: const Duration(seconds: 1),
        size: const Size(20, 20),
        rotation: 90.0,
        intensity: 30.0,
      ),
    );

    final state = layer.getStateAt(const Duration(milliseconds: 500));

    expect(state.position, const Offset(50, 50));
    expect(state.size, const Size(15, 15));
    expect(state.rotation, 45.0);
    expect(state.intensity, 20.0);
  });

  MosaicLayer movingLayer() {
    final layer = MosaicLayer(id: 'test', name: 'テストレイヤー');
    for (final (sec, x) in [(0, 0.0), (1, 100.0), (2, 200.0)]) {
      layer.addPathKeyframe(
        PathPoint(time: Duration(seconds: sec), position: Offset(x, 0)),
      );
    }
    return layer;
  }

  test('clearMotionAfter は指定時刻より後の動きを消し、その位置で止める', () {
    final layer = movingLayer();

    layer.clearMotionAfter(const Duration(milliseconds: 1500));

    expect(layer.pathKeyframes.map((p) => p.time.inMilliseconds),
        [0, 1000, 1500]);
    expect(layer.positionAt(const Duration(milliseconds: 1500)),
        const Offset(150, 0));
    expect(layer.positionAt(const Duration(seconds: 2)), const Offset(150, 0));
    expect(layer.positionAt(const Duration(milliseconds: 500)),
        const Offset(50, 0));
  });

  test('clearMotion は動きを消して指定時刻の位置で固定する', () {
    final layer = movingLayer();

    layer.clearMotion(const Duration(milliseconds: 500));

    expect(layer.hasMotion, isFalse);
    expect(layer.positionAt(Duration.zero), const Offset(50, 0));
    expect(layer.positionAt(const Duration(seconds: 2)), const Offset(50, 0));
  });

  test('fromJson は複数の基準を先頭の1つに集約する', () {
    final layer = movingLayer();
    for (final (sec, side) in [(0, 10.0), (1, 30.0)]) {
      layer.addStyleKeyframe(
        StylePoint(time: Duration(seconds: sec), size: Size(side, side)),
      );
    }

    final restored = MosaicLayer.fromJson(layer.toJson());

    expect(restored.styleKeyframes, hasLength(1));
    expect(restored.getStateAt(const Duration(seconds: 1)).size,
        const Size(10, 10));
    expect(restored.pathKeyframes, hasLength(3));
  });

  test('種類を変えると、強度はその種類の上限に収まる', () {
    final layer = movingLayer();
    layer.addStyleKeyframe(StylePoint(
      time: Duration.zero,
      size: const Size(10, 10),
      intensity: MosaicLayer.maxIntensityOf(MosaicType.pixelate),
    ));

    layer.changeType(MosaicType.blur);

    expect(layer.type, MosaicType.blur);
    expect(layer.styleKeyframes.single.intensity,
        MosaicLayer.maxIntensityOf(MosaicType.blur));
  });
}
