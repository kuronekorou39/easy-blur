import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import '../models/models.dart';
import '../utils/theme.dart';

/// プロジェクトカード用のメディアサムネイル。
/// 画像はファイルを直接縮小表示、動画は先頭フレームを取得して
/// メモリキャッシュする（ホームに戻るたびの再生成を避ける）。
class ProjectThumbnail extends StatefulWidget {
  final EditorProject project;

  const ProjectThumbnail({super.key, required this.project});

  @override
  State<ProjectThumbnail> createState() => _ProjectThumbnailState();
}

class _ProjectThumbnailState extends State<ProjectThumbnail> {
  /// 動画サムネイルのメモリキャッシュ（メディアパス → PNGバイト列）
  static final Map<String, Uint8List?> _videoThumbCache = {};

  Uint8List? _videoThumb;
  bool _loading = false;

  /// メディアファイルが見つからない（外部要因で消えた）プロジェクトか
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _missing = !File(widget.project.mediaPath).existsSync();
    if (widget.project.isVideo && !_missing) {
      _loadVideoThumb();
    }
  }

  Future<void> _loadVideoThumb() async {
    final path = widget.project.mediaPath;
    if (_videoThumbCache.containsKey(path)) {
      _videoThumb = _videoThumbCache[path];
      return;
    }
    setState(() => _loading = true);
    try {
      final bytes = await VideoThumbnail.thumbnailData(
        video: path,
        imageFormat: ImageFormat.JPEG,
        maxWidth: 320,
        quality: 70,
      );
      _videoThumbCache[path] = bytes;
      if (mounted) setState(() => _videoThumb = bytes);
    } catch (_) {
      _videoThumbCache[path] = null;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_missing) return _missingView();
    if (widget.project.isImage) {
      final file = File(widget.project.mediaPath);
      return Image.file(
        file,
        fit: BoxFit.cover,
        cacheWidth: 320,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    if (_videoThumb != null) {
      return Image.memory(
        _videoThumb!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    return _fallback(loading: _loading);
  }

  Widget _missingView() {
    return Container(
      color: AppTheme.bgTertiary,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.broken_image_rounded,
            size: 26,
            color: AppTheme.textMuted.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 4),
          const Text(
            'メディアが\n見つかりません',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _fallback({bool loading = false}) {
    return Container(
      color: AppTheme.bgTertiary,
      alignment: Alignment.center,
      child: loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.textMuted,
              ),
            )
          : Icon(
              widget.project.isVideo
                  ? Icons.videocam_rounded
                  : Icons.image_rounded,
              size: 28,
              color: AppTheme.textMuted.withValues(alpha: 0.5),
            ),
    );
  }
}
