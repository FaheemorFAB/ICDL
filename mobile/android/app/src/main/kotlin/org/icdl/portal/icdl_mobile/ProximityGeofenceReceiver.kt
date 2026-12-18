package org.icdl.portal.icdl_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class ProximityGeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        CampusProximityManager.clearGeofence(context)
    }
}
