package org.icdl.portal.icdl_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.PowerManager

class ClassReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wl = try {
            pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "icdl:classReminderWake")
        } catch (_: Throwable) {
            null
        }
        try {
            wl?.acquire(6_000L)
            val entryId = intent.getStringExtra(CampusProximityManager.EXTRA_ENTRY_ID) ?: ""
            val subject = intent.getStringExtra(CampusProximityManager.EXTRA_SUBJECT) ?: "Class"
            val startTime = intent.getStringExtra(CampusProximityManager.EXTRA_START_TIME) ?: ""
            val endTime = intent.getStringExtra(CampusProximityManager.EXTRA_END_TIME) ?: ""
            val room = intent.getStringExtra(CampusProximityManager.EXTRA_ROOM) ?: "Campus"
            val reminderType = intent.getStringExtra(CampusProximityManager.EXTRA_REMINDER_TYPE) ?: "checkin"

            if (entryId.isNotEmpty() && reminderType == "auto_checkout_probe") {
                CampusProximityManager.startPostEndAutoCheckoutProbe(
                    context = context,
                    entryId = entryId,
                    subject = subject,
                    endTime = endTime,
                )
                CampusProximityManager.rescheduleSavedClassReminders(context)
                return
            }

            if (entryId.isNotEmpty()) {
                CampusProximityManager.handleScheduledClassReminder(
                    context = context,
                    entryId = entryId,
                    subject = subject,
                    startTime = startTime,
                    endTime = endTime,
                    room = room,
                    reminderType = reminderType,
                )
                if (reminderType == "test") return
            }
            CampusProximityManager.checkPassiveCampusProximityOnce(context)
            CampusProximityManager.rescheduleSavedClassReminders(context)
        } finally {
            try {
                if (wl?.isHeld == true) wl.release()
            } catch (_: Throwable) {
            }
        }
    }
}
