package com.easyblur.easy_blur_app

import android.opengl.EGL14
import android.opengl.EGLExt
import android.view.Surface

/**
 * エンコーダーの InputSurface と EGL を紐付けるヘルパー。
 * MakeCurrent した後、OpenGL で描画し swapBuffers するとエンコーダーに渡される。
 */
class InputSurface(private val surface: Surface) : EglTarget() {
    init {
        setup(
            intArrayOf(EGLExt.EGL_RECORDABLE_ANDROID, 1)
        ) { display, config ->
            EGL14.eglCreateWindowSurface(
                display, config, surface, intArrayOf(EGL14.EGL_NONE), 0
            )
        }
    }

    fun swapBuffers(): Boolean = EGL14.eglSwapBuffers(eglDisplay, eglSurface)

    fun setPresentationTime(nsecs: Long) {
        EGLExt.eglPresentationTimeANDROID(eglDisplay, eglSurface, nsecs)
    }

    override fun release() {
        super.release()
        surface.release()
    }
}
