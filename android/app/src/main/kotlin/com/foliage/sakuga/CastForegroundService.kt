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

class CastForegroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_NOTIFICATION_TOGGLE_PLAY -> {
                CastPlatformBridge.emitAction("toggle_play")
                return START_NOT_STICKY
            }
            ACTION_NOTIFICATION_STOP -> {
                CastPlatformBridge.emitAction("stop")
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Sakuga"
                val subtitle = intent.getStringExtra(EXTRA_SUBTITLE) ?: ""
                val playing = intent.getBooleanExtra(EXTRA_PLAYING, true)
                val notification = buildNotification(title, subtitle, playing)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun buildNotification(
        title: String,
        subtitle: String,
        playing: Boolean,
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
        val builder = Notification.Builder(this, CHANNEL_CAST)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (contentPending != null) {
            builder.setContentIntent(contentPending)
        }
        builder.addAction(
            Notification.Action.Builder(
                null,
                if (playing) "Pause" else "Play",
                actionPendingIntent(ACTION_NOTIFICATION_TOGGLE_PLAY, 201),
            ).build(),
        )
        builder.addAction(
            Notification.Action.Builder(
                null,
                "Stop",
                actionPendingIntent(ACTION_NOTIFICATION_STOP, 202),
            ).build(),
        )
        return builder.build()
    }

    private fun actionPendingIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, CastForegroundService::class.java).setAction(action)
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    companion object {
        const val CHANNEL_CAST = "sakuga_cast_playback"
        const val NOTIFICATION_ID = 4102

        const val ACTION_UPDATE = "com.foliage.sakuga.cast.UPDATE"
        const val ACTION_STOP = "com.foliage.sakuga.cast.STOP"
        const val ACTION_NOTIFICATION_TOGGLE_PLAY = "com.foliage.sakuga.cast.TOGGLE_PLAY"
        const val ACTION_NOTIFICATION_STOP = "com.foliage.sakuga.cast.NOTIFICATION_STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"
        const val EXTRA_PLAYING = "playing"

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_CAST) == null) {
                val channel = NotificationChannel(
                    CHANNEL_CAST,
                    "LAN Casting",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Keeps local network casting active in the background"
                    setSound(null, null)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }
}
