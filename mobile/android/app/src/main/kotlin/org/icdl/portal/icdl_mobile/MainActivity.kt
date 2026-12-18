package org.icdl.portal.icdl_mobile

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "org.icdl.portal/notifications"
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1042
        private const val BG_LOCATION_PERMISSION_REQUEST_CODE = 1043
        private const val PREFS_PERM = "icdl_perm_prefs"
        private const val KEY_ASKED_NOTIFICATIONS = "asked_post_notifications"
    }

    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var pendingOpenSettingsOnDeny: Boolean = false
    private var pendingBgLocationPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> {
                        result.success(CampusProximityManager.hasNotificationPermission(this))
                    }
                    "requestPermission" -> {
                        val openSettingsIfDenied = call.argument<Boolean>("openSettingsIfDenied") ?: false
                        if (CampusProximityManager.hasNotificationPermission(this)) {
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val prefs = getSharedPreferences(PREFS_PERM, MODE_PRIVATE)
                            val askedBefore = prefs.getBoolean(KEY_ASKED_NOTIFICATIONS, false)
                            val showRationale = shouldShowRequestPermissionRationale(
                                Manifest.permission.POST_NOTIFICATIONS
                            )
                            if (openSettingsIfDenied && askedBefore && !showRationale) {
                                CampusProximityManager.openNotificationSettings(this)
                                result.success(false)
                            } else {
                                pendingNotificationPermissionResult?.success(false)
                                pendingNotificationPermissionResult = result
                                pendingOpenSettingsOnDeny = openSettingsIfDenied
                                prefs.edit().putBoolean(KEY_ASKED_NOTIFICATIONS, true).apply()
                                requestPermissions(
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    NOTIFICATION_PERMISSION_REQUEST_CODE
                                )
                            }
                        } else {
                            if (openSettingsIfDenied) {
                                CampusProximityManager.openNotificationSettings(this)
                            }
                            result.success(false)
                        }
                    }
                    "openNotificationSettings" -> {
                        result.success(CampusProximityManager.openNotificationSettings(this))
                    }
                    "showNotification" -> {
                        val id = call.argument<Int>("id") ?: 1001
                        val title = call.argument<String>("title") ?: "ICDL"
                        val body = call.argument<String>("body") ?: ""
                        val channelId = call.argument<String>("channelId") ?: "icdl_alerts"
                        val channelName = call.argument<String>("channelName") ?: "ICDL Attendance Alerts"

                        val shown = CampusProximityManager.showNotification(
                            context = this,
                            id = id,
                            title = title,
                            body = body,
                            channelId = channelId,
                            channelName = channelName,
                        )
                        result.success(shown)
                    }
                    "hasBackgroundLocationPermission" -> {
                        result.success(CampusProximityManager.hasBackgroundLocationPermission(this))
                    }
                    "canScheduleExactAlarms" -> {
                        result.success(CampusProximityManager.canScheduleExactAlarms(this))
                    }
                    "getDevicePushEnvironment" -> {
                        result.success(
                            mapOf(
                                "manufacturer" to Build.MANUFACTURER,
                                "isHuaweiOrHonor" to CampusProximityManager.isHuaweiOrHonorDevice(),
                                "hasGms" to CampusProximityManager.hasGoogleMobileServices(this),
                                "canScheduleExactAlarms" to CampusProximityManager.canScheduleExactAlarms(this),
                                "ignoringBatteryOptimizations" to CampusProximityManager.isIgnoringBatteryOptimizations(this),
                                "canDrawOverlays" to CampusProximityManager.canDrawOverlays(this),
                            )
                        )
                    }
                    "requestOverlayPermission" -> {
                        result.success(CampusProximityManager.requestOverlayPermission(this))
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        result.success(CampusProximityManager.requestIgnoreBatteryOptimizations(this))
                    }
                    "openHuaweiBackgroundSettings" -> {
                        result.success(CampusProximityManager.openHuaweiBackgroundSettings(this))
                    }
                    "requestExactAlarmPermission" -> {
                        if (CampusProximityManager.canScheduleExactAlarms(this)) {
                            CampusProximityManager.rescheduleSavedClassReminders(this)
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            try {
                                val settingsIntent = Intent(
                                    Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                    Uri.parse("package:$packageName")
                                )
                                startActivity(settingsIntent)
                            } catch (_: Throwable) {
                                try {
                                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                                } catch (_: Throwable) {}
                            }
                            result.success(false)
                        } else {
                            result.success(true)
                        }
                    }
                    "requestBackgroundLocationPermission" -> {
                        if (CampusProximityManager.hasBackgroundLocationPermission(this)) {
                            CampusProximityManager.registerSavedGeofence(this)
                            result.success(true)
                        } else if (!CampusProximityManager.hasFineLocationPermission(this)) {
                            result.success(false)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            pendingBgLocationPermissionResult = result
                            requestPermissions(
                                arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION),
                                BG_LOCATION_PERMISSION_REQUEST_CODE
                            )
                        } else {
                            result.success(true)
                        }
                    }
                    "configureBackgroundProximity" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val teacherId = call.argument<String>("teacherId")
                        val campusName = call.argument<String>("campusName")
                        val latitude = call.argument<Double>("latitude") ?: 0.0
                        val longitude = call.argument<Double>("longitude") ?: 0.0
                        val radiusMeters = call.argument<Double>("radiusMeters") ?: 150.0
                        val checkoutRadiusMeters = call.argument<Double>("checkoutRadiusMeters") ?: 10.0
                        val markedToday = call.argument<Boolean>("markedToday") ?: false

                        CampusProximityManager.configureAndSync(
                            context = this,
                            enabled = enabled,
                            teacherId = teacherId,
                            campusName = campusName,
                            latitude = latitude,
                            longitude = longitude,
                            radiusMeters = radiusMeters,
                            checkoutRadiusMeters = checkoutRadiusMeters,
                            markedToday = markedToday,
                        )
                        result.success(true)
                    }
                    "getOrCreateAutoCheckoutTokenHash" -> {
                        val teacherId = call.argument<String>("teacherId")
                        result.success(CampusProximityManager.getOrCreateDeviceTokenHash(this, teacherId))
                    }
                    "markBackgroundProximityDone" -> {
                        CampusProximityManager.markTodayDone(this)
                        result.success(true)
                    }
                    "markBackgroundRemindedToday" -> {
                        val teacherId = call.argument<String>("teacherId")
                        CampusProximityManager.markRemindedToday(this, teacherId)
                        result.success(true)
                    }
                    "wasBackgroundRemindedToday" -> {
                        val teacherId = call.argument<String>("teacherId")
                        result.success(CampusProximityManager.wasRemindedToday(this, teacherId))
                    }
                    "scheduleClassReminders" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val teacherId = call.argument<String>("teacherId")
                        val onLeaveToday = call.argument<Boolean>("onLeaveToday") ?: false
                        val entriesJson = call.argument<String>("entriesJson")

                        CampusProximityManager.scheduleClassReminders(
                            context = this,
                            enabled = enabled,
                            teacherId = teacherId,
                            onLeaveToday = onLeaveToday,
                            entriesJson = entriesJson,
                        )
                        result.success(true)
                    }
                    "configureBackgroundSyncMonitor" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val userId = call.argument<String>("userId")
                        val role = call.argument<String>("role")
                        CampusProximityManager.configureBackgroundSyncMonitor(
                            context = this,
                            enabled = enabled,
                            userId = userId,
                            role = role,
                        )
                        result.success(true)
                    }
                    "scheduleTestClosedAppNotification" -> {
                        val delaySeconds = call.argument<Int>("delaySeconds") ?: 10
                        result.success(
                            CampusProximityManager.scheduleTestClosedAppNotification(
                                context = this,
                                delaySeconds = delaySeconds,
                            ),
                        )
                    }
                    "markClassRemindedToday" -> {
                        val teacherId = call.argument<String>("teacherId")
                        val entryId = call.argument<String>("entryId") ?: ""
                        val reminderType = call.argument<String>("reminderType") ?: "checkin"
                        CampusProximityManager.markClassRemindedToday(
                            context = this,
                            teacherId = teacherId,
                            entryId = entryId,
                            reminderType = reminderType,
                        )
                        result.success(true)
                    }
                    "markClassCheckedInToday" -> {
                        val teacherId = call.argument<String>("teacherId")
                        val entryId = call.argument<String>("entryId") ?: ""
                        val checkedIn = call.argument<Boolean>("checkedIn") ?: true
                        CampusProximityManager.markClassCheckedInToday(
                            context = this,
                            teacherId = teacherId,
                            entryId = entryId,
                            value = checkedIn,
                        )
                        result.success(true)
                    }
                    "markClassCheckedOutToday" -> {
                        val teacherId = call.argument<String>("teacherId")
                        val entryId = call.argument<String>("entryId") ?: ""
                        val checkedOut = call.argument<Boolean>("checkedOut") ?: true
                        CampusProximityManager.markClassCheckedOutToday(
                            context = this,
                            teacherId = teacherId,
                            entryId = entryId,
                            value = checkedOut,
                        )
                        result.success(true)
                    }
                    "exportExcelFile" -> {
                        val fileName = (call.argument<String>("fileName") ?: "ICDL_Attendance.xls")
                            .replace(Regex("[^A-Za-z0-9._-]"), "_")
                        val content = call.argument<String>("content") ?: ""
                        result.success(exportExcelToDevice(fileName, content))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            NOTIFICATION_PERMISSION_REQUEST_CODE -> {
                val granted = CampusProximityManager.hasNotificationPermission(this) ||
                    (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
                if (!granted && pendingOpenSettingsOnDeny && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    if (!shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)) {
                        CampusProximityManager.openNotificationSettings(this)
                    }
                }
                pendingOpenSettingsOnDeny = false
                pendingNotificationPermissionResult?.success(granted)
                pendingNotificationPermissionResult = null
            }
            BG_LOCATION_PERMISSION_REQUEST_CODE -> {
                val granted = CampusProximityManager.hasBackgroundLocationPermission(this)
                if (granted) {
                    CampusProximityManager.registerSavedGeofence(this)
                }
                pendingBgLocationPermissionResult?.success(granted)
                pendingBgLocationPermissionResult = null
            }
        }
    }

    private fun exportExcelToDevice(fileName: String, content: String): Boolean {
        return try {
            val exportDir = File(cacheDir, "exports")
            if (!exportDir.exists()) exportDir.mkdirs()
            val outFile = File(exportDir, fileName)
            val utf8Bytes = content.toByteArray(Charsets.UTF_8)
            outFile.writeBytes(utf8Bytes)

            // Also persist to system Downloads folder on Android 10+ (API 29+)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                        put(MediaStore.Downloads.MIME_TYPE, "application/vnd.ms-excel")
                        put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val resolver = contentResolver
                    val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    if (uri != null) {
                        resolver.openOutputStream(uri)?.use { it.write(utf8Bytes) }
                        values.clear()
                        values.put(MediaStore.Downloads.IS_PENDING, 0)
                        resolver.update(uri, values, null, null)
                    }
                } catch (_: Exception) {
                }
            }

            val shareUri: Uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                outFile
            )
            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                type = "application/vnd.ms-excel"
                putExtra(Intent.EXTRA_STREAM, shareUri)
                putExtra(Intent.EXTRA_SUBJECT, fileName)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(shareIntent, "Export Attendance Sheet (.xls)"))
            true
        } catch (_: Exception) {
            false
        }
    }
}
