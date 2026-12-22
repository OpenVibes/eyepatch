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
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.Path
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.eyepatch.EyepatchApp
import com.openvibes.eyepatch.data.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** The patch bay: the picture on top, cameras left, microphones right, and a cable from each socket to the one in use. */
@Composable fun WatchScreen(app: EyepatchApp, full: () -> Unit) {
    val hub by app.hub.collectAsStateWithLifecycle(); val h = hub ?: return
    val src by h.sources.collectAsStateWithLifecycle(); val reach by h.reach.collectAsStateWithLifecycle()
    val eyes = src.eyes.filter { !it.hidden && (it.online || it.id == app.eye) }; val ears = src.ears.filter { !it.hidden && (it.online || it.id == app.ear) }
    var adjust by remember { mutableStateOf(false) }
    val spots = remember { mutableStateMapOf<String, Offset>() }; var origin by remember { mutableStateOf<LayoutCoordinates?>(null) }
    fun Modifier.spot(id: String) = onGloballyPositioned { c -> origin?.takeIf { it.isAttached && c.isAttached }?.let { spots[id] = it.localPositionOf(c, Offset(c.size.width / 2f, c.size.height / 2f)) } }

    Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).onGloballyPositioned { origin = it }) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp)) {
            Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f)) {
                Stage(app, src, reach, Modifier.fillMaxSize().clip(RoundedCornerShape(24.dp)).clickable(enabled = app.eye != null, onClickLabel = "Full screen", onClick = full))
                Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(0.435f).height(1.dp), Alignment.CenterEnd) { Box(Modifier.size(1.dp).spot("socket-eye")) }
                Box(Modifier.align(Alignment.BottomEnd).fillMaxWidth(0.435f).height(1.dp), Alignment.CenterStart) { Box(Modifier.size(1.dp).spot("socket-ear")) }
            }
            Row(Modifier.fillMaxWidth().padding(top = 30.dp, bottom = 12.dp)) {
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.End) { Text("Eye", style = type(24, 750, Ink.eye)); Text("the camera", style = type(14, 500, Ink.dim)) }
                Spacer(Modifier.width(64.dp))
                Column(Modifier.weight(1f)) { Text("Ear", style = type(24, 750, Ink.ear)); Text("the microphone", style = type(14, 500, Ink.dim)) }
            }
            Row(Modifier.fillMaxWidth()) {
                Column(Modifier.weight(1f), Arrangement.spacedBy(14.dp)) { eyes.forEach { e -> EyeJack(h, e, e.id == app.eye, Modifier.spot(e.id)) { app.patchEye(if (e.id == app.eye) null else e.id) } } }
                Spacer(Modifier.width(44.dp))
                Column(Modifier.weight(1f), Arrangement.spacedBy(14.dp)) { ears.forEach { e -> EarJack(app, e, e.id == app.ear, Modifier.spot(e.id)) { app.patchEar(if (e.id == app.ear) null else e.id) } } }
            }
            if (eyes.isEmpty() && ears.isEmpty()) Text(if (reach == Reach.Open) "This hub has no cameras or microphones yet. Plug one in, or offer this phone." else "Waiting for ${h.saved.name}.", Modifier.fillMaxWidth().padding(24.dp), style = type(16, 500, Ink.dim), textAlign = TextAlign.Center)
            Gap(24)
            if (app.eye != null || app.ear != null) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                if (app.eye != null) { Pill("Picture", Glyph.Snap) { app.savePicture() }; Pill("Adjust", Glyph.Tune) { adjust = true } }
                if (app.ear != null) Pill("Clean", Glyph.Sound, on = app.clean) { app.clean(!app.clean) }
            }
            Gap(20)
        }
        Cable(spots["socket-eye"], app.eye?.takeIf { id -> eyes.any { it.id == id } }?.let { spots[it] }, Ink.eye, 1f, Modifier.matchParentSize())
        Cable(spots["socket-ear"], app.ear?.takeIf { id -> ears.any { it.id == id } }?.let { spots[it] }, Ink.ear, -1f, Modifier.matchParentSize())
    }
    eyes.firstOrNull { it.id == app.eye }?.takeIf { adjust }?.let { AdjustSheet(app, h, it) { adjust = false } }
}

/** What's being watched, or why nothing is. */
@Composable fun Stage(app: EyepatchApp, src: Sources, reach: Reach, modifier: Modifier) {
    val b by app.player.picture.collectAsStateWithLifecycle(); val rate by app.player.rate.collectAsStateWithLifecycle()
    val e = src.eyes.firstOrNull { it.id == app.eye }
    Box(modifier.background(Ink.deep), Alignment.Center) {
        val shown = b
        if (shown != null) {
            Canvas(Modifier.fillMaxSize().semantics { contentDescription = "Picture from ${e?.name ?: "the camera"}" }) {
                val k = minOf(size.width / shown.width, size.height / shown.height); val w = shown.width * k; val h = shown.height * k
                drawImage(shown.asImageBitmap(), dstOffset = IntOffset(((size.width - w) / 2).toInt(), ((size.height - h) / 2).toInt()), dstSize = IntSize(w.toInt(), h.toInt()), filterQuality = FilterQuality.Medium)
            }
            Text("${minOf(shown.width, shown.height)}p, $rate fps", Modifier.align(Alignment.TopEnd).padding(12.dp).clip(CircleShape).background(Ink.ink.copy(alpha = 0.7f)).padding(horizontal = 11.dp, vertical = 5.dp), style = type(13, 600))
        } else Column(Modifier.padding(28.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
            Icon(Glyph.Patch, 54.dp, Ink.track)
            Text(when { reach == Reach.Refused -> "The hub doesn't know this phone any more. Pair it again."; reach == Reach.Away -> "The hub isn't answering. Is your VPN on?"; app.eye == null -> "Pick an eye"; e == null -> "That camera isn't here right now."
                !e.message.isNullOrBlank() && e.state in listOf("busy", "error", "unplugged") -> e.message; else -> "Opening ${e.name}" }, style = type(16, 600, Ink.dim), textAlign = TextAlign.Center)
        }
    }
}

@Composable private fun Cable(from: Offset?, to: Offset?, color: Color, side: Float, modifier: Modifier) {
    if (from == null) return
    val end by animateOffsetAsState(to ?: (from + Offset(0f, 60f)), spring(0.62f, 220f), label = "plug")
    val slack by animateFloatAsState(if (to == null) 0f else 1f, spring(0.45f, 90f), label = "slack")
    Canvas(modifier) {
        val r = 26.dp.toPx(); val plug = Offset(end.x + side * r, end.y)
        drawCircle(Ink.ink, 9.dp.toPx(), from); drawCircle(color, 7.dp.toPx(), from, style = Stroke(3.5.dp.toPx()))
        if (slack < 0.02f) return@Canvas
        val sag = (18 + 26 * slack).dp.toPx()
        val path = Path().apply { moveTo(from.x, from.y); cubicTo(from.x, from.y + (plug.y - from.y) * 0.55f + sag, plug.x + side * sag * 1.1f, plug.y + sag * 0.5f, plug.x + side * 9.dp.toPx(), plug.y) }
        drawPath(path, Ink.ink.copy(alpha = 0.55f), style = Stroke(9.dp.toPx(), cap = StrokeCap.Round)); drawPath(path, color, style = Stroke(5.dp.toPx(), cap = StrokeCap.Round))
        drawRoundRect(Ink.bone, Offset(if (side > 0) plug.x - 7.dp.toPx() else plug.x - 11.dp.toPx(), plug.y - 6.dp.toPx()), Size(18.dp.toPx(), 12.dp.toPx()), CornerRadius(4.dp.toPx()))
    }
}

@Composable private fun EyeJack(hub: Hub, e: Eye, on: Boolean, spot: Modifier, does: () -> Unit) {
    val ring by animateColorAsState(if (on) Ink.eye else Ink.line, label = "ring")
    var small by remember(e.id) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(e.id, on) { while (true) { withContext(Dispatchers.IO) { runCatching { http.newCall(hub.request("eyes/${e.id}/thumb.jpg")).execute().use { r -> if (r.isSuccessful) r.body!!.bytes().let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap() else null } }.getOrNull() }?.let { small = it }; delay(if (on) 4000 else 12000) } }
    Row(Modifier.fillMaxWidth().press("${e.name}, camera", on, does = does), Arrangement.End, Alignment.CenterVertically) {
        Label(e.name, if (e.state == "busy") "In use elsewhere" else e.quality ?: e.state, TextAlign.End, Modifier.weight(1f)); Aside(10)
        Box(spot.size(56.dp).clip(CircleShape).background(Ink.deep).border(3.dp, ring, CircleShape), Alignment.Center) {
            val s = small
            if (s != null) Image(s, null, Modifier.fillMaxSize().padding(3.dp).clip(CircleShape), contentScale = ContentScale.Crop, alpha = if (on) 1f else 0.62f)
            else Icon(if (e.kind == "phone") Glyph.Phone else Glyph.Lens, 26.dp, Ink.port)
        }
    }
}
@Composable private fun EarJack(app: EyepatchApp, e: Ear, on: Boolean, spot: Modifier, does: () -> Unit) {
    val ring by animateColorAsState(if (on) Ink.ear else Ink.line, label = "ring"); val here by app.player.level.collectAsStateWithLifecycle()
    Row(Modifier.fillMaxWidth().press("${e.name}, microphone", on, does = does), verticalAlignment = Alignment.CenterVertically) {
        Box(spot.size(56.dp).clip(CircleShape).background(Ink.deep).border(3.dp, ring, CircleShape), Alignment.Center) { Bars(if (on) here else e.level?.toFloat() ?: -90f, if (on) Ink.ear else Ink.port, Modifier.size(28.dp, 22.dp)) }
        Aside(10); Label(e.name, if (on) "Listening" else if (e.kind == "playback") "What it plays" else if (e.kind == "phone") "Phone" else "Microphone", TextAlign.Start, Modifier.weight(1f))
    }
}
@Composable private fun Label(name: String, under: String, align: TextAlign, modifier: Modifier) = Column(modifier) {
    Text(name, Modifier.fillMaxWidth(), style = type(15, 650), maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = align); Text(under, Modifier.fillMaxWidth(), style = type(13, 480, Ink.dim), maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = align)
}

/** The camera's own knobs, or the other phone's lens and torch. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable private fun AdjustSheet(app: EyepatchApp, hub: Hub, e: Eye, close: () -> Unit) {
    var knobs by remember(e.id) { mutableStateOf<List<Control>>(emptyList()) }
    val turning = remember(e.id) { mutableStateMapOf<Int, Int>() }; var zoom by remember(e.id) { mutableStateOf<Float?>(null) }
    LaunchedEffect(e.id) { if (e.controls) knobs = runCatching { hub.controls(e.id) }.getOrDefault(emptyList()) }
    LaunchedEffect(e.id) { snapshotFlow { turning.toMap() }.collect { all -> all.forEach { (id, v) -> runCatching { hub.turn(e.id, id, v) }.onSuccess { if (turning[id] == v) { turning.remove(id); knobs = it } }.onFailure { turning.remove(id); app.say(it.message ?: "That didn't work.") } }; delay(60) } }
    LaunchedEffect(zoom) { val z = zoom ?: return@LaunchedEffect; delay(80); app.ask { it.call("eyes/${e.id}/phone", mapOf("zoom" to z)) } }
    ModalBottomSheet(close, containerColor = Ink.panel, contentColor = Ink.bone, dragHandle = { BottomSheetDefaults.DragHandle(color = Ink.port) }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 22.dp).padding(bottom = 34.dp), Arrangement.spacedBy(16.dp)) {
            Text(e.name, style = type(24, 750))
            if (e.qualities.size > 1) { Line("Picture"); FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { e.qualities.forEach { q -> Pill(q, on = q == e.quality) { app.ask { h -> h.call("eyes/${e.id}/quality", mapOf("quality" to q)) } } } } }
            e.focus?.let { f ->
                Line("Focus", if (f.finding) "Looking for the sharpest point" else if (f.auto) "By itself" else "Held")
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { Pill("By itself", on = f.auto) { app.ask { it.call("eyes/${e.id}/focus", mapOf("mode" to "auto")) } }; Pill("Find the sharpest", Glyph.Find, enabled = !f.finding) { app.ask { it.call("eyes/${e.id}/focus", mapOf("mode" to "find")) } } }
            }
            e.phone?.let { p ->
                if (p.lenses.size > 1) { Line("Lens"); FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { p.lenses.forEach { l -> Pill(l.label, on = l.id == p.lens) { app.ask { it.call("eyes/${e.id}/phone", mapOf("lens" to l.id)) } } } } }
                p.lenses.firstOrNull { it.id == p.lens }?.takeIf { it.maxZoom > it.minZoom }?.let { l -> Dial("Zoom", zoom ?: p.zoom, l.minZoom..l.maxZoom, { "%.1f×".format(it) }) { zoom = it } }
                if (p.hasTorch) Toggle("Torch", p.torch) { on -> app.ask { it.call("eyes/${e.id}/phone", mapOf("torch" to on)) } }
                p.battery?.let { Line("Battery", "$it%" + if (p.charging) ", charging" else "") }
            }
            knobs.filter { !it.inactive }.forEach { k ->
                when (k.kind) {
                    "bool" -> Toggle(k.name, (turning[k.id] ?: k.value) != 0) { turning[k.id] = if (it) 1 else 0 }
                    "menu" -> { Line(k.name); FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { k.menu.forEach { m -> Pill(m.name, on = m.value == (turning[k.id] ?: k.value)) { turning[k.id] = m.value } } } }
                    else -> if (k.max > k.min) Dial(k.name, (turning[k.id] ?: k.value).toFloat(), k.min.toFloat()..k.max.toFloat(), { "${it.toInt()}" }) { turning[k.id] = (it.toInt() - k.min) / k.step * k.step + k.min }
                }
            }
            if (knobs.isNotEmpty()) Pill("Put them back", Glyph.Reset) { app.ask { h -> knobs = lenient.decodeFromString(h.call("eyes/${e.id}/controls", null, "DELETE")) } }
        }
    }
}
