package ng.edu.fud.fudbike.biker

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight Android Foreground Service that keeps a verified FUD Bike rider reachable
 * for incoming student ride calls even when the app is in the background or the phone is locked.
 *
 * - Runs ONLY while the biker is ONLINE (stops immediately on Offline/Break/Prayer/Closed/Logout).
 * - Polls GET /trips/pending-offer every 2.5s and refreshes expired access tokens safely.
 * - On an incoming call, wakes the locked screen, fires a full-screen CATEGORY_CALL notification,
 *   plays the device ringtone, and runs continuous phone-call vibration until answered/declined.
 */
class BikerDispatchForegroundService : Service() {

    companion object {
        private const val TAG = "FudBikerDispatchSvc"
        private const val PREFS_NAME = "fud_biker_dispatch_service_prefs"
        private const val KEY_API_BASE_URL = "api_base_url"
        private const val KEY_ACCESS_TOKEN = "access_token"
        private const val KEY_REFRESH_TOKEN = "refresh_token"
        private const val KEY_SOUND_ENABLED = "sound_enabled"
        private const val KEY_TOKENS_ROTATED_BY_NATIVE = "tokens_rotated_by_native"

        const val ACTION_START = "ng.edu.fud.fudbike.biker.ACTION_START_ONLINE"
        const val ACTION_STOP = "ng.edu.fud.fudbike.biker.ACTION_STOP_ONLINE"
        const val ACTION_STOP_CALL_ALERT = "ng.edu.fud.fudbike.biker.ACTION_STOP_CALL_ALERT"
        const val EXTRA_INCOMING_TRIP_ID = "fud_incoming_trip_id"

        private const val ONLINE_CHANNEL_ID = "fud_bike_online_status_v1"
        private const val CALL_CHANNEL_ID = "fud_bike_incoming_call_v3"
        private const val ONLINE_NOTIFICATION_ID = 4101
        private const val INCOMING_CALL_NOTIFICATION_ID = 4102

        private val CALL_VIBRATION_PATTERN = longArrayOf(0, 650, 350, 650, 350)

        @Volatile
        private var activeRingtone: Ringtone? = null

        fun startOrUpdate(
            context: Context,
            apiBaseUrl: String,
            accessToken: String,
            refreshToken: String,
            soundEnabled: Boolean,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putString(KEY_API_BASE_URL, apiBaseUrl.trimEnd('/'))
                .putString(KEY_ACCESS_TOKEN, accessToken)
                .putString(KEY_REFRESH_TOKEN, refreshToken)
                .putBoolean(KEY_SOUND_ENABLED, soundEnabled)
                .putBoolean(KEY_TOKENS_ROTATED_BY_NATIVE, false)
                .apply()

            val intent = Intent(context, BikerDispatchForegroundService::class.java).apply {
                action = ACTION_START
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            stopCallAlert(context)
            val intent = Intent(context, BikerDispatchForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.stopService(intent)
            } catch (_: Throwable) {}
        }

        fun consumeNativeRotatedTokens(context: Context): Map<String, String>? {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_TOKENS_ROTATED_BY_NATIVE, false)) {
                return null
            }
            val access = prefs.getString(KEY_ACCESS_TOKEN, null)
            val refresh = prefs.getString(KEY_REFRESH_TOKEN, null)
            prefs.edit().putBoolean(KEY_TOKENS_ROTATED_BY_NATIVE, false).apply()
            if (access.isNullOrBlank() || refresh.isNullOrBlank()) return null
            return mapOf("accessToken" to access, "refreshToken" to refresh)
        }

        fun startCallVibration(context: Context) {
            try {
                val vibrator = getVibrator(context) ?: return
                if (!vibrator.hasVibrator()) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val attrs = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(
                        VibrationEffect.createWaveform(CALL_VIBRATION_PATTERN, 0),
                        attrs,
                    )
                } else {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(CALL_VIBRATION_PATTERN, 0)
                }
            } catch (e: Throwable) {
                Log.w(TAG, "Vibration skipped: ${e.message}")
            }
        }

        fun stopCallAlert(context: Context) {
            try {
                getVibrator(context)?.cancel()
            } catch (_: Throwable) {}
            try {
                activeRingtone?.stop()
                activeRingtone = null
            } catch (_: Throwable) {}
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.cancel(INCOMING_CALL_NOTIFICATION_ID)
            } catch (_: Throwable) {}
        }

        private fun getVibrator(context: Context): Vibrator? {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
        }
    }

    private val running = AtomicBoolean(false)
    private var pollThread: Thread? = null
    @Volatile
    private var lastAlertedTripId: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopPolling()
                stopCallAlert(this)
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_STOP_CALL_ALERT -> {
                stopCallAlert(this)
                return START_STICKY
            }
            else -> {
                val notification = buildOnlineStatusNotification()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        ONLINE_NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING,
                    )
                } else {
                    startForeground(ONLINE_NOTIFICATION_ID, notification)
                }
                startPollingIfNeeded()
                return START_STICKY
            }
        }
    }

    override fun onDestroy() {
        stopPolling()
        stopCallAlert(this)
        super.onDestroy()
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val onlineChannel = NotificationChannel(
            ONLINE_CHANNEL_ID,
            "FUD Bike Online Status",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Keeps FUD Bike ready to receive student ride calls while you are online."
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }
        nm.createNotificationChannel(onlineChannel)

        val ringtoneUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val callChannel = NotificationChannel(
            CALL_CHANNEL_ID,
            "Incoming FUD Bike Ride Calls",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "High-priority lock-screen alerts with sound and vibration for incoming ride calls."
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableVibration(true)
            vibrationPattern = CALL_VIBRATION_PATTERN
            setSound(ringtoneUri, audioAttrs)
            setBypassDnd(true)
        }
        nm.createNotificationChannel(callChannel)
    }

    private fun buildOnlineStatusNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            ONLINE_NOTIFICATION_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, ONLINE_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("FUD Bike — Online")
            .setContentText("Ready for student ride calls, even when phone is locked")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(pi)
            .build()
    }

    private fun startPollingIfNeeded() {
        if (running.compareAndSet(false, true)) {
            pollThread = Thread {
                while (running.get()) {
                    try {
                        pollPendingOfferOnce()
                    } catch (e: Throwable) {
                        Log.w(TAG, "Poll cycle error: ${e.message}")
                    }
                    try {
                        Thread.sleep(2500)
                    } catch (_: InterruptedException) {
                        break
                    }
                }
            }.apply {
                name = "FudBikerDispatchPoll"
                isDaemon = true
                start()
            }
        }
    }

    private fun stopPolling() {
        running.set(false)
        pollThread?.interrupt()
        pollThread = null
    }

    private fun pollPendingOfferOnce() {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val baseUrl = prefs.getString(KEY_API_BASE_URL, null) ?: return
        var accessToken = prefs.getString(KEY_ACCESS_TOKEN, null) ?: return
        val refreshToken = prefs.getString(KEY_REFRESH_TOKEN, null)

        var response = httpGet("$baseUrl/trips/pending-offer", accessToken)
        if (response.first == 401 && !refreshToken.isNullOrBlank()) {
            val refreshed = refreshAccessToken(baseUrl, refreshToken)
            if (refreshed != null) {
                accessToken = refreshed.first
                prefs.edit()
                    .putString(KEY_ACCESS_TOKEN, refreshed.first)
                    .putString(KEY_REFRESH_TOKEN, refreshed.second)
                    .putBoolean(KEY_TOKENS_ROTATED_BY_NATIVE, true)
                    .apply()
                response = httpGet("$baseUrl/trips/pending-offer", accessToken)
            }
        }

        if (response.first !in 200..299) return
        val body = response.second.trim()
        if (body.isEmpty() || body == "null") {
            if (lastAlertedTripId != null) {
                lastAlertedTripId = null
                stopCallAlert(this)
            }
            return
        }

        val json = JSONObject(body)
        val offerObj = if (json.has("offer") && !json.isNull("offer")) {
            json.optJSONObject("offer")
        } else if (json.has("tripId")) {
            json
        } else {
            null
        }

        if (offerObj == null) {
            if (lastAlertedTripId != null) {
                lastAlertedTripId = null
                stopCallAlert(this)
            }
            return
        }

        val tripId = offerObj.optString("tripId", "")
        if (tripId.isBlank() || tripId == lastAlertedTripId) return

        lastAlertedTripId = tripId
        val pickup = offerObj.optString("pickupLabel", "Campus Pickup")
        val dropoff = offerObj.optString("dropoffLabel", "Campus Drop-off")
        val fareKobo = offerObj.optLong("fareKobo", 0L)
        val fareNaira = fareKobo / 100L
        val distanceMeters = offerObj.optInt("pickupDistanceMeters", 0)
        val soundEnabled = prefs.getBoolean(KEY_SOUND_ENABLED, true)

        triggerIncomingCallAlert(
            tripId = tripId,
            title = "Incoming FUD Bike Call — ₦$fareNaira",
            body = "$pickup → $dropoff (${distanceMeters}m away)",
            soundEnabled = soundEnabled,
        )
    }

    private fun triggerIncomingCallAlert(
        tripId: String,
        title: String,
        body: String,
        soundEnabled: Boolean,
    ) {
        wakeUpScreenBriefly()
        startCallVibration(this)
        if (soundEnabled) {
            playSystemRingtone()
        }

        val fullScreenIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra(EXTRA_INCOMING_TRIP_ID, tripId)
        }
        val fullScreenPendingIntent = PendingIntent.getActivity(
            this,
            INCOMING_CALL_NOTIFICATION_ID,
            fullScreenIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(this, CALL_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setOngoing(true)
            .setVibrate(CALL_VIBRATION_PATTERN)
            .setContentIntent(fullScreenPendingIntent)
            .setFullScreenIntent(fullScreenPendingIntent, true)
            .build()

        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(INCOMING_CALL_NOTIFICATION_ID, notification)
    }

    private fun wakeUpScreenBriefly() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            @Suppress("DEPRECATION")
            val wl = pm.newWakeLock(
                PowerManager.FULL_WAKE_LOCK or
                    PowerManager.ACQUIRE_CAUSES_WAKEUP or
                    PowerManager.ON_AFTER_RELEASE,
                "fudbike:incoming_call_wake",
            )
            wl.acquire(5000L)
        } catch (e: Throwable) {
            Log.w(TAG, "WakeLock skipped: ${e.message}")
        }
    }

    private fun playSystemRingtone() {
        try {
            activeRingtone?.stop()
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            val ringtone = RingtoneManager.getRingtone(applicationContext, uri)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ringtone?.isLooping = true
            }
            ringtone?.play()
            activeRingtone = ringtone
        } catch (e: Throwable) {
            Log.w(TAG, "Ringtone skipped: ${e.message}")
        }
    }

    private fun httpGet(urlStr: String, bearerToken: String): Pair<Int, String> {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 5000
            readTimeout = 5000
            setRequestProperty("Authorization", "Bearer $bearerToken")
            setRequestProperty("Accept", "application/json")
        }
        return try {
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.let { BufferedReader(InputStreamReader(it)).use { r -> r.readText() } } ?: ""
            Pair(code, text)
        } finally {
            conn.disconnect()
        }
    }

    private fun refreshAccessToken(baseUrl: String, refreshToken: String): Pair<String, String>? {
        val conn = (URL("$baseUrl/auth/refresh").openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 6000
            readTimeout = 6000
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "application/json")
        }
        return try {
            val payload = JSONObject().put("refreshToken", refreshToken).toString()
            OutputStreamWriter(conn.outputStream).use { it.write(payload) }
            if (conn.responseCode !in 200..299) return null
            val text = BufferedReader(InputStreamReader(conn.inputStream)).use { it.readText() }
            val json = JSONObject(text)
            val newAccess = json.optString("accessToken", "")
            val newRefresh = json.optString("refreshToken", "")
            if (newAccess.isBlank() || newRefresh.isBlank()) null else Pair(newAccess, newRefresh)
        } catch (_: Throwable) {
            null
        } finally {
            conn.disconnect()
        }
    }
}
