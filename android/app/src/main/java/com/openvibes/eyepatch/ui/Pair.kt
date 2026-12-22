package com.openvibes.eyepatch.ui

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*
import android.annotation.SuppressLint
import android.hardware.camera2.*
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.compose.foundation.text.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.viewinterop.AndroidView
import com.google.zxing.*
import com.google.zxing.common.HybridBinarizer
import com.openvibes.eyepatch.EyepatchApp
import com.openvibes.eyepatch.camera.lensesOf
import com.openvibes.eyepatch.camera.pick
import com.openvibes.eyepatch.data.HubProblem
import com.openvibes.eyepatch.data.PairLink
import kotlinx.coroutines.launch

/** Joining a hub: scan the code on its page, or type the address and the six digits. */
@Composable fun PairScreen(app: EyepatchApp, first: Boolean, link: PairLink?, mayFilm: Boolean, allow: () -> Unit, done: () -> Unit) {
    var server by remember { mutableStateOf("") }; var code by remember { mutableStateOf("") }; var scanning by remember { mutableStateOf(false) }; var busy by remember { mutableStateOf(false) }; var wrong by remember { mutableStateOf<String?>(null) }
    val run = rememberCoroutineScope()
    fun join(l: PairLink) { if (busy) return; busy = true; wrong = null; scanning = false; run.launch { try { app.join(l); done() } catch (e: HubProblem) { wrong = e.message; server = l.server; code = "" } finally { busy = false } } }
    LaunchedEffect(link) { if (link != null) join(link) }
    Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp), Arrangement.spacedBy(14.dp)) {
        if (first) { Gap(24); Icon(Glyph.Patch, 76.dp, Ink.eye) } else Gap(8)
        Text(if (first) "Pair with your hub" else "Pair another hub", style = type(32, 780))
        Text("The hub is the computer your cameras are plugged into. Open its page, choose Devices, then Pair a device.", style = type(16, 480, Ink.dim))
        if (scanning && mayFilm) Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(30.dp)).background(Ink.deep)) { Scanner { t -> PairLink.read(t)?.let(::join) }; Box(Modifier.align(Alignment.Center).fillMaxSize(0.62f).border(4.dp, Ink.eye, RoundedCornerShape(26.dp))) }
        else Pill("Scan the code", Glyph.Scan, strong = true, enabled = !busy, modifier = Modifier.fillMaxWidth().height(56.dp)) { scanning = true; if (!mayFilm) allow() }
        Text("Or type it", Modifier.padding(top = 10.dp), style = type(16, 650))
        Entry("Address", server, "my-server:8970", KeyboardType.Uri) { server = it }
        Entry("Code", code, "Six digits", KeyboardType.Number) { code = it.filter(Char::isDigit).take(6) }
        wrong?.let { Text(it, style = type(15, 600, Ink.live)) }
        Pill(if (busy) "Pairing" else "Pair", on = code.length == 6, enabled = !busy && code.length == 6 && server.isNotBlank(), modifier = Modifier.fillMaxWidth().height(52.dp)) { val at = PairLink.address(server); if (at == null) wrong = "That isn't an address." else join(PairLink(at, code)) }
    }
}

@Composable fun Entry(label: String, value: String, hint: String, keys: KeyboardType, change: (String) -> Unit) = TextField(value, change, Modifier.fillMaxWidth(), label = { Text(label, style = type(13, 550, Ink.dim)) }, placeholder = { Text(hint, style = type(17, 480, Ink.port)) }, singleLine = true, textStyle = type(18, 600), shape = RoundedCornerShape(18.dp),
    keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, false, keys, ImeAction.Next), colors = TextFieldDefaults.colors(focusedContainerColor = Ink.raised, unfocusedContainerColor = Ink.panel, focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, cursorColor = Ink.eye))

private val qr = MultiFormatReader().apply { setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE), DecodeHintType.TRY_HARDER to true)) }
/** The text of a QR code in a grey picture, whose lines may be padded, and whose last line often isn't. */
fun readCode(grey: ByteArray, stride: Int, w: Int, h: Int): String? = runCatching {
    val whole = if (grey.size >= stride * h) grey else grey.copyOf(stride * h)
    qr.decodeWithState(BinaryBitmap(HybridBinarizer(PlanarYUVLuminanceSource(whole, stride, h, 0, 0, minOf(w, stride), h, false)))).text
}.getOrNull()

/** Looks for a QR code through the back camera; nothing is kept. */
@SuppressLint("MissingPermission")
@Composable private fun Scanner(found: (String) -> Unit) {
    val context = LocalContext.current; val said by rememberUpdatedState(found)
    val eye = remember { object {
        val thread = HandlerThread("scan").apply { start() }; val h = Handler(thread.looper); var camera: CameraDevice? = null; var over = false
        val reader = ImageReader.newInstance(1280, 720, android.graphics.ImageFormat.YUV_420_888, 2)
        fun open(screen: Surface) {
            val lens = lensesOf(context).let { all -> all.firstOrNull { it.info.label == "Back" } ?: all.firstOrNull() } ?: return
            reader.setOnImageAvailableListener({ r ->
                r.acquireLatestImage()?.use { i ->
                    val p = i.planes[0]; val b = ByteArray(p.buffer.remaining()).also { p.buffer.get(it) }
                    readCode(b, p.rowStride, i.width, i.height)?.let { t -> Handler(context.mainLooper).post { if (!over) said(t) } }
                }
            }, h)
            runCatching { context.getSystemService(CameraManager::class.java).openCamera(lens.info.id, object : CameraDevice.StateCallback() {
                override fun onOpened(d: CameraDevice) { if (over) return d.close(); camera = d
                    runCatching { @Suppress("DEPRECATION") d.createCaptureSession(listOf(screen, reader.surface), object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(s: CameraCaptureSession) { runCatching { s.setRepeatingRequest(d.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(screen); addTarget(reader.surface); set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE) }.build(), null, h) } }
                        override fun onConfigureFailed(s: CameraCaptureSession) {} }, h) } }
                override fun onDisconnected(d: CameraDevice) = d.close(); override fun onError(d: CameraDevice, e: Int) = d.close() }, h) }
        }
        fun close() { over = true; h.post { camera?.close(); reader.close(); thread.quitSafely() } }
    } }
    DisposableEffect(Unit) { onDispose { eye.close() } }
    AndroidView({ c -> SurfaceView(c).apply { holder.setFixedSize(1280, 720); holder.addCallback(object : SurfaceHolder.Callback { private var on = false
        override fun surfaceCreated(h: SurfaceHolder) {} ; override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, h2: Int) { if (!on && w == 1280) { on = true; eye.open(h.surface) } }; override fun surfaceDestroyed(h: SurfaceHolder) = eye.close() }) } }, Modifier.fillMaxWidth().layout { m, c -> val w = c.maxWidth; val p = m.measure(Constraints.fixed(w, w * 16 / 9)); layout(w, w) { p.place(0, (w - p.height) / 2) } })
}
