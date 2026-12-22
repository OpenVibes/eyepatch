package com.openvibes.eyepatch

import com.openvibes.eyepatch.data.*
import com.openvibes.eyepatch.watch.Pictures
import java.io.ByteArrayInputStream
import java.io.EOFException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

class HubTest {
    @Test fun `reads a pairing link`() {
        assertEquals(PairLink("http://100.64.0.1:8970", "012345"), PairLink.read("eyepatch://pair?server=http%3A%2F%2F100.64.0.1%3A8970&code=012345"))
        assertEquals(PairLink("https://eyes.example.com", "123456"), PairLink.read(" eyepatch://pair?code=123456&server=https%3A%2F%2Feyes.example.com%2Fapp%2F "))
        for (bad in listOf("https://example.com", "eyepatch://pair", "eyepatch://pair?server=http%3A%2F%2Fa&code=12", "eyepatch://pair?code=123456", "eyepatch://pair?server=file%3A%2F%2F%2Fx&code=123456")) assertNull(bad, PairLink.read(bad))
    }
    @Test fun `fills in what a person leaves out of an address`() {
        assertEquals("http://my-server:8970", PairLink.address("my-server")); assertEquals("http://my-server:9000", PairLink.address(" my-server:9000/app/ ")); assertEquals("https://eyes.example.com", PairLink.address("https://eyes.example.com/")); assertNull(PairLink.address("")); assertNull(PairLink.address("not an address"))
    }
    @Test fun `takes pictures out of the stream, whatever the pieces`() {
        val a = ByteArray(5000) { (it % 251).toByte() }; val b = "\r\n--frame\r\n".toByteArray()
        val s = "--frame\r\n".toByteArray() + "Content-Type: image/jpeg\r\nContent-Length: 5000\r\n\r\n".toByteArray() + a + b + "Content-Type: image/jpeg\r\nContent-Length: ${b.size}\r\n\r\n".toByteArray() + b + b
        val dribble = object : ByteArrayInputStream(s) { override fun read(x: ByteArray, off: Int, len: Int) = super.read(x, off, minOf(len, 7)) }
        val p = Pictures(dribble)
        assertArrayEquals(a, p.next()); assertArrayEquals("a boundary inside a picture is just picture", b, p.next()); assertThrows(EOFException::class.java) { p.next() }
    }
    @Test fun `reads the hub's code from a camera picture, sideways too`() {
        val text = "eyepatch://pair?server=http%3A%2F%2F100.64.0.1%3A8970&code=123456"
        val m = com.google.zxing.qrcode.QRCodeWriter().encode(text, com.google.zxing.BarcodeFormat.QR_CODE, 300, 300)
        for (sideways in listOf(false, true)) {
            val stride = 1344; val b = ByteArray(stride * 719 + 1280) { 200.toByte() }   // padded lines, a short last one, as cameras give them
            for (y in 0 until 300) for (x in 0 until 300) if (if (sideways) m[y, 299 - x] else m[x, y]) b[(y + 200) * stride + x + 400] = 30
            assertEquals(text, com.openvibes.eyepatch.ui.readCode(b, stride, 1280, 720))
        }
        assertNull(com.openvibes.eyepatch.ui.readCode(ByteArray(1280 * 720), 1280, 1280, 720))
    }
    @Test fun `understands the hub, also when it grows`() {
        val s = lenient.decodeFromString<Sources>("""{"type":"sources","new":1,"hub":{"name":"Studio","version":"9"},"eyes":[{"id":"a","name":"Desk","state":"live","size":[1280,720],"fps":29.9,"focus":{"auto":true,"value":null,"min":0,"max":255,"finding":false},"phone":null,"later":{}},{"id":"b","phone":{"model":"X","lenses":[{"id":"0","label":"Back","facing":"back","min_zoom":1,"max_zoom":8}],"lens":null,"zoom":1.0,"battery":null}}],"ears":[{"id":"c","level":-31.2}],"studios":[{"id":"mac-1","name":"Mac","state":{"eye":"hub:x:a","in_call":true,"scenes":["Desk"]}}]}""")
        assertEquals(2, s.eyes.size); assertEquals(8f, s.eyes[1].phone!!.lenses[0].maxZoom, 0f); assertEquals(-31.2, s.ears[0].level!!, 1e-6); assertTrue(s.studios[0].state.inCall)
        val o = lenient.decodeFromString<Order>("""{"type":"want","eye":true,"ear":false,"height":720,"fps":30,"bitrate":4000000}"""); assertTrue(o.eye); assertEquals(720, o.height); assertNull(lenient.decodeFromString<Order>("""{"type":"set","torch":null}""").torch)
    }

    /** EYEPATCH_TEST_DEMO=http://127.0.0.1:8971 also checks the client against a running demo hub. */
    @Test fun `talks to a real hub`() = runBlocking {
        val base = System.getenv("EYEPATCH_TEST_DEMO").orEmpty(); assumeTrue(base.isNotEmpty())
        val token = post("$base/api/v1/auth/login", """{"email":"demo@example.com","password":"demo-password-1"}""", null).let { Regex("\"token\":\\s*\"([^\"]+)").find(it)!!.groupValues[1] }
        val code = Regex("\"code\":\\s*\"(\\d+)").find(post("$base/api/v1/pair", "{}", token))!!.groupValues[1]
        val saved = Hub.join(PairLink(base, code), "Test phone"); assertTrue(saved.key.startsWith("epk_"))
        val wrong = runCatching { Hub.join(PairLink(base, "000000"), "x") }.exceptionOrNull(); assertTrue("$wrong", wrong is HubProblem && wrong.message!!.isNotBlank())
        val hub = Hub(saved, CoroutineScope(Dispatchers.Default)); hub.open()
        withTimeout(8000) { while (hub.sources.value.eyes.isEmpty()) delay(50) }; assertEquals(Reach.Open, hub.reach.value)
        val k = hub.controls("cam-desk"); val c = k.first { it.kind == "int" }; val now = hub.turn("cam-desk", c.id, c.max); assertEquals(c.max, now.first { it.id == c.id }.value); hub.call("eyes/cam-desk/controls", null, "DELETE")
        val jpeg = hub.picture("cam-desk"); assertEquals(0xFF.toByte(), jpeg[0]); assertEquals(0xD8.toByte(), jpeg[1])
        http.newCall(hub.request("eyes/cam-desk/stream.mjpeg")).execute().use { r -> val p = Pictures(r.body!!.byteStream()); repeat(3) { assertEquals(0xD8.toByte(), p.next()[1]) } }
        val bad = Hub(saved.copy(key = "epk_nope"), CoroutineScope(Dispatchers.Default)); bad.open(); withTimeout(8000) { while (bad.reach.value != Reach.Refused) delay(50) }
        hub.close()
    }
    private fun post(url: String, body: String, token: String?) = http.newCall(okhttp3.Request.Builder().url(url).apply { if (token != null) header("Authorization", "Bearer $token") }.post(okhttp3.RequestBody.create(null, body.toByteArray())).header("Content-Type", "application/json").build()).execute().use { it.body!!.string() }
}
