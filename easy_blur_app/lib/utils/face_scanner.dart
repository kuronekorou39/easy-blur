import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'face_track_builder.dart';
import 'video_processor_channel.dart';

/// 顔検出が [FaceScanner.cancel] で中断されたことを表す
class FaceScanCancelledException implements Exception {
  const FaceScanCancelledException();

  @override
  String toString() => '顔検出はキャンセルされました';
}

/// 顔検出の途中経過（1コマ調べるごとに届く）
class FaceScanProgress {
  /// 調べ終えたコマ数
  final int processed;

  /// 調べるコマの総数
  final int total;

  /// いま調べたコマの動画内の時刻
  final Duration time;

  /// いま調べたコマで見つかった顔の数
  final int faceCount;

  const FaceScanProgress({
    required this.processed,
    required this.total,
    required this.time,
    required this.faceCount,
  });

  double get fraction => total > 0 ? processed / total : 0;
}

/// ネイティブ側（Android は ML Kit、iOS は Vision）で動画内の顔を検出する。
/// 検出は端末内で行い、動画を外部へ送らない
class FaceScanner {
  static const _channel = VideoProcessorChannel.channel;

  /// ネイティブ側が返すキャンセル時のエラーコード
  static const _cancelledCode = 'FACE_SCAN_CANCELLED';

  /// サンプリング間隔の既定値。短いほど動きに追従するが検出に時間がかかる。
  /// 30fps の動画で2コマに1回。これより粗いと、カメラを振ったときなどに
  /// 一瞬だけ映る顔を取りこぼしやすい
  static const Duration defaultInterval = Duration(milliseconds: 67);

  static final _progressController = StreamController<FaceScanProgress>.broadcast();
  static bool _listenerRegistered = false;

  /// 顔検出に対応しているプラットフォームか
  static bool get isSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static void _registerListener() {
    if (_listenerRegistered) return;
    VideoProcessorChannel.listen('onFaceScanProgress', (arguments) {
      final map = arguments as Map<dynamic, dynamic>;
      _progressController.add(
        FaceScanProgress(
          processed: (map['processed'] as num).toInt(),
          total: (map['total'] as num).toInt(),
          time: Duration(milliseconds: (map['timeMs'] as num).toInt()),
          faceCount: (map['faceCount'] as num).toInt(),
        ),
      );
    });
    _listenerRegistered = true;
  }

  /// 動画を [interval] ごとに調べ、各時刻の顔の位置を返す。
  ///
  /// [videoSize] は表示座標系（回転補正後）のサイズで、返る矩形も同じ座標系。
  /// 顔が無かった時刻も空のサンプルとして含まれる。
  /// [cancel] で中断されると [FaceScanCancelledException] を投げる。
  /// 対応していないプラットフォームでは [UnsupportedError] を投げる
  static Future<List<FaceSample>> scan({
    required String videoPath,
    required Size videoSize,
    Duration interval = defaultInterval,
    ValueChanged<FaceScanProgress>? onProgress,
  }) async {
    if (!isSupported) {
      throw UnsupportedError('顔の自動検出に対応していません');
    }
    _registerListener();

    StreamSubscription<FaceScanProgress>? sub;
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
