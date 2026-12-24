import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:gal/gal.dart';
import 'package:video_player/video_player.dart';
import '../models/models.dart';
import '../utils/face_scanner.dart';
import '../utils/face_track_builder.dart';
import '../utils/project_history.dart';
import '../utils/project_storage.dart';
import '../utils/theme.dart';
import '../utils/video_exporter.dart';
import '../widgets/compact_playback_bar.dart';
import '../widgets/editor_bottom_sheet.dart';
import '../widgets/face_scan_card.dart';
import '../widgets/floating_action_button_row.dart';
import '../widgets/layer_panel.dart';
import '../widgets/layer_side_panel.dart';
import '../widgets/mosaic_effect_layer.dart';
import '../widgets/mosaic_overlay.dart';
import '../widgets/path_overlay.dart';
import '../widgets/video_preview_overlay.dart';
import '../widgets/view_mode_toggle.dart';

class VideoEditorScreen extends StatefulWidget {
  final EditorProject project;

  const VideoEditorScreen({super.key, required this.project});

  @override
  State<VideoEditorScreen> createState() => _VideoEditorScreenState();
}

class _VideoEditorScreenState extends State<VideoEditorScreen>
    with SingleTickerProviderStateMixin {
  late EditorProject _project;
  VideoPlayerController? _videoController;
  bool _loading = true;
  String? _loadError;

  /// 再生を指示しているか（ユーザーの意図）。プレーヤーの isPlaying は
  /// シーク直後のデコード待ちでも false になるため、そのまま写さない
  bool _playing = false;
  bool _saving = false;
  double _saveProgress = 0.0;
  Duration _currentTime = Duration.zero;
  Duration _totalDuration = Duration.zero;
  Timer? _positionTimer;
  Size _videoSize = Size.zero;
  int _rotationDegrees = 0;

  // 表示モード: 縮小/固定
  VideoViewMode _viewMode = VideoViewMode.shrink;
  VerticalAnchor _anchor = VerticalAnchor.center;

  // シーク処理の重複防止・最新値のみ反映
  bool _seeking = false;
  Duration? _pendingSeek;

  // スクラブ（スライダードラッグ）中は一時停止し、離したら再開する
  bool _scrubbing = false;
  bool _resumeAfterScrub = false;

  // --- 再生時計 ---
  // プラットフォームから取れる再生位置は 100ms 間隔のポーリングなので、
  // そのまま使うとモザイクが 10fps でしか動かず、映像より遅れて見える。
  // 再生中は「最後に取得した位置 + 経過時間 × 再生速度」で毎フレームの
  // 時刻を推定し、ポーリング結果で補正する。記録する点の時刻にも
  // この推定値（_currentTime）を使う
  late final Ticker _clockTicker;
  final Stopwatch _clockWatch = Stopwatch();
  Duration _clockAnchor = Duration.zero;
  Duration? _lastPolledPos;

  /// 推定時刻が進むたびに増やす。キャンバスと出力プレビューだけを
  /// 毎フレーム再構築するための通知（画面全体の setState は避ける）
  final ValueNotifier<int> _frameTick = ValueNotifier(0);

  /// 推定とポーリング結果の差がこれ未満なら、時刻が前後に飛ばないよう
  /// 少しずつ寄せる。これ以上ずれていたら（シーク直後など）即座に合わせる
  static const int _clockSnapThresholdMs = 120;

  // 再生したまま終端に到達して自動停止したか。この状態からシークバーの
  // スクラブで手前へ戻したら「続きを見たい」操作とみなし、自動で再生を
  // 再開する。経路点タップなど編集目的のジャンプでは再開しない
  //（再生中のドラッグは記録になるため、意図しない点が増えてしまう）
  bool _autoStoppedAtEnd = false;

  // 2秒以上離れた位置への実シーク所要時間の最大値（ms）。未計測は -1。
  // 「軽い」と実測できた動画だけドラッグ中のライブシークを行う。
  // （逆だと、最初のドラッグで必ず重いシークが発行されて長時間固まる）
  int _maxSeekCostMs = -1;
  Duration? _scrubSkippedTarget;

  bool get _canLiveScrub => _maxSeekCostMs >= 0 && _maxSeekCostMs < 350;

  // 再生速度
  double _playbackSpeed = 1.0;

  // ミュート
  bool _muted = false;

  // 再生開始のバッファリング表示
  bool _playLoading = false;

  /// シークの完了をこれ以上待ったら、プレーヤーが固まったとみなす
  static const int _seekSettleTimeoutMs = 3000;

  /// 終端の手前に残す余白。最後のコマより後ろへシークすると映像の準備が
  /// 終わらず、以後のシークも効かなくなる端末がある（Android 17 の Pixel で
  /// 確認）。再生が終端に着いたときも video_player が自動で終端へシーク
  /// するため、再生もシークもこの余白の手前で止める
  static const Duration _endMargin = Duration(milliseconds: 150);

  /// 一時停止の指示を出してから実際に止まるまでの見込み。この分だけ早めに
  /// 止めないと、終端に着いてしまう
  static const Duration _pauseLatency = Duration(milliseconds: 100);

  /// 再生とシークの終点
  Duration get _playableEnd =>
      _totalDuration > _endMargin ? _totalDuration - _endMargin : Duration.zero;

  // --- 再生の計測ログ ---
  // シークや再生開始にかかった時間を logcat（タグ flutter）へ出す。
  // 重い動画での待ち時間の内訳を実機で調べるためのもの
  final Stopwatch _traceWatch = Stopwatch()..start();
  bool? _traceBuffering;
  bool? _tracePlaying;
  bool _traceAdvancing = false;

  void _trace(String message) {
    debugPrint('[playback ${_traceWatch.elapsedMilliseconds}ms] $message');
  }

  void _traceControllerState() {
    final v = _videoController?.value;
    if (v == null) return;
    if (v.isBuffering != _traceBuffering || v.isPlaying != _tracePlaying) {
      _traceBuffering = v.isBuffering;
      _tracePlaying = v.isPlaying;
      _trace(
        'player: buffering=${v.isBuffering} playing=${v.isPlaying} '
        'pos=${v.position.inMilliseconds}',
      );
    }
  }

  // 縦長の動画では、レイヤー一覧を下からではなく左から出す
  //（下から出すと動画の高さが削られて小さくなるため）
  bool get _useSidePanel => _videoSize.height > _videoSize.width;
  bool _sidePanelOpen = false;

  /// 左パネルの幅（画面幅に対する比率と上限）
  static const double _sidePanelWidthRatio = 0.55;
  static const double _sidePanelMaxWidth = 300;

  /// 固定モードは下からのシートを動画に被せるためのもの。
  /// 左パネルのときは使わない
  VideoViewMode get _effectiveViewMode =>
      _useSidePanel ? VideoViewMode.shrink : _viewMode;

  // 顔の自動検出の進捗（0.0〜1.0）。実行中でなければ null
  final ValueNotifier<FaceScanStatus?> _faceScan = ValueNotifier(null);

  // 選択中レイヤーの動きの軌跡をキャンバスに表示するか
  bool _showPath = false;

  // 編集履歴（Undo/Redo）
  final ProjectHistory _history = ProjectHistory();
  Timer? _historyPushTimer;

  // 出力プレビュー（モザイク適用済みのまま再生）表示中か
  bool _showingPreview = false;

  // レイヤーのジェスチャ操作状態。
  // ドラッグ中は経路の記録インジケータを表示し、2本指の回転・拡縮では
  // ジェスチャ開始時点の値を基準に絶対量を適用する
  bool _draggingLayer = false;
  int _gesturePointerCount = 0;
  int _lastGesturePointerCount = 0;
  double? _gestureBaseRotation;
  Size? _gestureBaseSize;

  // 一時通知（キーフレームの自動生成などを控えめに知らせるトースト）
  String? _toast;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _project = widget.project;
    _playbackSpeed = _project.playbackSpeed;
    _muted = _project.muted;
    _history.push(_project);
    _clockTicker = createTicker(_onClockTick);
    _initVideo();
  }

  Duration _clockEstimate() =>
      _clockAnchor +
      Duration(
        microseconds: (_clockWatch.elapsedMicroseconds * _playbackSpeed)
            .round(),
      );

  void _onClockTick(Duration _) {
    if (_seeking || _pendingSeek != null || _scrubbing) return;
    var estimate = _clockEstimate();
    if (_playing && estimate + _pauseLatency * _playbackSpeed >= _playableEnd) {
      _stopAtEnd();
      return;
    }
    if (estimate > _totalDuration) estimate = _totalDuration;
    if (estimate == _currentTime) return;
    _currentTime = estimate;
    _frameTick.value++;
  }

  /// 終端まで再生し終えたので止める
  void _stopAtEnd() {
    _trace('stop at end');
    _videoController?.pause();
    _stopClock();
    _autoStoppedAtEnd = true;
    setState(() {
      _currentTime = _playableEnd;
      _playing = false;
      _playLoading = false;
    });
  }

  void _stopClock() {
    _clockWatch.stop();
    if (_clockTicker.isActive) _clockTicker.stop();
  }

  /// ポーリングで得た再生位置に時計を合わせ、現在時刻として使う値を返す。
  /// 位置が進んでいない（停止・バッファ待ち）ときは時計を止める
  Duration _syncClock(Duration pos, bool playing) {
    final advancing = playing && pos != _lastPolledPos;
    _lastPolledPos = pos;
    if (!advancing) {
      _stopClock();
      return pos;
    }
    var anchor = pos;
    if (_clockTicker.isActive) {
      final estimate = _clockEstimate();
      final diffMs = (pos - estimate).inMilliseconds;
      if (diffMs.abs() < _clockSnapThresholdMs) {
        anchor = estimate + Duration(milliseconds: (diffMs * 0.25).round());
      }
    }
    _clockAnchor = anchor;
    _clockWatch
      ..reset()
      ..start();
    if (!_clockTicker.isActive) _clockTicker.start();
    return anchor;
  }

  Future<void> _initVideo() async {
    try {
      final file = File(_project.mediaPath);
      if (!await file.exists()) {
        throw Exception('ファイルが見つかりません: ${_project.mediaPath}');
      }
      final controller = await _createController();
      final size = controller.value.size;
      _trace(
        'init: size=${size.width.round()}x${size.height.round()} '
        'duration=${controller.value.duration.inMilliseconds} '
        'file=${await file.length()}B',
      );

      if (!mounted) {
        controller.dispose();
        return;
      }

      // 表示サイズは aspectRatio から逆算（rotationCorrection の挙動が
      // 動画ごとに不安定なため、より信頼できる aspectRatio を使う）
      final rawSize = controller.value.size;
      final rotation = controller.value.rotationCorrection;
      final aspect = controller.value.aspectRatio;
      final maxSide = math.max(rawSize.width, rawSize.height);
      final minSide = math.min(rawSize.width, rawSize.height);
      final displaySize = aspect >= 1
          ? Size(maxSide, minSide) // 横長: 長辺=幅
          : Size(minSide, maxSide); // 縦長: 長辺=高さ

      setState(() {
        _videoController = controller;
        _totalDuration = controller.value.duration;
        _project.videoDuration = _totalDuration;
        _videoSize = displaySize;
        _rotationDegrees = rotation;
        _loading = false;
        _loadError = null;
      });

      _positionTimer = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => _pollPosition(),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.toString();
      });
    }
  }

  /// 動画を読み込んだプレーヤーを用意する。再生速度とミュートの設定も反映する
  Future<VideoPlayerController> _createController() async {
    final controller = VideoPlayerController.file(File(_project.mediaPath));
    try {
      await controller.initialize();
      if (_playbackSpeed != 1.0) {
        await controller.setPlaybackSpeed(_playbackSpeed);
      }
      if (_muted) {
        await controller.setVolume(0);
      }
    } catch (_) {
      controller.dispose();
      rethrow;
    }
    controller.addListener(_traceControllerState);
    return controller;
  }

  /// 固まったプレーヤーを新しいものに入れ替え、[target] の位置を表示する
  Future<void> _replacePlayer(Duration target) async {
    final old = _videoController;
    final sw = Stopwatch()..start();
    VideoPlayerController? controller;
    try {
      controller = await _createController();
      await controller.seekTo(target);
      final settled = await _waitSeekSettled(controller);
      if (!mounted) {
        controller.dispose();
        return;
      }
      setState(() => _videoController = controller);
      old?.dispose();
      _trace(
        'player replaced at ${target.inMilliseconds}: '
        '${sw.elapsedMilliseconds}ms${settled ? '' : ' (not settled)'}',
      );
    } catch (e) {
      // 作り直せなければ、元のプレーヤーのまま続ける
      controller?.dispose();
      _trace('player replace failed: $e');
    }
  }

  bool _pollingPosition = false;

  /// 再生位置の取得と状態更新。
  /// `ctrl.value.position` はプラグイン側で500ms間隔でしか更新されず、
  /// キーフレーム記録やモザイク表示が最大0.5秒遅れるため、
  /// プラットフォームから直接取得する
  Future<void> _pollPosition() async {
    if (!mounted || _pollingPosition) return;
    if (_seeking || _pendingSeek != null || _scrubbing) return;
    final ctrl = _videoController;
    if (ctrl == null) return;
    _pollingPosition = true;
    try {
      final pos = await ctrl.position ?? ctrl.value.position;
      if (!mounted) return;
      // 取得中にシークやスクラブが始まっていたら破棄
      if (_seeking || _pendingSeek != null || _scrubbing) return;
      final actuallyPlaying = ctrl.value.isPlaying;
      final advancing = pos != _lastPolledPos;

      var playing = _playing;
      if (_playing &&
          !actuallyPlaying &&
          !_resumeAfterScrub &&
          _totalDuration > Duration.zero &&
          pos >= _totalDuration - const Duration(milliseconds: 300)) {
        // 再生したまま終端に到達して止まった
        _autoStoppedAtEnd = true;
        playing = false;
      } else if (!_playing && actuallyPlaying && advancing) {
        // 指示と食い違って実際に再生が進んでいる場合は表示を合わせる
        playing = true;
      }

      // 指示は出ているが映像が進んでいない間（シーク直後のデコード待ち
      // など）は、停止ではなく処理中として表示する。プレーヤーの
      // isPlaying は再生指示の時点で先に true になるため判定に使わない
      final playLoading = playing && !advancing;
      if (playing && advancing != _traceAdvancing) {
        _trace(
          advancing
              ? 'position advancing from ${pos.inMilliseconds}'
              : 'position stalled at ${pos.inMilliseconds}',
        );
      }
      _traceAdvancing = playing && advancing;

      final time = _syncClock(pos, playing);
      if (time != _currentTime ||
          playing != _playing ||
          playLoading != _playLoading) {
        setState(() {
          _currentTime = time;
          _playing = playing;
          _playLoading = playLoading;
        });
      }
    } finally {
      _pollingPosition = false;
    }
  }

  @override
  void dispose() {
    ProjectStorage.flush(_project);
    _historyPushTimer?.cancel();
    _positionTimer?.cancel();
    _toastTimer?.cancel();
    _clockTicker.dispose();
    _frameTick.dispose();
    // 検出の途中で画面を閉じたら、裏で解析を続けさせない
    if (_faceScan.value != null) FaceScanner.cancel();
    _faceScan.dispose();
    _videoController?.dispose();
    super.dispose();
  }

  /// 画面上部に短時間だけメッセージを出す（スナックバーより控えめ。
  /// ボトムシート操作中でも指と重ならない位置に表示される）
  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2000), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  static String _fmtTime(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    final f = (d.inMilliseconds % 1000) ~/ 100;
    return '$m:${s.toString().padLeft(2, '0')}.$f';
  }

  void _scheduleSave() {
    ProjectStorage.requestSave(_project);
    _historyPushTimer?.cancel();
    _historyPushTimer = Timer(const Duration(milliseconds: 400), () {
      _history.push(_project);
      if (mounted) setState(() {});
    });
  }

  void _undo() {
    if (_historyPushTimer?.isActive == true) {
      _historyPushTimer?.cancel();
      _history.push(_project);
    }
    final restored = _history.undo();
    if (restored == null) return;
    setState(() => _project = restored);
    ProjectStorage.requestSave(_project);
  }

  void _redo() {
    final restored = _history.redo();
    if (restored == null) return;
    setState(() => _project = restored);
    ProjectStorage.requestSave(_project);
  }

  // --- 再生制御 ---

  void _togglePlayPause() {
    final ctrl = _videoController;
    if (ctrl == null) return;
    _resumeAfterScrub = false; // 手動操作が最優先
    _autoStoppedAtEnd = false;
    if (_playing) {
      ctrl.pause();
      _stopClock();
      setState(() {
        _playing = false;
        _playLoading = false;
      });
    } else {
      // 末尾で停止している場合は自前で先頭へ戻してから再生する。
      // video_player 内部の「終端で play すると自動で 0 へシーク」は
      // 完了を検知できず、長時間固まって見えるため使わない
      final atEnd =
          _totalDuration > Duration.zero &&
          _currentTime >= _playableEnd - const Duration(milliseconds: 200);
      setState(() {
        _playing = true;
        _playLoading = true;
      });
      _trace(
        'play requested at ${_currentTime.inMilliseconds}'
        '${atEnd ? ' (rewind from end)' : ''}',
      );
      if (atEnd) {
        _resumeAfterScrub = true; // 巻き戻し完了後に play する
        _seekTo(Duration.zero);
      } else if (_seeking || _pendingSeek != null) {
        // シーク処理が残っている間は、完了してから再生を開始する
        _resumeAfterScrub = true;
      } else {
        ctrl.play();
      }
    }
  }

  void _setPlaybackSpeed(double speed) {
    final ctrl = _videoController;
    if (ctrl == null) return;
    // 速度を変える前の推定位置を起点にし直す（経過時間に新しい速度が
    // 掛かって時刻が飛ぶのを防ぐ）
    if (_clockTicker.isActive) {
      _clockAnchor = _clockEstimate();
      _clockWatch.reset();
    }
    setState(() => _playbackSpeed = speed);
    ctrl.setPlaybackSpeed(speed);
    // 次回開いたとき復元できるよう保存（履歴には積まない）
    _project.playbackSpeed = speed;
    ProjectStorage.requestSave(_project);
  }

  void _toggleMute() {
    final ctrl = _videoController;
    if (ctrl == null) return;
    setState(() => _muted = !_muted);
    ctrl.setVolume(_muted ? 0 : 1);
    // 次回開いたとき復元できるよう保存（履歴には積まない）
    _project.muted = _muted;
    ProjectStorage.requestSave(_project);
  }

  void _seekTo(Duration time) {
    final ctrl = _videoController;
    if (ctrl == null) return;
    // UI の時刻表示は即座に更新
    final clamped = Duration(
      milliseconds: time.inMilliseconds.clamp(0, _playableEnd.inMilliseconds),
    );
    _stopClock();
    setState(() => _currentTime = clamped);
    // スクラブ以外のジャンプ（点のタップ・スキップ等）は編集目的なので、
    // 終端停止後の自動再開の対象から外す
    if (!_scrubbing) _autoStoppedAtEnd = false;
    // ドラッグ中は原則シークを発行せず、指を離したときに1回だけにする。
    // シークが軽いと実測済みの動画に限りライブシークする
    if (_scrubbing && !_canLiveScrub) {
      _scrubSkippedTarget = clamped;
      return;
    }
    _scrubSkippedTarget = null;
    // 実際のシークはキューを畳み込み、最新値のみ反映
    _pendingSeek = clamped;
    _drainSeek();
  }

  Future<void> _drainSeek() async {
    if (_seeking) return; // 既に処理中。終わったら最新値を拾う
    _seeking = true;
    try {
      final sw = Stopwatch();
      while (_pendingSeek != null) {
        // 固まったときに入れ替わるので、毎回取り直す
        final ctrl = _videoController;
        if (ctrl == null || !mounted) return;
        final next = _pendingSeek!;
        _pendingSeek = null;
        final before = ctrl.value.position;
        sw
          ..reset()
          ..start();
        await ctrl.seekTo(next);
        // 終わる前に次のシークを出すと固まる端末があるため、必ず待つ
        final settled = await _waitSeekSettled(ctrl);
        _trace(
          'seek ${before.inMilliseconds} -> ${next.inMilliseconds}: '
          '${sw.elapsedMilliseconds}ms${settled ? '' : ' (stuck)'}',
        );
        if (!mounted) return;
        if (!settled) {
          await _replacePlayer(_pendingSeek ?? next);
          continue;
        }
        // シークの重さはキーフレーム間隔に依存するため、
        // 2秒以上離れた位置へのシークだけをサンプルとして採用する
        final distMs = (next - before).inMilliseconds.abs();
        if (distMs >= 2000) {
          _maxSeekCostMs = math.max(_maxSeekCostMs, sw.elapsedMilliseconds);
        }
      }
    } finally {
      _seeking = false;
      _maybeResumeAfterScrub();
    }
  }

  /// シーク後、目的のフレームが出るまで待つ。固まって終わらなければ false。
  /// Android の seekTo は指示を出した時点で返るため、完了は
  /// バッファリング状態の通知で判断する
  Future<bool> _waitSeekSettled(VideoPlayerController ctrl) async {
    // バッファリング開始の通知が届くまでの猶予
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final sw = Stopwatch()..start();
    while (mounted && ctrl.value.isBuffering) {
      if (sw.elapsedMilliseconds > _seekSettleTimeoutMs) return false;
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    return true;
  }

  /// スクラブ開始: 再生中なら一時停止（重いシークと再生の競合を防ぐ）
  void _onScrubStart() {
    _scrubbing = true;
    final ctrl = _videoController;
    if (ctrl == null) return;
    _stopClock();
    if (_playing) {
      _resumeAfterScrub = true;
      ctrl.pause();
      setState(() => _playing = false);
    }
  }

  /// スクラブ終了: 残っているシークが完了してから再生を再開する
  void _onScrubEnd() {
    _scrubbing = false;
    // 終端で自動停止した後にスクラブで手前へ戻したら再生を再開する
    if (_autoStoppedAtEnd) {
      _autoStoppedAtEnd = false;
      final target = _scrubSkippedTarget ?? _pendingSeek ?? _currentTime;
      if (target < _playableEnd - const Duration(milliseconds: 500)) {
        _resumeAfterScrub = true;
      }
    }
    // ドラッグ中に省略していた最終位置へ確定シーク
    if (_scrubSkippedTarget != null) {
      var target = _scrubSkippedTarget!;
      _scrubSkippedTarget = null;
      // 先頭付近で離したときは正確に 0 へ寄せる
      //（0 はキーフレームなのでシークが一瞬で終わる）
      if (target.inMilliseconds <= 500) {
        target = Duration.zero;
        setState(() => _currentTime = Duration.zero);
      }
      _pendingSeek = target;
      _drainSeek();
    }
    _maybeResumeAfterScrub();
  }

  void _maybeResumeAfterScrub() {
    if (!_resumeAfterScrub || _scrubbing) return;
    if (_seeking || _pendingSeek != null) return;
    _resumeAfterScrub = false;
    final ctrl = _videoController;
    if (ctrl == null || !mounted) return;
    _trace('resume after seek');
    ctrl.play();
    setState(() {
      _playing = true;
      _playLoading = true;
    });
  }

  // --- レイヤー管理 ---

  void _addLayer() {
    setState(() {
      final layer = _project.addLayer();
      // 時間範囲：デフォルトは動画全体。
      // 途中で追加したレイヤーが他の時間帯で「反映されない」ように
      // 見える混乱を避けるため、範囲の限定はタイムタブで明示的に行う。
      layer.startTime = Duration.zero;
      layer.endTime = _totalDuration > Duration.zero
          ? _totalDuration
          : const Duration(days: 1);
      layer.addPathKeyframe(
        PathPoint(
          time: layer.startTime,
          position: Offset(_videoSize.width / 2, _videoSize.height / 2),
        ),
      );
      layer.addStyleKeyframe(
        StylePoint(
          time: layer.startTime,
          size: Size(_videoSize.width * 0.35, _videoSize.height * 0.22),
          intensity: 20,
        ),
      );
    });
    _scheduleSave();
  }

  void _setLayerStart(int index) {
    if (index < 0 || index >= _project.layers.length) return;
    setState(() {
      final layer = _project.layers[index];
      layer.startTime = _currentTime;
      // 開始が終了を越えたら終了を引き上げる
      if (layer.startTime > layer.endTime) {
        layer.endTime = layer.startTime;
      }
      _ensureBoundaryPoints(layer);
    });
    _scheduleSave();
  }

  void _setLayerEnd(int index) {
    if (index < 0 || index >= _project.layers.length) return;
    setState(() {
      final layer = _project.layers[index];
      layer.endTime = _currentTime;
      if (layer.endTime < layer.startTime) {
        layer.startTime = layer.endTime;
      }
      _ensureBoundaryPoints(layer);
    });
    _scheduleSave();
  }

  /// 動きを記録済みのレイヤーでは、表示範囲の開始・終了に経路点を用意する。
  /// 端に点がないと、範囲外の遠い点との補間で境界の位置が
  /// 意図しない値になるため
  void _ensureBoundaryPoints(MosaicLayer layer) {
    if (!layer.hasMotion) return;
    for (final t in [layer.startTime, layer.endTime]) {
      _getOrCreatePathPointAt(layer, t);
    }
  }

  /// 現在時刻より後の動きを消す（以降は今の位置で止まる）
  void _clearMotionAfter(int index) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || !layer.hasMotion) return;
    setState(() => layer.clearMotionAfter(_currentTime));
    _scheduleSave();
    _showToast('${_fmtTime(_currentTime)} から先の動きを消しました');
  }

  /// 動きをすべて消し、今の位置で固定する
  void _clearMotion(int index) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || !layer.hasMotion) return;
    setState(() => layer.clearMotion(_currentTime));
    _scheduleSave();
    _showToast('動きを消しました（今の位置で固定）');
  }

  /// 動画全体から顔を検出し、人物ごとに動きの付いたレイヤーを追加する。
  /// 検出は端末内で行う。漏れや誤検出があるため、結果は通常のレイヤー
  /// として追加し、そのまま手で直せるようにする
  Future<void> _detectFaces() async {
    final ctrl = _videoController;
    if (ctrl == null || _saving) return;
    if (_faceScan.value != null) {
      _showToast('顔を検出中です');
      return;
    }

    // 検出は裏で進め、その間も編集を続けられるようにする。
    // 経過は ValueNotifier で配り、画面全体の再構築を避ける
    final stopwatch = Stopwatch()..start();
    var maxFaces = 0;
    var framesWithFaces = 0;
    setState(() => _faceScan.value = const FaceScanStatus());

    try {
      final samples = await FaceScanner.scan(
        videoPath: _project.mediaPath,
        videoSize: _videoSize,
        onProgress: (p) {
          if (!mounted) return;
          maxFaces = math.max(maxFaces, p.faceCount);
          if (p.faceCount > 0) framesWithFaces++;
          _faceScan.value = FaceScanStatus(
            processed: p.processed,
            total: p.total,
            time: p.time,
            facesNow: p.faceCount,
            maxFaces: maxFaces,
            framesWithFaces: framesWithFaces,
            elapsed: stopwatch.elapsed,
          );
        },
      );
      if (!mounted) return;
      final layers = FaceTrackBuilder.build(
        samples: samples,
        videoSize: _videoSize,
        videoDuration: _totalDuration,
      );
      if (layers.isEmpty) {
        _showToast('顔は見つかりませんでした');
        return;
      }
      // 検出を繰り返しても名前が重ならないよう、既存の続きから番号を振る
      const namePrefix = '顔 ';
      final existing = _project.layers
          .where((l) => l.name.startsWith(namePrefix))
          .length;
      setState(() {
        for (int i = 0; i < layers.length; i++) {
          layers[i].name = '$namePrefix${existing + i + 1}';
        }
        _project.layers.addAll(layers);
      });
      _scheduleSave();
      _showToast('顔のレイヤーを ${layers.length} 件追加しました');
    } on FaceScanCancelledException {
      // ユーザーによる中止。何も追加しない
    } catch (e) {
      if (!mounted) return;
      _showSnack(
        icon: Icons.error_outline_rounded,
        message: '顔の検出に失敗しました',
        detail: e.toString(),
        color: AppTheme.danger,
      );
    } finally {
      if (mounted) setState(() => _faceScan.value = null);
    }
  }

  Future<void> _deleteLayer(int index) async {
    final layer = _project.layers[index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ConfirmDialog(
        title: 'レイヤーを削除',
        message: '"${layer.name}" を削除します。\nこの操作は元に戻せません。',
        confirmLabel: '削除',
        confirmColor: AppTheme.danger,
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _project.removeLayer(index));
      _scheduleSave();
    }
  }

  void _selectLayer(int index) {
    setState(() => _project.selectedLayerIndex = index);
    _scheduleSave();
  }

  void _deselectLayer() {
    if (_project.selectedLayerIndex >= 0) {
      setState(() => _project.selectedLayerIndex = -1);
      _scheduleSave();
    }
  }

  void _toggleVisibility(int index) {
    setState(() {
      _project.layers[index].visible = !_project.layers[index].visible;
    });
    _scheduleSave();
  }

  void _toggleLocked(int index) {
    setState(() {
      _project.layers[index].locked = !_project.layers[index].locked;
    });
    _scheduleSave();
  }

  void _reorderLayers(int oldIndex, int newIndex) {
    setState(() {
      _project.reorderLayer(oldIndex, newIndex);
    });
    _scheduleSave();
  }

  void _onTypeChanged(MosaicType type) {
    final layer = _project.selectedLayer;
    if (layer == null) return;
    setState(() => layer.changeType(type));
    _scheduleSave();
  }

  void _onShapeChanged(MosaicShape shape) {
    final layer = _project.selectedLayer;
    if (layer == null) return;
    setState(() => layer.shape = shape);
    _scheduleSave();
  }

  void _onInvertedChanged(bool inverted) {
    final layer = _project.selectedLayer;
    if (layer == null) return;
    setState(() => layer.inverted = inverted);
    _scheduleSave();
  }

  void _onFillColorChanged(int color) {
    final layer = _project.selectedLayer;
    if (layer == null) return;
    setState(() => layer.fillColor = color);
    _scheduleSave();
  }

  void _onBarAngleChanged(double radians) {
    final layer = _project.selectedLayer;
    if (layer == null) return;
    setState(() => layer.barAngle = radians);
    _scheduleSave();
  }

  void _onIntensityChanged(double value) {
    final layer = _project.selectedLayer;
    if (layer == null || layer.styleKeyframes.isEmpty) return;
    setState(() {
      _styleOf(layer).intensity = value;
    });
    _scheduleSave();
  }

  void _onRotationChanged(double radians) {
    final layer = _project.selectedLayer;
    if (layer == null || layer.styleKeyframes.isEmpty) return;
    setState(() {
      _styleOf(layer).rotation = radians;
    });
    _scheduleSave();
  }

  // --- 座標変換 ---

  double _fitScale(Size canvasSize) {
    if (_videoSize.isEmpty) return 1.0;
    final sx = canvasSize.width / _videoSize.width;
    final sy = canvasSize.height / _videoSize.height;
    return sx < sy ? sx : sy;
  }

  Rect _videoRect(Size canvasSize) {
    final scale = _fitScale(canvasSize);
    final imgW = _videoSize.width * scale;
    final imgH = _videoSize.height * scale;
    final left = (canvasSize.width - imgW) / 2;
    final top = (canvasSize.height - imgH) / 2;
    return Rect.fromLTWH(left, top, imgW, imgH);
  }

  /// 経路表示の対象レイヤー（選択中・表示中・経路が2点以上）
  MosaicLayer? get _selectedPathLayer {
    final idx = _project.selectedLayerIndex;
    if (idx < 0 || idx >= _project.layers.length) return null;
    final layer = _project.layers[idx];
    if (!layer.visible || layer.pathKeyframes.length < 2) return null;
    return layer;
  }

  Rect _layerCanvasRect(MosaicLayer layer, Rect videoRect, double scale) {
    if (!layer.hasContent) return Rect.zero;
    final state = layer.getStateAt(_currentTime);
    final cx = videoRect.left + state.position.dx * scale;
    final cy = videoRect.top + state.position.dy * scale;
    final w = state.size.width * scale;
    final h = state.size.height * scale;
    return Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);
  }

  /// 現在時刻に対応する経路キーフレームを取得または作成。
  /// 許容幅の根拠は [MosaicLayer.dragRecordTolerance] を参照
  PathPoint _getOrCreatePathPointAt(MosaicLayer layer, Duration time) {
    final toleranceMs = MosaicLayer.dragRecordTolerance.inMilliseconds;
    for (final kf in layer.pathKeyframes) {
      if ((kf.time.inMilliseconds - time.inMilliseconds).abs() <= toleranceMs) {
        return kf;
      }
    }
    final newKf = PathPoint(time: time, position: layer.positionAt(time));
    layer.addPathKeyframe(newKf);
    return newKf;
  }

  /// レイヤーの見た目（サイズ・回転・強度）を取得する。
  /// 見た目はレイヤーごとに1つで、時間では変化しない
  StylePoint _styleOf(MosaicLayer layer) {
    if (layer.styleKeyframes.isEmpty) {
      layer.addStyleKeyframe(
        StylePoint(
          time: layer.startTime,
          size: Size(_videoSize.width * 0.35, _videoSize.height * 0.22),
        ),
      );
    }
    return layer.styleKeyframes.first;
  }

  void _moveLayer(int index, Offset canvasDelta, double scale) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || layer.pathKeyframes.isEmpty) return;
    final delta = canvasDelta / scale;
    setState(() {
      if (_playing) {
        // 再生しながらのドラッグは動きの記録
        _writeRecordPoint(
          layer,
          _currentTime,
          _clampToVideo((_recordPos ?? layer.positionAt(_currentTime)) + delta),
        );
        return;
      }
      // 動きのないレイヤーは、どの時刻で動かしても全体の位置を変える
      //（止めて置き直しただけで意図しない動きができるのを防ぐ。
      // 動きを付けるのは再生しながらの記録だけ）
      if (!layer.hasMotion) {
        final only = layer.pathKeyframes.first;
        only.position = _clampToVideo(only.position + delta);
        return;
      }
      // 動きのあるレイヤーでは、その時刻の位置の調整
      final countBefore = layer.pathKeyframes.length;
      final kf = _getOrCreatePathPointAt(layer, _currentTime);
      if (layer.pathKeyframes.length > countBefore) {
        _showToast('${_fmtTime(kf.time)} の位置を追加');
      }
      kf.position = _clampToVideo(kf.position + delta);
    });
    _scheduleSave();
  }

  Offset _clampToVideo(Offset p) => Offset(
    p.dx.clamp(0.0, _videoSize.width),
    p.dy.clamp(0.0, _videoSize.height),
  );

  // --- 動きの記録（再生しながらのドラッグ） ---
  // 指の動きをそのまま経路にする。既に動きがある区間をなぞり直した
  // ときは、通過した区間の古い点を新しい記録で置き換える

  /// 記録中のレイヤーと、最後に書いた位置・時刻
  MosaicLayer? _recordLayer;
  Offset? _recordPos;
  Duration? _recordLastTime;

  /// 記録を終えた位置から古い経路へ戻るときに、なだらかにつなぐ時間。
  /// この間に残っている古い点は外す（直後の古い点へ急に飛ぶのを防ぐ）
  static const Duration _recordBlend = Duration(milliseconds: 300);

  /// 記録後の自動間引きで許す位置のずれ（動画の長辺に対する比率）
  static const double _recordSimplifyRatio = 0.003;

  void _writeRecordPoint(MosaicLayer layer, Duration now, Offset position) {
    final last = _recordLastTime;
    if (last != null && now > last) {
      final passedUntil = now - MosaicLayer.dragRecordTolerance;
      layer.pathKeyframes.removeWhere(
        (k) => k.time > last && k.time < passedUntil,
      );
    }
    final kf = _getOrCreatePathPointAt(layer, now);
    kf.position = position;
    _recordLayer = layer;
    _recordPos = position;
    _recordLastTime = kf.time;
  }

  void _resetRecording() {
    _recordLayer = null;
    _recordPos = null;
    _recordLastTime = null;
  }

  /// 記録の締め。指を止めていた間の位置を確定し、点を整理する
  void _finishRecording() {
    final layer = _recordLayer;
    final position = _recordPos;
    final last = _recordLastTime;
    if (layer == null || position == null || last == null) {
      _resetRecording();
      return;
    }
    setState(() {
      // 指を止めたまま離したときも、離した時刻まではその位置を保つ
      if (_playing && _currentTime > last) {
        _writeRecordPoint(layer, _currentTime, position);
      }
      final end = _recordLastTime!;
      layer.pathKeyframes.removeWhere(
        (k) => k.time > end && k.time <= end + _recordBlend,
      );
      // 記録で細かく増えた点を、動きを保ったまま減らす
      layer.simplifyPath(
        math.max(
          2.0,
          math.max(_videoSize.width, _videoSize.height) * _recordSimplifyRatio,
        ),
      );
    });
    _resetRecording();
    _scheduleSave();
  }

  // --- キャンバスのジェスチャ操作（1本指: 移動、2本指: 回転・拡縮） ---

  void _onLayerGestureStart(int index) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked) return;
    _captureGestureBase(layer);
    _resetRecording();
    _lastGesturePointerCount = 1;
    setState(() {
      _draggingLayer = true;
      _gesturePointerCount = 1;
    });
  }

  void _captureGestureBase(MosaicLayer layer) {
    final state = layer.getStateAt(_currentTime);
    _gestureBaseRotation = state.rotation;
    _gestureBaseSize = state.size;
  }

  void _onLayerGestureEnd() {
    _finishRecording();
    _gestureBaseRotation = null;
    _gestureBaseSize = null;
    if (_draggingLayer || _gesturePointerCount != 0) {
      setState(() {
        _draggingLayer = false;
        _gesturePointerCount = 0;
      });
    }
  }

  /// スケールジェスチャの更新。移動は指の本数によらず適用し、
  /// 2本指のときは加えて回転・ピンチ拡縮を基準に反映する
  void _transformLayer(int index, ScaleUpdateDetails details, double scale) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || !layer.hasContent) return;

    // 指の本数が変わると details.rotation / scale がリセットされるため、
    // そのタイミングでレイヤー側の基準も取り直す
    if (details.pointerCount != _lastGesturePointerCount) {
      _captureGestureBase(layer);
      _lastGesturePointerCount = details.pointerCount;
    }
    if (_gesturePointerCount != details.pointerCount) {
      setState(() => _gesturePointerCount = details.pointerCount);
    }

    if (details.focalPointDelta != Offset.zero) {
      _moveLayer(index, details.focalPointDelta, scale);
    }

    if (details.pointerCount >= 2) {
      final baseRotation = _gestureBaseRotation;
      final baseSize = _gestureBaseSize;
      if (baseRotation == null || baseSize == null) return;
      setState(() {
        final style = _styleOf(layer);
        var rotation = baseRotation + details.rotation;
        // 水平・垂直の近くではスナップして戻しやすくする
        const snapRad = 3 * math.pi / 180;
        for (final target in [
          -math.pi,
          -math.pi / 2,
          0.0,
          math.pi / 2,
          math.pi,
        ]) {
          if ((rotation - target).abs() < snapRad) {
            rotation = target;
            break;
          }
        }
        style.rotation = rotation;
        style.size = Size(
          (baseSize.width * details.scale).clamp(20.0, _videoSize.width),
          (baseSize.height * details.scale).clamp(20.0, _videoSize.height),
        );
      });
      _scheduleSave();
    }
  }

  /// リサイズは基準（サイズ）のみを編集し、経路には触れない。
  /// 中心固定で拡大縮小されるため、追跡済みの経路が崩れない
  void _resizeLayer(
    int index,
    Offset canvasDelta,
    HandleCorner corner,
    double scale,
  ) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || !layer.hasContent) return;

    final imgDx = canvasDelta.dx / scale;
    final imgDy = canvasDelta.dy / scale;

    double widthSign = 0, heightSign = 0;
    switch (corner) {
      case HandleCorner.topLeft:
        widthSign = -1;
        heightSign = -1;
        break;
      case HandleCorner.topRight:
        widthSign = 1;
        heightSign = -1;
        break;
      case HandleCorner.bottomLeft:
        widthSign = -1;
        heightSign = 1;
        break;
      case HandleCorner.bottomRight:
        widthSign = 1;
        heightSign = 1;
        break;
    }

    setState(() {
      final style = _styleOf(layer);
      // 中心固定なのでドラッグ量は2倍でサイズに反映（ハンドル追従）
      final newW = (style.size.width + imgDx * widthSign * 2).clamp(
        20.0,
        _videoSize.width,
      );
      final newH = (style.size.height + imgDy * heightSign * 2).clamp(
        20.0,
        _videoSize.height,
      );
      style.size = Size(newW, newH);
    });
    _scheduleSave();
  }

  // --- 出力プレビュー（モザイク適用済みのまま再生できる全画面表示） ---

  void _showPreview() {
    if (_videoController == null) return;
    setState(() => _showingPreview = true);
  }

  void _closePreview() {
    setState(() => _showingPreview = false);
  }

  // --- 動画保存（ネイティブ Kotlin + MediaCodec でモザイクを焼き込み）---

  Future<void> _saveVideo() async {
    if (_videoController == null || _saving) return;
    // 書き出しと顔検出はどちらも動画を読み続けるので同時には動かさない
    if (_faceScan.value != null) {
      _showToast('顔の検出が終わってから保存できます');
      return;
    }

    // 焼き込みは Android のネイティブ実装しかない
    if (!Platform.isAndroid) {
      _showSnack(
        icon: Icons.info_outline_rounded,
        message: '動画の保存は Android 版のみ対応しています',
        color: AppTheme.warning,
      );
      return;
    }

    _resumeAfterScrub = false;
    _videoController!.pause();
    _stopClock();
    setState(() {
      _playing = false;
      _playLoading = false;
    });

    setState(() {
      _saving = true;
      _saveProgress = 0.0;
    });

    try {
      final outPath = await VideoExporter.export(
        project: _project,
        videoSize: _videoSize,
        rotationDegrees: _rotationDegrees,
        onProgress: (p) {
          if (mounted) setState(() => _saveProgress = p);
        },
      );

      // ギャラリーへ保存
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) {
          throw Exception('ギャラリーへのアクセスが許可されていません');
        }
      }
      await Gal.putVideo(outPath, album: 'Easy Blur');

      // 一時ファイル削除
      try {
        await File(outPath).delete();
      } catch (_) {}

      if (mounted) {
        _showSnack(
          icon: Icons.check_circle_rounded,
          message: '動画を保存しました',
          detail: '写真アプリの「Easy Blur」アルバム',
          color: AppTheme.success,
        );
      }
    } on GalException catch (e) {
      if (mounted) {
        _showSnack(
          icon: Icons.error_outline_rounded,
          message: '保存に失敗しました',
          detail: e.type.message,
          color: AppTheme.danger,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnack(
          icon: Icons.error_outline_rounded,
          message: '保存に失敗しました',
          detail: e.toString(),
          color: AppTheme.danger,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveProgress = 0.0;
        });
      }
    }
  }

  void _showSnack({
    required IconData icon,
    required String message,
    String? detail,
    required Color color,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message,
                      style: AppTheme.textBodyStrong.copyWith(
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.textCaption,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          backgroundColor: AppTheme.bgElevated,
          elevation: 8,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
            side: BorderSide(color: color.withValues(alpha: 0.4)),
          ),
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.of(context).size.height * 0.12,
          ),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  bool _closing = false;

  /// 自動保存されているので確認なしで戻る。ただし保留中の保存を
  /// 書き終えてから閉じる（ホームの一覧が直後に読み直すため）
  Future<void> _handleBack() async {
    if (_closing) return;
    if (_saving) {
      _showToast('書き出し中は戻れません');
      return;
    }
    _closing = true;
    try {
      await ProjectStorage.flush(_project);
    } catch (_) {
      // 保存に失敗しても画面は閉じられるようにする
    }
    if (mounted) Navigator.of(context).pop();
  }

  // --- ビルド ---

  @override
  Widget build(BuildContext context) {
    // システムの戻る操作も _handleBack を通し、保存を待ってから閉じる
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: AppTheme.bgPrimary,
        body: _loading
            ? const _LoadingView()
            : _loadError != null
            ? _ErrorView(error: _loadError!, onBack: _handleBack)
            : _buildEditor(),
      ),
    );
  }

  Widget _buildEditor() {
    final topInset = MediaQuery.of(context).padding.top;
    final topMargin = topInset + 60;

    // 選択中レイヤーの表示範囲・キーフレームをシークバーに重ねて、
    // シートを開かなくても時間方向の配置を俯瞰できるようにする
    final selectedLayer = _project.selectedLayer;
    final useSidePanel = _useSidePanel;
    final playbackBar = CompactPlaybackBar(
      isPlaying: _playing,
      isLoading: _playLoading,
      currentTime: _currentTime,
      totalDuration: _totalDuration,
      onTogglePlay: _togglePlayPause,
      onSeek: _seekTo,
      playbackSpeed: _playbackSpeed,
      onSpeedChanged: _setPlaybackSpeed,
      isMuted: _muted,
      onToggleMute: _toggleMute,
      onScrubStart: _onScrubStart,
      onScrubEnd: _onScrubEnd,
      layerStart: selectedLayer?.startTime,
      layerEnd: selectedLayer == null
          ? null
          : (selectedLayer.endTime > _totalDuration
                ? _totalDuration
                : selectedLayer.endTime),
      motionStart: selectedLayer != null && selectedLayer.hasMotion
          ? selectedLayer.pathKeyframes.first.time
          : null,
      motionEnd: selectedLayer != null && selectedLayer.hasMotion
          ? selectedLayer.pathKeyframes.last.time
          : null,
      // 下にシートが無いときは再生バーが画面の下端になる
      bottomInset: useSidePanel ? MediaQuery.of(context).padding.bottom : 0,
    );

    final Widget? bottomSheet = useSidePanel
        ? null
        : EditorBottomSheet(
            selectedLayer: _project.selectedLayer,
            layers: _project.layers,
            selectedIndex: _project.selectedLayerIndex,
            onTypeChanged: _onTypeChanged,
            onShapeChanged: _onShapeChanged,
            onInvertedChanged: _onInvertedChanged,
            onFillColorChanged: _onFillColorChanged,
            onIntensityChanged: _onIntensityChanged,
            onRotationChanged: _onRotationChanged,
            onBarAngleChanged: _onBarAngleChanged,
            onSelectLayer: _selectLayer,
            onAddLayer: _addLayer,
            onDetectFaces: FaceScanner.isSupported ? _detectFaces : null,
            onDeleteLayer: _deleteLayer,
            onToggleVisibility: _toggleVisibility,
            onToggleLocked: _toggleLocked,
            onReorderLayers: _reorderLayers,
            showTimeRange: true,
            currentTime: _currentTime,
            totalDuration: _totalDuration,
            onSetStart: _setLayerStart,
            onSetEnd: _setLayerEnd,
            onSeekTo: _seekTo,
            onClearMotionAfter: _clearMotionAfter,
            onClearMotion: _clearMotion,
            showPath: _showPath,
            onShowPathChanged: (v) => setState(() => _showPath = v),
          );
    final Widget? sidePanel = useSidePanel && _sidePanelOpen
        ? LayerSidePanel(
            layerCount: _project.layers.length,
            onAdd: _addLayer,
            onDetectFaces: FaceScanner.isSupported ? _detectFaces : null,
            onClose: () => setState(() => _sidePanelOpen = false),
            child: LayerPanel(
              layers: _project.layers,
              selectedIndex: _project.selectedLayerIndex,
              onTypeChanged: _onTypeChanged,
              onShapeChanged: _onShapeChanged,
              onInvertedChanged: _onInvertedChanged,
              onFillColorChanged: _onFillColorChanged,
              onIntensityChanged: _onIntensityChanged,
              onRotationChanged: _onRotationChanged,
              onBarAngleChanged: _onBarAngleChanged,
              onSelect: _selectLayer,
              onAdd: _addLayer,
              onDelete: _deleteLayer,
              onToggleVisibility: _toggleVisibility,
              onToggleLocked: _toggleLocked,
              onReorder: _reorderLayers,
              showTimeRange: true,
              currentTime: _currentTime,
              totalDuration: _totalDuration,
              onSetStart: _setLayerStart,
              onSetEnd: _setLayerEnd,
              onSeekTo: _seekTo,
              onClearMotionAfter: _clearMotionAfter,
              onClearMotion: _clearMotion,
              showPath: _showPath,
              onShowPathChanged: (v) => setState(() => _showPath = v),
            ),
          )
        : null;
    final sidePanelWidth = math.min(
      MediaQuery.of(context).size.width * _sidePanelWidthRatio,
      _sidePanelMaxWidth,
    );

    // 顔検出の経過。検出していない間は高さ 0
    final faceScanCard = ValueListenableBuilder<FaceScanStatus?>(
      valueListenable: _faceScan,
      builder: (context, status, _) => status == null
          ? const SizedBox.shrink()
          : FaceScanCard(status: status, onCancel: FaceScanner.cancel),
    );

    return Stack(
      children: [
        Column(
          children: [
            SizedBox(height: topMargin),
            Expanded(
              // 左パネルは動画に重ねる（開閉で動画の大きさを変えない）
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: _buildCanvas(),
                    ),
                  ),
                  if (sidePanel != null)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 8,
                      width: sidePanelWidth,
                      child: sidePanel,
                    ),
                  if (useSidePanel && !_sidePanelOpen)
                    Positioned(
                      left: 0,
                      top: 0,
                      child: LayerSidePanelTab(
                        layerCount: _project.layers.length,
                        onTap: () => setState(() => _sidePanelOpen = true),
                      ),
                    ),
                ],
              ),
            ),
            // 縮小モード：通常のカラム配置（キャンバスが圧迫される）
            if (_effectiveViewMode == VideoViewMode.shrink) ...[
              faceScanCard,
              playbackBar,
              ?bottomSheet,
            ],
          ],
        ),
        // 固定モード：再生バー + ボトムシートをキャンバスに被せる
        if (_effectiveViewMode == VideoViewMode.fixed)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [faceScanCard, playbackBar, ?bottomSheet],
              ),
            ),
          ),
        // FAB
        FloatingActionButtonRow(
          onBack: _handleBack,
          onSave: _saveVideo,
          isSaving: _saving,
          onUndo: _undo,
          onRedo: _redo,
          canUndo: _history.canUndo,
          canRedo: _history.canRedo,
          onPreview: _showPreview,
          isPreviewLoading: false,
        ),
        // モード切替ボタン（FABの下）。左パネルのときは不要
        if (!useSidePanel)
          Positioned(
            top: topInset + 60,
            left: 0,
            right: 0,
            child: ViewModeToggle(
              mode: _viewMode,
              anchor: _anchor,
              onModeChanged: (m) => setState(() => _viewMode = m),
              onAnchorChanged: (a) => setState(() => _anchor = a),
            ),
          ),
        // 操作中インジケータ・一時通知（モード切替ボタンの下）
        Positioned(
          top: topInset + 102,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Column(
              children: [
                if (_draggingLayer && selectedLayer != null)
                  _StatusBadge(
                    dotColor: _gesturePointerCount >= 2
                        ? AppTheme.accentBright
                        : AppTheme.danger,
                    label: _gesturePointerCount >= 2
                        ? 'サイズ・回転を調整中'
                        : (_playing ? '動きを記録中' : '位置を調整中'),
                  ),
                if (_toast != null) ...[
                  const SizedBox(height: 6),
                  _StatusBadge(dotColor: AppTheme.accentBright, label: _toast!),
                ],
              ],
            ),
          ),
        ),
        // 出力プレビューは全UIの最前面に重ねる
        if (_showingPreview && _videoController != null)
          ListenableBuilder(
            listenable: _frameTick,
            builder: (context, _) => VideoPreviewOverlay(
              controller: _videoController!,
              layers: _project.layers,
              videoSize: _videoSize,
              currentTime: _currentTime,
              totalDuration: _totalDuration,
              isPlaying: _playing,
              isLoading: _playLoading,
              playbackSpeed: _playbackSpeed,
              onTogglePlay: _togglePlayPause,
              onSeek: _seekTo,
              onSpeedChanged: _setPlaybackSpeed,
              isMuted: _muted,
              onToggleMute: _toggleMute,
              onScrubStart: _onScrubStart,
              onScrubEnd: _onScrubEnd,
              onClose: _closePreview,
            ),
          ),
      ],
    );
  }

  /// 固定モード時、キャンバスを縦方向にシフトする量（-は上、+は下）
  double _verticalShift(double canvasHeight) {
    if (_effectiveViewMode == VideoViewMode.shrink) return 0;
    switch (_anchor) {
      case VerticalAnchor.top:
        // 動画の上部を可視領域に：シフト 0（元の位置で上が見える）
        return 0;
      case VerticalAnchor.center:
        // 動画を上に 25% 移動して中央を可視領域に
        return -canvasHeight * 0.22;
      case VerticalAnchor.bottom:
        // 動画を上に 45% 移動して下部を可視領域に
        return -canvasHeight * 0.42;
    }
  }

  /// 再生中は推定時刻が進むたびにキャンバスだけを再構築する
  Widget _buildCanvas() {
    return ListenableBuilder(
      listenable: _frameTick,
      builder: (context, _) => _buildCanvasContent(),
    );
  }

  Widget _buildCanvasContent() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
        final scale = _fitScale(canvasSize);
        final videoRect = _videoRect(canvasSize);
        final ctrl = _videoController;
        final shiftY = _verticalShift(canvasSize.height);

        return Transform.translate(
          offset: Offset(0, shiftY),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _deselectLayer,
            // 選択中レイヤーがあれば、矩形外からでも移動（1本指）と
            // 回転・拡縮（2本指）ができる
            onScaleStart: (_) {
              final idx = _project.selectedLayerIndex;
              if (idx < 0) return;
              _onLayerGestureStart(idx);
            },
            onScaleUpdate: (d) {
              final idx = _project.selectedLayerIndex;
              if (idx < 0) return;
              _transformLayer(idx, d, scale);
            },
            onScaleEnd: (_) => _onLayerGestureEnd(),
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (ctrl != null)
                  Positioned.fromRect(
                    rect: videoRect,
                    child: VideoPlayer(ctrl),
                  ),
                // モザイク効果（BackdropFilter で実フレームにフィルター適用）
                for (int i = 0; i < _project.layers.length; i++)
                  if (_project.layers[i].visible &&
                      _project.layers[i].hasContent &&
                      _project.layers[i].isActiveAt(_currentTime))
                    MosaicEffectLayer(
                      key: ValueKey('effect_${_project.layers[i].id}'),
                      canvasRect: _layerCanvasRect(
                        _project.layers[i],
                        videoRect,
                        scale,
                      ),
                      type: _project.layers[i].type,
                      shape: _project.layers[i].shape,
                      inverted: _project.layers[i].inverted,
                      fillColor: _project.layers[i].fillColor,
                      barAngle: _project.layers[i].barAngle,
                      intensity: _project.layers[i]
                          .getStateAt(_currentTime)
                          .intensity,
                      rotation: _project.layers[i]
                          .getStateAt(_currentTime)
                          .rotation,
                      mediaScale: scale,
                    ),
                if (!_saving)
                  for (int i = 0; i < _project.layers.length; i++)
                    if (_project.layers[i].visible &&
                        _project.layers[i].hasContent &&
                        _project.layers[i].isActiveAt(_currentTime))
                      MosaicOverlay(
                        key: ValueKey('overlay_${_project.layers[i].id}'),
                        layer: _project.layers[i],
                        canvasRect: _layerCanvasRect(
                          _project.layers[i],
                          videoRect,
                          scale,
                        ),
                        isSelected: i == _project.selectedLayerIndex,
                        onTap: () => _selectLayer(i),
                        onMove: (delta) => _moveLayer(i, delta, scale),
                        onResize: (delta, corner) =>
                            _resizeLayer(i, delta, corner, scale),
                        onTransform: (d) => _transformLayer(i, d, scale),
                        onGestureStart: () => _onLayerGestureStart(i),
                        onGestureEnd: _onLayerGestureEnd,
                      ),
                // 選択中レイヤーの記録済みの動き（表示のみ）
                if (!_saving && _showPath && _selectedPathLayer != null)
                  PathOverlay(
                    key: ValueKey('path_${_selectedPathLayer!.id}'),
                    pathKeyframes: _selectedPathLayer!.pathKeyframes,
                    videoRect: videoRect,
                    scale: scale,
                    currentTime: _currentTime,
                  ),
                if (_saving)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.7),
                      child: Center(
                        child: SizedBox(
                          width: 240,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('動画を書き出し中', style: AppTheme.textHeader),
                              const SizedBox(height: 6),
                              Text(
                                '${(_saveProgress * 100).toStringAsFixed(0)}%',
                                style: AppTheme.textBody.copyWith(
                                  color: AppTheme.accentBright,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 22,
                                ),
                              ),
                              const SizedBox(height: 12),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  value: _saveProgress > 0
                                      ? _saveProgress
                                      : null,
                                  backgroundColor: AppTheme.bgHover,
                                  color: AppTheme.accent,
                                  minHeight: 6,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'モザイクを焼き込んだ動画を\n生成しています',
                                style: AppTheme.textCaption,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// キャンバス上部に出す小さなステータス表示（記録中・一時通知共用）
class _StatusBadge extends StatelessWidget {
  final Color dotColor;
  final String label;

  const _StatusBadge({required this.dotColor, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white,
              fontWeight: FontWeight.w700,
              height: 1.3,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              valueColor: AlwaysStoppedAnimation(AppTheme.accent),
            ),
          ),
          const SizedBox(height: 20),
          Text('動画を読み込んでいます…', style: AppTheme.textBody),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String error;
  final VoidCallback onBack;

  const _ErrorView({required this.error, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.spaceXl),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: AppTheme.danger.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.videocam_off_outlined,
                  size: 36,
                  color: AppTheme.danger,
                ),
              ),
              const SizedBox(height: AppTheme.spaceLg),
              Text('動画を読み込めませんでした', style: AppTheme.textTitle),
              const SizedBox(height: AppTheme.spaceSm),
              Text(
                error,
                style: AppTheme.textBody,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: AppTheme.spaceXl),
              FilledButton.icon(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                label: const Text('戻る'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  final String title;
  final String message;
  final String confirmLabel;
  final Color confirmColor;

  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.confirmColor,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.bgElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.spaceXl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppTheme.textHeader),
            const SizedBox(height: AppTheme.spaceSm),
            Text(message, style: AppTheme.textBody),
            const SizedBox(height: AppTheme.spaceXl),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.textSecondary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                  ),
                  child: const Text('キャンセル'),
                ),
                const SizedBox(width: AppTheme.spaceSm),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: confirmColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    ),
                  ),
                  child: Text(confirmLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
