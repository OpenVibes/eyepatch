package com.openvibes.eyepatch.camera

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.os.SystemClock
import android.view.OrientationEventListener
import android.view.Surface
import com.openvibes.eyepatch.data.Hub
import com.openvibes.eyepatch.data.Order
import com.openvibes.eyepatch.data.PhoneLens
import com.openvibes.eyepatch.data.Vault
import com.openvibes.eyepatch.data.http
import com.openvibes.eyepatch.data.lenient
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString

enum class Plug { Out, Connecting, In }

/** What the screens and the notification show. */
data class PhoneState(
    val offered: Boolean = false, val plug: Plug = Plug.Out, val filming: Boolean = false, val listening: Boolean = false, val viewers: Int = 0,
    val lenses: List<PhoneLens> = emptyList(), val lens: PhoneLens? = null, val zoom: Float = 1f, val torch: Boolean = false, val hasTorch: Boolean = false,
    val mayFilm: Boolean = false, val mayListen: Boolean = false, val mic: Boolean = true, val upright: Boolean = true, val height: Int = 1080, val level: Float = -90f, val trouble: String? = null,
) { val live get() = filming || listening }

/**
 * This phone as a camera and a microphone. It keeps one line to the hub open while it's offered, and films only when the hub
 * says someone is watching, or while the viewfinder is on screen (then nothing leaves the phone).
 * Everything happens on one thread; `settle` compares what should run with what does.
 */
class PhoneCamera(private val context: Context, private val vault: Vault) {
    val state = MutableStateFlow(PhoneState(mic = vault.flag("mic", true)))
    private val thread = HandlerThread("eye").apply { start() }
    private val h = Handler(thread.looper)
    private val glass by lazy { Glass(h).also { it.keeps = ::keeps } }
    private val filmer by lazy { Filmer(context, h, glass) { t -> state.update { it.copy(trouble = t) }; if (t != null) h.postDelayed(again, 3000) } }
    private val again = Runnable { settle() }
    private var lenses = emptyList<Lens>()
    private var coder: Coder? = null
    private var ear: Listener? = null
    private var hub: Hub? = null
    private var socket: WebSocket? = null
    private var tries = 0
    private var want = Order()
    private var screen = false
    private var asked: Triple<String, Int, Int>? = null
    private var device = 0
    private val gate = Gate(1_500_000)
    private var keyAt = 0L; private var nextAt = 0L
    private val awake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "eyepatch:camera").apply { setReferenceCounted(false) }
    private val tilt = object : OrientationEventListener(context) {
        override fun onOrientationChanged(o: Int) { if (o != ORIENTATION_UNKNOWN) h.post { val q = quarter(o, device); if (q != device) { device = q; state.update { it.copy(upright = q % 180 == 0) }; tell() } } }
    }

    // --- from the screens ---

    /** Permissions may have changed. */
    fun look() = h.post {
        val film = may(Manifest.permission.CAMERA); val listen = may(Manifest.permission.RECORD_AUDIO)
        if (film && lenses.isEmpty()) lenses = lensesOf(context)
        state.update { s ->
            val lens = s.lens ?: (lenses.firstOrNull { it.info.id == vault.text("lens") } ?: lenses.firstOrNull { it.info.label == "Back" } ?: lenses.firstOrNull())?.info
            s.copy(mayFilm = film, mayListen = listen, lenses = lenses.map { it.info }, lens = lens, hasTorch = lenses.any { it.torch })
        }
        settle()
    }
    fun offer(to: Hub?) = h.post {
        if (to == null) { hub = null; hangUp(); want = Order(); state.update { it.copy(offered = false, plug = Plug.Out, viewers = 0) } }
        else { if (hub != null && hub !== to) hangUp(); hub = to; state.update { it.copy(offered = true) }; if (socket == null) dial() }
        settle()
    }
    fun viewfinder(s: Surface?, w: Int, h2: Int) {
        val done = CountDownLatch(1)
        h.post { glass.show(s, w, h2); screen = s != null; settle(); done.countDown() }
        if (s == null) done.await(800, TimeUnit.MILLISECONDS)   // the screen takes its surface back as soon as this returns
    }
    fun lens(id: String) = h.post { if (lenses.any { it.info.id == id }) { vault.keep("lens", id); val l = lenses.first { it.info.id == id }; state.update { it.copy(lens = l.info, zoom = 1f, torch = it.torch && l.torch) }; settle(); tell() } }
    fun zoom(z: Float) = h.post { val l = state.value.lens ?: return@post; state.update { it.copy(zoom = z.coerceIn(l.minZoom, l.maxZoom)) }; filmer.set(state.value.zoom, state.value.torch); h.removeCallbacks(told); h.postDelayed(told, 150) }
    fun torch(on: Boolean) = h.post { state.update { it.copy(torch = on) }; filmer.set(state.value.zoom, on); tell() }
    fun mic(on: Boolean) = h.post { vault.flag("mic", on); state.update { it.copy(mic = on) }; if (socket != null) redial(); settle() }
    fun nudge() = h.post { if (state.value.offered && socket == null) { tries = 0; dial() } }

    // --- the line to the hub ---

    private val told = Runnable { tell() }
    private val pulse = object : Runnable { override fun run() { tell(); h.postDelayed(this, 60_000) } }
    private val redialLater = Runnable { dial() }

    private fun dial() {
        h.removeCallbacks(redialLater)
        val to = hub ?: return
        state.update { it.copy(plug = Plug.Connecting) }
        lateinit var mine: WebSocket
        mine = http.newWebSocket(to.request("phone"), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) = post(webSocket) { tries = 0; hello(); state.update { it.copy(plug = Plug.In, trouble = null) }; h.removeCallbacks(pulse); h.postDelayed(pulse, 60_000) }
            override fun onMessage(webSocket: WebSocket, text: String) = post(webSocket) { runCatching { lenient.decodeFromString<Order>(text) }.onSuccess(::obey) }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); post(webSocket) { dropped(code) } }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = post(webSocket) { dropped(response?.code ?: 0) }
            private fun post(w: WebSocket, body: () -> Unit) { h.post { if (w === socket) body() } }
        })
        socket = mine
    }
    private fun dropped(code: Int) {
        socket = null; want = Order(); h.removeCallbacks(pulse); settle()
        if (code == 401 || code == 403 || code == 4401) { state.update { it.copy(plug = Plug.Out, trouble = "The hub doesn't know this phone any more. Pair it again.") }; return }
        if (hub == null) return
        state.update { it.copy(plug = Plug.Connecting, viewers = 0) }
        h.postDelayed(redialLater, min(15_000L, 700L shl min(tries++, 5)))
    }
    private fun hangUp() { h.removeCallbacks(redialLater); h.removeCallbacks(pulse); socket?.close(1000, null); socket = null }
    private fun redial() { hangUp(); want = Order(); settle(); dial() }

    private fun hello() {
        val s = state.value
        socket?.send(buildJsonObject { put("type", "hello"); put("name", vault.text("name") ?: name()); put("model", Build.MODEL); put("uid", vault.uid); put("lenses", lenient.encodeToJsonElement(s.lenses)); put("has_torch", s.hasTorch); put("mic", s.mayListen && s.mic) }.toString())
        tell()
    }
    private fun tell() {
        val s = state.value; val w = socket ?: return
        val b = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val full = b?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100; val left = b?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        w.send(buildJsonObject { put("type", "state"); put("lens", s.lens?.id?.let(::JsonPrimitive) ?: JsonNull); put("zoom", s.zoom); put("torch", s.torch); put("rotation", device); put("battery", if (left < 0) JsonNull else JsonPrimitive(left * 100 / full)); put("charging", (b?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0) }.toString())
    }
    private fun obey(o: Order) {
        when (o.type) {
            "want" -> { want = o; settle() }
            "set" -> { o.lens?.let { lens(it) }; o.zoom?.let { zoom(it) }; o.torch?.let { torch(it) } }
            "key" -> freshKey()
            "viewers" -> state.update { it.copy(viewers = o.count) }
        }
    }
    private fun freshKey() { val now = SystemClock.elapsedRealtime(); if (now - keyAt > 300) { keyAt = now; coder?.key() } }

    // --- what runs ---

    private fun keeps(ns: Long): Boolean {   // some cameras only film at 60
        val step = 1_000_000_000L / want.fps.coerceIn(5, 60)
        if (ns < nextAt - step / 4) return false
        nextAt = if (ns - nextAt > step * 4) ns + step else nextAt + step
        return true
    }

    private fun settle() {
        h.removeCallbacks(again)
        val s = state.value; val send = s.offered && socket != null && want.eye && s.mayFilm
        val l = lenses.firstOrNull { it.info.id == s.lens?.id }
        if ((send || screen) && s.mayFilm && l != null) {
            val height = if (send) want.height else s.height
            val now = Triple(l.info.id, height, want.fps)
            if (!filmer.on || asked != now) { asked = now; coder?.let { glass.feed(null); it.close() }; coder = null; filmer.open(l, height, want.fps, s.zoom, s.torch) }
            glass.turns = turnsFor(l.sensor, 0, l.info.facing == "front"); glass.mirror = l.info.facing == "front"
            state.update { it.copy(height = height) }
        } else if (filmer.on || asked != null) { filmer.close(); asked = null }
        if (send && filmer.on) {
            val (w, ht) = fit(filmer.size, want.height)
            if (coder?.let { it.bitrate != want.bitrate || it.w != w || it.h != ht } == true) { glass.feed(null); coder?.close(); coder = null }
            if (coder == null) runCatching {
                coder = Coder(w, ht, want.fps, want.bitrate, h, ::film, { coder = null; h.postDelayed(again, 1000) }).also { glass.feed(it.input, it.w, it.h) }
            }.onFailure { state.update { it.copy(trouble = "This phone's video encoder didn't start.") } }
        } else if (coder != null) { glass.feed(null); coder?.close(); coder = null }

        val hear = s.offered && socket != null && want.ear && s.mayListen && s.mic
        if (hear && ear == null) ear = Listener({ us, data -> h.post { socket?.let { if (it.queueSize() < 400_000) it.send(Piece.pack(Piece.SOUND, 0, us, data).toByteString()) } } }, { v -> state.update { it.copy(level = v) } })
        else if (!hear) { ear?.close(); ear = null }

        if (s.offered || screen) tilt.enable() else tilt.disable()
        if (coder != null || ear != null) awake.acquire(6 * 3600_000L) else if (awake.isHeld) awake.release()
        state.update { it.copy(filming = coder != null, listening = ear != null) }
    }

    private fun film(kind: Int, us: Long, data: ByteArray) {
        val to = socket ?: return; val l = filmer.lens ?: return
        val was = gate.shut
        if (gate.lets(kind, to.queueSize())) to.send(Piece.pack(kind, turnsFor(l.sensor, device, l.info.facing == "front"), us, data).toByteString())
        else if (!was || to.queueSize() < 700_000) freshKey()
    }

    private fun may(p: String) = context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED
    fun name(): String = android.provider.Settings.Global.getString(context.contentResolver, "device_name")?.takeIf { it.isNotBlank() } ?: Build.MODEL
}
