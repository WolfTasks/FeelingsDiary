package com.wolf.feelingsdiary.reminder

import android.app.PendingIntent
import org.robolectric.shadows.ShadowAlarmManager

/**
 * The PendingIntent of a scheduled alarm. Robolectric deprecates the public field but offers no getter
 * (as of 4.18.1), so the one suppression lives here instead of at every use.
 */
@Suppress("DEPRECATION")
internal val ShadowAlarmManager.ScheduledAlarm.pendingIntent: PendingIntent?
    get() = operation
