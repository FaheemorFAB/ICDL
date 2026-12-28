package org.icdl.portal.icdl_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Base64
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices
import org.json.JSONArray
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

object CampusProximityManager {
    private const val PREFS_NAME = "icdl_bg_proximity"
    private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"

    private const val KEY_ENABLED = "enabled"
    private const val KEY_TEACHER_ID = "teacher_id"
    private const val KEY_CAMPUS_NAME = "campus_name"
    private const val KEY_CAMPUS_LAT_BITS = "campus_lat_bits"
    private const val KEY_CAMPUS_LNG_BITS = "campus_lng_bits"
    private const val KEY_RADIUS_METERS = "radius_meters"
    private const val KEY_CHECKOUT_RADIUS_METERS = "checkout_radius_meters"
    private const val KEY_AUTO_CHECKOUT_DEVICE_TOKEN = "auto_checkout_device_token"
    private const val KEY_MARKED_DATE = "marked_date"
    private const val KEY_REMINDED_DATE = "reminded_date"

    private const val KEY_CLASS_ENABLED = "class_reminders_enabled"
    private const val KEY_CLASS_TEACHER_ID = "class_teacher_id"
    private const val KEY_CLASS_REMINDERS_JSON = "class_reminders_json"
    private const val KEY_ON_LEAVE_DATE = "on_leave_date"
    private const val KEY_CLASS_ALARM_CODES = "class_alarm_codes"
    private const val KEY_BG_SYNC_ENABLED = "bg_sync_enabled"
    private const val KEY_BG_USER_ID = "bg_user_id"
    private const val KEY_BG_ROLE = "bg_role"
    private const val KEY_BG_LAST_SYNC_MS = "bg_last_sync_ms"
    private const val KEY_SEEN_SERVER_EVENTS = "bg_seen_server_events"

    const val EXTRA_ENTRY_ID = "entry_id"
    const val EXTRA_SUBJECT = "subject"
    const val EXTRA_START_TIME = "start_time"
    const val EXTRA_END_TIME = "end_time"
    const val EXTRA_ROOM = "room"
    const val EXTRA_REMINDER_TYPE = "reminder_type"

    private const val GEOFENCE_REQUEST_ID = "icdl_campus_proximity"
    private const val GEOFENCE_INTENT_ACTION = "org.icdl.portal.icdl_mobile.ACTION_CAMPUS_PROXIMITY"
    private const val CLASS_REMINDER_ACTION = "org.icdl.portal.icdl_mobile.ACTION_CLASS_REMINDER"
    private const val MIN_RADIUS_METERS = 150f
    private const val LEAD_MINUTES = 15

    fun todayDateKey(): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

    fun hasNotificationPermission(context: Context): Boolean {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && manager != null) {
            if (!manager.areNotificationsEnabled()) {
                return false
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    fun openNotificationSettings(context: Context): Boolean {
        return try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    putExtra("app_package", context.packageName)
                    putExtra("app_uid", context.applicationInfo.uid)
                }
            } else {
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${context.packageName}"),
                )
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (_: Throwable) {
            try {
                context.startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:${context.packageName}"),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                true
            } catch (_: Throwable) {
                false
            }
        }
    }

    fun hasFineLocationPermission(context: Context): Boolean {
        return context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    fun hasBackgroundLocationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return context.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    fun canScheduleExactAlarms(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return true
        }
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false
        return alarmManager.canScheduleExactAlarms()
    }

    fun isHuaweiOrHonorDevice(): Boolean {
        val m = (Build.MANUFACTURER ?: "").lowercase(Locale.US)
        val b = (Build.BRAND ?: "").lowercase(Locale.US)
        return m.contains("huawei") || m.contains("honor") || b.contains("huawei") || b.contains("honor")
    }

    fun hasGoogleMobileServices(context: Context): Boolean {
        return try {
            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) ==
                ConnectionResult.SUCCESS
        } catch (_: Throwable) {
            false
        }
    }

    fun canDrawOverlays(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            Settings.canDrawOverlays(context)
        } catch (_: Throwable) {
            true
        }
    }

    fun requestOverlayPermission(context: Context): Boolean {
        if (canDrawOverlays(context)) return true
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            false
        } catch (_: Throwable) {
            false
        }
    }

    fun requestIgnoreBatteryOptimizations(context: Context): Boolean {
        if (isIgnoringBatteryOptimizations(context)) return true
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            val batteryIntent = Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(batteryIntent)
            false
        } catch (_: Throwable) {
            try {
                val settingsIntent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(settingsIntent)
                false
            } catch (_: Throwable) {
                false
            }
        }
    }

    fun isIgnoringBatteryOptimizations(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return true
        return pm.isIgnoringBatteryOptimizations(context.packageName)
    }

    fun openHuaweiBackgroundSettings(context: Context): Boolean {
        val candidates = listOf(
            Intent().apply {
                component = ComponentName(
                    "com.huawei.systemmanager",
                    "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                )
            },
            Intent().apply {
                component = ComponentName(
                    "com.huawei.systemmanager",
                    "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity",
                )
            },
            Intent().apply {
                component = ComponentName(
                    "com.huawei.systemmanager",
                    "com.huawei.systemmanager.optimize.process.ProtectActivity",
                )
            },
            Intent().apply {
                component = ComponentName(
                    "com.huawei.systemmanager",
                    "com.huawei.systemmanager.power.ui.HwPowerManagerActivity",
                )
            },
        )

        for (candidate in candidates) {
            try {
                candidate.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (context.packageManager.resolveActivity(candidate, PackageManager.MATCH_DEFAULT_ONLY) != null) {
                    context.startActivity(candidate)
                    return true
                }
            } catch (_: Throwable) {
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !isIgnoringBatteryOptimizations(context)) {
            try {
                val batteryIntent = Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${context.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(batteryIntent)
                return true
            } catch (_: Throwable) {
            }
        }

        return try {
            val appSettings = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(appSettings)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun scheduleReminderAlarm(
        context: Context,
        alarmManager: AlarmManager,
        triggerAtMillis: Long,
        pendingIntent: PendingIntent,
        isUserFacingAlarm: Boolean = true,
    ) {
        if (canScheduleExactAlarms(context)) {
            if (isUserFacingAlarm && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                try {
                    val launchIntent = Intent(context, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                    }
                    val showFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
                    val showIntent = PendingIntent.getActivity(context, 4199, launchIntent, showFlags)
                    alarmManager.setAlarmClock(
                        AlarmManager.AlarmClockInfo(triggerAtMillis, showIntent),
                        pendingIntent,
                    )
                    return
                } catch (_: SecurityException) {
                } catch (_: Throwable) {
                }
            }
            try {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent,
                )
                return
            } catch (_: SecurityException) {
            }
        }
        alarmManager.setAndAllowWhileIdle(
            AlarmManager.RTC_WAKEUP,
            triggerAtMillis,
            pendingIntent,
        )
    }

    fun scheduleTestClosedAppNotification(context: Context, delaySeconds: Int = 10): Boolean {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false
        val clampedSec = delaySeconds.coerceIn(3, 60)
        val triggerAtMillis = System.currentTimeMillis() + (clampedSec * 1000L)
        val intent = Intent(context, ClassReminderReceiver::class.java).apply {
            action = CLASS_REMINDER_ACTION
            putExtra(EXTRA_ENTRY_ID, "icdl_test_alarm")
            putExtra(EXTRA_SUBJECT, "ICDL Test")
            putExtra(EXTRA_START_TIME, "")
            putExtra(EXTRA_END_TIME, "")
            putExtra(EXTRA_ROOM, "Campus")
            putExtra(EXTRA_REMINDER_TYPE, "test")
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val pendingIntent = PendingIntent.getBroadcast(context, 299991, intent, pendingFlags)
        scheduleReminderAlarm(
            context = context,
            alarmManager = alarmManager,
            triggerAtMillis = triggerAtMillis,
            pendingIntent = pendingIntent,
            isUserFacingAlarm = true,
        )
        return true
    }

    fun configureAndSync(
        context: Context,
        enabled: Boolean,
        teacherId: String?,
        campusName: String?,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double,
        checkoutRadiusMeters: Double = 10.0,
        markedToday: Boolean,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val cleanTeacherId = teacherId?.trim() ?: ""
        val validCoords = (latitude != 0.0 || longitude != 0.0) &&
            latitude.isFinite() &&
            longitude.isFinite()

        if (!enabled || cleanTeacherId.isEmpty() || !validCoords) {
            prefs.edit().putBoolean(KEY_ENABLED, false).remove(KEY_TEACHER_ID).apply()
            clearGeofence(context)
            return
        }

        val strictCheckoutRadius = checkoutRadiusMeters.toFloat().coerceAtLeast(5f)
        prefs.edit()
            .putBoolean(KEY_ENABLED, false)
            .putString(KEY_TEACHER_ID, cleanTeacherId)
            .putString(KEY_CAMPUS_NAME, (campusName ?: "Campus").trim().ifEmpty { "Campus" })
            .putLong(KEY_CAMPUS_LAT_BITS, java.lang.Double.doubleToRawLongBits(latitude))
            .putLong(KEY_CAMPUS_LNG_BITS, java.lang.Double.doubleToRawLongBits(longitude))
            .putFloat(KEY_CHECKOUT_RADIUS_METERS, strictCheckoutRadius)
            .apply()

        // Continuous campus-entry proximity alerts disabled to eliminate battery drain.
        clearGeofence(context)
    }

    fun markTodayDone(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return
        prefs.edit().putString(KEY_MARKED_DATE, todayDateKey()).apply()
    }

    fun markRemindedToday(context: Context, teacherId: String?) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val today = todayDateKey()
        prefs.edit().putString(KEY_REMINDED_DATE, today).apply()

        val cleanId = teacherId?.trim() ?: prefs.getString(KEY_TEACHER_ID, "") ?: ""
        if (cleanId.isNotEmpty()) {
            val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            flutterPrefs.edit().putBoolean("flutter.icdl_prox_reminded_${cleanId}_$today", true).apply()
        }
    }

    fun wasRemindedToday(context: Context, teacherId: String?): Boolean {
        val today = todayDateKey()
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getString(KEY_REMINDED_DATE, null) == today) {
            return true
        }
        val cleanId = teacherId?.trim() ?: prefs.getString(KEY_TEACHER_ID, "") ?: ""
        if (cleanId.isNotEmpty()) {
            val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            if (flutterPrefs.getBoolean("flutter.icdl_prox_reminded_${cleanId}_$today", false)) {
                return true
            }
        }
        return false
    }

    fun registerSavedGeofence(context: Context) {
        clearGeofence(context)
    }

    fun getOrCreateDeviceTokenHash(context: Context, teacherId: String? = null): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        var token = prefs.getString(KEY_AUTO_CHECKOUT_DEVICE_TOKEN, null)?.trim() ?: ""
        if (token.isEmpty()) {
            val bytes = ByteArray(32)
            SecureRandom().nextBytes(bytes)
            token = Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
            val ed = prefs.edit().putString(KEY_AUTO_CHECKOUT_DEVICE_TOKEN, token)
            if (!teacherId.isNullOrBlank()) {
                ed.putString(KEY_TEACHER_ID, teacherId.trim())
            }
            ed.apply()
        }
        val digest = MessageDigest.getInstance("SHA-256").digest(token.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    fun getExistingDeviceToken(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString(KEY_AUTO_CHECKOUT_DEVICE_TOKEN, null)?.trim() ?: ""
    }

    fun getSavedTeacherId(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return (prefs.getString(KEY_TEACHER_ID, null) ?: prefs.getString(KEY_CLASS_TEACHER_ID, null))?.trim() ?: ""
    }

    fun getSavedCheckoutGeofence(context: Context): Triple<Double, Double, Float> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val lat = java.lang.Double.longBitsToDouble(prefs.getLong(KEY_CAMPUS_LAT_BITS, 0L))
        val lng = java.lang.Double.longBitsToDouble(prefs.getLong(KEY_CAMPUS_LNG_BITS, 0L))
        val radius = prefs.getFloat(KEY_CHECKOUT_RADIUS_METERS, 10f).coerceAtLeast(5f)
        return Triple(lat, lng, radius)
    }

    fun startPostEndAutoCheckoutProbe(
        context: Context,
        entryId: String,
        subject: String,
        endTime: String,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_CLASS_ENABLED, false)) return
        if (prefs.getString(KEY_ON_LEAVE_DATE, null) == todayDateKey()) return
        if (!wasClassCheckedInToday(context, entryId) || wasClassCheckedOutToday(context, entryId)) return
        if (!hasFineLocationPermission(context) || !hasBackgroundLocationPermission(context)) return
        if (getExistingDeviceToken(context).isEmpty()) return

        val svcIntent = Intent(context, ClassAutoCheckoutService::class.java).apply {
            putExtra(EXTRA_ENTRY_ID, entryId)
            putExtra(EXTRA_SUBJECT, subject)
            putExtra(EXTRA_END_TIME, endTime)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(svcIntent)
            } else {
                context.startService(svcIntent)
            }
        } catch (_: Throwable) {
        }
    }

    fun haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val r = 6371000.0
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val a = sin(dLat / 2).pow(2) +
            cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) * sin(dLon / 2).pow(2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    fun checkPassiveCampusProximityOnce(context: Context) {
        clearGeofence(context)
    }

    @SuppressLint("MissingPermission")
    private fun registerLocationManagerFallback(
        context: Context,
        lat: Double,
        lng: Double,
        radius: Float,
        pendingIntent: PendingIntent,
    ) {
        try {
            if (!hasFineLocationPermission(context) || !hasBackgroundLocationPermission(context)) {
                return
            }
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
            lm.removeProximityAlert(pendingIntent)
            lm.addProximityAlert(lat, lng, radius, -1L, pendingIntent)
        } catch (_: Throwable) {
        }
    }

    fun clearGeofence(context: Context) {
        try {
            val client = LocationServices.getGeofencingClient(context)
            client.removeGeofences(geofencePendingIntent(context))
            client.removeGeofences(listOf(GEOFENCE_REQUEST_ID))
        } catch (_: Throwable) {
        }
        try {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            lm?.removeProximityAlert(geofencePendingIntent(context))
        } catch (_: Throwable) {
        }
    }

    fun handleCampusEntry(context: Context) {
        clearGeofence(context)
    }

    private fun geofencePendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, ProximityGeofenceReceiver::class.java).apply {
            action = GEOFENCE_INTENT_ACTION
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getBroadcast(context, 4101, intent, flags)
    }

    fun showNotification(
        context: Context,
        id: Int,
        title: String,
        body: String,
        channelId: String,
        channelName: String,
    ): Boolean {
        if (!hasNotificationPermission(context)) return false

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                channelName,
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Shift check-in reminders and real-time attendance alerts"
                enableLights(true)
                enableVibration(true)
                setShowBadge(true)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(context, id, launchIntent, pendingFlags)

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channelId)
        } else {
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }

        val notification = builder
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(0xFF047857.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wl = try {
            pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "icdl:alertWakeLock")
        } catch (_: Throwable) {
            null
        }
        try {
            wl?.acquire(3_000L)
            manager.notify(id, notification)
        } finally {
            try {
                if (wl?.isHeld == true) wl.release()
            } catch (_: Throwable) {
            }
        }
        return true
    }

    fun hasSavedClassReminders(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(KEY_CLASS_ENABLED, false)
        val raw = prefs.getString(KEY_CLASS_REMINDERS_JSON, null)
        return enabled && !raw.isNullOrBlank()
    }

    fun isBackgroundSyncEnabled(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getBoolean(KEY_BG_SYNC_ENABLED, false) || hasSavedClassReminders(context)
    }

    fun configureBackgroundSyncMonitor(
        context: Context,
        enabled: Boolean,
        userId: String?,
        role: String?,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val cleanId = userId?.trim() ?: ""
        val cleanRole = role?.trim()?.lowercase(Locale.US) ?: ""
        if (!enabled || cleanId.isEmpty() || cleanRole.isEmpty()) {
            prefs.edit()
                .putBoolean(KEY_BG_SYNC_ENABLED, false)
                .remove(KEY_BG_USER_ID)
                .remove(KEY_BG_ROLE)
                .remove(KEY_BG_LAST_SYNC_MS)
                .remove(KEY_SEEN_SERVER_EVENTS)
                .apply()
            if (!hasSavedClassReminders(context)) {
                ClassAlertKeepAliveService.stop(context)
            }
            return
        }
        val prevId = prefs.getString(KEY_BG_USER_ID, null)?.trim() ?: ""
        val editor = prefs.edit()
            .putBoolean(KEY_BG_SYNC_ENABLED, true)
            .putString(KEY_BG_USER_ID, cleanId)
            .putString(KEY_BG_ROLE, cleanRole)
        if (prevId != cleanId || prefs.getLong(KEY_BG_LAST_SYNC_MS, 0L) <= 0L) {
            editor.putLong(KEY_BG_LAST_SYNC_MS, System.currentTimeMillis() - 60_000L)
        }
        editor.apply()
        ClassAlertKeepAliveService.start(context)
    }

    fun getBackgroundSyncCredentials(context: Context): Triple<String, String, Long>? {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!isBackgroundSyncEnabled(context)) return null
        val userId = (prefs.getString(KEY_BG_USER_ID, null)
            ?: prefs.getString(KEY_CLASS_TEACHER_ID, null)
            ?: prefs.getString(KEY_TEACHER_ID, null))?.trim() ?: ""
        val token = getExistingDeviceToken(context)
        if (userId.isEmpty() || token.isEmpty()) return null
        val lastMs = prefs.getLong(KEY_BG_LAST_SYNC_MS, System.currentTimeMillis() - 120_000L)
        return Triple(userId, token, lastMs)
    }

    private fun parseWeekdaysKotlin(raw: String): List<Int> {
        val lower = raw.trim().lowercase(Locale.US)
        if (lower.isEmpty()) return emptyList()
        if (lower.contains("daily") || lower.contains("every day") || lower == "all") {
            return listOf(1, 2, 3, 4, 5, 6, 7)
        }
        val map = mapOf(
            "mon" to 1, "monday" to 1,
            "tue" to 2, "tues" to 2, "tuesday" to 2,
            "wed" to 3, "wednesday" to 3,
            "thu" to 4, "thur" to 4, "thurs" to 4, "thursday" to 4,
            "fri" to 5, "friday" to 5,
            "sat" to 6, "saturday" to 6,
            "sun" to 7, "sunday" to 7,
        )
        val rangeParts = lower.split(Regex("\\s*(?:[-–—]+|\\bto\\b)\\s*"))
        if (rangeParts.size == 2) {
            val s = map[rangeParts[0].trim()]
            val e = map[rangeParts[1].trim()]
            if (s != null && e != null) {
                val out = mutableListOf<Int>()
                var d: Int = s
                for (i in 0..6) {
                    out.add(d)
                    if (d == e) break
                    d = (d % 7) + 1
                }
                return out
            }
        }
        val found = linkedSetOf<Int>()
        for (word in lower.split(Regex("[^a-z]+"))) {
            if (word.isEmpty()) continue
            val wd = map[word]
            if (wd != null) found.add(wd)
        }
        return found.sorted()
    }

    private fun parseTimeOfDayKotlin(raw: String): Pair<Int, Int>? {
        val clean = raw.trim().uppercase(Locale.US)
        val match = Regex("^(\\d{1,2})[:.](\\d{2})(?:\\s*(AM|PM))?$").find(clean) ?: return null
        var hour = match.groupValues[1].toIntOrNull() ?: return null
        val minute = match.groupValues[2].toIntOrNull() ?: return null
        val period = match.groupValues[3]
        if (minute !in 0..59 || hour < 0) return null
        if (period.isNotEmpty()) {
            if (hour !in 1..12) return null
            if (period == "PM" && hour != 12) hour += 12
            else if (period == "AM" && hour == 12) hour = 0
        } else if (hour > 23) {
            return null
        }
        return Pair(hour, minute)
    }

    fun applyServerSyncPayload(context: Context, responseBody: String) {
        val json = try {
            org.json.JSONObject(responseBody)
        } catch (_: Throwable) {
            return
        }
        if (!json.optBoolean("success", false)) return

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val serverMs = json.optLong("server_ms", System.currentTimeMillis())
        val role = json.optString("role", "").trim().lowercase(Locale.US)
        val userId = (prefs.getString(KEY_BG_USER_ID, null)
            ?: prefs.getString(KEY_CLASS_TEACHER_ID, null))?.trim() ?: ""

        // 1. Fire heads-up notifications for any server-committed events since last sync
        val seenSet = (prefs.getStringSet(KEY_SEEN_SERVER_EVENTS, emptySet()) ?: emptySet()).toMutableSet()
        val eventsArr = json.optJSONArray("events")
        if (eventsArr != null) {
            for (i in 0 until eventsArr.length()) {
                val ev = eventsArr.optJSONObject(i) ?: continue
                val evKey = ev.optString("event_key", "").trim()
                val title = ev.optString("title", "").trim()
                val body = ev.optString("body", "").trim()
                val channel = ev.optString("channel", "icdl_class_assignments").trim().ifEmpty { "icdl_class_assignments" }
                if (evKey.isEmpty() || title.isEmpty() || seenSet.contains(evKey)) continue
                seenSet.add(evKey)
                val channelName = when (channel) {
                    "icdl_admin_attendance" -> "Faculty Attendance Alerts"
                    "icdl_class_reminders" -> "Shift Check-In Reminders"
                    else -> "Shift & Leave Updates"
                }
                showNotification(
                    context = context,
                    id = 15000 + abs(evKey.hashCode() % 15000),
                    title = title,
                    body = body,
                    channelId = channel,
                    channelName = channelName,
                )
            }
        }
        val trimmedSeen = if (seenSet.size > 150) seenSet.toList().takeLast(100).toSet() else seenSet
        prefs.edit()
            .putLong(KEY_BG_LAST_SYNC_MS, serverMs)
            .putStringSet(KEY_SEEN_SERVER_EVENTS, trimmedSeen)
            .apply()

        // 2. If Teacher or Manager timetable/leave/check-state changed on server, update offline schedule & re-arm alarms
        if ((role == "teacher" || role == "manager") && userId.isNotEmpty()) {
            val onLeave = json.optBoolean("on_leave_today", false)
            val ttArr = json.optJSONArray("timetable")
            if (ttArr != null) {
                val normalized = JSONArray()
                for (i in 0 until ttArr.length()) {
                    val slot = ttArr.optJSONObject(i) ?: continue
                    val id = slot.optString("id", "").trim()
                    val subject = slot.optString("subject", "Class").trim()
                    val startTime = slot.optString("startTime", "").trim()
                    val endTime = slot.optString("endTime", "").trim()
                    val room = slot.optString("room", "Campus").trim()
                    val dayOfWeek = slot.optString("dayOfWeek", "").trim()
                    val weekdays = parseWeekdaysKotlin(dayOfWeek)
                    val startHm = parseTimeOfDayKotlin(startTime) ?: continue
                    val endHm = parseTimeOfDayKotlin(endTime)
                    if (id.isEmpty() || weekdays.isEmpty()) continue

                    val obj = org.json.JSONObject().apply {
                        put("id", id)
                        put("subject", subject)
                        put("startTime", startTime)
                        put("endTime", endTime)
                        put("room", room)
                        put("weekdays", JSONArray(weekdays))
                        put("hour", startHm.first)
                        put("minute", startHm.second)
                        if (endHm != null) {
                            put("endHour", endHm.first)
                            put("endMinute", endHm.second)
                        }
                        put("checkedIn", slot.optBoolean("checkedIn", false))
                        put("checkedOut", slot.optBoolean("checkedOut", false))
                        put("onLeave", slot.optBoolean("onLeave", false))
                    }
                    normalized.put(obj)
                }
                val nextJson = normalized.toString()
                val prevJson = prefs.getString(KEY_CLASS_REMINDERS_JSON, null)
                val today = todayDateKey()
                val prevLeave = prefs.getString(KEY_ON_LEAVE_DATE, null) == today
                var leaveChanged = false
                for (i in 0 until normalized.length()) {
                    val item = normalized.optJSONObject(i) ?: continue
                    val eid = item.optString("id", "").trim()
                    if (eid.isNotEmpty() && item.optBoolean("onLeave", false) != wasClassOnLeaveToday(context, eid)) {
                        leaveChanged = true
                        break
                    }
                }
                if (nextJson != prevJson || onLeave != prevLeave || leaveChanged) {
                    scheduleClassReminders(
                        context = context,
                        enabled = normalized.length() > 0,
                        teacherId = userId,
                        onLeaveToday = onLeave,
                        entriesJson = nextJson,
                        startKeepAlive = false,
                    )
                }
            }
            evaluateSavedClassRemindersNow(context)
        }
    }

    fun evaluateSavedClassRemindersNow(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_CLASS_ENABLED, false)) return
        val teacherId = prefs.getString(KEY_CLASS_TEACHER_ID, null)?.trim() ?: ""
        if (teacherId.isEmpty()) return
        if (prefs.getString(KEY_ON_LEAVE_DATE, null) == todayDateKey()) return

        val rawJson = prefs.getString(KEY_CLASS_REMINDERS_JSON, null) ?: return
        val arr = try {
            JSONArray(rawJson)
        } catch (_: Throwable) {
            return
        }
        val nowMillis = System.currentTimeMillis()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val entryId = obj.optString("id", "").trim()
            val subject = obj.optString("subject", "Class").trim().ifEmpty { "Class" }
            val startTime = obj.optString("startTime", "").trim()
            val endTime = obj.optString("endTime", "").trim()
            val room = obj.optString("room", "Campus").trim().ifEmpty { "Campus" }
            val hour = obj.optInt("hour", -1)
            val minute = obj.optInt("minute", -1)
            val weekdaysArr = obj.optJSONArray("weekdays") ?: continue
            if (entryId.isEmpty() || hour !in 0..23 || minute !in 0..59) continue

            val weekdays = mutableListOf<Int>()
            for (j in 0 until weekdaysArr.length()) {
                val wd = weekdaysArr.optInt(j, -1)
                if (wd in 1..7) weekdays.add(wd)
            }
            if (weekdays.isEmpty()) continue

            // Pre-shift (-15m..start) Check-In alert (Check-in only mode: no Check-Out reminders)
            if (isCurrentlyInsideWindow(weekdays, hour, minute, earlyMinutes = LEAD_MINUTES, lateMinutes = 1, nowMillis = nowMillis) &&
                !wasClassOnLeaveToday(context, entryId) &&
                !wasClassCheckedInToday(context, entryId) &&
                !wasClassCheckedOutToday(context, entryId) &&
                !wasClassRemindedToday(context, teacherId, entryId, "checkin")
            ) {
                handleScheduledClassReminder(
                    context = context,
                    entryId = entryId,
                    subject = subject,
                    startTime = startTime,
                    endTime = endTime,
                    room = room,
                    reminderType = "checkin",
                )
            }
        }
    }

    // -------------------------------------------------------------------------
    // SCHEDULED WEEKLY CLASS REMINDERS (ALARM MANAGER)
    // -------------------------------------------------------------------------

    fun scheduleClassReminders(
        context: Context,
        enabled: Boolean,
        teacherId: String?,
        onLeaveToday: Boolean,
        entriesJson: String?,
        startKeepAlive: Boolean = true,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val cleanTeacherId = teacherId?.trim() ?: ""
        clearClassReminderAlarms(context)

        if (!enabled || cleanTeacherId.isEmpty() || entriesJson.isNullOrBlank()) {
            prefs.edit()
                .putBoolean(KEY_CLASS_ENABLED, false)
                .remove(KEY_CLASS_TEACHER_ID)
                .remove(KEY_CLASS_REMINDERS_JSON)
                .apply()
            if (!prefs.getBoolean(KEY_BG_SYNC_ENABLED, false)) {
                ClassAlertKeepAliveService.stop(context)
            }
            return
        }

        val today = todayDateKey()
        val editor = prefs.edit()
            .putBoolean(KEY_CLASS_ENABLED, true)
            .putString(KEY_CLASS_TEACHER_ID, cleanTeacherId)
            .putString(KEY_CLASS_REMINDERS_JSON, entriesJson)

        if (onLeaveToday) {
            editor.putString(KEY_ON_LEAVE_DATE, today)
        } else if (prefs.getString(KEY_ON_LEAVE_DATE, null) == today) {
            editor.remove(KEY_ON_LEAVE_DATE)
        }
        editor.apply()

        try {
            val arr = JSONArray(entriesJson)
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val eid = obj.optString("id", "").trim()
                if (eid.isEmpty()) continue
                if (obj.has("checkedIn")) {
                    markClassCheckedInToday(context, cleanTeacherId, eid, obj.optBoolean("checkedIn", false))
                }
                if (obj.has("checkedOut")) {
                    markClassCheckedOutToday(context, cleanTeacherId, eid, obj.optBoolean("checkedOut", false))
                }
                if (obj.has("onLeave")) {
                    markClassOnLeaveToday(context, eid, obj.optBoolean("onLeave", false))
                }
            }
        } catch (_: Throwable) {
        }

        rescheduleSavedClassReminders(context)
        if (startKeepAlive) {
            ClassAlertKeepAliveService.start(context)
        }
    }

    fun markClassRemindedToday(
        context: Context,
        teacherId: String?,
        entryId: String,
        reminderType: String = "checkin",
    ) {
        val today = todayDateKey()
        val cleanEntry = entryId.trim()
        val cleanType = when (reminderType) {
            "checkout" -> "checkout"
            "checkout_open" -> "checkout_open"
            else -> "checkin"
        }
        if (cleanEntry.isEmpty()) return

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val key = when (cleanType) {
            "checkout" -> "class_rem_out_$cleanEntry"
            "checkout_open" -> "class_rem_out_open_$cleanEntry"
            else -> "class_rem_$cleanEntry"
        }
        prefs.edit().putString(key, today).apply()

        val cleanTeacher = teacherId?.trim() ?: prefs.getString(KEY_CLASS_TEACHER_ID, "") ?: ""
        if (cleanTeacher.isNotEmpty()) {
            val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            val fKey = when (cleanType) {
                "checkout" -> "flutter.icdl_cls_out_rem_${cleanTeacher}_${cleanEntry}_$today"
                "checkout_open" -> "flutter.icdl_cls_out_open_rem_${cleanTeacher}_${cleanEntry}_$today"
                else -> "flutter.icdl_cls_rem_${cleanTeacher}_${cleanEntry}_$today"
            }
            flutterPrefs.edit().putBoolean(fKey, true).apply()
        }
    }

    fun wasClassRemindedToday(
        context: Context,
        teacherId: String?,
        entryId: String,
        reminderType: String = "checkin",
    ): Boolean {
        val today = todayDateKey()
        val cleanEntry = entryId.trim()
        val cleanType = when (reminderType) {
            "checkout" -> "checkout"
            "checkout_open" -> "checkout_open"
            else -> "checkin"
        }
        if (cleanEntry.isEmpty()) return false

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val key = when (cleanType) {
            "checkout" -> "class_rem_out_$cleanEntry"
            "checkout_open" -> "class_rem_out_open_$cleanEntry"
            else -> "class_rem_$cleanEntry"
        }
        if (prefs.getString(key, null) == today) {
            return true
        }
        val cleanTeacher = teacherId?.trim() ?: prefs.getString(KEY_CLASS_TEACHER_ID, "") ?: ""
        if (cleanTeacher.isNotEmpty()) {
            val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            val fKey = when (cleanType) {
                "checkout" -> "flutter.icdl_cls_out_rem_${cleanTeacher}_${cleanEntry}_$today"
                "checkout_open" -> "flutter.icdl_cls_out_open_rem_${cleanTeacher}_${cleanEntry}_$today"
                else -> "flutter.icdl_cls_rem_${cleanTeacher}_${cleanEntry}_$today"
            }
            if (flutterPrefs.getBoolean(fKey, false)) {
                return true
            }
        }
        return false
    }

    fun markClassOnLeaveToday(context: Context, entryId: String, value: Boolean = true) {
        val today = todayDateKey()
        val cleanEntry = entryId.trim()
        if (cleanEntry.isEmpty()) return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (value) {
            prefs.edit().putString("class_on_leave_$cleanEntry", today).apply()
        } else if (prefs.getString("class_on_leave_$cleanEntry", null) == today) {
            prefs.edit().remove("class_on_leave_$cleanEntry").apply()
        }
    }

    fun wasClassOnLeaveToday(context: Context, entryId: String): Boolean {
        val today = todayDateKey()
        val cleanEntry = entryId.trim()
        if (cleanEntry.isEmpty()) return false
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString("class_on_leave_$cleanEntry", null) == today
    }

    fun markClassCheckedInToday(context: Context, teacherId: String?, entryId: String, value: Boolean = true) {
        val today = todayDateKey()
        val cleanEntry = entryId.trim()
        if (cleanEntry.isEmpty()) return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (value) {
            prefs.edit().putString("class_checked_in_$cleanEntry", today).apply()
        } else if (prefs.getString("class_checked_in_$cleanEntry", null) == today) {
            prefs.edit().remove("class_checked_in_$cleanEntry").apply()
        }
    }

    fun markClassCheckedOutToday(context: Context, teacherId: String?, entryId: String, value: Boolean = true) {
        val today = todayDateKey()
        val cleanEntry = entryId.trim()
        if (cleanEntry.isEmpty()) return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (value) {
            prefs.edit().putString("class_checked_out_$cleanEntry", today).apply()
        } else if (prefs.getString("class_checked_out_$cleanEntry", null) == today) {
            prefs.edit().remove("class_checked_out_$cleanEntry").apply()
        }
    }

    fun wasClassCheckedInToday(context: Context, entryId: String): Boolean {
        val cleanEntry = entryId.trim()
        if (cleanEntry.isEmpty()) return false
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString("class_checked_in_$cleanEntry", null) == todayDateKey()
    }

    fun wasClassCheckedOutToday(context: Context, entryId: String): Boolean {
        val cleanEntry = entryId.trim()
        if (cleanEntry.isEmpty()) return false
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString("class_checked_out_$cleanEntry", null) == todayDateKey()
    }

    fun clearClassReminderAlarms(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val savedCodes = prefs.getStringSet(KEY_CLASS_ALARM_CODES, emptySet()) ?: emptySet()
        for (codeStr in savedCodes) {
            val code = codeStr.toIntOrNull() ?: continue
            val intent = Intent(context, ClassReminderReceiver::class.java).apply {
                action = CLASS_REMINDER_ACTION
            }
            val flags = PendingIntent.FLAG_NO_CREATE or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            val existing = PendingIntent.getBroadcast(context, code, intent, flags)
            if (existing != null) {
                alarmManager.cancel(existing)
                existing.cancel()
            }
        }
        prefs.edit().remove(KEY_CLASS_ALARM_CODES).apply()
    }

    fun rescheduleSavedClassReminders(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_CLASS_ENABLED, false)) return

        val rawJson = prefs.getString(KEY_CLASS_REMINDERS_JSON, null) ?: return
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return

        val arr = try {
            JSONArray(rawJson)
        } catch (_: Throwable) {
            return
        }

        val teacherId = prefs.getString(KEY_CLASS_TEACHER_ID, null)?.trim() ?: ""
        val nowMillis = System.currentTimeMillis()
        val activeCodes = mutableSetOf<String>()
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0

        fun scheduleSingleAlarm(
            requestCode: Int,
            triggerAtMillis: Long,
            entryId: String,
            subject: String,
            startTime: String,
            endTime: String,
            room: String,
            reminderType: String,
        ) {
            activeCodes.add(requestCode.toString())
            val intent = Intent(context, ClassReminderReceiver::class.java).apply {
                action = CLASS_REMINDER_ACTION
                putExtra(EXTRA_ENTRY_ID, entryId)
                putExtra(EXTRA_SUBJECT, subject)
                putExtra(EXTRA_START_TIME, startTime)
                putExtra(EXTRA_END_TIME, endTime)
                putExtra(EXTRA_ROOM, room)
                putExtra(EXTRA_REMINDER_TYPE, reminderType)
            }
            val pendingIntent = PendingIntent.getBroadcast(context, requestCode, intent, pendingFlags)
            scheduleReminderAlarm(
                context = context,
                alarmManager = alarmManager,
                triggerAtMillis = triggerAtMillis,
                pendingIntent = pendingIntent,
                isUserFacingAlarm = reminderType != "auto_checkout_probe",
            )
        }

        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val entryId = obj.optString("id", "").trim()
            val subject = obj.optString("subject", "Class").trim().ifEmpty { "Class" }
            val startTime = obj.optString("startTime", "").trim()
            val endTime = obj.optString("endTime", "").trim()
            val room = obj.optString("room", "Campus").trim().ifEmpty { "Campus" }
            val hour = obj.optInt("hour", -1)
            val minute = obj.optInt("minute", -1)
            val weekdaysArr = obj.optJSONArray("weekdays") ?: continue

            if (entryId.isEmpty() || hour !in 0..23 || minute !in 0..59) continue
            val weekdays = mutableListOf<Int>()
            for (j in 0 until weekdaysArr.length()) {
                val wd = weekdaysArr.optInt(j, -1)
                if (wd in 1..7) weekdays.add(wd)
            }
            if (weekdays.isEmpty()) continue

            val slotHash = (entryId.hashCode() and 0x7fffffff) % 35000

            // 1. Pre-class (-15m) Check-In alarm + in-window immediate trigger on late login/sync
            val nextCheckInTrigger = computeNextClassTriggerMillis(
                weekdays = weekdays,
                hour = hour,
                minute = minute,
                leadMinutes = LEAD_MINUTES,
                nowMillis = nowMillis,
            )
            if (nextCheckInTrigger != null) {
                scheduleSingleAlarm(
                    requestCode = 5000 + slotHash,
                    triggerAtMillis = nextCheckInTrigger,
                    entryId = entryId,
                    subject = subject,
                    startTime = startTime,
                    endTime = endTime,
                    room = room,
                    reminderType = "checkin",
                )
            }
            if (isCurrentlyInsideWindow(weekdays, hour, minute, earlyMinutes = LEAD_MINUTES, lateMinutes = 0, nowMillis = nowMillis) &&
                !wasClassCheckedInToday(context, entryId) &&
                !wasClassCheckedOutToday(context, entryId) &&
                !wasClassRemindedToday(context, teacherId, entryId, "checkin")
            ) {
                scheduleSingleAlarm(
                    requestCode = 125000 + slotHash,
                    triggerAtMillis = nowMillis + 3000L,
                    entryId = entryId,
                    subject = subject,
                    startTime = startTime,
                    endTime = endTime,
                    room = room,
                    reminderType = "checkin",
                )
            }

            // Check-In-Only mode: pre-shift -15m check-in alarms only (no check-out alarms/probes)
        }

        prefs.edit().putStringSet(KEY_CLASS_ALARM_CODES, activeCodes).apply()
    }

    private fun isCurrentlyInsideWindow(
        weekdays: List<Int>,
        hour: Int,
        minute: Int,
        earlyMinutes: Int,
        lateMinutes: Int,
        nowMillis: Long,
    ): Boolean {
        val classCal = Calendar.getInstance().apply {
            timeInMillis = nowMillis
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, minute)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val calDay = classCal.get(Calendar.DAY_OF_WEEK)
        val isoWeekday = if (calDay == Calendar.SUNDAY) 7 else calDay - 1
        if (!weekdays.contains(isoWeekday)) return false

        val startMs = classCal.timeInMillis - earlyMinutes * 60_000L
        val endMs = classCal.timeInMillis + lateMinutes * 60_000L
        return nowMillis in startMs until endMs
    }

    private fun computeNextClassTriggerMillis(
        weekdays: List<Int>,
        hour: Int,
        minute: Int,
        leadMinutes: Int,
        nowMillis: Long,
    ): Long? {
        for (offset in 0..7) {
            val classCal = Calendar.getInstance().apply {
                timeInMillis = nowMillis
                add(Calendar.DAY_OF_YEAR, offset)
                set(Calendar.HOUR_OF_DAY, hour)
                set(Calendar.MINUTE, minute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val calDay = classCal.get(Calendar.DAY_OF_WEEK)
            val isoWeekday = if (calDay == Calendar.SUNDAY) 7 else calDay - 1
            if (!weekdays.contains(isoWeekday)) continue

            val triggerCal = (classCal.clone() as Calendar).apply {
                add(Calendar.MINUTE, -leadMinutes)
            }
            if (triggerCal.timeInMillis > nowMillis + 5000L) {
                return triggerCal.timeInMillis
            }
        }
        return null
    }

    fun handleScheduledClassReminder(
        context: Context,
        entryId: String,
        subject: String,
        startTime: String,
        endTime: String,
        room: String,
        reminderType: String = "checkin",
    ) {
        if (reminderType == "test") {
            showNotification(
                context = context,
                id = 29991,
                title = "ICDL Closed-App Alert Verified",
                body = "Shift reminders work reliably even when ICDL is closed.",
                channelId = "icdl_class_reminders",
                channelName = "Shift Check-In Reminders",
            )
            return
        }

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_CLASS_ENABLED, false)) return

        val teacherId = prefs.getString(KEY_CLASS_TEACHER_ID, null)?.trim() ?: ""
        if (teacherId.isEmpty()) return

        val today = todayDateKey()
        if (prefs.getString(KEY_ON_LEAVE_DATE, null) == today) return

        val cleanType = when (reminderType) {
            "checkout" -> "checkout"
            "checkout_open" -> "checkout_open"
            else -> "checkin"
        }
        if (cleanType == "checkin") {
            if (wasClassOnLeaveToday(context, entryId) || wasClassCheckedInToday(context, entryId) || wasClassCheckedOutToday(context, entryId)) return
            if (wasClassRemindedToday(context, teacherId, entryId, "checkin")) return
            markClassRemindedToday(context, teacherId, entryId, "checkin")

            val timeSlot = if (endTime.isNotEmpty()) "$startTime - $endTime" else startTime
            val body = if (timeSlot.isNotEmpty()) {
                "$timeSlot · $room · Open the app to Check In at campus."
            } else {
                "$room · Open the app to Check In at campus."
            }
            showNotification(
                context = context,
                id = 3000 + abs(entryId.hashCode() % 5000),
                title = "Class Starting in 15m — $subject",
                body = body,
                channelId = "icdl_class_reminders",
                channelName = "Class Check-In & Check-Out Reminders",
            )
            return
        }

        // Check-Out notifications: never allow local prefs to silently block Check-Out if check-in happened on another device
        if (wasClassCheckedOutToday(context, entryId)) return
        if (wasClassRemindedToday(context, teacherId, entryId, cleanType)) return
        markClassRemindedToday(context, teacherId, entryId, cleanType)

        val checkedInLocally = wasClassCheckedInToday(context, entryId)
        val endLabel = if (endTime.isNotEmpty()) "Ends $endTime" else "Class ending"
        if (cleanType == "checkout_open") {
            showNotification(
                context = context,
                id = 6000 + abs(entryId.hashCode() % 3000),
                title = "Check-Out Open — $subject",
                body = if (checkedInLocally) {
                    "Check-Out window open ($endLabel) · $room · Tap Check Out on campus."
                } else {
                    "Check-Out window open ($endLabel) · $room · Open the app to Check Out if checked in."
                },
                channelId = "icdl_class_reminders",
                channelName = "Class Check-In & Check-Out Reminders",
            )
            return
        }

        showNotification(
            context = context,
            id = 9000 + abs(entryId.hashCode() % 5000),
            title = "Class Ending · Check Out — $subject",
            body = if (checkedInLocally) {
                "$endLabel · $room · Tap Check Out on campus to mark Present."
            } else {
                "$endLabel · $room · Open the app to Check Out if checked in."
            },
            channelId = "icdl_class_reminders",
            channelName = "Class Check-In & Check-Out Reminders",
        )
    }
}
