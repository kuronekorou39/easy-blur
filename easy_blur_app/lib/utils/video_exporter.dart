import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../models/models.dart';
import 'video_processor_channel.dart';

/// 動画の書き出しに失敗した理由。[toString] は画面にそのまま出せる文にする
class VideoExportException implements Exception {
  final String message;
  const VideoExportException(this.message);

  @override
  String toString() => message;
}

/// モザイクを焼き込んだ動画をネイティブ側で出力する。
/// Android は Kotlin + MediaCodec + OpenGL、iOS は Swift + AVFoundation + Metal
class VideoExporter {
  static const _channel = VideoProcessorChannel.channel;

  static final _progressController = StreamController<double>.broadcast();
  static bool _listenerRegistered = false;

  static void _registerListener() {
    if (_listenerRegistered) return;
    VideoProcessorChannel.listen('onProgress', (arguments) {
      _progressController.add((arguments as num).toDouble());
    });
    _listenerRegistered = true;
  }

  /// 動画書き出しを実行
  /// [videoSize] は表示座標系（回転補正後）のサイズ
  /// 返り値は出力ファイルパス
  static Future<String> export({
    required EditorProject project,
    required Size videoSize,
    required int rotationDegrees,
    ValueChanged<double>? onProgress,
  }) async {
    _registerListener();
    if (!project.isVideo) {
      throw const VideoExportException('動画ではありません');
    }

    final tempDir = await getTemporaryDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final outPath = p.join(tempDir.path, 'easy_blur_$timestamp.mp4');
    // 既存削除
    final outFile = File(outPath);
    if (await outFile.exists()) await outFile.delete();

    // レイヤー情報をJSON化（表示座標系、ピクセル単位）
    final layersJson = _buildLayersJson(project.layers, videoSize);

    StreamSubscription<double>? sub;
    if (onProgress != null) {
      sub = _progressController.stream.listen(onProgress);
    }

    try {
      final result = await _channel.invokeMethod<String>('processVideo', {
        'inputPath': project.mediaPath,
        'outputPath': outPath,
        'layersJson': layersJson,
        'videoWidth': videoSize.width.round(),
        'videoHeight': videoSize.height.round(),
        'rotationDegrees': rotationDegrees,
      });
      if (result == null || !await File(result).exists()) {
        throw const VideoExportException('出力ファイルが生成されませんでした');
      }
      return result;
    } on PlatformException catch (e) {
      debugPrint('動画の書き出しに失敗: $e');
      // 途中まで書いたファイルを残さない
      if (await outFile.exists()) await outFile.delete();
      throw VideoExportException(e.message ?? '原因を特定できませんでした');
    } finally {
      await sub?.cancel();
    }
  }

  static String _buildLayersJson(
      List<MosaicLayer> layers, Size videoSize) {
    final list = <Map<String, dynamic>>[];
    for (final l in layers) {
      if (!l.visible || !l.hasContent) continue;

      // 経路と基準は独立トラックだが、両者とも線形補間なので
      // 全キーフレーム時刻の合算点で状態を焼き込めば、ネイティブ側の
      // 従来形式（統合キーフレーム）でも完全に同じ補間結果になる
      final timesMs = SplayTreeSet<int>()
        ..addAll(l.pathKeyframes.map((p) => p.time.inMilliseconds))
        ..addAll(l.styleKeyframes.map((s) => s.time.inMilliseconds));
      final keyframes = timesMs.map((ms) {
        final state = l.getStateAt(Duration(milliseconds: ms));
        return {
          'timeMs': ms,
          'cx': state.position.dx,
          'cy': state.position.dy,
          'w': state.size.width,
          'h': state.size.height,
          'intensity': state.intensity,
          'rotation': state.rotation,
        };
      }).toList();

      // 表示範囲は前後に安全マージンを足して渡す。境界ちょうどで
      // 切ると数フレーム分だけモザイクが外れることがあるため
      final marginMs = MosaicLayer.activeMargin.inMilliseconds;
      list.add({
        'type': l.type.name,
        'shape': l.shape.name,
        'inverted': l.inverted,
        'fillColor': l.fillColor,
        'barAngle': l.barAngle,
        'startMs':
            (l.startTime.inMilliseconds - marginMs).clamp(0, 1 << 62),
        'endMs': l.endTime.inMilliseconds + marginMs,
        'keyframes': keyframes,
      });
    }
    return jsonEncode(list);
  }
}
