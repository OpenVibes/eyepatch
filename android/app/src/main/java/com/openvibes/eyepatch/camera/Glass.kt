package com.openvibes.eyepatch.camera

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.view.Surface
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The camera draws into this once; from here the picture goes to the screen, to the encoder, or both. So the screen can go
 * dark without the camera noticing. Everything runs on the one thread it was made on.
 */
class Glass(handler: Handler) {
    private class Pane(val surface: EGLSurface, val w: Int, val h: Int)
    private val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY).also { EGL14.eglInitialize(it, IntArray(1), 0, IntArray(1), 0) }
    private val config: EGLConfig = arrayOfNulls<EGLConfig>(1).also {
        EGL14.eglChooseConfig(display, intArrayOf(EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, RECORDABLE, 1, EGL14.EGL_NONE), 0, it, 0, 1, IntArray(1), 0)
    }[0] ?: error("This phone can't draw for a video encoder.")
    private val context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
    private val nowhere = EGL14.eglCreatePbufferSurface(display, config, intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0).also { EGL14.eglMakeCurrent(display, it, it, context) }
    private val program = GLES20.glCreateProgram().also { p ->
        for ((kind, text) in listOf(GLES20.GL_VERTEX_SHADER to "attribute vec2 at; attribute vec2 look; varying vec2 uv; void main() { gl_Position = vec4(at, 0.0, 1.0); uv = look; }",
            GLES20.GL_FRAGMENT_SHADER to "#extension GL_OES_EGL_image_external : require\nprecision mediump float; varying vec2 uv; uniform samplerExternalOES eye; void main() { gl_FragColor = vec4(texture2D(eye, uv).rgb, 1.0); }")) {
            GLES20.glAttachShader(p, GLES20.glCreateShader(kind).also { GLES20.glShaderSource(it, text); GLES20.glCompileShader(it) })
        }
        GLES20.glLinkProgram(p)
    }
    private val texture = IntArray(1).also {
        GLES20.glGenTextures(1, it, 0); GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, it[0])
        for ((k, v) in listOf(GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR, GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR, GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE, GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE)) GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, k, v)
    }[0]
    private val film = SurfaceTexture(texture)
    val input = Surface(film)
    private val at = floats(floatArrayOf(-1f, 1f, 1f, 1f, -1f, -1f, 1f, -1f))
    private var screen: Pane? = null
    private var coder: Pane? = null
    private var w = 16; private var h = 9

    /** How the picture must be turned for this phone's screen, and whether to mirror it there, as a mirror would. */
    var turns = 1; var mirror = false
    /** Whether the encoder takes this picture; decides the frame rate when the camera is faster. */
    var keeps: (Long) -> Boolean = { true }
    /** While one camera hands over to another, its last pictures are thrown away: they'd be shown turned for the new one. */
    var shut = false

    init { film.setOnFrameAvailableListener({ draw() }, handler) }

    fun size(width: Int, height: Int) { w = width; h = height; film.setDefaultBufferSize(width, height) }
    fun show(s: Surface?, width: Int = 0, height: Int = 0) { screen = swap(screen, s, width, height) }
    fun feed(s: Surface?, width: Int = 0, height: Int = 0) { coder = swap(coder, s, width, height) }

    private fun swap(old: Pane?, s: Surface?, width: Int, height: Int): Pane? {
        EGL14.eglMakeCurrent(display, nowhere, nowhere, context)
        old?.let { EGL14.eglDestroySurface(display, it.surface) }
        if (s == null || !s.isValid) return null
        val e = runCatching { EGL14.eglCreateWindowSurface(display, config, s, intArrayOf(EGL14.EGL_NONE), 0) }.getOrNull()
        if (e == null || e == EGL14.EGL_NO_SURFACE) return null
        EGL14.eglMakeCurrent(display, e, e, context); EGL14.eglSwapInterval(display, 0)   // the screen's beat must not hold up the film
        return Pane(e, width, height)
    }

    private fun draw() {
        EGL14.eglMakeCurrent(display, nowhere, nowhere, context)
        runCatching { film.updateTexImage() }.onFailure { return }
        if (shut) return
        val t = System.nanoTime()   // not the camera's own clock: some jump or run differently, and the encoder drops what seems late; the sound uses this one too
        screen?.let { paint(it, corners(turns, mirror, w, h, it.w, it.h)); EGL14.eglSwapBuffers(display, it.surface) }
        coder?.takeIf { keeps(t) }?.let { paint(it, corners(0, false, w, h, it.w, it.h)); EGLExt.eglPresentationTimeANDROID(display, it.surface, t); EGL14.eglSwapBuffers(display, it.surface) }
    }
    private fun paint(p: Pane, look: FloatArray) {
        EGL14.eglMakeCurrent(display, p.surface, p.surface, context)
        GLES20.glViewport(0, 0, p.w, p.h); GLES20.glUseProgram(program); GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texture)
        for ((name, data) in listOf("at" to at, "look" to floats(look))) { val a = GLES20.glGetAttribLocation(program, name); GLES20.glEnableVertexAttribArray(a); GLES20.glVertexAttribPointer(a, 2, GLES20.GL_FLOAT, false, 0, data) }
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
    }

    private companion object {
        const val RECORDABLE = 0x3142
        fun floats(a: FloatArray) = ByteBuffer.allocateDirect(a.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(a).apply { position(0) }
    }
}
