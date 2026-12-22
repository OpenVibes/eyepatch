package com.openvibes.eyepatch.camera

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics as C
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.os.Build
import android.os.Handler
import android.util.Range
import com.openvibes.eyepatch.data.PhoneLens
import kotlin.math.abs
import kotlin.math.hypot

/** One of the phone's cameras, with what the pipeline needs to know about it. */
class Lens(val info: PhoneLens, val sensor: Int, val torch: Boolean, val sizes: List<Pair<Int, Int>>, val rates: List<Range<Int>>, val array: Rect, val wide: Double)

fun lensesOf(context: Context): List<Lens> {
    val m = context.getSystemService(CameraManager::class.java)
    val found = runCatching { m.cameraIdList.toList() }.getOrDefault(emptyList()).mapNotNull { id ->
        runCatching {
            val c = m.getCameraCharacteristics(id)
            val sizes = c.get(C.SCALER_STREAM_CONFIGURATION_MAP)?.getOutputSizes(SurfaceTexture::class.java)?.map { it.width to it.height }.orEmpty()
            if (sizes.isEmpty() || c.get(C.REQUEST_AVAILABLE_CAPABILITIES)?.contains(C.REQUEST_AVAILABLE_CAPABILITIES_BACKWARD_COMPATIBLE) != true) return@mapNotNull null
            val size = c.get(C.SENSOR_INFO_PHYSICAL_SIZE); val focal = c.get(C.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull() ?: 4f
            val equal = if (size == null) 26.0 else focal * 43.27 / hypot(size.width.toDouble(), size.height.toDouble())   // the 35 mm way of saying how wide it sees
            val front = c.get(C.LENS_FACING) == C.LENS_FACING_FRONT
            val zoom = if (Build.VERSION.SDK_INT >= 30) c.get(C.CONTROL_ZOOM_RATIO_RANGE)?.let { it.lower to it.upper } else null
            Lens(PhoneLens(id, "", if (front) "front" else "back", zoom?.first ?: 1f, minOf(zoom?.second ?: c.get(C.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1f, 10f)),
                c.get(C.SENSOR_ORIENTATION) ?: 90, c.get(C.FLASH_INFO_AVAILABLE) == true, sizes, c.get(C.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)?.toList().orEmpty(), c.get(C.SENSOR_INFO_ACTIVE_ARRAY_SIZE) ?: Rect(0, 0, 4000, 3000), equal)
        }.getOrNull()
    }
    return listOf("back", "front").flatMap { side ->
        val all = found.filter { it.info.facing == side }.fold(emptyList<Lens>()) { a, l -> if (a.any { abs(it.wide - l.wide) / l.wide < 0.12 }) a else a + l }   // phones list the same lens twice
        val main = all.firstOrNull()
        all.sortedBy { it.wide }.map { l -> Lens(l.info.copy(label = label(side, l.wide / main!!.wide, l === main)), l.sensor, l.torch, l.sizes, l.rates, l.array, l.wide) }
    }
}

fun label(side: String, times: Double, main: Boolean) = when {
    side == "front" -> if (main) "Front" else if (times < 1) "Front wide" else "Front close"
    main -> "Back"
    times < 1 -> "Wide"
    else -> "Close"
}

/** Runs the camera. Only touched from the pipeline's thread. */
class Filmer(context: Context, private val handler: Handler, private val glass: Glass, private val trouble: (String?) -> Unit) {
    private val manager = context.getSystemService(CameraManager::class.java)
    private var device: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var ask: CaptureRequest.Builder? = null
    private var turn = 0   // answers of an older opening are ignored
    var lens: Lens? = null; private set
    var size = 0 to 0; private set
    val on get() = lens != null

    @SuppressLint("MissingPermission")
    fun open(l: Lens, height: Int, fps: Int, zoom: Float, torch: Boolean) {
        close()
        val s = pick(l.sizes, height) ?: return trouble("This lens can't film.")
        val mine = ++turn
        lens = l; size = s; glass.shut = true; glass.size(s.first, s.second)
        runCatching {
            manager.openCamera(l.info.id, object : CameraDevice.StateCallback() {
                override fun onOpened(d: CameraDevice) {
                    if (mine != turn) return d.close()
                    device = d
                    runCatching {
                        d.createCaptureSession(SessionConfiguration(SessionConfiguration.SESSION_REGULAR, listOf(OutputConfiguration(glass.input)), { handler.post(it) }, object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(c: CameraCaptureSession) {
                                if (mine != turn) return
                                session = c
                                ask = d.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                                    addTarget(glass.input)
                                    l.rates.filter { it.upper == fps }.minByOrNull { abs(it.lower - 15) }?.let { set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it) }   // may slow down in the dark instead of going black
                                    set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
                                }
                                trouble(null); glass.shut = false; set(zoom, torch)
                            }
                            override fun onConfigureFailed(c: CameraCaptureSession) { if (mine == turn) fail("The camera didn't start.") }
                        }))
                    }.onFailure { fail("The camera didn't start.") }
                }
                override fun onDisconnected(d: CameraDevice) { d.close(); if (mine == turn) fail("Another app is using the camera.") }
                override fun onError(d: CameraDevice, error: Int) { d.close(); if (mine == turn) fail(if (error == ERROR_CAMERA_IN_USE || error == ERROR_MAX_CAMERAS_IN_USE) "Another app is using the camera." else "The camera stopped.") }
            }, handler)
        }.onFailure { fail(if (it is SecurityException) "Eyepatch isn't allowed to use the camera." else "The camera didn't start.") }
    }
    private fun fail(why: String) { close(); trouble(why) }

    fun set(zoom: Float, torch: Boolean) {
        val l = lens ?: return; val a = ask ?: return
        if (Build.VERSION.SDK_INT >= 30) a.set(CaptureRequest.CONTROL_ZOOM_RATIO, zoom.coerceIn(l.info.minZoom, l.info.maxZoom))
        else { val r = l.array; val w = (r.width() / zoom / 2).toInt(); val h = (r.height() / zoom / 2).toInt(); a.set(CaptureRequest.SCALER_CROP_REGION, Rect(r.centerX() - w, r.centerY() - h, r.centerX() + w, r.centerY() + h)) }
        a.set(CaptureRequest.FLASH_MODE, if (torch && l.torch) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF)
        runCatching { session?.setRepeatingRequest(a.build(), null, handler) }
    }
    fun close() { turn++; runCatching { session?.close() }; runCatching { device?.close() }; session = null; device = null; ask = null; lens = null }
}
