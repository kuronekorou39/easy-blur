import 'package:flutter/material.dart';
import '../utils/theme.dart';

/// 顔検出の経過。画面に出す数字をまとめたもの
class FaceScanStatus {
  /// 調べ終えたコマ数 / 全コマ数
  final int processed;
  final int total;

  /// いま調べたコマの動画内の時刻
  final Duration time;

  /// いま調べたコマで見つかった顔の数
  final int facesNow;

  /// 1コマで同時に見つかった顔の最大数
  final int maxFaces;

  /// 顔が1つ以上見つかったコマ数
  final int framesWithFaces;

  /// 検出を始めてからの経過時間
  final Duration elapsed;

  const FaceScanStatus({
    this.processed = 0,
    this.total = 0,
    this.time = Duration.zero,
    this.facesNow = 0,
    this.maxFaces = 0,
    this.framesWithFaces = 0,
    this.elapsed = Duration.zero,
  });

  double get fraction => total > 0 ? processed / total : 0;

  /// 残り時間の見込み。序盤は速度が安定しないので出さない
  Duration? get remaining {
    if (processed < _minSamplesForEstimate || processed >= total) return null;
    return elapsed * ((total - processed) / processed);
  }

  static const _minSamplesForEstimate = 5;
}

/// 顔の検出中に再生バーの上へ出す経過表示。
/// 画面を塞がないので、検出中も編集を続けられる
class FaceScanCard extends StatelessWidget {
  final FaceScanStatus status;
  final VoidCallback onCancel;

  const FaceScanCard({super.key, required this.status, required this.onCancel});

  static String _clock(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final remaining = status.remaining;
    final started = status.total > 0;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      decoration: BoxDecoration(
        color: AppTheme.sheetBackground,
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(
          color: AppTheme.borderLight.withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        started
                            ? '顔を検出中 ${(status.fraction * 100).toStringAsFixed(0)}%'
                                  '${remaining == null ? '' : '　残り約 ${_clock(remaining)}'}'
                            : '顔の検出を準備中',
                        style: AppTheme.textBodyStrong,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (started) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${_clock(status.time)} 付近　'
                          '${status.processed}/${status.total} コマ',
                          style: AppTheme.textCaption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'このコマの顔 ${status.facesNow}　'
                          '同時最大 ${status.maxFaces}　'
                          '顔のあったコマ ${status.framesWithFaces}',
                          style: AppTheme.textCaption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                TextButton(onPressed: onCancel, child: const Text('中止')),
              ],
            ),
          ),
          LinearProgressIndicator(
            value: started ? status.fraction : null,
            backgroundColor: AppTheme.bgHover,
            color: AppTheme.accent,
            minHeight: 3,
          ),
        ],
      ),
    );
  }
}
