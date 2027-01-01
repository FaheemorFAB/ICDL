package org.icdl.portal.icdl_mobile

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Lightweight zero-cost Android foreground guard & server-event sync service.
 * Uses AlarmManager (ELAPSED_REALTIME_WAKEUP) rather than Handler.postDelayed so deep CPU sleep
 * when the phone is locked never pauses class reminders or server-committed event polling.
 */
class ClassAlertKeepAliveService : Service() {
    companion object {
        private const val CHANNEL_ID = "icdl_shift_guard"
        private const val NOTIF_ID = 9410
        private const val TICK_REQUEST_CODE = 9411
        private const val TICK_INTERVAL_MS = 90_000L
        const val ACTION_KEEPALIVE_TICK = "org.icdl.portal.icdl_mobile.ACTION_KEEPALIVE_TICK"
        private const val SYNC_URL =
            "https://icdl-attendance-portal.netlify.app/.netlify/functions/mobile-sync-alerts"

        fun start(context: Context) {
            val intent = Intent(context, ClassAlertKeepAliveService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Throwable) {
            }
        }

        fun stop(context: Context) {
            cancelWakeAlarm(context)
            try {
                context.stopService(Intent(context, ClassAlertKeepAliveService::class.java))
            } catch (_: Throwable) {
            }
        }

        private fun wakePendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, ClassAlertKeepAliveService::class.java).apply {
                action = ACTION_KEEPALIVE_TICK
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                PendingIntent.getForegroundService(context, TICK_REQUEST_CODE, intent, flags)
            } else {
                PendingIntent.getService(context, TICK_REQUEST_CODE, intent, flags)
            }
        }

        fun scheduleNextWakeAlarm(context: Context) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val triggerAt = SystemClock.elapsedRealtime() + TICK_INTERVAL_MS
            val pi = wakePendingIntent(context)
            if (CampusProximityManager.canScheduleExactAlarms(context)) {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        alarmManager.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                    } else {
                        alarmManager.setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                    }
                    return
                } catch (_: SecurityException) {
                }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
            } else {
                alarmManager.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
            }
        }

        fun cancelWakeAlarm(context: Context) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val intent = Intent(context, ClassAlertKeepAliveService::class.java).apply {
                action = ACTION_KEEPALIVE_TICK
            }
            val flags = PendingIntent.FLAG_NO_CREATE or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            val existing = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                PendingIntent.getForegroundService(context, TICK_REQUEST_CODE, intent, flags)
            } else {
                PendingIntent.getService(context, TICK_REQUEST_CODE, intent, flags)
            }
            if (existing != null) {
                alarmManager.cancel(existing)
                existing.cancel()
            }
        }
    }

    private val executor = Executors.newSingleThreadExecutor()
    @Volatile
    private var isSyncing = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startQuietForeground()
        if (!CampusProximityManager.isBackgroundSyncEnabled(this)) {
            cancelWakeAlarm(this)
            stopSelf()
            return START_NOT_STICKY
        }

        scheduleNextWakeAlarm(this)

        runProtectedTick()
        return START_STICKY
    }

    private fun runProtectedTick() {
        if (isSyncing) return
        isSyncing = true
        executor.execute {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            val wl = try {
                pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "icdl:keepAliveSync")
            } catch (_: Throwable) {
                null
            }
            try {
                wl?.acquire(12_000L)
                CampusProximityManager.evaluateSavedClassRemindersNow(this)
                syncServerEvents()
            } catch (_: Throwable) {
            } finally {
                isSyncing = false
                try {
                    if (wl?.isHeld == true) wl.release()
                } catch (_: Throwable) {
                }
            }
        }
    }

    private fun currentAppBuildCode(): Long {
        return try {
            val info = packageManager.getPackageInfo(packageName, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
        } catch (_: Throwable) {
            2L
        }
    }

    private fun syncServerEvents() {
        val creds = CampusProximityManager.getBackgroundSyncCredentials(this) ?: return
        val (userId, deviceToken, lastMs) = creds
        var conn: HttpURLConnection? = null
        try {
            val payload = JSONObject().apply {
                put("user_id", userId)
                put("device_token", deviceToken)
                put("since_ms", lastMs)
                put("app_build", currentAppBuildCode())
            }
            conn = (URL(SYNC_URL).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 6_000
                readTimeout = 8_000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
            }
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(payload.toString())
                writer.flush()
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val body = stream?.bufferedReader()?.use(BufferedReader::readText) ?: ""
            if (code in 200..299 && body.isNotEmpty()) {
                CampusProximityManager.applyServerSyncPayload(this, body)
            }
        } catch (_: Throwable) {
        } finally {
            conn?.disconnect()
        }
    }

    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun startQuietForeground() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Class Schedule Monitor",
                NotificationManager.IMPORTANCE_MIN,
            ).apply {
                description = "Keeps -15m check-in & check-out reminders active while closed"
                setShowBadge(false)
                enableLights(false)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_SECRET
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val pendingIntent = PendingIntent.getActivity(this, NOTIF_ID, launchIntent, pendingFlags)

        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(0xFF047857.toInt())
            .setContentTitle("ICDL Live Alerts Active")
            .setContentText("Syncing server events and class reminders")
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(pendingIntent)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MANIFEST,
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }
}
