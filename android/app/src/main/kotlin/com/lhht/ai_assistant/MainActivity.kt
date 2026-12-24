package com.lhht.ai_assistant

import com.lhht.ai_assistant.lockwake.RobotLockWakeBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var wakeChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "robotai/lock-wake")
        wakeChannel = channel
        RobotLockWakeBridge.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start", "startQuiet", "startForeground", "startQuietForeground",
                "startProbeForeground", "startQuietProbeForeground" -> {
                    val foregroundOnly = call.method.endsWith("Foreground")
                    val cue = !call.method.contains("Quiet")
                    result.success(hasWindowFocus() && RobotLockWakeBridge.start(this, !foregroundOnly, cue,
                                call.method.contains("Probe")))
                }
                "followup5", "followup10", "followup15", "followup30" -> result.success(
                    RobotLockWakeBridge.owner?.followup(call.method.removePrefix("followup").toLong() * 1000L) == true)
                "manualCommand" -> result.success(hasWindowFocus() &&
                    RobotLockWakeBridge.owner?.manualCommand((call.arguments as? Number)?.toLong()) == true)
                "speechStarted" -> result.success(RobotLockWakeBridge.owner?.speechStarted() == true)
                "stop" -> RobotLockWakeBridge.stop(this, result)
                "hold" -> result.success(RobotLockWakeBridge.owner?.hold() == true)
                "holdBargeIn" -> result.success(RobotLockWakeBridge.owner?.holdBargeIn() == true)
                "rearm" -> result.success(RobotLockWakeBridge.owner?.rearm() == true)
                "state" -> result.success(RobotLockWakeBridge.owner?.state
                    ?: if (RobotLockWakeBridge.requested) "starting" else "off")
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        RobotLockWakeBridge.activityVisible = true
    }

    override fun onPause() {
        RobotLockWakeBridge.activityVisible = false
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (RobotLockWakeBridge.channel === wakeChannel) {
            RobotLockWakeBridge.stop(this)
            RobotLockWakeBridge.channel = null
        }
        wakeChannel?.setMethodCallHandler(null)
        wakeChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
