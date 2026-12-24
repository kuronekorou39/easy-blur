package com.easyblur.easy_blur_app

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.opengl.GLES11Ext
import android.opengl.GLES20
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * 動画を先頭から1回だけ通して読み、一定間隔のコマを縮小画像として取り出す。
 *
 * MediaMetadataRetriever で時刻を指定して1コマずつ取り出す方法は、毎回
 * 手前のキーフレームから読み直すので遅く、HDR 動画では取り出せないことが
 * あるため使わない。
 */
object VideoFrameSampler {
    private const val TIMEOUT_US = 10_000L

    /** 目標時刻よりこれだけ早いコマまでは、その時刻のコマとして採用する */
    private const val EARLY_TOLERANCE_US = 10_000L

    /**
     * 入力も出力も進まない待ち（1回 [TIMEOUT_US]）がこれだけ続いたら、
     * 読み取れないとみなす。約10秒。経過時刻で測ると、アプリが裏に回って
     * 止められていた時間まで数えてしまう
     */
    private const val MAX_IDLE_WAITS = 1000

    /**
     * @param intervalUs 取り出す間隔
     * @param width 取り出す画像の幅（回転補正後の向き）
     * @param height 取り出す画像の高さ（回転補正後の向き）
     * @param onFrame 取り出すたびに呼ばれる。(画像, コマの時刻us)。
     *   画像は使い回すので、呼び出しの後まで持ち続けないこと
     * @return 取り出したコマ数
     */
    fun sample(
        inputPath: String,
        intervalUs: Long,
        width: Int,
        height: Int,
        onFrame: (Bitmap, Long) -> Unit,
    ): Int {
        val extractor = MediaExtractor()
        var target: OffscreenSurface? = null
        var painter: FramePainter? = null
        var frames: OutputSurface? = null
        var decoder: MediaCodec? = null
        try {
            extractor.setDataSource(inputPath)
            val track = VideoDecoders.selectTrack(extractor, "video/")
            if (track < 0) throw IllegalStateException("ビデオトラックが見つかりません")
            extractor.selectTrack(track)

            target = OffscreenSurface(width, height).also { it.makeCurrent() }
            painter = FramePainter(width, height)
            frames = OutputSurface(painter.textureId)
            decoder = VideoDecoders.start(extractor.getTrackFormat(track), frames.surface)
            return decode(extractor, decoder, frames, painter, intervalUs, onFrame)
        } finally {
            try {
                decoder?.stop()
            } catch (_: Exception) {
            }
            decoder?.release()
            frames?.release()
            painter?.release()
            target?.release()
            extractor.release()
        }
    }

    private fun decode(
        extractor: MediaExtractor,
        decoder: MediaCodec,
        frames: OutputSurface,
        painter: FramePainter,
        intervalUs: Long,
        onFrame: (Bitmap, Long) -> Unit,
    ): Int {
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var nextUs = 0L
        var count = 0
        var idleWaits = 0
        while (true) {
            var fed = false
            if (!inputDone) {
                val index = decoder.dequeueInputBuffer(0)
                if (index >= 0) {
                    val size = extractor.readSampleData(decoder.getInputBuffer(index)!!, 0)
                    if (size < 0) {
                        decoder.queueInputBuffer(
                            index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                        )
                        inputDone = true
                    } else {
                        fed = true
                        decoder.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }

            // 入力を渡せたときは待たずに続けて渡す。渡せなければ出力が空くのを待つ
            val index = decoder.dequeueOutputBuffer(info, if (fed) 0 else TIMEOUT_US)
            if (fed || index >= 0) {
                idleWaits = 0
            } else if (++idleWaits > MAX_IDLE_WAITS) {
                throw IllegalStateException("動画の読み取りが途中で止まりました")
            }
            if (index < 0) continue
            val timeUs = info.presentationTimeUs
            val wanted = info.size > 0 && timeUs >= nextUs - EARLY_TOLERANCE_US
            // 不要なコマは描画せずに捨てる
            decoder.releaseOutputBuffer(index, wanted)
            if (wanted) {
                frames.awaitNewImage()
                frames.drawImage()
                onFrame(painter.paint(frames.getTransformMatrix()), timeUs)
                count++
                while (nextUs - EARLY_TOLERANCE_US <= timeUs) nextUs += intervalUs
            }
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return count
        }
    }
}

/** デコーダーが出したコマを、向きを補正して縮小し Bitmap に写す */
private class FramePainter(private val width: Int, private val height: Int) {
    val textureId: Int
    private val program = GlProgram.build(VS, FS)
    private val pixels = ByteBuffer.allocateDirect(width * height * 4)
        .order(ByteOrder.nativeOrder())
    private val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    private val quad = ByteBuffer.allocateDirect(QUAD.size * 4)
        .order(ByteOrder.nativeOrder()).asFloatBuffer().put(QUAD)

    init {
        val ids = IntArray(1)
        GLES20.glGenTextures(1, ids, 0)
        textureId = ids[0]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
        for ((name, value) in listOf(
            GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR,
            GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR,
            GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE,
            GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE,
        )) {
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, name, value)
        }
    }

    fun paint(stMatrix: FloatArray): Bitmap {
        GLES20.glViewport(0, 0, width, height)
        GLES20.glUseProgram(program)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
        GLES20.glUniform1i(GLES20.glGetUniformLocation(program, "u_tex"), 0)
        GLES20.glUniformMatrix4fv(
            GLES20.glGetUniformLocation(program, "u_st_matrix"), 1, false, stMatrix, 0
        )
        GLES20.glUniform2f(
            GLES20.glGetUniformLocation(program, "u_texel"), 1f / width, 1f / height
        )
        val aPos = GLES20.glGetAttribLocation(program, "a_pos")
        quad.position(0)
        GLES20.glEnableVertexAttribArray(aPos)
        GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 0, quad)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPos)

        pixels.position(0)
        GLES20.glReadPixels(
            0, 0, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels
        )
        pixels.position(0)
        bitmap.copyPixelsFromBuffer(pixels)
        return bitmap
    }

    fun release() {
        GLES20.glDeleteProgram(program)
        GLES20.glDeleteTextures(1, intArrayOf(textureId), 0)
        bitmap.recycle()
    }

    private companion object {
        val QUAD = floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f)

        // glReadPixels は下の行から読むため、上下を逆さに描いて打ち消す
        const val VS = """
            attribute vec2 a_pos;
            varying vec2 v_uv;
            void main() {
                gl_Position = vec4(a_pos, 0.0, 1.0);
                v_uv = vec2(a_pos.x + 1.0, 1.0 - a_pos.y) * 0.5;
            }
        """

        // 大きく縮小しても細部が欠けないよう、出力1画素の中の4点を平均する
        const val FS = """
            #extension GL_OES_EGL_image_external : require
            precision highp float;
            varying vec2 v_uv;
            uniform samplerExternalOES u_tex;
            uniform mat4 u_st_matrix;
            uniform vec2 u_texel;
            vec3 tap(vec2 offset) {
                vec2 uv = v_uv + offset * u_texel;
                return texture2D(u_tex, (u_st_matrix * vec4(uv, 0.0, 1.0)).xy).rgb;
            }
            void main() {
                vec3 sum = tap(vec2(-0.25, -0.25)) + tap(vec2(0.25, -0.25))
                    + tap(vec2(-0.25, 0.25)) + tap(vec2(0.25, 0.25));
                gl_FragColor = vec4(sum * 0.25, 1.0);
            }
        """
    }
}
