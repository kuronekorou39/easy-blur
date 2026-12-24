package com.easyblur.easy_blur_app

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import kotlin.math.max
import kotlin.math.min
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

        val durationMs = readDurationMs(inputPath)
        // 0, interval, 2*interval, ... のうち動画の長さ未満の時刻を調べる
        val total = ((durationMs - 1) / intervalMs + 1).toInt()
        // 検出は縮小した画像で行う
        val scale = min(1.0, DETECT_LONG_SIDE.toDouble() / max(videoWidth, videoHeight))
        val width = max(1, (videoWidth * scale).roundToInt())
        val height = max(1, (videoHeight * scale).roundToInt())

        val samples = ArrayList<Map<String, Any>>(total)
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
            VideoFrameSampler.sample(inputPath, intervalMs * 1000, width, height) { frame, timeUs ->
                if (cancelled) throw FaceScanCancelledException()
                val faces = detect(detector, frame, videoWidth, videoHeight)
                val timeMs = timeUs / 1000
                samples.add(mapOf("timeMs" to timeMs.toInt(), "faces" to faces))
                onProgress(min(samples.size, total), total, timeMs, faces.size)
            }
        } finally {
            detector.close()
        }
        // 1コマも読めないまま「顔が無い」という結果にしない
        if (samples.isEmpty()) {
            throw IllegalStateException("動画のコマを読み取れませんでした")
        }
        return samples
    }

    private fun readDurationMs(inputPath: String): Long {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(inputPath)
            return retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()
                ?.takeIf { it > 0 }
                ?: throw IllegalStateException("動画の長さを取得できませんでした")
        } finally {
            retriever.release()
        }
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
        /** 検出にかけるフレームの長辺 (px)。大きいほど小さな顔を拾えるが遅くなる */
        private const val DETECT_LONG_SIDE = 960

        /** 検出対象とする顔の最小幅（フレーム幅に対する比率） */
        private const val MIN_FACE_SIZE = 0.05f
    }
}
