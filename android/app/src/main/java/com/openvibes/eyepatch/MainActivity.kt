package com.openvibes.eyepatch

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
import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Rational
import android.view.WindowManager
import androidx.activity.*
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.view.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.ui.input.pointer.pointerInput
import com.openvibes.eyepatch.data.*
import com.openvibes.eyepatch.ui.*
import com.openvibes.eyepatch.ui.Icon
import kotlinx.coroutines.delay

enum class Tab(val title: String, val glyph: Glyph) { Camera("Camera", Glyph.Phone), Watch("Watch", Glyph.Lens), Mac("Mac", Glyph.Mac) }

class MainActivity : ComponentActivity() {
    private val app get() = application as EyepatchApp
    private var link by mutableStateOf<PairLink?>(null)
    private var tab by mutableStateOf(Tab.Camera)
    private var full by mutableStateOf(false)
    private var small by mutableStateOf(false)
    private val asks = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { app.phone.look() }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        enableEdgeToEdge(SystemBarStyle.dark(0), SystemBarStyle.dark(0))
        tab = runCatching { Tab.valueOf(app.vault.text("tab") ?: "Camera") }.getOrDefault(Tab.Camera)
        read(intent)
        setContent { EyepatchTheme { Root() } }
    }
    override fun onNewIntent(i: Intent) { super.onNewIntent(i); setIntent(i); read(i) }
    private fun read(i: Intent?) { i?.data?.let { u -> link = PairLink.read(u.toString()); if (link == null) app.say("That pairing link isn't complete.") }; if (BuildConfig.DEBUG) hooks(i) }

    /** Layout checks, in debug builds only: --es test_server http://10.0.2.2:8971 --es test_key epk_… --es test_open camera|watch|mac|pair|hubs|full */
    private var opens by mutableStateOf<String?>(null)
    private fun hooks(i: Intent?) {
        val s = i?.getStringExtra("test_server"); val k = i?.getStringExtra("test_key")
        if (s != null && k != null) { app.vault.add(SavedHub("test", "Demo studio", s, k)); app.choose("test") }
        i?.getStringExtra("test_eye")?.let(app::patchEye); i?.getStringExtra("test_ear")?.let(app::patchEar)
        i?.getStringExtra("test_open")?.let { o -> opens = o; Tab.entries.firstOrNull { it.name.equals(o, true) }?.let { tab = it }; if (o == "full") { tab = Tab.Watch; full(true) } }
        if (i?.getStringExtra("test_plug") != null) window.decorView.postDelayed({ app.plug() }, 1500)
    }

    private fun allow() = asks.launch(listOfNotNull(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO, if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null).toTypedArray())
    private fun full(on: Boolean) {
        full = on
        requestedOrientation = if (on) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        WindowCompat.getInsetsController(window, window.decorView).run { if (on) { systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE; hide(WindowInsetsCompat.Type.systemBars()) } else show(WindowInsetsCompat.Type.systemBars()) }
    }
    override fun onStart() { super.onStart(); app.shown(true) }
    override fun onStop() { super.onStop(); app.shown(false) }
    override fun onUserLeaveHint() { super.onUserLeaveHint(); if (tab == Tab.Watch && app.player.picture.value != null) runCatching { enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build()) } }
    override fun onPictureInPictureModeChanged(on: Boolean, c: Configuration) { super.onPictureInPictureModeChanged(on, c); small = on }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable private fun Root() {
        val hub by app.hub.collectAsStateWithLifecycle(); val s by app.phone.state.collectAsStateWithLifecycle()
        var hubs by remember { mutableStateOf(false) }; var pairing by remember { mutableStateOf(false) }; var resting by remember { mutableStateOf(false) }
        LaunchedEffect(tab, hub) { app.watching(tab == Tab.Watch && hub != null) }
        LaunchedEffect(opens) { hubs = opens == "hubs"; pairing = opens == "pair"; resting = opens == "rest" }
        LaunchedEffect(tab, full, s.live) { if (tab == Tab.Watch || (tab == Tab.Camera && s.live)) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
        val h = hub
        if ((small || full) && h != null) {
            val src by h.sources.collectAsStateWithLifecycle(); val reach by h.reach.collectAsStateWithLifecycle()
            BackHandler(full && !small) { full(false) }
            Stage(app, src, reach, Modifier.fillMaxSize().clickable { full(false) }); return
        }
        Column(Modifier.fillMaxSize().background(Ink.ink).systemBarsPadding()) {
            if (h == null || pairing || link != null) {
                BackHandler(h != null) { pairing = false; link = null }
                if (h != null) Row(Modifier.padding(14.dp)) { Round(Glyph.Back, "Back") { pairing = false; link = null } }
                PairScreen(app, h == null, link, s.mayFilm, ::allow) { pairing = false; link = null; if (opens == "pair") opens = null }
                return@Column
            }
            val reach by h.reach.collectAsStateWithLifecycle()
            Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp), Arrangement.spacedBy(11.dp), Alignment.CenterVertically) {
                Icon(Glyph.Patch, 30.dp); Text("Eyepatch", Modifier.weight(1f), style = type(21, 750))
                Row(Modifier.press("Hub: ${h.saved.name}") { hubs = true }.clip(CircleShape).background(Ink.panel).padding(horizontal = 14.dp, vertical = 9.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                    Box(Modifier.size(9.dp).background(when (reach) { Reach.Open -> Ink.ear; Reach.Connecting -> Ink.eye; else -> Ink.live }, CircleShape)); Text(h.saved.name, style = type(15, 620), maxLines = 1)
                }
            }
            Box(Modifier.weight(1f)) { when (tab) { Tab.Camera -> CameraScreen(app, ::allow) { resting = true }; Tab.Watch -> WatchScreen(app) { full(true) }; Tab.Mac -> MacScreen(app) } }
            Dock()
        }
        Toast()
        if (hubs) HubsSheet({ hubs = false }) { hubs = false; pairing = true }
        if (resting) Rest { resting = false }
    }

    @Composable private fun Dock() = Row(Modifier.fillMaxWidth().padding(14.dp).clip(RoundedCornerShape(26.dp)).background(Ink.panel).padding(6.dp)) {
        Tab.entries.forEach { t ->
            val back by animateColorAsState(if (t == tab) Ink.bone else Ink.panel, label = "tab"); val fore = if (t == tab) Ink.ink else Ink.dim
            Column(Modifier.weight(1f).press(t.title, t == tab) { tab = t; app.vault.keep("tab", t.name) }.clip(RoundedCornerShape(21.dp)).background(back).padding(vertical = 8.dp), Arrangement.spacedBy(2.dp), Alignment.CenterHorizontally) { Icon(t.glyph, 24.dp, fore); Text(t.title, style = type(13, 650, fore)) }
        }
    }

    @Composable private fun Toast() {
        val said = app.said; var last by remember { mutableStateOf("") }
        LaunchedEffect(said) { if (said != null) { last = said; delay(3200); if (app.said == said) app.said = null } }
        Box(Modifier.fillMaxSize().systemBarsPadding().padding(top = 70.dp), Alignment.TopCenter) {
            AnimatedVisibility(said != null, enter = slideInVertically { -it } + fadeIn(), exit = slideOutVertically { -it } + fadeOut()) { Text(last, Modifier.padding(horizontal = 24.dp).clip(RoundedCornerShape(24.dp)).background(Ink.bone).padding(horizontal = 20.dp, vertical = 13.dp), style = type(15, 650, Ink.ink)) }
        }
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable private fun HubsSheet(close: () -> Unit, pair: () -> Unit) {
        val all by app.vault.hubs.collectAsStateWithLifecycle(); val hub by app.hub.collectAsStateWithLifecycle()
        ModalBottomSheet(close, containerColor = Ink.panel, contentColor = Ink.bone, dragHandle = { BottomSheetDefaults.DragHandle(color = Ink.port) }) {
            Column(Modifier.padding(horizontal = 22.dp).padding(bottom = 34.dp), Arrangement.spacedBy(12.dp)) {
                Text("Hubs", style = type(24, 750))
                all.forEach { x ->
                    var sure by remember(x.id) { mutableStateOf(false) }
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(if (x.id == hub?.saved?.id) Ink.raised else Ink.ink).clickable { app.choose(x.id); close() }.padding(16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        Icon(Glyph.Hub, 26.dp, if (x.id == hub?.saved?.id) Ink.eye else Ink.dim)
                        Column(Modifier.weight(1f)) { Text(x.name, style = type(17, 650)); Text(x.address.substringAfter("://"), style = type(14, 480, Ink.dim), maxLines = 1) }
                        Text(if (sure) "Really forget?" else "Forget", Modifier.clip(CircleShape).clickable { if (sure) { app.forget(x.id); close() } else sure = true }.padding(10.dp), style = type(15, 650, if (sure) Ink.live else Ink.dim))
                    }
                }
                Pill("Pair another hub", Glyph.Plus, does = pair)
                Text("Eyepatch ${BuildConfig.VERSION_NAME}. Pictures and sound go straight to your hub. Nothing is stored there.", style = type(14, 480, Ink.dim))
            }
        }
    }

    /** A dark screen while the phone films on. */
    @Composable private fun Rest(wake: () -> Unit) {
        val s by app.phone.state.collectAsStateWithLifecycle()
        DisposableEffect(Unit) {
            val a = window.attributes; val was = a.screenBrightness; window.attributes = a.apply { screenBrightness = 0.01f }; window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            onDispose { window.attributes = window.attributes.apply { screenBrightness = was }; window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
        }
        BackHandler(onBack = wake)
        Box(Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) { detectTapGestures(onDoubleTap = { wake() }) }, Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) { Icon(Glyph.Patch, 44.dp, if (s.live) Ink.live else Ink.port); Text(if (s.live) "On air" else "Ready", style = type(18, 650, Ink.dim)); Text("Double tap to wake", style = type(15, 480, Ink.port)) }
        }
    }
}
