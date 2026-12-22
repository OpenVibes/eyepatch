package com.openvibes.eyepatch.watch

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import com.openvibes.eyepatch.camera.loudness
import com.openvibes.eyepatch.data.Hub
import com.openvibes.eyepatch.data.http
import java.io.BufferedInputStream
import java.io.EOFException
import java.io.InputStream
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.Call

/** Reads the pictures out of a Motion JPEG stream, one after the other. */
class Pictures(from: InputStream) {
    private val s = BufferedInputStream(from, 64 * 1024)
    fun next(): ByteArray {
        while (true) {
            var length = -1; var any = false
            while (true) {
                val line = line()
                if (line.isEmpty()) { if (any) break else continue }
                if (line.startsWith("Content-Length:", true)) length = line.substringAfter(':').trim().toIntOrNull() ?: -1
                any = any || ':' in line
            }
            if (length !in 1..20_000_000) continue
            val b = ByteArray(length); var at = 0
            while (at < length) { val n = s.read(b, at, length - at); if (n < 0) throw EOFException(); at += n }
            return b
        }
    }
    private fun line(): String { val b = StringBuilder(); while (true) { val c = s.read(); if (c < 0) throw EOFException(); if (c == 10) return b.toString().trimEnd('\r'); if (b.length < 400) b.append(c.toChar()) } }
}

private val patient = http.newBuilder().readTimeout(25, TimeUnit.SECONDS).build()

/** The picture and the sound being watched here, chosen apart from each other. */
class Player(private val scope: CoroutineScope) {
    val picture = MutableStateFlow<Bitmap?>(null)
    val rate = MutableStateFlow(0)
    val level = MutableStateFlow(-90f)
    private var eye: Job? = null; private var ear: Job? = null
    @Volatile private var eyeCall: Call? = null
    @Volatile private var earCall: Call? = null

    fun see(hub: Hub?, id: String?) {
        eye?.cancel(); eyeCall?.cancel(); picture.value = null; rate.value = 0
        if (hub == null || id == null) return
        eye = scope.launch(Dispatchers.IO) {
            while (isActive) {
                runCatching {
                    val c = patient.newCall(hub.request("eyes/$id/stream.mjpeg")); eyeCall = c
                    c.execute().use { r ->
                        if (!r.isSuccessful) return@use
                        val from = Pictures(r.body!!.byteStream()); val spare = ArrayDeque<Bitmap>(); val times = ArrayDeque<Long>()
                        while (isActive) {
                            val jpeg = from.next()
                            val o = BitmapFactory.Options().apply { inMutable = true; if (spare.size > 3) inBitmap = spare.removeFirst() }
                            val b = runCatching { BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, o) }.getOrElse { BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size) } ?: continue
                            spare.addLast(b); picture.value = b
                            val now = System.nanoTime(); times.addLast(now); while (now - times.first() > 2_000_000_000) times.removeFirst(); rate.value = times.size / 2
                        }
                    }
                }
                rate.value = 0
                if (isActive) delay(1200)
            }
        }
    }

    fun hear(hub: Hub?, id: String?, clean: Boolean) {
        ear?.cancel(); earCall?.cancel(); level.value = -90f
        if (hub == null || id == null) return
        ear = scope.launch(Dispatchers.IO) {
            val out = AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                .setAudioFormat(AudioFormat.Builder().setSampleRate(48_000).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setBufferSizeInBytes(48_000 * 2 / 4).setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY).build()   // a quarter of a second at most
            try {
                out.play()
                while (isActive) {
                    runCatching {
                        val c = patient.newCall(hub.request("ears/$id/stream.pcm" + if (clean) "?clean=rnnoise" else "")); earCall = c
                        c.execute().use { r ->
                            if (!r.isSuccessful) return@use
                            val s = r.body!!.byteStream(); val b = ByteArray(1920); var n = 0
                            while (isActive) {
                                var at = 0
                                while (at < b.size) { val k = s.read(b, at, b.size - at); if (k < 0) return@use; at += k }
                                out.write(b, 0, b.size, AudioTrack.WRITE_NON_BLOCKING)   // what doesn't fit is late already
                                if (n++ % 4 == 0) level.value = loudness(b)
                            }
                        }
                    }
                    level.value = -90f
                    if (isActive) delay(1200)
                }
            } finally { runCatching { out.pause(); out.flush() }; out.release() }
        }
    }
    fun stop() { see(null, null); hear(null, null, false) }
}
