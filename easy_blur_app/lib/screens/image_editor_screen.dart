import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import '../models/models.dart';
import '../painters/mosaic_painter.dart';
import '../utils/editor_layout.dart';
import '../utils/editor_settings.dart';
import '../utils/landscape_layout.dart';
import '../utils/project_history.dart';
import '../utils/project_storage.dart';
import '../utils/theme.dart';
import '../widgets/editor_bottom_sheet.dart';
import '../widgets/floating_action_button_row.dart';
import '../widgets/landscape_editor.dart';
import '../widgets/layer_panel.dart';
import '../widgets/layer_side_panel.dart';
import '../widgets/mosaic_overlay.dart';

class ImageEditorScreen extends StatefulWidget {
  final EditorProject project;

  const ImageEditorScreen({super.key, required this.project});

  @override
  State<ImageEditorScreen> createState() => _ImageEditorScreenState();
}

class _ImageEditorScreenState extends State<ImageEditorScreen> {
  late EditorProject _project;
  ui.Image? _uiImage;
  Size _imageSize = Size.zero;
  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  final GlobalKey _canvasKey = GlobalKey();

  /// 重ねるパネルを開いているか。ユーザーが開閉するまでは
  /// null で、画像を隠さないときだけ開いておく
  bool? _sidePanelOpen;

  /// パネルの位置が変わっても、詳細を開いた状態などを保つ
  final GlobalKey _layerPanelKey = GlobalKey();

  final ProjectHistory _history = ProjectHistory();
  Timer? _historyPushTimer;

  // 2本指ジェスチャ（回転・ピンチ拡縮）の基準値
  int _lastGesturePointerCount = 0;
  double? _gestureBaseRotation;
  Size? _gestureBaseSize;

  @override
  void initState() {
    super.initState();
    _project = widget.project;
    _history.push(_project); // 履歴の基点
    _loadImage();
  }

  @override
  void dispose() {
    ProjectStorage.flush(_project);
    _historyPushTimer?.cancel();
    _uiImage?.dispose();
    super.dispose();
  }

  /// プロジェクトの変更を自動保存（デバウンス付き）+ 履歴にスナップショット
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

  Future<void> _loadImage() async {
    try {
      final file = File(_project.mediaPath);
      if (!await file.exists()) {
        throw Exception('ファイルが見つかりません: ${_project.mediaPath}');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception('ファイルが空です');
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();

      if (!mounted) {
        frame.image.dispose();
        return;
      }

      setState(() {
        _uiImage = frame.image;
        _imageSize = Size(
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        );
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.toString();
      });
    }
  }

  // --- レイヤー管理 ---

  /// 新しいレイヤーを置く位置。パネルに隠れていない部分の中央
  Offset _newLayerPosition() {
    final landscape = _landscape;
    if (landscape != null) {
      return landscape.uncoveredCenter(panelOpen: _isSidePanelOpen);
    }
    return _placement == PanelPlacement.overlay && _isSidePanelOpen
        ? EditorLayout.uncoveredCenter(
            screen: MediaQuery.sizeOf(context),
            media: _imageSize,
            reservedHeight: _reservedHeight,
            panelOnRight: EditorSettings.panelOnRight.value,
          )
        : _imageSize.center(Offset.zero);
  }

  void _addLayer() {
    final position = _newLayerPosition();
    setState(() {
      final layer = _project.addLayer();
      layer.addPathKeyframe(PathPoint(
        time: Duration.zero,
        position: position,
      ));
      layer.addStyleKeyframe(StylePoint(
        time: Duration.zero,
        size: Size(_imageSize.width * 0.35, _imageSize.height * 0.22),
      ));
    });
    _scheduleSave();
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
    setState(() => layer.styleKeyframes.first.intensity = value);
    _scheduleSave();
  }

  void _onRotationChanged(double radians) {
    final layer = _project.selectedLayer;
    if (layer == null || layer.styleKeyframes.isEmpty) return;
    setState(() => layer.styleKeyframes.first.rotation = radians);
    _scheduleSave();
  }

  // --- 座標変換 ---

  double _fitScale(Size canvasSize) {
    if (_imageSize.isEmpty) return 1.0;
    final sx = canvasSize.width / _imageSize.width;
    final sy = canvasSize.height / _imageSize.height;
    return sx < sy ? sx : sy;
  }

  /// キャンバス座標系での画像描画矩形
  Rect _imageRect(Size canvasSize) {
    final scale = _fitScale(canvasSize);
    final imgW = _imageSize.width * scale;
    final imgH = _imageSize.height * scale;
    final left = (canvasSize.width - imgW) / 2;
    final top = (canvasSize.height - imgH) / 2;
    return Rect.fromLTWH(left, top, imgW, imgH);
  }

  /// 画像座標のレイヤー矩形をキャンバス座標に変換
  Rect _layerCanvasRect(MosaicLayer layer, Rect imageRect, double scale) {
    if (!layer.hasContent) return Rect.zero;
    final state = layer.getStateAt(Duration.zero);
    final cx = imageRect.left + state.position.dx * scale;
    final cy = imageRect.top + state.position.dy * scale;
    final w = state.size.width * scale;
    final h = state.size.height * scale;
    return Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);
  }

  // --- レイヤー操作（オーバーレイから呼ばれる）---

  void _moveLayer(int index, Offset canvasDelta, double scale) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || layer.pathKeyframes.isEmpty) return;
    final kf = layer.pathKeyframes.first;
    setState(() {
      kf.position = Offset(
        (kf.position.dx + canvasDelta.dx / scale)
            .clamp(0, _imageSize.width),
        (kf.position.dy + canvasDelta.dy / scale)
            .clamp(0, _imageSize.height),
      );
    });
    _scheduleSave();
  }

  // --- 2本指ジェスチャ（回転・ピンチ拡縮） ---

  void _onLayerGestureStart(int index) {
    if (index < 0 || index >= _project.layers.length) return;
    _captureGestureBase(_project.layers[index]);
    _lastGesturePointerCount = 1;
  }

  void _captureGestureBase(MosaicLayer layer) {
    final state = layer.getStateAt(Duration.zero);
    _gestureBaseRotation = state.rotation;
    _gestureBaseSize = state.size;
  }

  void _onLayerGestureEnd() {
    _gestureBaseRotation = null;
    _gestureBaseSize = null;
    _lastGesturePointerCount = 0;
  }

  /// スケールジェスチャの更新。移動は指の本数によらず適用し、
  /// 2本指のときは加えて回転・ピンチ拡縮を基準に反映する
  void _transformLayer(
      int index, ScaleUpdateDetails details, double scale) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || !layer.hasContent) return;

    // 指の本数が変わると details.rotation / scale がリセットされるため、
    // そのタイミングでレイヤー側の基準も取り直す
    if (details.pointerCount != _lastGesturePointerCount) {
      _captureGestureBase(layer);
      _lastGesturePointerCount = details.pointerCount;
    }

    if (details.focalPointDelta != Offset.zero) {
      _moveLayer(index, details.focalPointDelta, scale);
    }

    if (details.pointerCount >= 2) {
      final baseRotation = _gestureBaseRotation;
      final baseSize = _gestureBaseSize;
      if (baseRotation == null || baseSize == null) return;
      setState(() {
        final style = layer.styleKeyframes.first;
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
          (baseSize.width * details.scale)
              .clamp(20.0, _imageSize.width),
          (baseSize.height * details.scale)
              .clamp(20.0, _imageSize.height),
        );
      });
      _scheduleSave();
    }
  }

  void _resizeLayer(int index, Offset canvasDelta, HandleCorner corner,
      double scale) {
    if (index < 0 || index >= _project.layers.length) return;
    final layer = _project.layers[index];
    if (layer.locked || !layer.hasContent) return;
    final pos = layer.pathKeyframes.first;
    final style = layer.styleKeyframes.first;

    // 画像座標系でのデルタ
    final imgDx = canvasDelta.dx / scale;
    final imgDy = canvasDelta.dy / scale;

    // 各コーナーの挙動（反対側の角が固定）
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
      final newW = (style.size.width + imgDx * widthSign)
          .clamp(20.0, _imageSize.width);
      final newH = (style.size.height + imgDy * heightSign)
          .clamp(20.0, _imageSize.height);
      // 実際のサイズ変化量（clamp 後）
      final actualDw = newW - style.size.width;
      final actualDh = newH - style.size.height;
      style.size = Size(newW, newH);
      // 中心は固定側の反対方向に半分ずつ移動
      pos.position = Offset(
        pos.position.dx + (actualDw * widthSign) / 2,
        pos.position.dy + (actualDh * heightSign) / 2,
      );
    });
    _scheduleSave();
  }

  // --- 保存 ---

  Future<void> _saveImage() async {
    if (_uiImage == null) return;
    setState(() => _saving = true);

    try {
      // 1. 描画→PNGエンコード
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final painter = MosaicPainter(
        mediaImage: _uiImage,
        layers: _project.layers,
        currentTime: Duration.zero,
        mediaSize: _imageSize,
        selectedLayerIndex: null,
        isPreview: false,
      );
      painter.paint(canvas, _imageSize);

      final picture = recorder.endRecording();
      final img = await picture.toImage(
        _imageSize.width.round(),
        _imageSize.height.round(),
      );
      picture.dispose();
      final byteData =
          await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (byteData == null) throw Exception('PNGエンコード失敗');

      // 2. ギャラリーへの書き込み権限を確認
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) {
          throw Exception('ギャラリーへのアクセスが許可されていません');
        }
      }

      // 3. ギャラリーへ保存（Android: 写真アプリ / iOS: 写真Appの"Easy Blur"アルバム）
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final originalName = p.basenameWithoutExtension(_project.mediaPath);
      final filename = '${originalName}_mosaic_$timestamp';

      await Gal.putImageBytes(
        byteData.buffer.asUint8List(),
        album: 'Easy Blur',
        name: filename,
      );

      if (mounted) {
        _showSnack(
          icon: Icons.check_circle_rounded,
          message: '保存しました',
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
      if (mounted) setState(() => _saving = false);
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
                    Text(message,
                        style: AppTheme.textBodyStrong.copyWith(
                            color: AppTheme.textPrimary)),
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
          margin: EditorLayout.noticeMargin(MediaQuery.sizeOf(context)),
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
      _showSnack(
        icon: Icons.hourglass_top_rounded,
        message: '書き出し中は戻れません',
        color: AppTheme.warning,
      );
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
                ? _ErrorView(
                    error: _loadError!,
                    onBack: _handleBack,
                  )
                : ValueListenableBuilder(
                    valueListenable: EditorSettings.panelOnRight,
                    builder: (context, _, _) => _buildEditor(),
                  ),
      ),
    );
  }

  /// 上部のフローティングボタンの高さと余白
  static const double _topBarHeight = 60;

  /// パネルの位置によらず使う高さ
  double get _reservedHeight =>
      MediaQuery.paddingOf(context).vertical + _topBarHeight;

  PanelPlacement get _placement => EditorLayout.placementFor(
        screen: MediaQuery.sizeOf(context),
        media: _imageSize,
        reservedHeight: _reservedHeight,
      );

  /// スマートフォンを横にしたときの配置。それ以外は null
  LandscapeLayout? get _landscape {
    final screen = MediaQuery.sizeOf(context);
    if (!LandscapeLayout.applies(screen)) return null;
    return LandscapeLayout(
      screen: screen,
      padding: MediaQuery.paddingOf(context),
      media: _imageSize,
      onRight: EditorSettings.panelOnRight.value,
    );
  }

  bool get _isSidePanelOpen =>
      _sidePanelOpen ??
      _landscape?.panelFitsBeside ??
      EditorLayout.sidePanelFitsBeside(
        screen: MediaQuery.sizeOf(context),
        media: _imageSize,
        reservedHeight: _reservedHeight,
      );

  Widget _buildEditor() {
    final padding = MediaQuery.paddingOf(context);
    final placement = _placement;
    final useSidePanel = placement == PanelPlacement.overlay;

    final layerPanel = LayerPanel(
      key: _layerPanelKey,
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
    );

    void setPanelOpen(bool open) => setState(() => _sidePanelOpen = open);
    final landscape = _landscape;
    // フローティング戻る/保存ボタン + Undo/Redo
    // 画像はリアルタイムで保存と同じ見た目になるためプレビューボタン不要
    final buttons = FloatingActionButtonRow(
      onBack: _handleBack,
      onSave: _saveImage,
      isSaving: _saving,
      onUndo: _undo,
      onRedo: _redo,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
      vertical: landscape != null,
      onToggleLayers: () => setPanelOpen(!_isSidePanelOpen),
      layerCount: _project.layers.length,
    );
    if (landscape != null) {
      return LandscapeEditor(
        layout: landscape,
        canvas: _buildCanvas(),
        rail: buttons,
        isPanelOpen: _isSidePanelOpen,
        onPanelOpenChanged: setPanelOpen,
        layerCount: _project.layers.length,
        panel: layerPanel,
      );
    }

    return Stack(
      children: [
        Column(
          children: [
            SizedBox(height: padding.top + _topBarHeight),
            Expanded(
              child: LayerSidePanelArea(
                canvas: _buildCanvas(),
                enabled: useSidePanel,
                isOpen: _isSidePanelOpen,
                onOpenChanged: setPanelOpen,
                layerCount: _project.layers.length,
                panel: layerPanel,
              ),
            ),
            if (useSidePanel)
              SizedBox(height: padding.bottom)
            else
              EditorBottomSheet(
                layerCount: _project.layers.length,
                onAdd: _addLayer,
                openHeight: EditorLayout.bottomPanelHeight(
                  screen: MediaQuery.sizeOf(context),
                  media: _imageSize,
                  reservedHeight: _reservedHeight,
                ),
                docked: placement == PanelPlacement.bottom,
                child: layerPanel,
              ),
          ],
        ),
        buttons,
      ],
    );
  }

  Widget _buildCanvas() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final canvasSize =
            Size(constraints.maxWidth, constraints.maxHeight);
        final scale = _fitScale(canvasSize);
        final imageRect = _imageRect(canvasSize);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _deselectLayer, // 画像の空白領域タップで選択解除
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
              // 画像 + モザイク効果を MosaicPainter で一括リアルタイム描画
              // （保存と同じ計算パスで、編集中も出力と同じ見た目）
              Positioned.fill(
                child: RepaintBoundary(
                  key: _canvasKey,
                  child: CustomPaint(
                    painter: MosaicPainter(
                      mediaImage: _uiImage,
                      layers: _project.layers,
                      currentTime: Duration.zero,
                      mediaSize: _imageSize,
                      selectedLayerIndex: null,
                      isPreview: true,
                    ),
                    size: canvasSize,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              // 各レイヤーのオーバーレイ（選択枠・ハンドル）
              for (int i = 0; i < _project.layers.length; i++)
                if (_project.layers[i].visible &&
                    _project.layers[i].hasContent)
                  MosaicOverlay(
                    key: ValueKey('overlay_${_project.layers[i].id}'),
                    layer: _project.layers[i],
                    canvasRect: _layerCanvasRect(
                        _project.layers[i], imageRect, scale),
                    isSelected: i == _project.selectedLayerIndex,
                    onTap: () => _selectLayer(i),
                    onMove: (delta) => _moveLayer(i, delta, scale),
                    onResize: (delta, corner) =>
                        _resizeLayer(i, delta, corner, scale),
                    onTransform: (d) => _transformLayer(i, d, scale),
                    onGestureStart: () => _onLayerGestureStart(i),
                    onGestureEnd: _onLayerGestureEnd,
                  ),
            ],
          ),
        );
      },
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
          Text('画像を読み込んでいます…', style: AppTheme.textBody),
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
                  Icons.broken_image_outlined,
                  size: 36,
                  color: AppTheme.danger,
                ),
              ),
              const SizedBox(height: AppTheme.spaceLg),
              Text('画像を読み込めませんでした', style: AppTheme.textTitle),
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
                      horizontal: 28, vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppTheme.radiusMedium),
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
                        horizontal: 20, vertical: 12),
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
                        horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTheme.radiusSmall),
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
