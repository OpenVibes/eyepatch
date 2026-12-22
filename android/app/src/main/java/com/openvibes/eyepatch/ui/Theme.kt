package com.openvibes.eyepatch.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.eyepatch.R

object Ink {
    val wine = Color(0xFF5B1020); val bone = Color(0xFFF7EDDD); val ink = Color(0xFF140D0E); val deep = Color(0xFF0C0708); val panel = Color(0xFF1F1618); val raised = Color(0xFF2C2023)
    val line = Color(0xFF35282B); val port = Color(0xFF6B5458); val track = Color(0xFF4A393C); val dim = Color(0xFFB9A79E); val eye = Color(0xFFFFC247); val ear = Color(0xFF7FE0CB); val live = Color(0xFFFF4B3E)
}

@OptIn(ExperimentalTextApi::class)
val Gabarito = FontFamily(listOf(400, 500, 600, 700, 800).map { Font(R.font.gabarito, FontWeight(it), variationSettings = FontVariation.Settings(FontVariation.weight(it))) })

fun type(size: Int, weight: Int = 500, color: Color = Ink.bone) = TextStyle(fontFamily = Gabarito, fontSize = size.sp, fontWeight = FontWeight(weight), color = color, lineHeight = (size * 1.28f).sp)

@Composable fun EyepatchTheme(content: @Composable () -> Unit) = MaterialTheme(darkColorScheme(primary = Ink.eye, onPrimary = Ink.ink, background = Ink.ink, onBackground = Ink.bone, surface = Ink.panel, onSurface = Ink.bone, surfaceContainerLow = Ink.panel, surfaceContainerHigh = Ink.raised, outline = Ink.line), content = content)

/** The same drawings as in the web app, on a 24 grid. */
enum class Glyph(vararg val lines: String, val dots: List<Triple<Float, Float, Float>> = emptyList(), val fill: Boolean = false) {
    Look("M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6 7 7M17 17l1.4 1.4M18.4 5.6 17 7M7 17l-1.4 1.4", dots = listOf(Triple(12f, 12f, 4f))),
    Lens("M14.5 5.2h.01", dots = listOf(Triple(12f, 12f, 8.5f), Triple(12f, 12f, 3.8f))),
    Sound("M4 10v4M8 6.5v11M12 3.5v17M16 7.5v9M20 10.5v3"),
    Snap("", dots = listOf(Triple(12f, 12f, 8.5f), Triple(12f, 12f, 4.6f))),
    Full("M9 4H4v5M15 4h5v5M9 20H4v-5M15 20h5v-5"),
    Phone("M9.5 2.5h5a2.5 2.5 0 0 1 2.5 2.5v14a2.5 2.5 0 0 1-2.5 2.5h-5a2.500 2.500 0 0 1-2.5-2.5v-14a2.5 2.5 0 0 1 2.5-2.5zM11 18.5h2"),
    Mac("M6 5h12a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM2 19.500h20"),
    Close("m6 6 12 12M18 6 6 18"), Plus("M12 5v14M5 12h14"), Back("M14.5 5.5 8 12l6.5 6.5"),
    Flip("M4 9a8.5 8.5 0 0 1 15-2M20 3.5V8h-4.500M20 15a8.5 8.5 0 0 1-15 2M4 20.5V16h4.5"),
    Torch("M7 3h10l-2.5 6v12h-5V9zM12 12.5v2"),
    Find("M4 8V5.5A1.5 1.5 0 0 1 5.5 4H8M16 4h2.5A1.5 1.5 0 0 1 20 5.500V8M20 16v2.500a1.5 1.5 0 0 1-1.5 1.5H16M8 20H5.500A1.5 1.5 0 0 1 4 18.500V16", dots = listOf(Triple(12f, 12f, 2.5f))),
    Reset("M5 12a7 7 0 1 0 2.5-5.400M5 3v4.500h4.500"),
    Mic("M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3zM5.5 11a6.5 6.5 0 0 0 13 0M12 17.500V21"),
    MicOff("M15 10V6a3 3 0 0 0-5.700-1.300M9 9v2a3 3 0 0 0 4.500 2.600M5.5 11a6.500 6.500 0 0 0 10.500 5.100M18.300 12.500a6.500 6.500 0 0 0 .2-1.500M12 17.500V21M4 4l16 16"),
    Loud("M4 9.500v5h3.500L12 18.500v-13L7.500 9.500zM15.500 9a4.200 4.200 0 0 1 0 6M18 6.500a8 8 0 0 1 0 11"), Quiet("M4 9.500v5h3.500L12 18.500v-13L7.500 9.500zM16 9.500l5 5M21 9.500l-5 5"),
    Moon("M19.500 14.500A8 8 0 0 1 9.500 4.500a8 8 0 1 0 10 10z"),
    Tune("M4 7h9M17 7h3M4 17h3M11 17h9", dots = listOf(Triple(15f, 7f, 2f), Triple(9f, 17f, 2f))),
    Scan("M4 8V5.500A1.500 1.500 0 0 1 5.500 4H8M16 4h2.500A1.500 1.500 0 0 1 20 5.500V8M20 16v2.500a1.500 1.500 0 0 1-1.500 1.500H16M8 20H5.500A1.500 1.500 0 0 1 4 18.500V16M4 12h16"),
    Check("M5 12.500 10 17.500 19.500 7"), Hub("M5 14h14a1.500 1.500 0 0 1 1.500 1.500v3A1.500 1.500 0 0 1 19 20H5a1.500 1.500 0 0 1-1.500-1.500v-3A1.500 1.500 0 0 1 5 14zM7.500 17h.01M12 14v-3M8.500 8.500a5 5 0 0 1 7 0M6 6a8.500 8.500 0 0 1 12 0"),
    Patch(fill = true);

    val paths by lazy { lines.filter { it.isNotEmpty() }.map { PathParser().parsePathString(it).toPath() } }
}
private val patchParts by lazy { listOf("M-2 6.6H26V8.3H-2z", "M1.6 6.9C4 6.2 8.2 6.2 10.7 6.9 11.1 11.6 9.2 16.4 6.2 16.4 3.1 16.4 1.2 11.6 1.6 6.9z").map { PathParser().parsePathString(it).toPath() } }

@Composable fun Icon(g: Glyph, size: Dp = 24.dp, tint: Color = Ink.bone, weight: Float = 1.8f, modifier: Modifier = Modifier) = Box(modifier.size(size).drawBehind {
    val k = this.size.width / 24
    scale(k, k, androidx.compose.ui.geometry.Offset.Zero) {
        if (g == Glyph.Patch) {
            rotate(-17f, androidx.compose.ui.geometry.Offset(12f, 12f)) { patchParts.forEach { drawPath(it, tint) } }
            drawCircle(tint, 4.05f, androidx.compose.ui.geometry.Offset(16.7f, 13.6f), style = Stroke(1.9f)); drawCircle(tint, 1.35f, androidx.compose.ui.geometry.Offset(16.7f, 13.6f))
        } else {
            val pen = Stroke(weight, cap = StrokeCap.Round, join = StrokeJoin.Round)
            g.paths.forEach { drawPath(it, tint, style = pen) }
            g.dots.forEachIndexed { i, (x, y, r) -> drawCircle(tint, r, androidx.compose.ui.geometry.Offset(x, y), style = if (g == Glyph.Snap && i == 1) Fill else pen) }
        }
    }
})

/** Everything that can be pressed gives a little under the finger. */
@Composable fun Modifier.press(label: String? = null, on: Boolean? = null, enabled: Boolean = true, does: () -> Unit): Modifier {
    val touch = remember { MutableInteractionSource() }; val down by touch.collectIsPressedAsState()
    val s by animateFloatAsState(if (down) 0.94f else 1f, spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessMedium), label = "press")
    return this.scale(s).clickable(touch, null, enabled, role = Role.Button, onClick = does).semantics { if (label != null) contentDescription = label; if (on != null) selected = on; role = Role.Button }
}

@Composable fun Pill(text: String, glyph: Glyph? = null, on: Boolean = false, strong: Boolean = false, enabled: Boolean = true, modifier: Modifier = Modifier, does: () -> Unit) {
    val back by animateColorAsState(when { strong -> Ink.eye; on -> Ink.bone; else -> Ink.raised }, label = "pill"); val fore = if (strong || on) Ink.ink else Ink.bone
    Row(modifier.defaultMinSize(minHeight = 44.dp).press(on = on, enabled = enabled, does = does).clip(CircleShape).background(if (enabled) back else Ink.raised).padding(horizontal = 18.dp, vertical = 10.dp), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
        if (glyph != null) Icon(glyph, 19.dp, if (enabled) fore else Ink.dim)
        Text(text, style = type(15, 650, if (enabled) fore else Ink.dim), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable fun Round(glyph: Glyph, label: String, on: Boolean = false, tint: Color = Ink.bone, back: Color = Ink.raised, size: Dp = 48.dp, does: () -> Unit) {
    val b by animateColorAsState(if (on) Ink.bone else back, label = "round")
    Box(Modifier.size(size).press(label, on, does = does).clip(CircleShape).background(b), Alignment.Center) { Icon(glyph, size * 0.46f, if (on) Ink.ink else tint) }
}

@Composable fun Line(label: String, trailing: String? = null) = Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { Text(label, style = type(14, 650)); if (trailing != null) Text(trailing, style = type(14, 500, Ink.dim)) }

@Composable fun Dial(label: String, value: Float, range: ClosedFloatingPointRange<Float>, says: (Float) -> String, enabled: Boolean = true, change: (Float) -> Unit) {
    var held by remember { mutableStateOf(false) }; var at by remember { mutableFloatStateOf(value) }
    val shown = if (held) at else value
    Column(Modifier.fillMaxWidth()) {
        Line(label, says(shown))
        Slider(shown.coerceIn(range), { held = true; at = it; change(it) }, Modifier.height(40.dp).semantics { contentDescription = label }, enabled, range, onValueChangeFinished = { held = false },
            colors = SliderDefaults.colors(thumbColor = Ink.bone, activeTrackColor = Ink.eye, inactiveTrackColor = Ink.track, disabledActiveTrackColor = Ink.track, disabledInactiveTrackColor = Ink.line, disabledThumbColor = Ink.port))
    }
}

@Composable fun Toggle(label: String, on: Boolean, note: String? = null, change: (Boolean) -> Unit) = Row(Modifier.fillMaxWidth().clickable { change(!on) }.padding(vertical = 6.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
    Column(Modifier.weight(1f)) { Text(label, style = type(16, 600)); if (note != null) Text(note, style = type(14, 450, Ink.dim)) }
    Switch(on, change, colors = SwitchDefaults.colors(checkedThumbColor = Ink.ink, checkedTrackColor = Ink.bone, uncheckedThumbColor = Ink.dim, uncheckedTrackColor = Ink.deep, uncheckedBorderColor = Ink.track))
}

@Composable fun Card(modifier: Modifier = Modifier, content: @Composable () -> Unit) = Column(modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Ink.panel).border(1.dp, Ink.line, RoundedCornerShape(22.dp)).padding(18.dp), Arrangement.spacedBy(12.dp)) { content() }

@Composable fun Gap(h: Int) = Spacer(Modifier.height(h.dp))
@Composable fun Aside(w: Int) = Spacer(Modifier.width(w.dp))
