import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../utils/theme.dart';

/// 動画再生コントロール（2段構成）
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

  /// 選択中レイヤーの俯瞰表示（表示範囲・経路点・基準をスライダー直上に
  /// 重ねる）。pathTimes が null なら非表示
  final Duration? layerStart;
  final Duration? layerEnd;
  final List<Duration>? pathTimes;
  final List<Duration>? styleTimes;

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
    this.pathTimes,
    this.styleTimes,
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

  /// 上段の左右スロット幅。同じ固定幅にすることでスライダーが
  /// 画面中央に揃う（右スロットは総時間 + ズームチップが入る幅）
  static const double _sideSlotWidth = 96;

  /// ズーム倍率の選択肢
  static const List<double> _zoomOptions = [1, 2, 5, 10];

  void _seekBy(int deltaMs) {
    final newMs = (widget.currentTime.inMilliseconds + deltaMs)
        .clamp(0, widget.totalDuration.inMilliseconds);
    widget.onSeek(Duration(milliseconds: newMs));
  }

  /// 指定ボタン位置から選択メニューを開く（スキップ・速度・ズーム共用）
  Future<void> _showOptionMenu<T extends Object>({
    required BuildContext buttonContext,
    required List<T> options,
    required T current,
    required String Function(T) format,
    required ValueChanged<T> onSelected,
  }) async {
    final renderObject = buttonContext.findRenderObject();
    if (renderObject is! RenderBox) return;
    final overlay =
        Overlay.of(buttonContext).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        renderObject.localToGlobal(Offset.zero, ancestor: overlay),
        renderObject.localToGlobal(
            renderObject.size.bottomRight(Offset.zero),
            ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<T>(
      context: buttonContext,
      position: position,
      color: AppTheme.bgElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        side: BorderSide(
          color: AppTheme.borderLight.withValues(alpha: 0.5),
        ),
      ),
      items: options.map((option) {
        final isCurrent = option == current;
        return PopupMenuItem<T>(
          value: option,
          child: Row(
            children: [
              Icon(
                isCurrent
                    ? Icons.check_rounded
                    : Icons.circle_outlined,
                size: 16,
                color: isCurrent
                    ? AppTheme.accentBright
                    : AppTheme.textMuted.withValues(alpha: 0.5),
              ),
              const SizedBox(width: 10),
              Text(
                format(option),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                  color: isCurrent
                      ? AppTheme.accentBright
                      : AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );

    if (selected != null && mounted) {
      onSelected(selected);
    }
  }

  Future<void> _showSkipMenu(BuildContext buttonContext) =>
      _showOptionMenu<int>(
        buttonContext: buttonContext,
        options: _skipOptions,
        current: _skipMs,
        format: _formatSkip,
        onSelected: (ms) => setState(() => _skipMs = ms),
      );

  Future<void> _showSpeedMenu(BuildContext buttonContext) =>
      _showOptionMenu<double>(
        buttonContext: buttonContext,
        options: _speedOptions,
        current: widget.playbackSpeed,
        format: _formatSpeed,
        onSelected: (speed) => widget.onSpeedChanged?.call(speed),
      );

  Future<void> _showZoomMenu(BuildContext buttonContext) =>
      _showOptionMenu<double>(
        buttonContext: buttonContext,
        options: _zoomOptions,
        current: _zoom,
        format: (z) => '×${z.toInt()}',
        onSelected: (z) => setState(() {
          _zoom = z;
          _winStartMs = null; // 倍率変更時は再生位置中心に窓を取り直す
        }),
      );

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

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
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
          // 上段: [ミュート + 時刻] + プログレスバー + [総時間 + ズーム]。
          // 左右を同じ固定幅のスロットにしてスライダーを中央に揃える
          Row(
            children: [
              SizedBox(
                width: _sideSlotWidth,
                child: Row(
                  children: [
                    if (widget.onToggleMute != null) ...[
                      _MuteButton(
                        isMuted: widget.isMuted,
                        onTap: widget.onToggleMute!,
                        compact: true,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        _formatTime(widget.currentTime,
                            showFraction: true),
                        overflow: TextOverflow.clip,
                        maxLines: 1,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SliderTheme(
                      data: SliderThemeData(
                        activeTrackColor: AppTheme.accent,
                        inactiveTrackColor: AppTheme.bgHover,
                        thumbColor: AppTheme.accent,
                        thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6),
                        trackHeight: 3,
                        overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14),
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
                    // 選択中レイヤーの俯瞰（表示範囲の帯 + 経路点 + 基準）を
                    // トラックの上の余白に重ねる。タッチはスライダーに透過
                    if (widget.pathTimes != null)
                      Positioned(
                        // つまみ半径ぶんトラックが内側に寄るのに合わせる
                        left: 6,
                        right: 6,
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
                              pathMs: [
                                for (final t in widget.pathTimes!)
                                  t.inMilliseconds.toDouble()
                              ],
                              styleMs: [
                                for (final t in widget.styleTimes ??
                                    const <Duration>[])
                                  t.inMilliseconds.toDouble()
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: _sideSlotWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      _formatTime(widget.totalDuration),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _MenuChip(
                      icon: Icons.zoom_in_rounded,
                      label: '×${_zoom.toInt()}',
                      isActive: _zoom > 1.0,
                      compact: true,
                      onTapMenu: _showZoomMenu,
                    ),
                  ],
                ),
              ),
            ],
          ),
          // ズーム中: 全体のどこを表示しているかを示すミニバー（タップでシーク）
          if (_zoom > 1.0 && totalMs > 0) ...[
            const SizedBox(height: 2),
            SizedBox(
              height: 12,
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
            ),
          ],
          const SizedBox(height: 4),
          // 下段: 戻る / 再生 / 進む（右端に速度。ミュートは上段左へ移動）
          Row(
            children: [
              const Expanded(child: SizedBox()),
              _SeekButton(
                icon: Icons.fast_rewind_rounded,
                label: label,
                onTap: () => _seekBy(-_skipMs),
                onLongPress: _showSkipMenu,
              ),
              const SizedBox(width: 16),
              _PlayPauseButton(
                isPlaying: widget.isPlaying,
                isLoading: widget.isLoading,
                onTap: widget.onTogglePlay,
              ),
              const SizedBox(width: 16),
              _SeekButton(
                icon: Icons.fast_forward_rounded,
                label: label,
                onTap: () => _seekBy(_skipMs),
                onLongPress: _showSkipMenu,
              ),
              Expanded(
                child: widget.onSpeedChanged == null
                    ? const SizedBox()
                    : Align(
                        alignment: Alignment.centerRight,
                        child: _MenuChip(
                          icon: Icons.speed_rounded,
                          label: _formatSpeed(widget.playbackSpeed),
                          isActive: widget.playbackSpeed != 1.0,
                          onTapMenu: _showSpeedMenu,
                        ),
                      ),
              ),
            ],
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
  final List<double> pathMs;
  final List<double> styleMs;

  _LayerStripPainter({
    required this.winStartMs,
    required this.winLenMs,
    required this.layerStartMs,
    required this.layerEndMs,
    required this.pathMs,
    required this.styleMs,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (winLenMs <= 0 || size.isEmpty) return;
    double x(double ms) => ((ms - winStartMs) / winLenMs) * size.width;
    bool inWindow(double ms) =>
        ms >= winStartMs && ms <= winStartMs + winLenMs;
    final cy = size.height / 2;

    // 表示範囲の帯
    final left = x(layerStartMs).clamp(0.0, size.width);
    final right = x(layerEndMs).clamp(0.0, size.width);
    if (right > left) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, cy - 1.5, right, cy + 1.5),
          const Radius.circular(1.5),
        ),
        Paint()..color = AppTheme.accent.withValues(alpha: 0.45),
      );
    }

    // 基準（ひし形、下寄り）
    final stylePaint = Paint()..color = AppTheme.warning;
    final styleY = size.height * 0.68;
    for (final ms in styleMs) {
      if (!inWindow(ms)) continue;
      final cx = x(ms);
      final diamond = Path()
        ..moveTo(cx, styleY - 2.8)
        ..lineTo(cx + 2.8, styleY)
        ..lineTo(cx, styleY + 2.8)
        ..lineTo(cx - 2.8, styleY)
        ..close();
      canvas.drawPath(diamond, stylePaint);
    }

    // 経路点（丸、上寄り）
    final dotPaint = Paint()..color = AppTheme.accentBright;
    final dotY = size.height * 0.32;
    for (final ms in pathMs) {
      if (!inWindow(ms)) continue;
      canvas.drawCircle(Offset(x(ms), dotY), 2.0, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _LayerStripPainter old) => true;
}

/// ミュート切替ボタン。ミュート中はアクセント表示
class _MuteButton extends StatelessWidget {
  final bool isMuted;
  final VoidCallback onTap;
  final bool compact;

  const _MuteButton({
    required this.isMuted,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: isMuted ? 'ミュート解除' : 'ミュート',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: compact ? 36 : 44,
          height: compact ? 26 : 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isMuted
                ? AppTheme.accent.withValues(alpha: 0.22)
                : AppTheme.bgHover.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(
              color: isMuted
                  ? AppTheme.accent.withValues(alpha: 0.6)
                  : AppTheme.borderColor.withValues(alpha: 0.4),
              width: isMuted ? 1.0 : 0.5,
            ),
          ),
          child: Icon(
            isMuted
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            size: compact ? 15 : 19,
            color: isMuted
                ? AppTheme.accentBright
                : AppTheme.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// メニュー付きチップボタン（速度・ズーム共用）。isActive でアクセント表示
class _MenuChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final bool compact;
  final void Function(BuildContext) onTapMenu;

  const _MenuChip({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTapMenu,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final height = compact ? 26.0 : 44.0;
    final iconSize = compact ? 13.0 : 16.0;
    final fontSize = compact ? 10.0 : 11.0;
    final hPad = compact ? 7.0 : 9.0;
    return Builder(
      builder: (ctx) => GestureDetector(
        onTap: () => onTapMenu(ctx),
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: hPad),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isActive
                ? AppTheme.accent.withValues(alpha: 0.22)
                : AppTheme.bgHover.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(
              color: isActive
                  ? AppTheme.accent.withValues(alpha: 0.6)
                  : AppTheme.borderColor.withValues(alpha: 0.4),
              width: isActive ? 1.0 : 0.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: iconSize,
                color: isActive
                    ? AppTheme.accentBright
                    : AppTheme.textPrimary,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: isActive
                      ? AppTheme.accentBright
                      : AppTheme.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// シークボタン（短タップで1回送り、長押しでメニュー）
class _SeekButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final void Function(BuildContext) onLongPress;

  const _SeekButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (ctx) => GestureDetector(
        onTap: onTap,
        onLongPress: () => onLongPress(ctx),
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: 64,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppTheme.bgHover.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            border: Border.all(
              color: AppTheme.borderColor.withValues(alpha: 0.4),
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: AppTheme.textPrimary),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  final bool isPlaying;
  final bool isLoading;
  final VoidCallback onTap;

  const _PlayPauseButton({
    required this.isPlaying,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Widget icon;
    if (isLoading) {
      icon = const SizedBox(
        key: ValueKey('loading'),
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2.4,
          color: Colors.white,
        ),
      );
    } else {
      icon = Icon(
        isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
        key: ValueKey(isPlaying ? 'pause' : 'play'),
        size: 24,
        color: Colors.white,
      );
    }

    return GestureDetector(
      onTap: isLoading ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: AppTheme.animFast,
        width: 52,
        height: 44,
        decoration: BoxDecoration(
          color: AppTheme.accent,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          boxShadow: [
            BoxShadow(
              color: AppTheme.accent.withValues(alpha: 0.45),
              blurRadius: 12,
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
