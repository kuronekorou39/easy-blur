package com.easyblur.easy_blur_app

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/** 顔検出がキャンセルされたことを表す */
class FaceScanCancelledException : Exception("顔検出はキャンセルされました")

/**
 * 動画を一定間隔でサンプリングし、各フレームの顔の位置を検出する。
 * 検出は ML Kit の同梱モデルで行い、フレームは端末の外へ送らない。
 *
 * [scan] は時間がかかるため、UI スレッド以外から呼ぶこと。
 */
class FaceScanner {
    @Volatile
    private var cancelled = false

    /** 実行中の [scan] を次のフレームの切れ目で中断させる */
    fun cancel() {
        cancelled = true
    }

    /**
     * @param inputPath 動画ファイルのパス
     * @param intervalMs サンプリング間隔
     * @param videoWidth 動画の表示サイズ（回転補正後）の幅
     * @param videoHeight 動画の表示サイズ（回転補正後）の高さ
     * @param onProgress 1コマ調べるごとの経過。(調べ終えたコマ数, 全コマ数,
     *   そのコマの時刻ms, そのコマで見つかった顔の数)。呼び出し元のスレッドで呼ばれる
     * @return サンプルごとの `{timeMs, faces: [{cx, cy, w, h}]}`。
     *   座標は表示サイズの座標系（左上原点・px）。顔が無いサンプルも含む
     */
    fun scan(
        inputPath: String,
        intervalMs: Long,
        videoWidth: Int,
        videoHeight: Int,
        onProgress: (Int, Int, Long, Int) -> Unit
    ): List<Map<String, Any>> {
        require(intervalMs > 0) { "サンプリング間隔が不正です" }
        require(videoWidth > 0 && videoHeight > 0) { "動画サイズが不正です" }

        val retriever = MediaMetadataRetriever()
        val detector = FaceDetection.getClient(
            FaceDetectorOptions.Builder()
                .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
                .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_NONE)
                .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_NONE)
                .setContourMode(FaceDetectorOptions.CONTOUR_MODE_NONE)
                .setMinFaceSize(MIN_FACE_SIZE)
                .build()
        )
        try {
            retriever.setDataSource(inputPath)
            val durationMs = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            if (durationMs <= 0) {
                throw IllegalStateException("動画の長さを取得できませんでした")
            }

            // 0, interval, 2*interval, ... のうち動画の長さ未満の時刻を調べる
            val sampleCount = ((durationMs - 1) / intervalMs + 1).toInt()
            val samples = ArrayList<Map<String, Any>>(sampleCount)
            var aspectWarned = false

            for (i in 0 until sampleCount) {
                if (cancelled) throw FaceScanCancelledException()
                val timeMs = i * intervalMs
                val frame = fetchFrame(retriever, timeMs * 1000)
                val faces: List<Map<String, Double>> = if (frame == null) {
                    emptyList()
                } else {
                    try {
                        if (!aspectWarned &&
                            !sameAspect(frame, videoWidth, videoHeight)
                        ) {
                            aspectWarned = true
                            Log.w(
                                TAG,
                                "フレームの縦横比が表示サイズと一致しません: " +
                                    "frame=${frame.width}x${frame.height} " +
                                    "video=${videoWidth}x$videoHeight"
                            )
                        }
                        detect(detector, frame, videoWidth, videoHeight)
                    } finally {
                        frame.recycle()
                    }
                }
                samples.add(mapOf("timeMs" to timeMs.toInt(), "faces" to faces))
                onProgress(i + 1, sampleCount, timeMs, faces.size)
            }
            return samples
        } finally {
            detector.close()
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    /**
     * 検出用に縮小したフレームを取り出す。取得できなければ null。
     * 返る Bitmap は回転補正済み（表示向き）である前提
     */
    private fun fetchFrame(
        retriever: MediaMetadataRetriever,
        timeUs: Long
    ): Bitmap? {
        val raw: Bitmap? = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                // 縦横比を保ったまま指定の枠に収まる大きさで返る
                retriever.getScaledFrameAtTime(
                    timeUs,
                    MediaMetadataRetriever.OPTION_CLOSEST,
                    DETECT_LONG_SIDE,
                    DETECT_LONG_SIDE
                )
            } else {
                retriever.getFrameAtTime(
                    timeUs,
                    MediaMetadataRetriever.OPTION_CLOSEST
                )?.let { shrink(it) }
            }
        } catch (e: Exception) {
            Log.w(TAG, "フレームを取得できませんでした: ${timeUs}us", e)
            null
        }
        if (raw == null) return null
        // ML Kit の Bitmap 入力は ARGB_8888 が前提
        if (raw.config == Bitmap.Config.ARGB_8888) return raw
        val converted = raw.copy(Bitmap.Config.ARGB_8888, false)
        raw.recycle()
        return converted
    }

    /** 長辺が [DETECT_LONG_SIDE] を超える Bitmap を縮小する。元は解放する */
    private fun shrink(source: Bitmap): Bitmap {
        val longSide = max(source.width, source.height)
        if (longSide <= DETECT_LONG_SIDE) return source
        val scale = DETECT_LONG_SIDE.toFloat() / longSide
        val scaled = Bitmap.createScaledBitmap(
            source,
            max(1, (source.width * scale).roundToInt()),
            max(1, (source.height * scale).roundToInt()),
            true
        )
        if (scaled !== source) source.recycle()
        return scaled
    }

    private fun sameAspect(frame: Bitmap, videoWidth: Int, videoHeight: Int): Boolean {
        val frameAspect = frame.width.toDouble() / frame.height
        val videoAspect = videoWidth.toDouble() / videoHeight
        return abs(frameAspect - videoAspect) / videoAspect < ASPECT_TOLERANCE
    }

    /** フレーム内の顔を検出し、表示サイズの座標系へ換算して返す */
    private fun detect(
        detector: FaceDetector,
        frame: Bitmap,
        videoWidth: Int,
        videoHeight: Int
    ): List<Map<String, Double>> {
        val image = InputImage.fromBitmap(frame, 0)
        val faces = Tasks.await(detector.process(image))
        val scaleX = videoWidth.toDouble() / frame.width
        val scaleY = videoHeight.toDouble() / frame.height
        return faces.map { face ->
            val box = face.boundingBox
            mapOf(
                "cx" to box.exactCenterX() * scaleX,
                "cy" to box.exactCenterY() * scaleY,
                "w" to box.width() * scaleX,
                "h" to box.height() * scaleY
            )
        }
    }

    companion object {
        private const val TAG = "FaceScanner"

        /** 検出にかけるフレームの長辺 (px)。大きいほど小さな顔を拾えるが遅くなる */
        private const val DETECT_LONG_SIDE = 960

        /** 検出対象とする顔の最小幅（フレーム幅に対する比率） */
        private const val MIN_FACE_SIZE = 0.05f

        /** フレームと表示サイズの縦横比が食い違っているとみなす相対差 */
        private const val ASPECT_TOLERANCE = 0.05
    }
}
