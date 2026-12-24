import 'dart:math' as math;
import 'dart:ui';

import '../models/models.dart';

/// 動画の1時刻で検出された顔の一覧。
/// 矩形は動画の表示サイズの座標系（左上原点・px）
class FaceSample {
  final Duration time;
  final List<Rect> faces;

  const FaceSample({required this.time, required this.faces});
}

/// 顔検出の結果（サンプル列）を、人物ごとのモザイクレイヤーへ変換する
class FaceTrackBuilder {
  /// 検出が抜けても同じ人物の軌跡として繋ぐ時間の上限
  static const Duration maxGap = Duration(milliseconds: 800);

  /// 軌跡として採用する最小の検出回数。これ未満は誤検出とみなして捨てる。
  /// 多くすると、一瞬だけ映る顔も捨ててしまう
  static const int minDetections = 2;

  /// 同じ顔とみなす矩形の重なり（IoU）の下限
  static const double minIou = 0.2;

  /// 重なりが足りなくても同じ顔とみなす中心間距離の上限
  /// （2つの矩形の大きいほうの辺に対する比率）。カメラを素早く振ると
  /// サンプルの間に顔の幅以上動くことがある
  static const double maxCenterDistanceRatio = 2.0;

  /// 同じ顔とみなす面積比（小さいほう / 大きいほう）の下限。
  /// 近くに出た大きさの違いすぎる検出を別の顔として扱う
  static const double minAreaRatio = 0.25;

  /// 最初と最後の検出の前後に足す時間。検出できない角度や大きさのまま
  /// 映っている間も隠すため
  static const Duration timeMargin = Duration(milliseconds: 200);

  /// 顔の最大サイズに掛ける余白
  static const double sizeMargin = 1.3;

  /// 枠の大きさの上限（動画の幅・高さに対する比率）。画面いっぱいに映った
  /// 顔は中心が端に寄ることがあるので、動画より大きい枠も許す
  static const double maxSizeRatio = 1.5;

  /// モザイクで顔の幅を何ブロックに分けるか。固定の粗さだと、大きく映った
  /// 顔ほど細かく見えて隠れないため、顔の大きさに合わせる
  static const double blocksPerFace = 6;

  /// 経路の間引きで許す位置のずれ（動画の長辺に対する比率）と、その下限 (px)。
  /// 手動記録後の間引きと同じ値
  static const double simplifyRatio = 0.003;
  static const double minSimplifyTolerance = 2.0;

  /// [samples] から人物ごとのレイヤーを作る。
  ///
  /// [videoDuration] は動画の長さ。返るレイヤーはほぼ出現順
  /// （[_coarserOnTop] を参照）で、名前は並び順に「顔 1」「顔 2」…
  static List<MosaicLayer> build({
    required List<FaceSample> samples,
    required Size videoSize,
    required Duration videoDuration,
  }) {
    final tracks = _track(samples)
        .where((t) => t.points.length >= minDetections)
        .toList()
      ..sort((a, b) => a.firstTime.compareTo(b.firstTime));

    final tolerance = math.max(
        minSimplifyTolerance,
        math.max(videoSize.width, videoSize.height) * simplifyRatio);
    final idBase = DateTime.now().millisecondsSinceEpoch;

    final layers = <MosaicLayer>[];
    for (int i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      final start = track.firstTime - timeMargin;
      final end = track.lastTime + timeMargin;
      final layer = MosaicLayer(
        // 既存の addLayer と同じ形式。同時に複数作るので連番で区別する
        id: 'layer_${idBase}_$i',
        name: '',
        type: MosaicType.pixelate,
        shape: MosaicShape.ellipse,
        startTime: start < Duration.zero ? Duration.zero : start,
        endTime: end > videoDuration ? videoDuration : end,
        pathKeyframes: [
          for (final p in track.points)
            PathPoint(time: p.time, position: p.rect.center),
        ],
        styleKeyframes: [
          StylePoint(
            time: track.firstTime,
            // サイズは時間で変えられないため、最も大きく映った時点に合わせる
            size: Size(
              math.min(track.maxWidth * sizeMargin,
                  videoSize.width * maxSizeRatio),
              math.min(track.maxHeight * sizeMargin,
                  videoSize.height * maxSizeRatio),
            ),
            intensity: _intensityFor(track.maxWidth),
          ),
        ],
      );
      layer.simplifyPath(tolerance);
      layers.add(layer);
    }
    final ordered = _coarserOnTop(layers);
    for (int i = 0; i < ordered.length; i++) {
      ordered[i].name = '顔 ${i + 1}';
    }
    return ordered;
  }

  /// 同じ時間に映るレイヤーどうしでは、粗いモザイクが上に来る順に並べる。
  /// それ以外は元の順のまま。モザイクは元の映像から作られるので、大きい顔の
  /// 上に小さい顔のモザイクが重なると、そこだけ大きい顔が細かく見えてしまう
  static List<MosaicLayer> _coarserOnTop(List<MosaicLayer> layers) {
    double intensity(MosaicLayer l) => l.styleKeyframes.first.intensity;
    bool mustBeBelow(MosaicLayer a, MosaicLayer b) =>
        intensity(a) < intensity(b) &&
        a.startTime < b.endTime &&
        b.startTime < a.endTime;

    final rest = [...layers];
    final ordered = <MosaicLayer>[];
    while (rest.isNotEmpty) {
      final next =
          rest.firstWhere((l) => !rest.any((o) => mustBeBelow(o, l)));
      rest.remove(next);
      ordered.add(next);
    }
    return ordered;
  }

  /// 幅 [faceWidth] の顔が [blocksPerFace] ブロックになる強度。
  /// 小さい顔でも、手で追加したときの初期値より細かくはしない
  static double _intensityFor(double faceWidth) =>
      (faceWidth / blocksPerFace / MosaicLayer.pixelBlockPerIntensity).clamp(
          StylePoint.defaultIntensity,
          MosaicLayer.maxIntensityOf(MosaicType.pixelate));

  /// サンプル間で同じ顔を対応づけ、軌跡にまとめる（貪欲法）
  static List<_Track> _track(List<FaceSample> samples) {
    final sorted = [...samples]..sort((a, b) => a.time.compareTo(b.time));
    final tracks = <_Track>[];

    for (final sample in sorted) {
      final candidates = <_Match>[];
      for (final track in tracks) {
        final gap = sample.time - track.lastTime;
        // 同じ時刻のサンプルが重複していても、1つの軌跡に2点は入れない
        if (gap <= Duration.zero || gap > maxGap) continue;
        for (int f = 0; f < sample.faces.length; f++) {
          final score = _matchScore(track.lastRect, sample.faces[f]);
          if (score != null) candidates.add(_Match(track, f, score));
        }
      }
      candidates.sort((a, b) => b.score.compareTo(a.score));

      final usedTracks = <_Track>{};
      final usedFaces = <int>{};
      for (final m in candidates) {
        if (usedTracks.contains(m.track) || usedFaces.contains(m.faceIndex)) {
          continue;
        }
        usedTracks.add(m.track);
        usedFaces.add(m.faceIndex);
        m.track.add(sample.time, sample.faces[m.faceIndex]);
      }
      for (int f = 0; f < sample.faces.length; f++) {
        if (usedFaces.contains(f)) continue;
        tracks.add(_Track()..add(sample.time, sample.faces[f]));
      }
    }
    return tracks;
  }

  /// 2つの矩形が同じ顔らしい度合い（大きいほど近い）。別の顔なら null
  static double? _matchScore(Rect a, Rect b) {
    if (a.isEmpty || b.isEmpty) return null;
    final areaA = a.width * a.height;
    final areaB = b.width * b.height;
    if (math.min(areaA, areaB) / math.max(areaA, areaB) < minAreaRatio) {
      return null;
    }
    final intersection = a.intersect(b);
    final overlap = intersection.width > 0 && intersection.height > 0
        ? intersection.width * intersection.height
        : 0.0;
    final iou = overlap / (areaA + areaB - overlap);

    final distanceLimit = maxCenterDistanceRatio *
        math.max(math.max(a.width, a.height), math.max(b.width, b.height));
    final distance = (a.center - b.center).distance;
    if (iou < minIou && distance > distanceLimit) return null;
    return iou + (1 - distance / distanceLimit).clamp(0.0, 1.0);
  }
}

class _TrackPoint {
  final Duration time;
  final Rect rect;
  const _TrackPoint(this.time, this.rect);
}

/// 1人ぶんの顔の軌跡
class _Track {
  final List<_TrackPoint> points = [];
  double maxWidth = 0;
  double maxHeight = 0;

  Duration get firstTime => points.first.time;
  Duration get lastTime => points.last.time;
  Rect get lastRect => points.last.rect;

  void add(Duration time, Rect rect) {
    points.add(_TrackPoint(time, rect));
    maxWidth = math.max(maxWidth, rect.width);
    maxHeight = math.max(maxHeight, rect.height);
  }
}

class _Match {
  final _Track track;
  final int faceIndex;
  final double score;
  const _Match(this.track, this.faceIndex, this.score);
}
