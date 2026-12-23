package com.easyblur.easy_blur_app

import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.Matrix
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

/**
 * フレームに OES テクスチャを描画し、その上にモザイク効果レイヤーを重ねる GL レンダラー。
 *
 * - ベース動画: samplerExternalOES + フルスクリーンクアッド
 * - ピクセレート: UV 量子化
 * - ぼかし: [FrameBlur] で作ったぼかし済みフレームを貼る
 * - 黒塗り: 単色
 *
 * 出力サイズは encoder のサイズ (outputWidth x outputHeight) に合わせ、
 * デコーダーからの動画がその中に合うように描画する。
 */
class MosaicRenderer(
    private val outputWidth: Int,
    private val outputHeight: Int,
) {
    var oesTextureId: Int = 0
        private set

    private var baseProgram = 0
    private var mosaicProgram = 0

    private var aPosBase = 0
    private var aUvBase = 0
    private var uTexBase = 0
    private var uMvpBase = 0
    private var uStMatrixBase = 0

    private var aPosMosaic = 0
    private var aUvMosaic = 0
    private var uTexMosaic = 0
    private var uStMatrixMosaic = 0
    private var uSampleBoxMosaic = 0
    private var uEffectMosaic = 0
    private var uIntensityMosaic = 0
    private var uShapeMosaic = 0
    private var uInvertedMosaic = 0
    private var uFillColorMosaic = 0
    private var uRotationMosaic = 0
    private var uBarAngleMosaic = 0
    private var uBoxSizePxMosaic = 0
    private var uOutputPxMosaic = 0
    private var uBlurTexMosaic = 0

    private lateinit var vertexBuf: FloatBuffer
    private lateinit var frameBlur: FrameBlur
    private val mvpMatrix = FloatArray(16)

    fun setup() {
        // OES テクスチャ作成
        val ids = IntArray(1)
        GLES20.glGenTextures(1, ids, 0)
        oesTextureId = ids[0]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MIN_FILTER,
            GLES20.GL_LINEAR
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MAG_FILTER,
            GLES20.GL_LINEAR
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_S,
            GLES20.GL_CLAMP_TO_EDGE
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_T,
            GLES20.GL_CLAMP_TO_EDGE
        )

        // 頂点バッファ（フルスクリーンクアッド、位置+UV 交互格納）
        // NDC: (-1, -1) to (1, 1), UV: (0,0) to (1,1)
        val quad = floatArrayOf(
            -1f, -1f, 0f, 0f,
            1f, -1f, 1f, 0f,
            -1f, 1f, 0f, 1f,
            1f, 1f, 1f, 1f,
        )
        vertexBuf = ByteBuffer.allocateDirect(quad.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer().apply { put(quad); position(0) }

        // MVPはidentity。回転と Y 軸反転は SurfaceTexture の transformMatrix で扱う
        Matrix.setIdentityM(mvpMatrix, 0)

        // シェーダープログラム
        baseProgram = GlProgram.build(VS_BASE, FS_BASE)
        aPosBase = GLES20.glGetAttribLocation(baseProgram, "a_pos")
        aUvBase = GLES20.glGetAttribLocation(baseProgram, "a_uv")
        uTexBase = GLES20.glGetUniformLocation(baseProgram, "u_tex")
        uMvpBase = GLES20.glGetUniformLocation(baseProgram, "u_mvp")
        uStMatrixBase = GLES20.glGetUniformLocation(baseProgram, "u_st_matrix")

        mosaicProgram = GlProgram.build(VS_MOSAIC, FS_MOSAIC)
        aPosMosaic = GLES20.glGetAttribLocation(mosaicProgram, "a_pos")
        aUvMosaic = GLES20.glGetAttribLocation(mosaicProgram, "a_uv")
        uTexMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_tex")
        uStMatrixMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_st_matrix")
        uSampleBoxMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_sample_box")
        uEffectMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_effect")
        uIntensityMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_intensity")
        uShapeMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_shape")
        uInvertedMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_inverted")
        uFillColorMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_fill_color")
        uRotationMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_rotation")
        uBarAngleMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_bar_angle")
        uBoxSizePxMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_box_size_px")
        uOutputPxMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_output_px")
        uBlurTexMosaic = GLES20.glGetUniformLocation(mosaicProgram, "u_blur_tex")

        frameBlur = FrameBlur(outputWidth, outputHeight, vertexBuf, ::drawBaseFrame)
    }

    /**
     * 1フレーム分描画：
     * - ベース動画フレーム
     * - 各レイヤー（時間範囲内）のモザイク効果
     *
     * [stMatrix] は SurfaceTexture.getTransformMatrix の結果。
     * OES テクスチャの Y 軸反転・回転補正が含まれている。
     */
    fun drawMosaics(
        layers: List<LayerParam>,
        timeUs: Long,
        stMatrix: FloatArray,
    ) {
        // ビューポート
        GLES20.glViewport(0, 0, outputWidth, outputHeight)
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)

        // ベース動画描画
        drawBaseFrame(stMatrix)
        frameBlur.beginFrame()

        // モザイク描画（表示座標系で位置指定）
        for (layer in layers) {
            if (!layer.isActiveAt(timeUs)) continue
            if (layer.keyframes.isEmpty()) continue
            val state = layer.getStateAt(timeUs)
            drawMosaicLayer(layer, state, stMatrix)
        }
    }

    private fun drawBaseFrame(stMatrix: FloatArray) {
        GLES20.glUseProgram(baseProgram)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            oesTextureId
        )
        GLES20.glUniform1i(uTexBase, 0)
        GLES20.glUniformMatrix4fv(uMvpBase, 1, false, mvpMatrix, 0)
        GLES20.glUniformMatrix4fv(uStMatrixBase, 1, false, stMatrix, 0)

        vertexBuf.position(0)
        GLES20.glEnableVertexAttribArray(aPosBase)
        GLES20.glVertexAttribPointer(aPosBase, 2, GLES20.GL_FLOAT, false, 16, vertexBuf)
        vertexBuf.position(2)
        GLES20.glEnableVertexAttribArray(aUvBase)
        GLES20.glVertexAttribPointer(aUvBase, 2, GLES20.GL_FLOAT, false, 16, vertexBuf)

        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

        GLES20.glDisableVertexAttribArray(aPosBase)
        GLES20.glDisableVertexAttribArray(aUvBase)
    }

    /**
     * モザイクレイヤーを描画。
     * 画面座標系 (outputWidth, outputHeight) でレイヤーの矩形を求め、
     * その位置に矩形クアッドを描画する。シェーダー内で効果を適用。
     */
    private fun drawMosaicLayer(
        layer: LayerParam,
        kf: KeyframeParam,
        stMatrix: FloatArray,
    ) {
        val blurTexture = if (layer.type == MosaicType.BLUR) {
            val sigma = max(1f, kf.intensity * BLUR_SIGMA_PER_INTENSITY)
            frameBlur.render(stMatrix, sigma).also {
                // 描画先をエンコーダーの画面に戻す
                GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
                GLES20.glViewport(0, 0, outputWidth, outputHeight)
            }
        } else 0

        GLES20.glUseProgram(mosaicProgram)
        // サンプラーの型が違うテクスチャは、使わないときも別のユニットを指す必要がある
        GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, blurTexture)
        GLES20.glUniform1i(uBlurTexMosaic, 1)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            oesTextureId
        )
        GLES20.glUniform1i(uTexMosaic, 0)
        GLES20.glUniformMatrix4fv(uStMatrixMosaic, 1, false, stMatrix, 0)

        // レイヤー矩形のUV座標（u_sample_box に渡す、反転判定でも使う）
        val w = outputWidth.toFloat()
        val h = outputHeight.toFloat()
        val u0 = (kf.cx - kf.w / 2f) / w
        val u1 = (kf.cx + kf.w / 2f) / w
        val v0 = 1f - (kf.cy + kf.h / 2f) / h
        val v1 = 1f - (kf.cy - kf.h / 2f) / h

        // 反転モードは全画面クアッドで描画（シェーダーが矩形外のみエフェクト）
        val quad: FloatArray = if (layer.inverted) {
            floatArrayOf(
                -1f, -1f, 0f, 0f,
                1f, -1f, 1f, 0f,
                -1f, 1f, 0f, 1f,
                1f, 1f, 1f, 1f,
            )
        } else {
            // 回転した形状が収まる大きさの範囲を描く（内外はシェーダーで判定）
            val c = abs(cos(kf.rotation))
            val s = abs(sin(kf.rotation))
            val halfW = (kf.w * c + kf.h * s) / 2f
            val halfH = (kf.w * s + kf.h * c) / 2f
            val qu0 = (kf.cx - halfW) / w
            val qu1 = (kf.cx + halfW) / w
            val qv0 = 1f - (kf.cy + halfH) / h
            val qv1 = 1f - (kf.cy - halfH) / h
            val x0 = qu0 * 2f - 1f
            val x1 = qu1 * 2f - 1f
            val y0 = qv0 * 2f - 1f
            val y1 = qv1 * 2f - 1f
            floatArrayOf(
                x0, y0, qu0, qv0,
                x1, y0, qu1, qv0,
                x0, y1, qu0, qv1,
                x1, y1, qu1, qv1,
            )
        }
        val quadBuf = ByteBuffer.allocateDirect(quad.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer().apply { put(quad); position(0) }

        // レイヤー効果のuniform
        val effect = when (layer.type) {
            MosaicType.PIXELATE -> 0
            MosaicType.BLUR -> 1
            MosaicType.FILL -> 2
            MosaicType.NOISE -> 3
            MosaicType.BARS -> 4
        }
        val shape = when (layer.shape) {
            MosaicShape.RECTANGLE -> 0
            MosaicShape.ELLIPSE -> 1
            MosaicShape.TRIANGLE -> 2
            MosaicShape.HEART -> 3
        }
        GLES20.glUniform1i(uEffectMosaic, effect)
        GLES20.glUniform1i(uShapeMosaic, shape)
        GLES20.glUniform1i(uInvertedMosaic, if (layer.inverted) 1 else 0)
        GLES20.glUniform1f(uIntensityMosaic, max(2f, kf.intensity))
        GLES20.glUniform4f(uSampleBoxMosaic, u0, v0, u1, v1)
        // ARGB int → RGBA float
        val a = ((layer.fillColor shr 24) and 0xFF) / 255f
        val r = ((layer.fillColor shr 16) and 0xFF) / 255f
        val g = ((layer.fillColor shr 8) and 0xFF) / 255f
        val b = (layer.fillColor and 0xFF) / 255f
        GLES20.glUniform4f(uFillColorMosaic, r, g, b, a)
        GLES20.glUniform1f(uRotationMosaic, kf.rotation)
        GLES20.glUniform1f(uBarAngleMosaic, layer.barAngle)
        // 回転や角度をピクセル空間で扱うための寸法（縦横比で歪ませないため）
        GLES20.glUniform2f(uBoxSizePxMosaic, kf.w, kf.h)
        GLES20.glUniform2f(uOutputPxMosaic, w, h)

        quadBuf.position(0)
        GLES20.glEnableVertexAttribArray(aPosMosaic)
        GLES20.glVertexAttribPointer(aPosMosaic, 2, GLES20.GL_FLOAT, false, 16, quadBuf)
        quadBuf.position(2)
        GLES20.glEnableVertexAttribArray(aUvMosaic)
        GLES20.glVertexAttribPointer(aUvMosaic, 2, GLES20.GL_FLOAT, false, 16, quadBuf)

        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

        GLES20.glDisableVertexAttribArray(aPosMosaic)
        GLES20.glDisableVertexAttribArray(aUvMosaic)
    }

    fun release() {
        if (::frameBlur.isInitialized) frameBlur.release()
        if (baseProgram != 0) GLES20.glDeleteProgram(baseProgram)
        if (mosaicProgram != 0) GLES20.glDeleteProgram(mosaicProgram)
        if (oesTextureId != 0) {
            val ids = intArrayOf(oesTextureId)
            GLES20.glDeleteTextures(1, ids, 0)
        }
    }

    companion object {
        // 強度の意味はプレビューと共通。値は Dart 側の MosaicLayer
        // （pixelBlockPerIntensity / blurSigmaPerIntensity）と揃える
        private const val PIXEL_BLOCK_PER_INTENSITY = 0.5f
        private const val BLUR_SIGMA_PER_INTENSITY = 3.0f

        private const val VS_BASE = """
            attribute vec4 a_pos;
            attribute vec2 a_uv;
            uniform mat4 u_mvp;
            uniform mat4 u_st_matrix;
            varying vec2 v_uv;
            void main() {
                gl_Position = u_mvp * a_pos;
                v_uv = (u_st_matrix * vec4(a_uv, 0.0, 1.0)).xy;
            }
        """

        private const val FS_BASE = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 v_uv;
            uniform samplerExternalOES u_tex;
            void main() {
                gl_FragColor = texture2D(u_tex, v_uv);
            }
        """

        private const val VS_MOSAIC = """
            attribute vec4 a_pos;
            attribute vec2 a_uv;
            uniform mat4 u_st_matrix;
            varying vec2 v_uv;
            varying vec2 v_local;
            void main() {
                gl_Position = a_pos;
                v_uv = (u_st_matrix * vec4(a_uv, 0.0, 1.0)).xy;
                // ローカル座標 (0,0)〜(1,1)
                v_local = a_uv;
            }
        """

        private const val FS_MOSAIC = """
            #extension GL_OES_EGL_image_external : require
            // 座標をピクセル単位で扱うため highp。頂点シェーダーと共有する
            // u_st_matrix の精度を揃える意味もある
            precision highp float;
            varying vec2 v_uv;
            varying vec2 v_local;
            uniform samplerExternalOES u_tex;
            uniform sampler2D u_blur_tex;
            uniform mat4 u_st_matrix;
            uniform vec4 u_sample_box;
            uniform int u_effect;
            uniform int u_shape;
            uniform int u_inverted;
            uniform vec4 u_fill_color;
            uniform float u_intensity;
            uniform float u_rotation;
            uniform float u_bar_angle;
            uniform vec2 u_box_size_px;
            uniform vec2 u_output_px;

            void main() {
                // 位置の判定は出力画面の座標（v_local）で行う。v_uv は動画の
                // 回転・上下反転の補正が掛かった後の値で、矩形とは座標系が違う
                vec2 boxSize = u_sample_box.zw - u_sample_box.xy;
                vec2 boxCenter = (u_sample_box.xy + u_sample_box.zw) * 0.5;

                // 矩形の中心からのずれ（ピクセル、プレビューと同じく下向きが正）
                vec2 offsetPx = (v_local - boxCenter) * u_output_px * vec2(1.0, -1.0);
                // レイヤーの回転を打ち消してから、矩形ローカル座標 (0..1、
                // 左上原点) にする
                float cR = cos(u_rotation);
                float sR = sin(u_rotation);
                vec2 local = vec2(
                    offsetPx.x * cR + offsetPx.y * sR,
                    -offsetPx.x * sR + offsetPx.y * cR
                ) / u_box_size_px + 0.5;

                // 形状内判定
                bool inBox = (local.x >= 0.0 && local.x <= 1.0
                           && local.y >= 0.0 && local.y <= 1.0);
                if (u_shape == 1) {
                    // 楕円
                    vec2 d = local - vec2(0.5);
                    float e = (d.x * d.x) / 0.25 + (d.y * d.y) / 0.25;
                    inBox = e <= 1.0;
                } else if (u_shape == 2) {
                    // 上向き三角形：頂点(0.5,0), 底辺(0,1)〜(1,1)
                    // 重心座標で内外判定
                    vec2 a = vec2(0.5, 0.0);
                    vec2 b = vec2(0.0, 1.0);
                    vec2 c = vec2(1.0, 1.0);
                    vec2 v0 = c - b;
                    vec2 v1 = a - b;
                    vec2 v2 = local - b;
                    float dot00 = dot(v0, v0);
                    float dot01 = dot(v0, v1);
                    float dot02 = dot(v0, v2);
                    float dot11 = dot(v1, v1);
                    float dot12 = dot(v1, v2);
                    float invDenom = 1.0 / (dot00 * dot11 - dot01 * dot01);
                    float u = (dot11 * dot02 - dot01 * dot12) * invDenom;
                    float v = (dot00 * dot12 - dot01 * dot02) * invDenom;
                    inBox = (u >= 0.0) && (v >= 0.0) && (u + v <= 1.0);
                } else if (u_shape == 3) {
                    // ハート：(-1..1) に正規化、UV座標系の y 反転で上向きハート
                    // ハート方程式: (x² + y² - 1)³ - x²y³ ≤ 0
                    vec2 p = (local - 0.5) * 2.4; // 矩形に収まるよう少し縮小
                    float ry = -p.y; // y軸反転（数学座標→UV）
                    float t = p.x * p.x + ry * ry - 1.0;
                    inBox = (t * t * t - p.x * p.x * ry * ry * ry) <= 0.0;
                }
                // 反転モードでは内外判定を反転
                bool shouldApply = (u_inverted == 1) ? !inBox : inBox;
                if (!shouldApply) discard;

                if (u_effect == 2) {
                    // 単色塗り（バケツ）
                    gl_FragColor = u_fill_color;
                } else if (u_effect == 4) {
                    // 黒のり（ストライプ）。ピクセル空間で角度を扱い、プレビューと一致させる。
                    vec2 px = (local - vec2(0.5)) * u_box_size_px;
                    float cBA = cos(-u_bar_angle);
                    float sBA = sin(-u_bar_angle);
                    vec2 rot = vec2(
                        px.x * cBA - px.y * sBA,
                        px.x * sBA + px.y * cBA
                    );
                    float diag = length(u_box_size_px);
                    float cycles = clamp(u_intensity, 2.0, 60.0);
                    float period = diag / cycles;
                    float pos = fract(rot.y / period + 0.5);
                    if (pos > 0.6) discard;
                    gl_FragColor = u_fill_color;
                } else if (u_effect == 3) {
                    // ノイズ（決定論的疑似乱数）
                    float n = fract(sin(dot(v_uv * 1000.0, vec2(12.9898, 78.233))) * 43758.5453);
                    gl_FragColor = vec4(vec3(n), 1.0);
                } else if (u_effect == 0) {
                    // ピクセレート: サンプリングUVを量子化。
                    // プレビュー(MosaicPainter)と同じく「強度 = ブロックの
                    // ピクセルサイズ」基準にし、レイヤーの大小によらず
                    // 同じ粗さになるようセル数を矩形サイズから求める。
                    float blockPx = max(2.0, u_intensity * $PIXEL_BLOCK_PER_INTENSITY);
                    vec2 cells = max(u_box_size_px / blockPx, vec2(1.0));
                    // サンプリングは回転補正なしのローカル座標で行う
                    vec2 sLocal = (v_local - u_sample_box.xy) / boxSize;
                    vec2 quantized = (floor(sLocal * cells) + 0.5) / cells;
                    vec2 outUv = u_sample_box.xy + quantized * boxSize;
                    // 動画から色を読む直前に、回転・反転の補正を掛ける
                    vec2 sampleUv = (u_st_matrix * vec4(outUv, 0.0, 1.0)).xy;
                    gl_FragColor = texture2D(u_tex, sampleUv);
                } else {
                    // ぼかし済みフレームは出力の向きで作ってある
                    gl_FragColor = texture2D(u_blur_tex, v_local);
                }
            }
        """
    }
}
