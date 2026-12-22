@file:Suppress("ktlint")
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
import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.eyepatch.EyepatchApp
import com.openvibes.eyepatch.camera.PhoneState
import com.openvibes.eyepatch.camera.Plug
import com.openvibes.eyepatch.camera.people

/** This phone as a camera. Until it's plugged in, a real eyepatch hangs over the viewfinder and the camera is off. */
@Composable fun CameraScreen(app: EyepatchApp, allow: () -> Unit, rest: () -> Unit) {
    val s by app.phone.state.collectAsStateWithLifecycle()
    val hub by app.hub.collectAsStateWithLifecycle()
    Column(Modifier.fillMaxSize().padding(horizontal = 14.dp), Arrangement.spacedBy(14.dp)) {
        Box(Modifier.weight(1f).fillMaxWidth().clip(RoundedCornerShape(30.dp)).background(Ink.deep)) {
            if (s.offered && s.mayFilm) Viewfinder(app, s)
            Cloth(lifted = s.offered && s.mayFilm)
            Status(s, hub?.saved?.name.orEmpty(), Modifier.align(Alignment.TopStart).padding(16.dp))
            if (!s.mayFilm) Column(Modifier.align(Alignment.BottomCenter).padding(24.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
                Text("Eyepatch needs your camera and microphone to offer them to your hub. It films only while someone watches.", style = type(16, 500), textAlign = TextAlign.Center)
                Pill("Allow both", strong = true, does = allow)
            } else if (!s.offered) Text("Covered. Plug in, and this phone turns up as a camera and a microphone on your Mac and in your browser.", Modifier.align(Alignment.BottomCenter).padding(28.dp), style = type(16, 500), textAlign = TextAlign.Center)
            s.trouble?.takeIf { s.offered }?.let { Text(it, Modifier.align(Alignment.BottomCenter).padding(18.dp).clip(CircleShape).background(Ink.ink).padding(horizontal = 18.dp, vertical = 11.dp), style = type(15, 600, Ink.eye), textAlign = TextAlign.Center) }
        }
        if (s.mayFilm && s.lenses.isNotEmpty()) Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
            s.lenses.forEach { l -> Pill(l.label + if (l.id == s.lens?.id && s.zoom != 1f) "  %.1f×".format(s.zoom) else "", on = l.id == s.lens?.id) { app.phone.lens(l.id) } }
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 6.dp), Arrangement.SpaceEvenly, Alignment.CenterVertically) {
            Round(if (s.mic) Glyph.Mic else Glyph.MicOff, if (s.mic) "Microphone on" else "Microphone off", tint = if (s.mic) Ink.ear else Ink.dim, size = 52.dp) { app.phone.mic(!s.mic) }
            Round(Glyph.Torch, "Torch", on = s.torch, tint = if (s.offered && s.hasTorch) Ink.bone else Ink.port, size = 52.dp) { if (s.offered) app.phone.torch(!s.torch) }
            val ring by animateColorAsState(if (s.live) Ink.live else if (s.offered) Ink.bone else Ink.eye, label = "ring")
            Box(Modifier.size(84.dp).press(if (s.offered) "Unplug this phone" else "Plug in this phone", s.offered) { if (!s.mayFilm && !s.mayListen) allow() else if (s.offered) app.unplug() else app.plug() }.border(4.dp, ring, CircleShape).padding(9.dp).clip(CircleShape).background(if (s.offered) Ink.wine else Ink.eye), Alignment.Center) { Icon(Glyph.Patch, 36.dp, if (s.offered) Ink.bone else Ink.ink) }
            Round(Glyph.Flip, "Front or back camera", size = 52.dp) { val other = if (s.lens?.facing == "front") "back" else "front"; (s.lenses.firstOrNull { it.facing == other && it.label in listOf("Back", "Front") } ?: s.lenses.firstOrNull { it.facing == other })?.let { app.phone.lens(it.id) } }
            Round(Glyph.Moon, "Rest the screen", tint = if (s.offered) Ink.bone else Ink.port, size = 52.dp) { if (s.offered) rest() }
        }
    }
}

@Composable private fun Viewfinder(app: EyepatchApp, s: PhoneState) {
    val now by rememberUpdatedState(s)
    AndroidView({ c ->
        SurfaceView(c).apply {
            holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(h: SurfaceHolder) {}
                override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, h2: Int) = app.phone.viewfinder(h.surface, w, h2)
                override fun surfaceDestroyed(h: SurfaceHolder) = app.phone.viewfinder(null, 0, 0)
            })
        }
    }, Modifier.fillMaxSize().semantics { contentDescription = "What this phone's camera sees" }.pointerInput(Unit) { detectTransformGestures { _, _, z, _ -> if (z != 1f) app.phone.zoom(now.zoom * z) } })
}

@Composable private fun Status(s: PhoneState, hub: String, modifier: Modifier) {
    if (!s.offered) return
    val beat = rememberInfiniteTransition(label = "beat").animateFloat(1f, 0.35f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "beat")
    Row(modifier.clip(CircleShape).background(Ink.ink.copy(alpha = 0.82f)).padding(horizontal = 16.dp, vertical = 9.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        val c = when { s.live -> Ink.live; s.plug == Plug.In -> Ink.ear; else -> Ink.eye }
        Box(Modifier.size(10.dp).graphicsLayer { alpha = if (s.live || s.plug == Plug.Connecting) beat.value else 1f }.background(c, CircleShape))
        Text(when { s.live -> "On air, ${people(s.viewers)}"; s.plug == Plug.In -> "In $hub. Only you see this."; else -> "Looking for $hub" }, style = type(15, 620), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, false))
        if (s.listening) Bars(s.level, Ink.ear, Modifier.size(26.dp, 16.dp))
    }
}

/** The patch from the icon, as cloth: it hangs over the lens, and swings up out of the way. */
@Composable private fun Cloth(lifted: Boolean) {
    val up by animateFloatAsState(if (lifted) 1f else 0f, spring(0.62f, 110f), label = "cloth")
    if (up > 0.995f) return
    val strap = remember { Brush.linearGradient(listOf(Color(0xFF8A1B31), Color(0xFF4C0C1A)), Offset(0f, 0f), Offset(500f, 900f)) }
    val shape = remember { androidx.compose.ui.graphics.vector.PathParser().parsePathString("M118 330 C220 304 400 304 502 330 C520 520 440 722 310 722 C180 722 100 520 118 330Z").toPath() }
    val seam = remember { androidx.compose.ui.graphics.vector.PathParser().parsePathString("M150 362 C240 340 380 340 470 362 C482 520 416 688 310 688 C204 688 138 520 150 362Z").toPath() }
    Canvas(Modifier.fillMaxSize()) {
        val k = size.width / 470f
        withTransform({ translate(size.width / 2 - 310 * k, size.height * 0.40f - 510 * k - up * size.height * 1.05f); rotate(-10f + up * 26f, Offset(310 * k, 350 * k)); scale(k, k, Offset.Zero) }) {
            drawRect(strap, Offset(-700f, 322f), Size(2100f, 58f)); drawPath(shape, strap)
            drawPath(seam, Ink.bone.copy(alpha = 0.5f), style = Stroke(7f, cap = StrokeCap.Round, pathEffect = PathEffect.dashPathEffect(floatArrayOf(22f, 20f))))
        }
    }
}

/** Five bars that move with a loudness in dB. */
@Composable fun Bars(db: Float, color: Color, modifier: Modifier = Modifier) {
    val v by animateFloatAsState(((db + 60) / 50).coerceIn(0f, 1f), tween(90), label = "bars")
    Canvas(modifier) { val w = size.width / 9; for (i in 0 until 5) { val tall = (0.18f + v * floatArrayOf(0.45f, 0.8f, 1f, 0.7f, 0.4f)[i]).coerceAtMost(1f) * size.height; drawRoundRect(color, Offset(i * 2 * w, (size.height - tall) / 2), Size(w, tall), CornerRadius(w / 2)) } }
}
