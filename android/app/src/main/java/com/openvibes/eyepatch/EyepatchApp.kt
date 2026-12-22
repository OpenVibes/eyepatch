package com.openvibes.eyepatch

import android.app.Application
import android.content.ContentValues
import android.net.ConnectivityManager
import android.net.Network
import android.os.Environment
import android.provider.MediaStore
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openvibes.eyepatch.camera.CameraService
import com.openvibes.eyepatch.camera.PhoneCamera
import com.openvibes.eyepatch.data.Hub
import com.openvibes.eyepatch.data.HubProblem
import com.openvibes.eyepatch.data.PairLink
import com.openvibes.eyepatch.data.Vault
import com.openvibes.eyepatch.watch.Player
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Holds what outlives a screen: the paired hub, this phone as a camera, and what's being watched. */
class EyepatchApp : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    val vault by lazy { Vault(this) }
    val phone by lazy { PhoneCamera(this, vault) }
    val player by lazy { Player(scope) }
    val hub = MutableStateFlow<Hub?>(null)
    var said by mutableStateOf<String?>(null)
    var eye by mutableStateOf<String?>(null); private set
    var ear by mutableStateOf<String?>(null); private set
    var clean by mutableStateOf(true); private set
    private var front = false

    override fun onCreate() {
        super.onCreate()
        eye = vault.text("eye"); ear = vault.text("ear"); clean = vault.flag("clean", true)
        choose(vault.using.value)
        getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() { override fun onAvailable(n: Network) { hub.value?.nudge(); phone.nudge() } })
    }

    fun choose(id: String?) {
        val saved = vault.hubs.value.let { all -> all.firstOrNull { it.id == id } ?: all.firstOrNull() }
        if (saved?.id == hub.value?.saved?.id) return
        val was = phone.state.value.offered
        hub.value?.close(); player.stop()
        hub.value = saved?.let { Hub(it, scope) }
        vault.use(saved?.id)
        if (front) { hub.value?.open(); play() }
        if (was) { if (hub.value != null) phone.offer(hub.value) else unplug() }
    }
    suspend fun join(link: PairLink) { val h = Hub.join(link, phone.name()); vault.add(h); choose(h.id); say("Paired with ${h.name}.") }
    fun forget(id: String) { vault.forget(id); choose(vault.using.value) }

    /** Watching runs only while the app is on screen; being a camera has its own service. */
    fun shown(on: Boolean) { if (on == front) return; front = on; if (on) { hub.value?.open(); phone.look(); if (watching) play() } else { hub.value?.close(); player.stop() } }
    private var watching = false
    fun watching(on: Boolean) { if (on == watching) return; watching = on; if (on && front) play() else player.stop() }
    private fun play() { if (!watching) return; player.see(hub.value, eye); player.hear(hub.value, ear, clean) }

    fun patchEye(id: String?) { eye = id; vault.keep("eye", id); player.see(hub.value, id) }
    fun patchEar(id: String?) { ear = id; vault.keep("ear", id); player.hear(hub.value, id, clean) }
    fun clean(on: Boolean) { clean = on; vault.flag("clean", on); player.hear(hub.value, ear, on) }

    fun plug() { val h = hub.value ?: return; phone.offer(h); CameraService.start(this) }
    fun unplug() { phone.offer(null); CameraService.stop(this) }

    fun say(text: String) { said = text }
    /** Runs something at the hub and says so when it doesn't work. */
    fun ask(body: suspend (Hub) -> Unit) { val h = hub.value ?: return; scope.launch { try { body(h) } catch (e: HubProblem) { say(e.message!!) } } }

    fun savePicture() = ask { h ->
        val id = eye ?: return@ask; val jpeg = h.picture(id)
        withContext(Dispatchers.IO) {
            val at = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, ContentValues().apply { put(MediaStore.Images.Media.DISPLAY_NAME, "Eyepatch ${SimpleDateFormat("yyyy-MM-dd HH.mm.ss", Locale.US).format(Date())}.jpg"); put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg"); put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Eyepatch") }) ?: throw HubProblem("The picture couldn't be saved.")
            contentResolver.openOutputStream(at)?.use { it.write(jpeg) }
        }
        say("Saved to your gallery.")
    }
}
