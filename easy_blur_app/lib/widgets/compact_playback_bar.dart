import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../utils/theme.dart';

/// 動画再生コントロール（2段構成。[singleRow] なら1段）
///
/// 上段: 時刻 + プログレスバー + 総時間 + ズーム
///   - ズーム（×1/×2/×5/×10）中は再生位置周辺の時間窓のみを
///     スライダーが担当し、細かいシークができる。
///     下のミニバーが動画全体のどこを見ているかを示す
/// 下段: ◀ ⏵/⏸ ▶ + 速度
///   - 短タップ: 現在のスキップ間隔だけ移動
///   - 長押し: 0.5s / 1s / 5s / 10s / 30s からスキップ間隔を選択
///   - 速度ボタン: タップで 0.1x〜2x を選択（onSpeedChanged 未指定なら非表示）
class CompactPlaybackBar extends StatefulWidget {
  final bool isPlaying;
  final bool isLoading;
  final Duration currentTime;
  final Duration totalDuration;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeek;
  final double playbackSpeed;
  final ValueChanged<double>? onSpeedChanged;

  /// スライダーのドラッグ開始/終了。再生中のシークを軽くするため、
  /// 掴んでいる間は呼び出し側で一時停止し、離したら再開する
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;

  /// ミュート（onToggleMute 未指定なら非表示）
  final bool isMuted;
  final VoidCallback? onToggleMute;

  /// 選択中レイヤーの俯瞰表示（表示範囲と、動きを記録済みの区間を
  /// スライダー直上に重ねる）。layerStart が null なら非表示
  final Duration? layerStart;
  final Duration? layerEnd;
  final Duration? motionStart;
  final Duration? motionEnd;

  /// バーの下に足す余白。画面下端に置くとき、端末のナビゲーション領域
  /// （ジェスチャーバーなど）の高さを渡す
  final double bottomInset;

  /// シークバーを拡大していないときの高さ（[bottomInset] を除く）
  static const double baseHeight = 112.5;

  /// 全部を1段に並べるか（スマートフォンを横にしたとき）。
  /// シークバーを拡大しても高さは変わらない
  final bool singleRow;

  /// 1段のときの高さ（[bottomInset] を除く）
  static const double singleRowHeight = 52;

  const CompactPlaybackBar({
    super.key,
    required this.isPlaying,
    required this.currentTime,
    required this.totalDuration,
    required this.onTogglePlay,
    required this.onSeek,
    this.isLoading = false,
    this.playbackSpeed = 1.0,
    this.onSpeedChanged,
    this.isMuted = false,
    this.onToggleMute,
    this.onScrubStart,
    this.onScrubEnd,
    this.layerStart,
    this.layerEnd,
    this.motionStart,
    this.motionEnd,
    this.bottomInset = 0,
    this.singleRow = false,
  });

  @override
  State<CompactPlaybackBar> createState() => _CompactPlaybackBarState();
}

class _CompactPlaybackBarState extends State<CompactPlaybackBar> {
  /// スキップ間隔（ミリ秒）。左右のボタンで共有
  int _skipMs = 1000;

  /// タイムラインのズーム倍率。1 で全体表示
  double _zoom = 1.0;

  /// ズーム窓の開始位置（ms）。窓は固定し、再生位置が窓の外に
  /// 出たときだけページ送りする（つまみが普通に左→右へ動く）
  double? _winStartMs;

  /// 選択肢。33ms は 30fps 換算の約1フレーム
  static const List<int> _skipOptions = [
    33,
    100,
    500,
    1000,
    5000,
    10000,
    30000,
  ];

  /// 再生速度の選択肢。1/30 はコマ送り（毎秒約1コマ、30fps換算）
  static const List<double> _speedOptions = [
    1 / 30,
    0.1,
    0.2,
    0.5,
    1.0,
    2.0,
  ];

  /// シークバーのつまみ周りの余白（トラックが左右に寄る量）
  static const double _trackInset = 18;

  /// ズーム倍率の選択肢
  static const List<double> _zoomOptions = [1, 2, 5, 10];

  void _seekBy(int deltaMs) {
    final newMs = (widget.currentTime.inMilliseconds + deltaMs)
        .clamp(0, widget.totalDuration.inMilliseconds);
    widget.onSeek(Duration(milliseconds: newMs));
  }

  /// 再生の設定（速度・スキップ幅・シークバーの拡大・音声）を開く。
  /// 常に必要な操作ではないので、バーには出さずここにまとめる
  Future<void> _showSettings() async {
    var speed = widget.playbackSpeed;
    var muted = widget.isMuted;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.sheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppTheme.sheetRadius),
        ),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.onSpeedChanged != null)
                  _SettingRow<double>(
                    label: '再生速度',
                    options: _speedOptions,
                    current: speed,
                    format: _formatSpeed,
                    onSelected: (v) {
                      widget.onSpeedChanged!(v);
                      setSheetState(() => speed = v);
                    },
                  ),
                _SettingRow<int>(
                  label: 'スキップ幅',
                  options: _skipOptions,
                  current: _skipMs,
                  format: _formatSkip,
                  onSelected: (v) {
                    setState(() => _skipMs = v);
                    setSheetState(() {});
                  },
                ),
                _SettingRow<double>(
                  label: 'シークバーの拡大',
                  options: _zoomOptions,
                  current: _zoom,
                  format: (z) => '×${z.toInt()}',
                  onSelected: (v) {
                    setState(() {
                      _zoom = v;
                      // 倍率変更時は再生位置中心に窓を取り直す
                      _winStartMs = null;
                    });
                    setSheetState(() {});
                  },
                ),
                if (widget.onToggleMute != null)
                  _SettingRow<bool>(
                    label: '音声',
                    options: const [false, true],
                    current: muted,
                    format: (m) => m ? 'ミュート' : 'あり',
                    onSelected: (v) {
                      if (v != muted) widget.onToggleMute!();
                      setSheetState(() => muted = v);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _formatSkip(int ms) {
    if (ms == 33) return '1コマ';
    if (ms < 1000) {
      final s = ms / 1000;
      return '${s.toStringAsFixed(1)}s';
    }
    return '${ms ~/ 1000}s';
  }

  static String _formatSpeed(double speed) {
    if (speed < 0.05) return 'コマ送り';
    if (speed == speed.roundToDouble()) {
      return '${speed.toInt()}x';
    }
    return '${speed}x';
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.totalDuration.inMilliseconds.toDouble();
    final curMs = widget.currentTime.inMilliseconds.toDouble();

    // ズーム窓の計算。窓は固定し、再生位置が窓の外に出たときだけ
    // ページ送りする。ドラッグ中のシーク先は必ず窓の中に収まるため、
    // ドラッグで窓が勝手に動くことはない
    double winStartMs = 0.0;
    double winEndMs = totalMs;
    if (_zoom > 1.0 && totalMs > 0) {
      final winLen = totalMs / _zoom;
      var start = _winStartMs ?? (curMs - winLen / 2);
      if (curMs > start + winLen) {
        // 前方に出た: 再生位置を左端付近に置いて次のページへ
        start = curMs - winLen * 0.1;
      } else if (curMs < start) {
        // 後方に出た（巻き戻しなど）: 再生位置を中央に
        start = curMs - winLen * 0.5;
      }
      start = start.clamp(0.0, math.max(0.0, totalMs - winLen));
      _winStartMs = start;
      winStartMs = start;
      winEndMs = start + winLen;
    } else {
      _winStartMs = null;
    }
    final winLenMs = winEndMs - winStartMs;
    final progress = winLenMs > 0
        ? ((curMs - winStartMs) / winLenMs).clamp(0.0, 1.0)
        : 0.0;

    final label = _formatSkip(_skipMs);
    final settingsActive =
        widget.playbackSpeed != 1.0 || _zoom > 1.0 || widget.isMuted;

    final seekBar = SizedBox(
      height: 36,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SliderTheme(
            data: SliderThemeData(
              activeTrackColor: AppTheme.accent,
              inactiveTrackColor: AppTheme.bgHover,
              thumbColor: AppTheme.accent,
              thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 8),
              trackHeight: 4,
              overlayShape: const RoundSliderOverlayShape(
                  overlayRadius: _trackInset),
              overlayColor:
                  AppTheme.accent.withValues(alpha: 0.15),
            ),
            child: Slider(
              value: progress,
              onChangeStart: (_) {
                widget.onScrubStart?.call();
              },
              onChanged: (v) {
                widget.onSeek(Duration(
                    milliseconds:
                        (winStartMs + v * winLenMs).round()));
              },
              onChangeEnd: (_) {
                widget.onScrubEnd?.call();
              },
            ),
          ),
          // 選択中レイヤーの俯瞰（表示範囲の帯 + 動きの区間）を
          // トラックの上の余白に重ねる。タッチはスライダーに透過
          if (widget.layerStart != null)
            Positioned(
              // トラックが内側に寄るのに合わせる
              left: _trackInset,
              right: _trackInset,
              top: 4,
              height: 10,
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _LayerStripPainter(
                    winStartMs: winStartMs,
                    winLenMs: winLenMs,
                    layerStartMs: widget.layerStart
                            ?.inMilliseconds
                            .toDouble() ??
                        0,
                    layerEndMs: widget.layerEnd
                            ?.inMilliseconds
                            .toDouble() ??
                        totalMs,
                    motionStartMs: widget.motionStart
                        ?.inMilliseconds
                        .toDouble(),
                    motionEndMs: widget.motionEnd
                        ?.inMilliseconds
                        .toDouble(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final Widget? overviewBar = _zoom > 1.0 && totalMs > 0
        ? Container(
            height: 12,
            padding:
                const EdgeInsets.symmetric(horizontal: _trackInset),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final winLeft = (winStartMs / totalMs * w);
                final winWidth =
                    math.max(8.0, winLenMs / totalMs * w);
                final curLeft = (curMs / totalMs * w) - 1.5;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    final pct =
                        (d.localPosition.dx / w).clamp(0.0, 1.0);
                    widget.onSeek(Duration(
                        milliseconds: (pct * totalMs).round()));
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // 全体トラック
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 4,
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: AppTheme.bgHover,
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                      ),
                      // 表示中の窓
                      Positioned(
                        left: winLeft,
                        top: 3,
                        child: Container(
                          width: winWidth,
                          height: 5,
                          decoration: BoxDecoration(
                            color:
                                AppTheme.accent.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(2.5),
                          ),
                        ),
                      ),
                      // 再生位置
                      Positioned(
                        left: curLeft,
                        top: 1,
                        child: Container(
                          width: 3,
                          height: 9,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          )
        : null;
    final time = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _formatTime(widget.currentTime, showFraction: true),
          maxLines: 1,
          style: const TextStyle(
            fontSize: 16,
            color: AppTheme.textPrimary,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          '/ ${_formatTime(widget.totalDuration)}',
          maxLines: 1,
          style: const TextStyle(
            fontSize: 11,
            color: AppTheme.textMuted,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    final back = _SkipButton(
      icon: Icons.fast_rewind_rounded,
      label: label,
      onTap: () => _seekBy(-_skipMs),
      onLongPress: _showSettings,
    );
    final forward = _SkipButton(
      icon: Icons.fast_forward_rounded,
      label: label,
      onTap: () => _seekBy(_skipMs),
      onLongPress: _showSettings,
    );
    final settings = _SettingsButton(
      label: _formatSpeed(widget.playbackSpeed),
      isMuted: widget.isMuted,
      isActive: settingsActive,
      onTap: _showSettings,
    );

    if (widget.singleRow) {
      return Container(
        height: CompactPlaybackBar.singleRowHeight + widget.bottomInset,
        padding: EdgeInsets.only(left: 4, right: 8, bottom: widget.bottomInset),
        child: Row(
          children: [
            back,
            _PlayPauseButton(
              isPlaying: widget.isPlaying,
              isLoading: widget.isLoading,
              onTap: widget.onTogglePlay,
              size: 42,
            ),
            forward,
            const SizedBox(width: 6),
            // 長い動画で時刻の桁が増えても、シークバーの幅を保つ
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 84),
              child: FittedBox(fit: BoxFit.scaleDown, child: time),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [seekBar, ?overviewBar],
              ),
            ),
            settings,
          ],
        ),
      );
    }

    return Container(
      padding: EdgeInsets.only(top: 2, bottom: 8 + widget.bottomInset),
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary.withValues(alpha: 0.4),
        border: Border(
          top: BorderSide(
              color: AppTheme.borderColor.withValues(alpha: 0.4),
              width: 0.5),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // シークバーは画面幅いっぱいに取る
          seekBar,
          if (overviewBar != null) ...[
            const SizedBox(height: 2),
            overviewBar,
          ],
          const SizedBox(height: 2),
          // 操作は大きさで優先度を付ける: 再生 > スキップ > 時刻・設定。
          // 幅が足りないとき（iPad の細い画面分割や、長い動画の時刻）は
          // 優先度の低い両端を縮めて収める
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: time,
                  ),
                ),
                back,
                const SizedBox(width: 14),
                _PlayPauseButton(
                  isPlaying: widget.isPlaying,
                  isLoading: widget.isLoading,
                  onTap: widget.onTogglePlay,
                ),
                const SizedBox(width: 14),
                forward,
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: settings,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 時刻表示。 showFraction=true で 0.1秒精度
  String _formatTime(Duration d, {bool showFraction = false}) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    if (!showFraction) {
      return '$m:${s.toString().padLeft(2, '0')}';
    }
    final f = ((d.inMilliseconds % 1000) / 100).floor();
    return '$m:${s.toString().padLeft(2, '0')}.$f';
  }
}

/// 選択中レイヤーの俯瞰ストリップ。
/// 表示範囲を帯、経路点を丸（上寄り）、基準をひし形（下寄り）で描く。
/// レイヤーパネルの範囲バーと同じ図法で、ズーム窓にも追従する
class _LayerStripPainter extends CustomPainter {
  final double winStartMs;
  final double winLenMs;
  final double layerStartMs;
  final double layerEndMs;
  final double? motionStartMs;
  final double? motionEndMs;

  _LayerStripPainter({
    required this.winStartMs,
    required this.winLenMs,
    required this.layerStartMs,
    required this.layerEndMs,
    required this.motionStartMs,
    required this.motionEndMs,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (winLenMs <= 0 || size.isEmpty) return;
    double x(double ms) => ((ms - winStartMs) / winLenMs) * size.width;

    void band(double startMs, double endMs, double cy, Color color) {
      final left = x(startMs).clamp(0.0, size.width);
      final right = x(endMs).clamp(0.0, size.width);
      if (right <= left) return;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, cy - 1.5, right, cy + 1.5),
          const Radius.circular(1.5),
        ),
        Paint()..color = color,
      );
    }

    // 表示範囲（上）と、動きを記録済みの区間（下）
    band(layerStartMs, layerEndMs, size.height * 0.3,
        AppTheme.accent.withValues(alpha: 0.45));
    final motionStart = motionStartMs;
    final motionEnd = motionEndMs;
    if (motionStart != null && motionEnd != null) {
      band(motionStart, motionEnd, size.height * 0.75, AppTheme.accentBright);
    }
  }

  @override
  bool shouldRepaint(covariant _LayerStripPainter old) => true;
}

/// 設定シートの1項目（見出し + 選択肢のチップ）
class _SettingRow<T> extends StatelessWidget {
  final String label;
  final List<T> options;
  final T current;
  final String Function(T) format;
  final ValueChanged<T> onSelected;

  const _SettingRow({
    required this.label,
    required this.options,
    required this.current,
    required this.format,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTheme.textLabel),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in options)
                GestureDetector(
                  onTap: () => onSelected(option),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints:
                        const BoxConstraints(minWidth: 52, minHeight: 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: option == current
                          ? AppTheme.accent.withValues(alpha: 0.25)
                          : AppTheme.bgHover.withValues(alpha: 0.5),
                      borderRadius:
                          BorderRadius.circular(AppTheme.radiusSmall),
                      border: Border.all(
                        color: option == current
                            ? AppTheme.accent
                            : Colors.transparent,
                      ),
                    ),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        format(option),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: option == current
                              ? AppTheme.accentBright
                              : AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 再生の設定を開くボタン。現在の速度を表示し、既定から変えている
/// 設定があるときはアクセント表示にする
class _SettingsButton extends StatelessWidget {
  final String label;
  final bool isMuted;
  final bool isActive;
  final VoidCallback onTap;

  const _SettingsButton({
    required this.label,
    required this.isMuted,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive ? AppTheme.accentBright : AppTheme.textSecondary;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: isActive
              ? AppTheme.accent.withValues(alpha: 0.22)
              : AppTheme.bgHover.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isMuted ? Icons.volume_off_rounded : Icons.tune_rounded,
              size: 16,
              color: color,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// スキップボタン（タップで1回送り、長押しで設定を開く）
class _SkipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _SkipButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 52,
        height: 52,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 26, color: AppTheme.textPrimary),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: AppTheme.textMuted,
                height: 1.1,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  final bool isPlaying;
  final bool isLoading;
  final VoidCallback onTap;
  final double size;

  const _PlayPauseButton({
    required this.isPlaying,
    required this.isLoading,
    required this.onTap,
    this.size = 64,
  });

  @override
  Widget build(BuildContext context) {
    final Widget icon;
    if (isLoading) {
      icon = SizedBox(
        key: const ValueKey('loading'),
        width: size * 0.4,
        height: size * 0.4,
        child: const CircularProgressIndicator(
          strokeWidth: 2.8,
          color: Colors.white,
        ),
      );
    } else {
      icon = Icon(
        isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
        key: ValueKey(isPlaying ? 'pause' : 'play'),
        size: size * 0.56,
        color: Colors.white,
      );
    }

    // 処理中でも押せるようにする（待ちの間に止めたいことがある）
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppTheme.accent,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppTheme.accent.withValues(alpha: 0.45),
              blurRadius: 14,
              spreadRadius: -2,
            ),
          ],
        ),
        child: Center(
          child: AnimatedSwitcher(
            duration: AppTheme.animFast,
            child: icon,
          ),
        ),
      ),
    );
  }
}
