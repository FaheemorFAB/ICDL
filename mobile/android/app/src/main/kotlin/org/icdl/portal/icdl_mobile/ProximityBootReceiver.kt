package org.icdl.portal.icdl_mobile

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.os.Build

class ProximityBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == LocationManager.MODE_CHANGED_ACTION
        ) {
            CampusProximityManager.rescheduleSavedClassReminders(context)
            if (CampusProximityManager.isBackgroundSyncEnabled(context)) {
                ClassAlertKeepAliveService.start(context)
            }
        } else if (action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_TIMEZONE_CHANGED ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                action == AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED)
        ) {
            CampusProximityManager.rescheduleSavedClassReminders(context)
            if (CampusProximityManager.isBackgroundSyncEnabled(context)) {
                ClassAlertKeepAliveService.scheduleNextWakeAlarm(context)
            }
        }
    }
}
