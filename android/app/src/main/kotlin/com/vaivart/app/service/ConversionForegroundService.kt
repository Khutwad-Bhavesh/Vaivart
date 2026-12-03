package com.vaivart.app.service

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
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import com.vaivart.app.MainActivity
import java.util.concurrent.atomic.AtomicReference

/**
 * Foreground Service keeping long media/batch conversions alive when the screen turns off
 * or the user switches apps, with live notification progress and a Cancel action.
 */
class ConversionForegroundService : Service() {
    companion object {
        private const val CHANNEL_ID = "vaivart_conversions"
        private const val NOTIFICATION_ID = 4102
        const val ACTION_START_OR_UPDATE = "com.vaivart.app.action.START_OR_UPDATE"
        const val ACTION_STOP = "com.vaivart.app.action.STOP"
        const val ACTION_CANCEL_FROM_NOTIF = "com.vaivart.app.action.CANCEL_FROM_NOTIF"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_SUBTITLE = "subtitle"
        private const val EXTRA_PERCENT = "percent"

        private val cancelHandler = AtomicReference<(() -> Unit)?>(null)

        fun registerCancelHandler(handler: (() -> Unit)?) {
            cancelHandler.set(handler)
        }

        fun startOrUpdate(context: Context, title: String, subtitle: String, percent: Int) {
            val intent = Intent(context, ConversionForegroundService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_SUBTITLE, subtitle)
                putExtra(EXTRA_PERCENT, percent.coerceIn(-1, 100))
            }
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
            try {
                context.stopService(Intent(context, ConversionForegroundService::class.java))
            } catch (_: Throwable) {
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        acquireWakeLock()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CANCEL_FROM_NOTIF -> {
                cancelHandler.get()?.invoke()
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Converting files"
                val subtitle = intent?.getStringExtra(EXTRA_SUBTITLE) ?: "Working offline..."
                val percent = intent?.getIntExtra(EXTRA_PERCENT, -1) ?: -1
                val notification = buildNotification(title, subtitle, percent)
                val fgsType = when {
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM ->
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                    else -> 0
                }
                try {
                    ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, fgsType)
                } catch (_: Throwable) {
                }
                return START_NOT_STICKY
            }
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        cancelHandler.get()?.invoke()
        stopForegroundCompat()
        stopSelf()
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    private fun stopForegroundCompat() {
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (_: Throwable) {
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(NotificationManager::class.java) ?: return
            if (mgr.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "File Conversions",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shows progress for active media and batch conversions"
                    setShowBadge(false)
                }
                mgr.createNotificationChannel(channel)
            }
        }
    }

    private fun buildNotification(title: String, subtitle: String, percent: Int): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val cancelIntent = Intent(this, ConversionForegroundService::class.java).apply {
            action = ACTION_CANCEL_FROM_NOTIF
        }
        val cancelPending = PendingIntent.getService(
            this,
            1,
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val indeterminate = percent < 0
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(openPending)
            .setProgress(100, percent.coerceIn(0, 100), indeterminate)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Cancel", cancelPending)
            .build()
    }

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            val lock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "vaivart:conversion_lock")
            lock.setReferenceCounted(false)
            lock.acquire(3 * 60 * 60 * 1000L) // 3h safety cap
            wakeLock = lock
        } catch (_: Throwable) {
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Throwable) {
        }
        wakeLock = null
    }
}
