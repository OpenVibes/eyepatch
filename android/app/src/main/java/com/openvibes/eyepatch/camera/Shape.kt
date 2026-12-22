package com.openvibes.eyepatch.camera

import java.nio.ByteBuffer
import kotlin.math.abs

/** Quarter turns clockwise that put a camera's picture upright, for a phone turned `device` degrees clockwise from its normal way up. */
fun turnsFor(sensor: Int, device: Int, front: Boolean): Int = Math.floorMod(sensor + if (front) -device else device, 360) / 90

/** The nearest quarter, but only once the phone is clearly there: a phone held at a slant must not flicker between two. */
fun quarter(degrees: Int, now: Int): Int {
    val near = (degrees + 45) / 90 * 90 % 360
    val off = abs(degrees - near).let { minOf(it, 360 - it) }
    return if (off <= 30) near else now
}

/**
 * Where each corner of the drawing looks in the camera's raw picture (top-left first, y down), so that the picture is
 * upright after `turns`, fills w×h without stretching, and is mirrored if asked. Order: left-top, right-top, left-bottom, right-bottom.
 */
fun corners(turns: Int, mirror: Boolean, pictureW: Int, pictureH: Int, w: Int, h: Int): FloatArray {
    val upright = if (turns % 2 == 0) pictureW.toFloat() / pictureH else pictureH.toFloat() / pictureW
    val out = w.toFloat() / h
    val fx = if (out < upright) out / upright else 1f
    val fy = if (out > upright) upright / out else 1f
    val r = FloatArray(8); var i = 0
    for (y in listOf(-0.5f, 0.5f)) for (x in listOf(-0.5f, 0.5f)) {
        val ux = x * fx * (if (mirror) -1 else 1); val uy = y * fy
        val (bx, by) = when (turns) { 0 -> ux to uy; 1 -> uy to -ux; 2 -> -ux to -uy; else -> -uy to ux }
        r[i++] = bx + 0.5f; r[i++] = by + 0.5f
    }
    return r
}

/** One piece for the hub: kind, quarter turns, nothing, microseconds, data. */
object Piece {
    const val CONFIG = 1; const val KEY = 2; const val DELTA = 3; const val SOUND = 4
    fun pack(kind: Int, turns: Int, us: Long, data: ByteArray): ByteArray =
        ByteBuffer.allocate(12 + data.size).put(kind.toByte()).put(turns.toByte()).putShort(0).putLong(us).put(data).array()
}

/** Drops pictures when the line can't keep up, and starts again with a whole one. */
class Gate(private val most: Long) {
    private var closed = false
    /** Whether to send this piece, with `waiting` bytes still unsent. */
    fun lets(kind: Int, waiting: Long): Boolean {
        if (kind == Piece.CONFIG) return true
        if (waiting > most) closed = true
        if (closed && kind == Piece.KEY && waiting < most / 2) closed = false
        return !closed
    }
    val shut get() = closed
}

/** Sizes a camera offers → the one to film with: 16:9 at the asked height, else the nearest that isn't smaller. */
fun pick(sizes: List<Pair<Int, Int>>, height: Int): Pair<Int, Int>? {
    val wide = sizes.filter { abs(it.first * 9 - it.second * 16) <= 16 * 8 }.ifEmpty { sizes }
    return wide.filter { it.second >= height }.minByOrNull { it.second * 10_000L + it.first } ?: wide.maxByOrNull { it.second * 10_000L + it.first }
}

/** What to send: the camera's picture, made smaller when less was asked for than it films. Encoders want even numbers. */
fun fit(size: Pair<Int, Int>, height: Int): Pair<Int, Int> = if (size.second <= height + 8) size.first / 2 * 2 to size.second / 2 * 2 else (size.first * height / size.second + 1) / 2 * 2 to height / 2 * 2
