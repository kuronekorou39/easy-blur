import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'face_track_builder.dart';
import 'video_processor_channel.dart';

/// 顔検出が [FaceScanner.cancel] で中断されたことを表す
class FaceScanCancelledException implements Exception {
  const FaceScanCancelledException();

  @override
  String toString() => '顔検出はキャンセルされました';
}

/// Android ネイティブ (Kotlin + ML Kit) で動画内の顔を検出する。
/// 検出は端末内で行い、動画を外部へ送らない
class FaceScanner {
  static const _channel = VideoProcessorChannel.channel;

  /// ネイティブ側が返すキャンセル時のエラーコード
  static const _cancelledCode = 'FACE_SCAN_CANCELLED';

  /// サンプリング間隔の既定値。短いほど動きに追従するが検出に時間がかかる
  static const Duration defaultInterval = Duration(milliseconds: 200);

  static final _progressController = StreamController<double>.broadcast();
  static bool _listenerRegistered = false;

  /// 顔検出に対応しているプラットフォームか
  static bool get isSupported => Platform.isAndroid;

  static void _registerListener() {
    if (_listenerRegistered) return;
    VideoProcessorChannel.listen('onFaceScanProgress', (arguments) {
      _progressController.add((arguments as num).toDouble());
    });
    _listenerRegistered = true;
  }

  /// 動画を [interval] ごとに調べ、各時刻の顔の位置を返す。
  ///
  /// [videoSize] は表示座標系（回転補正後）のサイズで、返る矩形も同じ座標系。
  /// 顔が無かった時刻も空のサンプルとして含まれる。
  /// [cancel] で中断されると [FaceScanCancelledException] を投げる。
  /// Android 以外では [UnsupportedError] を投げる
  static Future<List<FaceSample>> scan({
    required String videoPath,
    required Size videoSize,
    Duration interval = defaultInterval,
    ValueChanged<double>? onProgress,
  }) async {
    if (!isSupported) {
      throw UnsupportedError('顔の自動検出は Android のみ対応しています');
    }
    _registerListener();

    StreamSubscription<double>? sub;
    if (onProgress != null) {
      sub = _progressController.stream.listen(onProgress);
    }

    try {
      final result = await _channel.invokeListMethod<dynamic>('scanFaces', {
        'inputPath': videoPath,
        'intervalMs': interval.inMilliseconds,
        'videoWidth': videoSize.width.round(),
        'videoHeight': videoSize.height.round(),
      });
      return [
        for (final sample in result ?? const [])
          _parseSample(sample as Map<dynamic, dynamic>),
      ];
    } on PlatformException catch (e) {
      if (e.code == _cancelledCode) throw const FaceScanCancelledException();
      rethrow;
    } finally {
      await sub?.cancel();
    }
  }

  /// 実行中の [scan] を中断する。実行中でなければ何もしない
  static Future<void> cancel() async {
    if (!isSupported) return;
    await _channel.invokeMethod<void>('cancelFaceScan');
  }

  static FaceSample _parseSample(Map<dynamic, dynamic> sample) {
    return FaceSample(
      time: Duration(milliseconds: (sample['timeMs'] as num).toInt()),
      faces: [
        for (final face in sample['faces'] as List<dynamic>)
          Rect.fromCenter(
            center: Offset(
              ((face as Map<dynamic, dynamic>)['cx'] as num).toDouble(),
              (face['cy'] as num).toDouble(),
            ),
            width: (face['w'] as num).toDouble(),
            height: (face['h'] as num).toDouble(),
          ),
      ],
    );
  }
}
