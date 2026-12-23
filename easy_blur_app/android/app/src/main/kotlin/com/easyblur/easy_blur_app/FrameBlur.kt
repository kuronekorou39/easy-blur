package com.easyblur.easy_blur_app

import android.opengl.GLES20
import java.nio.FloatBuffer
import kotlin.math.max

/**
 * 動画フレーム全体のガウスぼかしを、オフスクリーンのテクスチャに作る。
 *
 * 強いぼかしを原寸のまま少ないサンプル数で行うと、元の絵がずれて重なるだけで
 * 文字などが読めてしまう。そのため半分ずつ縮小してから縦横2回に分けてぼかす。
 *
 * [width] x [height] は出力サイズ。[quad] はフルスクリーンクアッド
 * （位置+UV 交互格納）。[drawFrame] は現在のビューポートへ、出力の向きに
 * 補正した動画フレームを描く処理。
 */
class FrameBlur(
    private val width: Int,
    private val height: Int,
    private val quad: FloatBuffer,
    private val drawFrame: (stMatrix: FloatArray) -> Unit,
) {
    private class Target(val framebuffer: Int, val texture: Int, val width: Int, val height: Int)

    private val program = GlProgram.build(VS, FS)
    private val aPos = GLES20.glGetAttribLocation(program, "a_pos")
    private val aUv = GLES20.glGetAttribLocation(program, "a_uv")
    private val uTex = GLES20.glGetUniformLocation(program, "u_tex")
    private val uStep = GLES20.glGetUniformLocation(program, "u_step")
    private val uSigma = GLES20.glGetUniformLocation(program, "u_sigma")

    /** 縮小段ごとの描画先。添字 k が 1/2^k の大きさ */
    private val levels = arrayOfNulls<Target>(MAX_LEVEL + 1)
    private val scratch = arrayOfNulls<Target>(MAX_LEVEL + 1)

    private var cachedSigma = -1f
    private var cachedTexture = 0

    /** 新しいフレームの描画を始める前に呼ぶ */
    fun beginFrame() {
        cachedSigma = -1f
    }

    /**
     * 標準偏差 [sigmaPx]（出力のピクセル）でぼかしたテクスチャを返す。
     * フレームバッファとビューポートを変更するので、呼び出し側で戻すこと。
     */
    fun render(stMatrix: FloatArray, sigmaPx: Float): Int {
        if (sigmaPx == cachedSigma) return cachedTexture

        var level = 1
        while (level < MAX_LEVEL && sigmaPx / (1 shl level) > MAX_LEVEL_SIGMA) level++

        bind(target(levels, 1))
        drawFrame(stMatrix)
        for (k in 2..level) {
            pass(target(levels, k - 1), target(levels, k), 0f, 0f, 0f)
        }

        val image = target(levels, level)
        val temp = target(scratch, level)
        val sigma = sigmaPx / (1 shl level)
        pass(image, temp, 1f / image.width, 0f, sigma)
        pass(temp, image, 0f, 1f / image.height, sigma)

        cachedSigma = sigmaPx
        cachedTexture = image.texture
        return image.texture
    }

    fun release() {
        GLES20.glDeleteProgram(program)
        for (t in levels.filterNotNull() + scratch.filterNotNull()) {
            GLES20.glDeleteFramebuffers(1, intArrayOf(t.framebuffer), 0)
            GLES20.glDeleteTextures(1, intArrayOf(t.texture), 0)
        }
        levels.fill(null)
        scratch.fill(null)
    }

    private fun bind(t: Target) {
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, t.framebuffer)
        GLES20.glViewport(0, 0, t.width, t.height)
    }

    /** [from] を [to] に描く。[sigma] が 0 ならそのまま写す（縮小用） */
    private fun pass(from: Target, to: Target, stepX: Float, stepY: Float, sigma: Float) {
        bind(to)
        GLES20.glUseProgram(program)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, from.texture)
        GLES20.glUniform1i(uTex, 0)
        GLES20.glUniform2f(uStep, stepX, stepY)
        GLES20.glUniform1f(uSigma, sigma)

        quad.position(0)
        GLES20.glEnableVertexAttribArray(aPos)
        GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 16, quad)
        quad.position(2)
        GLES20.glEnableVertexAttribArray(aUv)
        GLES20.glVertexAttribPointer(aUv, 2, GLES20.GL_FLOAT, false, 16, quad)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPos)
        GLES20.glDisableVertexAttribArray(aUv)
    }

    private fun target(pool: Array<Target?>, level: Int): Target =
        pool[level] ?: createTarget(
            max(1, width shr level),
            max(1, height shr level),
        ).also { pool[level] = it }

    private fun createTarget(w: Int, h: Int): Target {
        val ids = IntArray(1)
        GLES20.glGenTextures(1, ids, 0)
        val texture = ids[0]
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture)
        GLES20.glTexImage2D(
            GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, w, h, 0,
            GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null
        )
        for ((name, value) in listOf(
            GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR,
            GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR,
            GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE,
            GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE,
        )) {
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, name, value)
        }

        GLES20.glGenFramebuffers(1, ids, 0)
        val framebuffer = ids[0]
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, framebuffer)
        GLES20.glFramebufferTexture2D(
            GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0,
            GLES20.GL_TEXTURE_2D, texture, 0
        )
        val status = GLES20.glCheckFramebufferStatus(GLES20.GL_FRAMEBUFFER)
        if (status != GLES20.GL_FRAMEBUFFER_COMPLETE) {
            throw RuntimeException("Framebuffer incomplete: $status")
        }
        return Target(framebuffer, texture, w, h)
    }

    companion object {
        private const val MAX_LEVEL = 6

        /** 縮小後の標準偏差の上限。シェーダーの片側 15 サンプルが 2.5σ に当たる */
        private const val MAX_LEVEL_SIGMA = 6f

        private const val VS = """
            attribute vec4 a_pos;
            attribute vec2 a_uv;
            varying vec2 v_uv;
            void main() {
                gl_Position = a_pos;
                v_uv = a_uv;
            }
        """

        private const val FS = """
            precision highp float;
            varying vec2 v_uv;
            uniform sampler2D u_tex;
            uniform vec2 u_step;
            uniform float u_sigma;
            void main() {
                if (u_sigma <= 0.0) {
                    gl_FragColor = texture2D(u_tex, v_uv);
                    return;
                }
                vec4 sum = vec4(0.0);
                float total = 0.0;
                for (int i = -15; i <= 15; i++) {
                    float x = float(i);
                    float weight = exp(-x * x / (2.0 * u_sigma * u_sigma));
                    sum += texture2D(u_tex, v_uv + u_step * x) * weight;
                    total += weight;
                }
                gl_FragColor = sum / total;
            }
        """
    }
}
