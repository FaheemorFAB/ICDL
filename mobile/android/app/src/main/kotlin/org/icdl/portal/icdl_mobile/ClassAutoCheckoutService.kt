package org.icdl.portal.icdl_mobile

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import kotlin.math.max

class ClassAutoCheckoutService : Service() {
    companion object {
        private const val FG_CHANNEL_ID = "icdl_auto_checkout_worker"
        private const val FG_NOTIF_ID = 9401
        private const val AUTO_CHECKOUT_URL =
            "https://icdl-attendance-portal.netlify.app/.netlify/functions/auto-campus-checkout"
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var safetyTimeoutRunnable: Runnable? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startAsForeground()

        val entryId = intent?.getStringExtra(CampusProximityManager.EXTRA_ENTRY_ID)?.trim() ?: ""
        val subject = intent?.getStringExtra(CampusProximityManager.EXTRA_SUBJECT)?.trim()?.ifEmpty { "Class" } ?: "Class"

        safetyTimeoutRunnable = Runnable { stopCleanly() }
        mainHandler.postDelayed(safetyTimeoutRunnable!!, 14_000L)

        if (entryId.isEmpty() || CampusProximityManager.wasClassCheckedOutToday(this, entryId)) {
            stopCleanly()
            return START_NOT_STICKY
        }

        if (!CampusProximityManager.hasFineLocationPermission(this) ||
            !CampusProximityManager.hasBackgroundLocationPermission(this)
        ) {
            stopCleanly()
            return START_NOT_STICKY
        }

        val teacherId = CampusProximityManager.getSavedTeacherId(this)
        val deviceToken = CampusProximityManager.getExistingDeviceToken(this)
        val (lat, lng, radiusMeters) = CampusProximityManager.getSavedCheckoutGeofence(this)

        if (teacherId.isEmpty() || deviceToken.isEmpty() || (lat == 0.0 && lng == 0.0)) {
            stopCleanly()
            return START_NOT_STICKY
        }

        acquireFreshLocation { loc ->
            if (loc == null) {
                stopCleanly()
                return@acquireFreshLocation
            }
            if (isLocationMocked(loc)) {
                stopCleanly()
                return@acquireFreshLocation
            }
            val dist = CampusProximityManager.haversineMeters(loc.latitude, loc.longitude, lat, lng)
            val maxAcc = max(80.0f, radiusMeters * 1.5f)
            if (dist > radiusMeters || (loc.hasAccuracy() && loc.accuracy > maxAcc)) {
                stopCleanly()
                return@acquireFreshLocation
            }

            submitAutoCheckout(
                teacherId = teacherId,
                entryId = entryId,
                subject = subject,
                deviceToken = deviceToken,
                lat = loc.latitude,
                lng = loc.longitude,
                accuracyMeters = if (loc.hasAccuracy()) loc.accuracy.toDouble() else null,
            )
        }

        return START_NOT_STICKY
    }

    private fun startAsForeground() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                FG_CHANNEL_ID,
                "Campus Verification",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Verifies campus check-out when a scheduled class ends"
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }

        val notification = NotificationCompat.Builder(this, FG_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("ICDL Class Verification")
            .setContentText("Checking campus location for automatic shift check-out...")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                FG_NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
        } else {
            startForeground(FG_NOTIF_ID, notification)
        }
    }

    @SuppressLint("MissingPermission")
    private fun acquireFreshLocation(callback: (Location?) -> Unit) {
        if (CampusProximityManager.hasGoogleMobileServices(this)) {
            try {
                val cts = CancellationTokenSource()
                mainHandler.postDelayed({ cts.cancel() }, 7_500L)
                LocationServices.getFusedLocationProviderClient(this)
                    .getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, cts.token)
                    .addOnSuccessListener { loc ->
                        if (loc != null) {
                            callback(loc)
                        } else {
                            acquireViaLocationManager(callback)
                        }
                    }
                    .addOnFailureListener {
                        acquireViaLocationManager(callback)
                    }
                return
            } catch (_: Throwable) {
            }
        }
        acquireViaLocationManager(callback)
    }

    @SuppressLint("MissingPermission")
    private fun acquireViaLocationManager(callback: (Location?) -> Unit) {
        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null) {
            callback(null)
            return
        }

        var finished = false
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (finished) return
                finished = true
                try {
                    lm.removeUpdates(this)
                } catch (_: Throwable) {
                }
                callback(location)
            }

            @Deprecated("Deprecated in Java")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }

        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
            .filter { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) }

        if (providers.isEmpty()) {
            callback(latestRecentLocation(lm))
            return
        }

        for (provider in providers) {
            try {
                lm.requestLocationUpdates(provider, 500L, 0f, listener, Looper.getMainLooper())
            } catch (_: Throwable) {
            }
        }

        mainHandler.postDelayed({
            if (finished) return@postDelayed
            finished = true
            try {
                lm.removeUpdates(listener)
            } catch (_: Throwable) {
            }
            callback(latestRecentLocation(lm))
        }, 6_500L)
    }

    @SuppressLint("MissingPermission")
    private fun latestRecentLocation(lm: LocationManager): Location? {
        val cutoff = System.currentTimeMillis() - 90_000L
        var best: Location? = null
        for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)) {
            val loc = runCatching { lm.getLastKnownLocation(p) }.getOrNull() ?: continue
            if (loc.time >= cutoff && (best == null || loc.accuracy < best.accuracy)) {
                best = loc
            }
        }
        return best
    }

    @Suppress("DEPRECATION")
    private fun isLocationMocked(loc: Location): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            loc.isMock
        } else {
            loc.isFromMockProvider
        }
    }

    private fun submitAutoCheckout(
        teacherId: String,
        entryId: String,
        subject: String,
        deviceToken: String,
        lat: Double,
        lng: Double,
        accuracyMeters: Double?,
    ) {
        executor.execute {
            try {
                val payload = JSONObject().apply {
                    put("teacher_id", teacherId)
                    put("timetable_entry_id", entryId)
                    put("device_token", deviceToken)
                    put("lat", lat)
                    put("lng", lng)
                    if (accuracyMeters != null) put("accuracy_meters", accuracyMeters)
                    put("is_mocked", false)
                }

                val conn = (URL(AUTO_CHECKOUT_URL).openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 6_000
                    readTimeout = 6_000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                }

                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payload.toString())
                }

                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val body = stream?.let { BufferedReader(InputStreamReader(it)).readText() } ?: "{}"
                conn.disconnect()

                val resp = runCatching { JSONObject(body) }.getOrNull()
                if (code in 200..299 && resp?.optBoolean("success", false) == true) {
                    CampusProximityManager.markClassCheckedOutToday(this, teacherId, entryId, true)
                    CampusProximityManager.showNotification(
                        context = this,
                        id = 9500 + kotlin.math.abs(entryId.hashCode() % 4000),
                        title = "Auto Checked Out — $subject",
                        body = "Verified at campus after shift end and marked Present.",
                        channelId = "icdl_class_reminders",
                        channelName = "Class Check-In & Check-Out Reminders",
                    )
                }
            } catch (_: Throwable) {
            } finally {
                mainHandler.post { stopCleanly() }
            }
        }
    }

    private fun stopCleanly() {
        safetyTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        safetyTimeoutRunnable = null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {
        }
        stopSelf()
    }

    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }
}
