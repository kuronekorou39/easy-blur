package com.easyblur.easy_blur_app

import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaExtractor
import android.media.MediaFormat
import android.util.Log
import android.view.Surface

/** 動画トラックの選択とデコーダーの用意（書き出しと顔検出で共用） */
object VideoDecoders {
    private const val TAG = "VideoDecoders"

    /** [mimePrefix] に一致する最初のトラック。無ければ -1 */
    fun selectTrack(extractor: MediaExtractor, mimePrefix: String): Int =
        (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)
                ?.startsWith(mimePrefix) == true
        } ?: -1

    /**
     * [format] のデコーダーを、[surface] へ出力する設定で起動して返す。
     *
     * iPhone の HDR 動画（Dolby Vision）は、専用のデコーダーを持たない機種が
     * 多い。映像の本体は通常の HEVC なので、その場合は HEVC として読む
     */
    fun start(format: MediaFormat, surface: Surface): MediaCodec {
        var failure: Exception? = null
        for (candidate in listOfNotNull(format, compatibleFormat(format))) {
            val mime = candidate.getString(MediaFormat.KEY_MIME)!!
            var codec: MediaCodec? = null
            try {
                codec = MediaCodec.createDecoderByType(mime)
                codec.configure(candidate, surface, null, 0)
                codec.start()
                return codec
            } catch (e: Exception) {
                Log.w(TAG, "デコーダーを起動できませんでした: $mime", e)
                codec?.release()
                failure = e
            }
        }
        throw RuntimeException("この端末では読み取れない形式の動画です", failure)
    }

    /** Dolby Vision の映像本体を通常の形式として扱うときの設定。該当しなければ null */
    private fun compatibleFormat(source: MediaFormat): MediaFormat? {
        if (source.getString(MediaFormat.KEY_MIME) != DOLBY_VISION) return null
        val mime = when (intOrNull(source, MediaFormat.KEY_PROFILE)) {
            CodecProfileLevel.DolbyVisionProfileDvavSe -> MediaFormat.MIMETYPE_VIDEO_AVC
            // 映像本体が独自の色表現で、通常の形式として読むと色が崩れる
            CodecProfileLevel.DolbyVisionProfileDvheStn -> return null
            else -> MediaFormat.MIMETYPE_VIDEO_HEVC
        }
        val result = MediaFormat.createVideoFormat(
            mime,
            source.getInteger(MediaFormat.KEY_WIDTH),
            source.getInteger(MediaFormat.KEY_HEIGHT),
        )
        // プロファイルなど Dolby Vision 固有の値は引き継がない
        for (key in listOf("csd-0", "csd-1", MediaFormat.KEY_HDR_STATIC_INFO)) {
            source.getByteBuffer(key)?.let { result.setByteBuffer(key, it) }
        }
        for (key in COPIED_INT_KEYS) {
            intOrNull(source, key)?.let { result.setInteger(key, it) }
        }
        return result
    }

    private fun intOrNull(format: MediaFormat, key: String): Int? =
        if (format.containsKey(key)) format.getInteger(key) else null

    private const val DOLBY_VISION = "video/dolby-vision"

    private val COPIED_INT_KEYS = listOf(
        MediaFormat.KEY_ROTATION,
        MediaFormat.KEY_MAX_INPUT_SIZE,
        MediaFormat.KEY_COLOR_STANDARD,
        MediaFormat.KEY_COLOR_TRANSFER,
        MediaFormat.KEY_COLOR_RANGE,
    )
}
