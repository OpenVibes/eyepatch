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
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.eyepatch.EyepatchApp

private val faces = mapOf("thumbs" to "👍", "heart" to "❤️", "clap" to "👏", "laugh" to "😂", "fire" to "🔥", "confetti" to "🎉")

/** Works Eyepatch on the Mac from here, mid-call. */
@OptIn(ExperimentalLayoutApi::class)
@Composable fun MacScreen(app: EyepatchApp) {
    val hub by app.hub.collectAsStateWithLifecycle(); val h = hub ?: return
    val src by h.sources.collectAsStateWithLifecycle(); val touch = LocalHapticFeedback.current
    var which by remember { mutableStateOf<String?>(null) }
    val m = src.studios.firstOrNull { it.id == which } ?: src.studios.firstOrNull()
    if (m == null) return Column(Modifier.fillMaxSize().padding(36.dp), Arrangement.spacedBy(14.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Icon(Glyph.Mac, 72.dp, Ink.track, 1.2f); Text("No Mac is connected", style = type(24, 750)); Text("Open Eyepatch on a Mac that's paired with ${h.saved.name}, and its buttons turn up here.", style = type(16, 480, Ink.dim), textAlign = TextAlign.Center)
    }
    val s = m.state
    fun act(a: String, v: Any? = null) { touch.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress); app.ask { it.act(m.id, a, v) } }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 14.dp), Arrangement.spacedBy(18.dp)) {
        if (src.studios.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) { src.studios.forEach { x -> Pill(x.name, Glyph.Mac, on = x.id == m.id) { which = x.id } } }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(11.dp).background(if (s.inCall) Ink.live else if (s.live) Ink.ear else Ink.port, CircleShape))
            Text(if (s.inCall) "A call is watching ${m.name}" else if (s.live) "${m.name} is on, no call yet" else "${m.name} is resting", style = type(16, 600))
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
            Big(if (s.hidden) "Covered" else "Cover", Glyph.Patch, s.hidden, Ink.wine, Ink.bone, Modifier.weight(1f)) { act("hide") }
            Big(if (s.muted) "Muted" else "Mute", if (s.muted) Glyph.MicOff else Glyph.Mic, s.muted, Ink.ear, Ink.ink, Modifier.weight(1f)) { act("mute", !s.muted) }
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
            Big(if (s.recording) "Stop" else "Record", null, s.recording, Ink.live, Ink.bone, Modifier.weight(1f)) { act("record", !s.recording) }
            Big("Picture", Glyph.Snap, false, Ink.bone, Ink.ink, Modifier.weight(1f)) { act("snapshot"); app.say("Taken on ${m.name}.") }
        }
        if (s.scenes.isNotEmpty()) { Line("Scene"); FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { s.scenes.forEach { n -> Pill(n, on = n == s.scene) { act("scene", n) } } } }
        if (s.reactions.isNotEmpty()) { Line("Throw in"); Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { s.reactions.take(6).forEach { r -> Box(Modifier.size(50.dp).press(r) { act("react", r) }.clip(CircleShape).background(Ink.raised), Alignment.Center) { Text(faces[r] ?: "👋", style = type(23)) } } } }
        for ((what, rows, now, name) in listOf(Four("eye", src.eyes.filter { it.online && !it.hidden }.map { it.id to it.name }, s.eye, s.eyeName), Four("ear", src.ears.filter { it.online && !it.hidden }.map { it.id to it.name }, s.ear, s.earName))) {
            Line(if (what == "eye") "Eye" else "Ear", name)
            Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) { rows.forEach { (id, n) -> Pill(n, on = now != null && (now == id || now.endsWith(":$id"))) { act(what, id) } } }
        }
        Gap(16)
    }
}
private data class Four(val what: String, val rows: List<Pair<String, String>>, val now: String?, val name: String?)

@Composable private fun Big(text: String, glyph: Glyph?, on: Boolean, color: Color, over: Color, modifier: Modifier, does: () -> Unit) {
    val back by animateColorAsState(if (on) color else Ink.panel, label = "big"); val fore = if (on) over else Ink.bone
    Column(modifier.height(118.dp).press(text, on, does = does).clip(RoundedCornerShape(26.dp)).background(back).border(1.dp, if (on) color else Ink.line, RoundedCornerShape(26.dp)).padding(18.dp), Arrangement.SpaceBetween) {
        if (glyph != null) Icon(glyph, 34.dp, fore) else { val r by animateDpAsState(if (on) 7.dp else 17.dp, label = "stop"); Box(Modifier.size(34.dp).padding(3.dp).clip(RoundedCornerShape(r)).background(if (on) Ink.bone else Ink.live)) }
        Text(text, style = type(19, 700, fore))
    }
}
