package com.openvibes.eyepatch

import com.openvibes.eyepatch.camera.*
import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test

class ShapeTest {
    @Test fun `a phone's picture ends upright`() {   // back sensors sit at 90, front ones at 270
        assertEquals(listOf(1, 2, 3, 0), listOf(0, 90, 180, 270).map { turnsFor(90, it, false) })
        assertEquals(listOf(3, 2, 1, 0), listOf(0, 90, 180, 270).map { turnsFor(270, it, true) })
    }
    @Test fun `a slanted phone keeps its way up`() {
        assertEquals(0, quarter(20, 0)); assertEquals(0, quarter(44, 0)); assertEquals(90, quarter(44, 90)); assertEquals(90, quarter(75, 0)); assertEquals(0, quarter(350, 270)); assertEquals(270, quarter(300, 0))
    }
    @Test fun `corners show the whole raw picture for the encoder`() = assertArrayEquals(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f), corners(0, false, 1920, 1080, 1280, 720), 1e-4f)
    @Test fun `one turn clockwise puts the raw bottom left at the top left`() {
        assertArrayEquals(floatArrayOf(0f, 1f, 0f, 0f, 1f, 1f, 1f, 0f), corners(1, false, 1920, 1080, 1080, 1920), 1e-4f)
        assertArrayEquals(floatArrayOf(1f, 0f, 1f, 1f, 0f, 0f, 0f, 1f), corners(3, false, 1920, 1080, 1080, 1920), 1e-4f)
    }
    @Test fun `a mirror swaps left and right only`() { val a = corners(1, false, 1920, 1080, 900, 1900); val b = corners(1, true, 1920, 1080, 900, 1900); assertEquals(a[0], b[2], 1e-4f); assertEquals(a[1], b[3], 1e-4f) }
    @Test fun `a tall screen crops the sides, never stretches`() {
        val c = corners(1, false, 1920, 1080, 1000, 2000)   // upright 9:16 on 1:2: the sides go, which are raw top and bottom
        assertEquals(0f, c[0], 1e-4f); assertEquals(1f, c[4], 1e-4f); assertEquals(1f / 9f * 8f, c[1] - c[3], 1e-3f)
    }
    @Test fun `a piece looks as the contract says`() {
        val b = ByteBuffer.wrap(Piece.pack(Piece.KEY, 3, 1_234_567_890_123, byteArrayOf(9, 8)))
        assertEquals(14, b.remaining()); assertEquals(2, b.get().toInt()); assertEquals(3, b.get().toInt()); assertEquals(0, b.short.toInt()); assertEquals(1_234_567_890_123, b.long); assertEquals(9, b.get().toInt())
    }
    @Test fun `a slow line starts again with a whole picture`() {
        val g = Gate(1000)
        assertTrue(g.lets(Piece.DELTA, 900)); assertFalse(g.lets(Piece.DELTA, 1100)); assertFalse("no loose ends", g.lets(Piece.DELTA, 10)); assertFalse(g.lets(Piece.KEY, 700)); assertTrue(g.lets(Piece.CONFIG, 5000)); assertTrue(g.lets(Piece.KEY, 300)); assertTrue(g.lets(Piece.DELTA, 300))
    }
    @Test fun `films wide at the asked height, or the nearest above`() {
        val s = listOf(4000 to 3000, 1920 to 1080, 1280 to 720, 1440 to 1080, 640 to 480)
        assertEquals(1920 to 1080, pick(s, 1080)); assertEquals(1280 to 720, pick(s, 720)); assertEquals(1280 to 720, pick(s, 480)); assertEquals(1920 to 1080, pick(s, 2160)); assertEquals(640 to 480, pick(listOf(640 to 480, 320 to 240), 720)); assertNull(pick(emptyList(), 720))
        assertEquals("1088 lines is still 16:9", 1920 to 1088, pick(listOf(1920 to 1088, 1440 to 1080), 1080))
    }
    @Test fun `sends no more than was asked for`() { assertEquals(854 to 480, fit(1280 to 720, 480)); assertEquals(1920 to 1080, fit(1920 to 1080, 1080)); assertEquals(1920 to 1088, fit(1920 to 1088, 1080)); assertEquals(1280 to 720, fit(1280 to 720, 1080)) }
    @Test fun `lenses get names a person uses`() = assertEquals(listOf("Back", "Wide", "Close", "Front", "Front wide"), listOf(label("back", 1.0, true), label("back", 0.5, false), label("back", 3.0, false), label("front", 1.0, true), label("front", 0.8, false)))
    @Test fun `loudness is in dB below full`() {
        assertEquals(-90f, loudness(ByteArray(1920)), 0f)
        val half = ByteBuffer.allocate(1920).order(java.nio.ByteOrder.LITTLE_ENDIAN).apply { repeat(960) { putShort(if (it % 2 == 0) 16384 else -16384) } }.array()
        assertEquals(-6.02f, loudness(half), 0.05f)
    }
}
