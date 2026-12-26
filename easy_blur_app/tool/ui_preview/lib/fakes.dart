import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat, PictureRecorder;

import 'package:easy_blur_app/utils/video_processor_channel.dart';
import 'package:file/memory.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'scene.dart';

/// 端末の機能（ファイル・動画の再生・ネイティブ処理）を、ブラウザーの中だけで
/// 動く見本に差し替える。画面のコードはアプリのものをそのまま使う

const documentsPath = '/documents';
const cachePath = '/cache';

/// 見本の動画。キーはファイル名
final Map<String, SampleVideo> sampleVideos = {};

/// [path] はファイルのパスか file: の URL
SampleVideo videoAt(String path) {
  final file = path.startsWith('file:') ? Uri.parse(path).toFilePath() : path;
  return sampleVideos[p.basename(file)]!;
}

/// 端末内のファイルの代わりに、メモリ上のファイルを使わせる。
/// テストを Windows で動かすときは、アプリが組み立てるパスの区切りが \\ になる
final class MemoryFiles extends IOOverrides {
  static final _windows = p.style == p.Style.windows;

  final fs = MemoryFileSystem(
      style: _windows ? FileSystemStyle.windows : FileSystemStyle.posix);

  String _native(String path) => _windows ? p.windows.normalize(path) : path;

  @override
  File createFile(String path) => fs.file(_native(path));

  @override
  Directory createDirectory(String path) => fs.directory(_native(path));

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) =>
      fs.type(path, followLinks: followLinks);

  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      fs.typeSync(path, followLinks: followLinks);
}

class FakePathProvider extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;

  @override
  Future<String?> getTemporaryPath() async => cachePath;
}

/// 「新しい動画を編集」で選んだことにするファイル
class FakeFilePicker extends FilePicker {
  int _count = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final name = '新しい動画_${++_count}.mp4';
    sampleVideos[name] =
        const SampleVideo(Size(1080, 1920), Duration(seconds: 30));
    final file = File('$cachePath/$name');
    await file.create(recursive: true);
    return FilePickerResult([_PickedFile(name, file.path)]);
  }
}

/// 元のクラスはブラウザー上でパスを返さない（例外になる）ため、差し替える
class _PickedFile extends PlatformFile {
  @override
  final String path;
  _PickedFile(String name, this.path) : super(name: name, size: 0);
}

class FakeImagePicker extends ImagePickerPlatform {
  final Uint8List image;
  int _count = 0;
  FakeImagePicker(this.image);

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    final file = File('$cachePath/新しい画像_${++_count}.png');
    await file.create(recursive: true);
    await file.writeAsBytes(image);
    return XFile(file.path);
  }
}

/// 再生位置を時計で進めるだけのプレーヤー
class _Player {
  final SampleVideo video;
  final events = StreamController<VideoEvent>();
  final _watch = Stopwatch();
  Duration _base = Duration.zero;
  double _speed = 1;
  Timer? _end;

  _Player(this.video);

  Duration get position {
    final p = _base + _watch.elapsed * _speed;
    return p > video.duration ? video.duration : p;
  }

  void _rebase(Duration p) {
    _base = p;
    _watch.reset();
    _end?.cancel();
    if (!_watch.isRunning) return;
    _end = Timer((video.duration - p) * (1 / _speed), () {
      pause();
      events.add(VideoEvent(eventType: VideoEventType.completed));
    });
  }

  void play() {
    _watch.start();
    _rebase(position);
    _notify(true);
  }

  void pause() {
    final p = position;
    _watch.stop();
    _rebase(p);
    _notify(false);
  }

  void seek(Duration p) => _rebase(p);

  void setSpeed(double speed) {
    final p = position;
    _speed = speed;
    _rebase(p);
  }

  void _notify(bool playing) => events.add(VideoEvent(
      eventType: VideoEventType.isPlayingStateUpdate, isPlaying: playing));

  void dispose() {
    _end?.cancel();
    events.close();
  }
}

class FakeVideoPlayer extends VideoPlayerPlatform {
  final _players = <int, _Player>{};
  int _nextId = 1;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final player = _Player(videoAt(options.dataSource.uri!));
    final id = _nextId++;
    _players[id] = player;
    player.events.add(VideoEvent(
      eventType: VideoEventType.initialized,
      duration: player.video.duration,
      size: player.video.size,
      rotationCorrection: 0,
    ));
    return id;
  }

  @override
  Future<void> dispose(int playerId) async =>
      _players.remove(playerId)?.dispose();

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _players[playerId]!.events.stream;

  @override
  Future<void> play(int playerId) async => _players[playerId]!.play();

  @override
  Future<void> pause(int playerId) async => _players[playerId]!.pause();

  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      _players[playerId]!.seek(position);

  @override
  Future<Duration> getPosition(int playerId) async =>
      _players[playerId]?.position ?? Duration.zero;

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async =>
      _players[playerId]!.setSpeed(speed);

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      _SceneView(player: _players[options.playerId]!);
}

class _SceneView extends StatefulWidget {
  final _Player player;
  const _SceneView({required this.player});

  @override
  State<_SceneView> createState() => _SceneViewState();
}

class _SceneViewState extends State<_SceneView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) {
    final now = widget.player.position;
    if (now != _shown) setState(() => _shown = now);
  })..start();
  Duration? _shown;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.infinite,
        isComplex: true,
        painter: _ScaledScene(
            widget.player.video.size, (_shown ?? Duration.zero).inMicroseconds / 1e6),
      );

  @override
  void initState() {
    super.initState();
    _ticker;
  }
}

/// 動画の大きさで描いた絵を、表示する大きさに縮める
class _ScaledScene extends CustomPainter {
  final Size media;
  final double seconds;
  const _ScaledScene(this.media, this.seconds);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / media.width, size.height / media.height);
    ScenePainter(seconds).paint(canvas, media);
  }

  @override
  bool shouldRepaint(_ScaledScene old) =>
      old.seconds != seconds || old.media != media;
}

/// ネイティブ側の処理の代わりに答える
class PreviewBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() =>
      _FakeMessenger(super.createBinaryMessenger());
}

class _FakeMessenger implements BinaryMessenger {
  static const _codec = StandardMethodCodec();

  final BinaryMessenger _real;
  final _handlers = <String, MessageHandler?>{};
  bool _scanCancelled = false;

  _FakeMessenger(this._real);

  late final Map<String, Future<Object?> Function(MethodCall)> _fakes = {
    VideoProcessorChannel.channel.name: _processVideo,
    'gal': (call) async => call.method.endsWith('Access') ? true : null,
    'plugins.justsoft.xyz/video_thumbnail': (call) =>
        _thumbnail((call.arguments as Map)['video'] as String),
    'plugins.flutter.io/url_launcher': (_) async => true,
  };

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final fake = _fakes[channel];
    if (fake == null) return _real.send(channel, message);
    return () async {
      try {
        return _codec
            .encodeSuccessEnvelope(await fake(_codec.decodeMethodCall(message)));
      } on PlatformException catch (e) {
        return _codec.encodeErrorEnvelope(code: e.code, message: e.message);
      }
    }();
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    _handlers[channel] = handler;
    _real.setMessageHandler(channel, handler);
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data,
          PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _real.handlePlatformMessage(channel, data, callback);

  void _notify(String method, Object? arguments) =>
      _handlers[VideoProcessorChannel.channel.name]
          ?.call(_codec.encodeMethodCall(MethodCall(method, arguments)));

  Future<Object?> _processVideo(MethodCall call) async {
    switch (call.method) {
      case 'cancelFaceScan':
        _scanCancelled = true;
        return null;
      case 'scanFaces':
        return _scanFaces(call.arguments as Map);
      case 'processVideo':
        final args = call.arguments as Map;
        for (int i = 1; i <= 50; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          _notify('onProgress', i / 50);
        }
        final out = File(args['outputPath'] as String);
        await out.create(recursive: true);
        return out.path;
    }
    throw MissingPluginException();
  }

  /// 見本の人物の位置を、検出結果の形で返す。経過の数字は動画の長さに
  /// 応じた実際のコマ数で進めるが、待ち時間は数秒に縮める
  Future<Object?> _scanFaces(Map<dynamic, dynamic> args) async {
    _scanCancelled = false;
    final video = videoAt(args['inputPath'] as String);
    final interval = (args['intervalMs'] as num).toInt();
    final total = (video.duration.inMilliseconds - 1) ~/ interval + 1;
    const steps = 80;
    for (int i = 1; i <= steps; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (_scanCancelled) {
        throw PlatformException(code: 'FACE_SCAN_CANCELLED');
      }
      final n = total * i ~/ steps;
      _notify('onFaceScanProgress', {
        'processed': n,
        'total': total,
        'timeMs': (n - 1) * interval,
        'faceCount': people.length,
      });
    }
    // 長い動画では先頭だけ返す（結果の量で画面が重くならないように）
    final count = math.min(total, 60 * 1000 ~/ interval);
    return [
      for (int i = 0; i < count; i++)
        {
          'timeMs': i * interval,
          'faces': [
            for (final p in people)
              () {
                final r = p.faceAt(video.size, i * interval / 1000);
                return {
                  'cx': r.center.dx,
                  'cy': r.center.dy,
                  'w': r.width,
                  'h': r.height,
                };
              }(),
          ],
        },
    ];
  }

  Future<Uint8List> _thumbnail(String path) =>
      renderScene(videoAt(path).size, maxSide: 640);
}

/// 見本の映像の1コマを PNG にする
Future<Uint8List> renderScene(Size size, {double? maxSide}) async {
  final scale = maxSide == null ? 1.0 : maxSide / size.longestSide;
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  const ScenePainter(1).paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
      math.max(1, (size.width * scale).round()),
      math.max(1, (size.height * scale).round()));
  final bytes = await image.toByteData(format: ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}
