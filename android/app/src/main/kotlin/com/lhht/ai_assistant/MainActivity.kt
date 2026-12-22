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
                "start" -> result.success(hasWindowFocus() && RobotLockWakeBridge.start(this))
                "stop" -> RobotLockWakeBridge.stop(this, result)
                "hold" -> result.success(RobotLockWakeBridge.owner?.hold() == true)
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
