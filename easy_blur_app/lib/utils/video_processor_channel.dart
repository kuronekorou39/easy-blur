import 'package:flutter/services.dart';

/// ネイティブの動画処理（書き出しと、Android の顔検出）と通信するチャンネル。
///
/// MethodChannel はネイティブからの呼び出しを受けるハンドラを1つしか
/// 持てないため、書き出しと顔検出の進捗通知をここでまとめて受け、
/// メソッド名ごとに登録された受け口へ振り分ける
class VideoProcessorChannel {
  static const channel =
      MethodChannel('com.easyblur.easy_blur_app/video_processor');

  static final Map<String, void Function(dynamic arguments)> _listeners = {};
  static bool _handlerRegistered = false;

  /// ネイティブから [method] が呼ばれたときの受け口を登録する。
  /// 同じ [method] への再登録は上書きになる
  static void listen(String method, void Function(dynamic arguments) onCall) {
    _listeners[method] = onCall;
    if (_handlerRegistered) return;
    channel.setMethodCallHandler((call) async {
      _listeners[call.method]?.call(call.arguments);
    });
    _handlerRegistered = true;
  }
}
