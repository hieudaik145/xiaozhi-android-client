package com.lhht.ai_assistant

import com.lhht.ai_assistant.lockwake.RobotLockWakeBridge
import com.lhht.ai_assistant.skills.RobotSkillsBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var skills: RobotSkillsBridge? = null
    private var skillsChannel: MethodChannel? = null
    private var wakeChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val sc = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "robotai/skills")
        skillsChannel = sc
        skills = RobotSkillsBridge(this, sc)
        sc.setMethodCallHandler { call, result -> skills?.handle(call.method, call.arguments, result) ?: result.error("closed", "Kỹ năng đã đóng", null) }
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "robotai/lock-wake")
        wakeChannel = channel
        RobotLockWakeBridge.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start", "startQuiet", "startForeground", "startQuietForeground" -> {
                    val foregroundOnly = call.method.endsWith("Foreground")
                    val cue = !call.method.contains("Quiet")
                    result.success(hasWindowFocus() && !RobotSkillsBridge.microphoneBusy && RobotLockWakeBridge.start(this, !foregroundOnly, cue))
                }
                "followup5", "followup10", "followup15", "followup30" -> result.success(
                    RobotLockWakeBridge.owner?.followup(call.method.removePrefix("followup").toLong() * 1000L) == true)
                "manualCommand" -> result.success(hasWindowFocus() &&
                    RobotLockWakeBridge.owner?.manualCommand((call.arguments as? Number)?.toLong()) == true)
                "speechStarted" -> result.success(RobotLockWakeBridge.owner?.speechStarted() == true)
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

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) skills?.stop()
    }

    override fun onPause() {
        skills?.stop()
        RobotLockWakeBridge.activityVisible = false
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (RobotLockWakeBridge.channel === wakeChannel) {
            RobotLockWakeBridge.stop(this)
            RobotLockWakeBridge.channel = null
        }
        skills?.destroy(); skills = null
        skillsChannel?.setMethodCallHandler(null); skillsChannel = null
        wakeChannel?.setMethodCallHandler(null)
        wakeChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}