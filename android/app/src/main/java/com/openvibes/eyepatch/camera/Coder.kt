package com.openvibes.eyepatch.camera

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaCodecInfo.EncoderCapabilities
import android.media.MediaFormat
import android.media.MediaRecorder
import android.os.Bundle
import android.os.Handler
import android.view.Surface
import kotlin.math.log10
import kotlin.math.sqrt

/** Pictures in through `input`, H.264 pieces out, on the pipeline's thread. */
class Coder(val w: Int, val h: Int, fps: Int, val bitrate: Int, handler: Handler, private val out: (kind: Int, us: Long, data: ByteArray) -> Unit, private val broke: () -> Unit) {
    private val codec = MediaCodec.createEncoderByType("video/avc")
    val input: Surface
    private var over = false

    init {
        codec.setCallback(object : MediaCodec.Callback() {
            override fun onInputBufferAvailable(c: MediaCodec, i: Int) {}
            override fun onOutputFormatChanged(c: MediaCodec, f: MediaFormat) {}
            override fun onError(c: MediaCodec, e: MediaCodec.CodecException) { if (!over) broke() }
            override fun onOutputBufferAvailable(c: MediaCodec, i: Int, info: MediaCodec.BufferInfo) {
                if (over) return
                runCatching {
                    val b = c.getOutputBuffer(i) ?: return
                    b.position(info.offset); b.limit(info.offset + info.size)
                    val data = ByteArray(info.size).also { b.get(it) }
                    c.releaseOutputBuffer(i, false)
                    if (data.isNotEmpty()) out(when { info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0 -> Piece.CONFIG; info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0 -> Piece.KEY; else -> Piece.DELTA }, info.presentationTimeUs, data)
                }
            }
        }, handler)
        val steady = codec.codecInfo.getCapabilitiesForType("video/avc").encoderCapabilities.isBitrateModeSupported(EncoderCapabilities.BITRATE_MODE_CBR)
        codec.configure(MediaFormat.createVideoFormat("video/avc", w, h).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, CodecCapabilities.COLOR_FormatSurface); setInteger(MediaFormat.KEY_BIT_RATE, bitrate); setInteger(MediaFormat.KEY_FRAME_RATE, fps); setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            setInteger(MediaFormat.KEY_PRIORITY, 0); setInteger(MediaFormat.KEY_LATENCY, 1); setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
            setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 200_000)   // a dark room films slowly; the picture still arrives
            if (steady) setInteger(MediaFormat.KEY_BITRATE_MODE, EncoderCapabilities.BITRATE_MODE_CBR)
        }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        input = codec.createInputSurface()
        codec.start()
    }
    fun key() { runCatching { codec.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) }) } }
    fun close() { over = true; runCatching { codec.stop() }; codec.release(); input.release() }
}

/** The phone's microphone: 48 kHz mono in 20 ms pieces, from its own thread. */
class Listener(private val out: (us: Long, data: ByteArray) -> Unit, private val level: (Float) -> Unit) {
    @Volatile private var on = true
    @SuppressLint("MissingPermission")
    private val thread = Thread({
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_URGENT_AUDIO)
        val least = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val r = runCatching { AudioRecord(MediaRecorder.AudioSource.MIC, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, PIECE * 8)) }.getOrNull()
        if (r?.state == AudioRecord.STATE_INITIALIZED) {
            r.startRecording(); var n = 0
            while (on) {
                val b = ByteArray(PIECE)
                if (r.read(b, 0, PIECE) != PIECE) break
                out(System.nanoTime() / 1000, b)
                if (n++ % 4 == 0) level(loudness(b))
            }
            runCatching { r.stop() }
        }
        r?.release(); level(-90f)
    }, "ear").apply { start() }
    fun close() { on = false; thread.interrupt() }

    companion object { const val RATE = 48_000; const val PIECE = 1920 }
}

/** dB below the loudest a microphone can say. */
fun loudness(b: ByteArray): Float {
    var sum = 0.0; var i = 0
    while (i + 1 < b.size) { val s = ((b[i + 1].toInt() shl 8) or (b[i].toInt() and 255)) / 32768.0; sum += s * s; i += 2 }
    val rms = sqrt(sum / maxOf(1, b.size / 2))
    return if (rms < 1e-5) -90f else (20 * log10(rms)).toFloat().coerceAtLeast(-90f)
}
