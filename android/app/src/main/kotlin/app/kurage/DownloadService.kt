package app.kurage

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps Kurage running while it downloads: Android (and phone makers' own
 * battery savers) freeze an app soon after it leaves the screen, which
 * stalled downloads. A foreground service, with an ongoing notification
 * showing the download, tells the phone the app is busy for the person.
 *
 * The downloading itself stays in the app (Dart); this only holds the
 * process (and the CPU and Wi-Fi, screen off) until the queue is done.
 */
class DownloadService : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = notification(this, intent?.getStringExtra(TITLE) ?: "Downloading", intent?.getStringExtra(TEXT), intent?.getIntExtra(PROGRESS, -1) ?: -1)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, n)
        }
        if (wake == null) {
            wake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kurage:downloads")
                .apply { setReferenceCounted(false); acquire(6 * 60 * 60 * 1000L) }
        }
        if (wifi == null) {
            @Suppress("DEPRECATION")
            wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "kurage:downloads")
                .apply { setReferenceCounted(false); acquire() }
        }
        running = true
        // Killed by the system: not restarted on its own (the app restarts the queue).
        return START_NOT_STICKY
    }

    /** Android 15+: data transfers in the background get some hours a day. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        wake?.let { if (it.isHeld) it.release() }
        wifi?.let { if (it.isHeld) it.release() }
        wake = null
        wifi = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "downloads_progress"
        private const val ID = 7301
        private const val TITLE = "title"
        private const val TEXT = "text"
        private const val PROGRESS = "progress"

        @Volatile
        private var running = false

        /** The `jellyfin_client/download_service` channel: show (start or update), stop. */
        fun register(messenger: BinaryMessenger, context: Context) {
            MethodChannel(messenger, "jellyfin_client/download_service").setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "show" -> {
                            val title = call.argument<String>(TITLE) ?: "Downloading"
                            val text = call.argument<String>(TEXT)
                            val progress = call.argument<Int>(PROGRESS) ?: -1
                            if (running) {
                                // Already in front: only the notification changes.
                                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                                    .notify(ID, notification(context, title, text, progress))
                            } else {
                                val intent = Intent(context, DownloadService::class.java)
                                    .putExtra(TITLE, title).putExtra(TEXT, text).putExtra(PROGRESS, progress)
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    context.startForegroundService(intent)
                                } else {
                                    context.startService(intent)
                                }
                            }
                            result.success(null)
                        }
                        "stop" -> {
                            context.stopService(Intent(context, DownloadService::class.java))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    // E.g. Android refusing a start from the background: the
                    // download carries on, only without the guard.
                    result.error("download_service", e.message, null)
                }
            }
        }

        private fun notification(context: Context, title: String, text: String?, progress: Int): Notification {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager.getNotificationChannel(CHANNEL) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Downloading", NotificationManager.IMPORTANCE_LOW).apply {
                        description = "What is downloading, while it does"
                        setShowBadge(false)
                    },
                )
            }
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            return builder
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle(title)
                .setContentText(text)
                .setContentIntent(open)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setProgress(100, progress.coerceIn(0, 100), progress < 0)
                .apply {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                    }
                }
                .build()
        }
    }
}
