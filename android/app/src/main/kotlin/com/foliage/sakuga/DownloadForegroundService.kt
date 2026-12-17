package com.foliage.sakuga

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

class DownloadForegroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_PAUSE_ALL,
            ACTION_RESUME_ALL,
            ACTION_RESUME_CELLULAR,
            ACTION_CANCEL_ALL -> {
                val actionKey = when (intent.action) {
                    ACTION_PAUSE_ALL -> "pause_all"
                    ACTION_RESUME_ALL -> "resume_all"
                    ACTION_RESUME_CELLULAR -> "resume_cellular"
                    else -> "cancel_all"
                }
                DownloadPlatformBridge.emitAction(actionKey)
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Sakuga"
                val subtitle = intent.getStringExtra(EXTRA_SUBTITLE) ?: ""
                val progress = intent.getIntExtra(EXTRA_PROGRESS, 0)
                val max = intent.getIntExtra(EXTRA_MAX, 100)
                val indeterminate = intent.getBooleanExtra(EXTRA_INDETERMINATE, false)
                val paused = intent.getBooleanExtra(EXTRA_PAUSED, false)
                val waitingWifi = intent.getBooleanExtra(EXTRA_WAITING_WIFI, false)
                val notification = buildProgressNotification(
                    title = title,
                    subtitle = subtitle,
                    progress = progress,
                    max = max,
                    indeterminate = indeterminate,
                    paused = paused,
                    waitingWifi = waitingWifi,
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID_PROGRESS,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                    )
                } else {
                    startForeground(NOTIFICATION_ID_PROGRESS, notification)
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun buildProgressNotification(
        title: String,
        subtitle: String,
        progress: Int,
        max: Int,
        indeterminate: Boolean,
        paused: Boolean,
        waitingWifi: Boolean,
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentPending = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val builder = Notification.Builder(this, CHANNEL_PROGRESS)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(!paused)
            .setOnlyAlertOnce(true)
            .setProgress(max, progress, indeterminate)
        if (contentPending != null) {
            builder.setContentIntent(contentPending)
        }

        if (waitingWifi) {
            builder.addAction(
                Notification.Action.Builder(
                    null,
                    "Resume",
                    serviceActionIntent(ACTION_RESUME_CELLULAR, 101),
                ).build(),
            )
        } else if (paused) {
            builder.addAction(
                Notification.Action.Builder(
                    null,
                    "Resume",
                    serviceActionIntent(ACTION_RESUME_ALL, 102),
                ).build(),
            )
        } else {
            builder.addAction(
                Notification.Action.Builder(
                    null,
                    "Pause",
                    serviceActionIntent(ACTION_PAUSE_ALL, 103),
                ).build(),
            )
        }
        builder.addAction(
            Notification.Action.Builder(
                null,
                "Cancel",
                serviceActionIntent(ACTION_CANCEL_ALL, 104),
            ).build(),
        )
        return builder.build()
    }

    private fun serviceActionIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, DownloadForegroundService::class.java).setAction(action)
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    companion object {
        const val CHANNEL_PROGRESS = "sakuga_downloads_progress"
        const val CHANNEL_COMPLETE = "sakuga_downloads_complete"
        const val NOTIFICATION_ID_PROGRESS = 4101
        const val NOTIFICATION_ID_COMPLETE = 4102

        const val ACTION_UPDATE = "com.foliage.sakuga.action.DOWNLOAD_UPDATE"
        const val ACTION_STOP = "com.foliage.sakuga.action.DOWNLOAD_STOP"
        const val ACTION_PAUSE_ALL = "com.foliage.sakuga.action.DOWNLOAD_PAUSE_ALL"
        const val ACTION_RESUME_ALL = "com.foliage.sakuga.action.DOWNLOAD_RESUME_ALL"
        const val ACTION_RESUME_CELLULAR = "com.foliage.sakuga.action.DOWNLOAD_RESUME_CELLULAR"
        const val ACTION_CANCEL_ALL = "com.foliage.sakuga.action.DOWNLOAD_CANCEL_ALL"

        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_MAX = "max"
        const val EXTRA_INDETERMINATE = "indeterminate"
        const val EXTRA_PAUSED = "paused"
        const val EXTRA_WAITING_WIFI = "waitingWifi"

        fun ensureChannels(context: Context) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_PROGRESS) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_PROGRESS,
                        "Offline Downloads",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply { setShowBadge(false) },
                )
            }
            if (manager.getNotificationChannel(CHANNEL_COMPLETE) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_COMPLETE,
                        "Download Completed",
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ),
                )
            }
        }

        fun showCompleted(context: Context, title: String, body: String) {
            ensureChannels(context)
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val pending = launchIntent?.let {
                PendingIntent.getActivity(
                    context,
                    1,
                    it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            }
            val builder = Notification.Builder(context, CHANNEL_COMPLETE)
                .setContentTitle(title)
                .setContentText(body)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setAutoCancel(true)
            if (pending != null) {
                builder.setContentIntent(pending)
            }
            manager.notify(NOTIFICATION_ID_COMPLETE, builder.build())
        }
    }
}
