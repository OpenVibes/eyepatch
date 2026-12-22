package com.openvibes.eyepatch.camera

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import com.openvibes.eyepatch.EyepatchApp
import com.openvibes.eyepatch.MainActivity
import com.openvibes.eyepatch.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.launch

/** Lets the phone film with its screen off, and says so for as long as it's offered as a camera. */
class CameraService : Service() {
    private val scope = CoroutineScope(Dispatchers.Main + Job())
    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        val app = application as EyepatchApp
        if (i?.action == STOP) { app.unplug(); return START_NOT_STICKY }
        val s = app.phone.state.value
        getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, "This phone as a camera", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        val kinds = (if (s.mayFilm) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0) or (if (s.mayListen) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0)
        runCatching { ServiceCompat.startForeground(this, 1, note(s), kinds) }.onFailure { app.unplug(); stopSelf(); return START_NOT_STICKY }
        scope.launch { app.phone.state.distinctUntilChangedBy { listOf(it.offered, it.plug, it.live, it.filming, it.viewers) }.collect { if (it.offered) getSystemService(NotificationManager::class.java).notify(1, note(it)) } }
        return START_NOT_STICKY
    }
    override fun onDestroy() { scope.cancel(); super.onDestroy() }

    private fun note(s: PhoneState): Notification = NotificationCompat.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_stat).setColor(if (s.live) 0xFFFF4B3E.toInt() else 0xFFFFC247.toInt()).setOngoing(true).setOnlyAlertOnce(true).setShowWhen(false).setCategory(Notification.CATEGORY_SERVICE)
        .setContentTitle(when { s.live -> if (s.filming) "On air" else "Your microphone is on"; s.plug == Plug.In -> "Ready as a camera"; else -> "Looking for the hub" })
        .setContentText(when { s.live -> people(s.viewers); s.plug == Plug.In -> "It films only while someone watches."; else -> "Check that your VPN is on." })
        .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
        .addAction(0, "Unplug", PendingIntent.getService(this, 1, Intent(this, CameraService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)).build()

    companion object {
        private const val CHANNEL = "camera"; private const val STOP = "stop"
        fun start(c: Context) = c.startForegroundService(Intent(c, CameraService::class.java))
        fun stop(c: Context) = c.stopService(Intent(c, CameraService::class.java))
    }
}

fun people(n: Int) = if (n <= 1) "1 watching" else "$n watching"
