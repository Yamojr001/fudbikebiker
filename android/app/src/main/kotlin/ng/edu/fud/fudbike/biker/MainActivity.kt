package ng.edu.fud.fudbike.biker

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val DISPATCH_CHANNEL = "ng.edu.fud.bike/biker_dispatch"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyLockScreenFlagsIfIncomingCall(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        applyLockScreenFlagsIfIncomingCall(intent)
    }

    private fun applyLockScreenFlagsIfIncomingCall(intent: Intent?) {
        val isIncomingCall = intent?.hasExtra(BikerDispatchForegroundService.EXTRA_INCOMING_TRIP_ID) == true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
            if (isIncomingCall) {
                val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                km?.requestDismissKeyguard(this, null)
            }
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DISPATCH_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startOnlineWatch" -> {
                        val apiBaseUrl = call.argument<String>("apiBaseUrl") ?: ""
                        val accessToken = call.argument<String>("accessToken") ?: ""
                        val refreshToken = call.argument<String>("refreshToken") ?: ""
                        val soundEnabled = call.argument<Boolean>("soundEnabled") ?: true
                        if (apiBaseUrl.isNotBlank() && accessToken.isNotBlank()) {
                            BikerDispatchForegroundService.startOrUpdate(
                                context = applicationContext,
                                apiBaseUrl = apiBaseUrl,
                                accessToken = accessToken,
                                refreshToken = refreshToken,
                                soundEnabled = soundEnabled,
                            )
                        }
                        result.success(true)
                    }
                    "stopOnlineWatch" -> {
                        BikerDispatchForegroundService.stop(applicationContext)
                        result.success(true)
                    }
                    "startCallVibration" -> {
                        BikerDispatchForegroundService.startCallVibration(applicationContext)
                        result.success(true)
                    }
                    "stopCallAlert" -> {
                        BikerDispatchForegroundService.stopCallAlert(applicationContext)
                        result.success(true)
                    }
                    "consumeNativeRotatedTokens" -> {
                        result.success(
                            BikerDispatchForegroundService.consumeNativeRotatedTokens(applicationContext),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
