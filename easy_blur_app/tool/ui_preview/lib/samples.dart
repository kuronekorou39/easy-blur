import 'dart:io';
import 'dart:ui';

import 'package:easy_blur_app/models/models.dart';
import 'package:easy_blur_app/utils/face_track_builder.dart';
import 'package:easy_blur_app/utils/project_storage.dart';

import 'fakes.dart';
import 'scene.dart';

/// 確認用に最初から並べておくプロジェクト。id は shell.html の選択肢と対応する
Future<void> createSamples() async {
  const portrait = Size(1080, 1920);
  const landscape = Size(1920, 1080);

  // 一覧は新しい順に並ぶので、見せたい順の逆から作る
  await _image('image_tall', '縦の写真.png', const Size(1200, 1600));
  await _image('image', '横の写真.png', const Size(1600, 1200));
  await _video('many', 'レイヤーが多い.mp4', portrait,
      const Duration(minutes: 5), _manyLayers(portrait));
  await _video('wide', '極端に横長.mp4', const Size(4000, 400),
      const Duration(seconds: 28), null);
  await _video('tall', '極端に縦長.mp4', const Size(400, 4000),
      const Duration(seconds: 28), null);
  await _video(
      'long', '10時間.mp4', landscape, const Duration(hours: 10), null);
  await _video(
      'landscape', '横の動画.mp4', landscape, const Duration(seconds: 90), null);
  await _video(
      'portrait', '縦の動画.mp4', portrait, const Duration(seconds: 28), null);
}

Future<void> _video(String id, String name, Size size, Duration duration,
    List<MosaicLayer>? layers) async {
  sampleVideos[name] = SampleVideo(size, duration);
  final path = await _place(id, name, const []);
  final project = EditorProject(
    id: id,
    mediaPath: path,
    mediaType: MediaType.video,
    videoDuration: duration,
    layers: layers ?? _faceLayers(size, duration),
  );
  await _save(project);
}

Future<void> _image(String id, String name, Size size) async {
  final path = await _place(id, name, await renderScene(size));
  final project =
      EditorProject(id: id, mediaPath: path, mediaType: MediaType.image);
  final face = people.first.faceAt(size, 1);
  project.addLayer()
    ..addPathKeyframe(PathPoint(time: Duration.zero, position: face.center))
    ..addStyleKeyframe(StylePoint(
        time: Duration.zero,
        size: Size(face.width * 1.3, face.height * 1.3),
        intensity: 80))
    ..shape = MosaicShape.ellipse;
  project.selectedLayerIndex = -1;
  await _save(project);
}

Future<String> _place(String id, String name, List<int> bytes) async {
  final file = File('$documentsPath/media/$id/$name');
  await file.create(recursive: true);
  await file.writeAsBytes(bytes);
  return file.path;
}

Future<void> _save(EditorProject project) async {
  await ProjectStorage.saveNow(project);
  // 更新日時が同じだと並び順が決まらない
  await Future<void>.delayed(const Duration(milliseconds: 2));
}

/// アプリの顔検出と同じ処理で、見本の人物を追うレイヤーを作る
List<MosaicLayer> _faceLayers(Size size, Duration duration) {
  final end = duration < const Duration(minutes: 1)
      ? duration
      : const Duration(minutes: 1);
  return FaceTrackBuilder.build(
    samples: [
      for (int ms = 0; ms < end.inMilliseconds; ms += 67)
        FaceSample(
          time: Duration(milliseconds: ms),
          faces: [for (final p in people) p.faceAt(size, ms / 1000)],
        ),
    ],
    videoSize: size,
    videoDuration: duration,
  );
}

List<MosaicLayer> _manyLayers(Size size) => [
      for (int i = 0; i < 60; i++)
        MosaicLayer(
          id: 'many_$i',
          name: '顔 ${i + 1}',
          shape: MosaicShape.ellipse,
          startTime: Duration(seconds: i * 5),
          endTime: Duration(seconds: i * 5 + 7),
        )
          ..addPathKeyframe(PathPoint(
              time: Duration(seconds: i * 5),
              position:
                  Offset(size.width * (0.2 + (i % 5) * 0.15), size.height * 0.4)))
          ..addStyleKeyframe(StylePoint(
              time: Duration(seconds: i * 5),
              size: Size(size.width * 0.2, size.width * 0.25),
              intensity: 60)),
    ];
