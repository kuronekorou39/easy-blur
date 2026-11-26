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
}
