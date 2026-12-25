package com.lhht.ai_assistant.lockwake

import android.Manifest
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.util.Log
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRouting
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AudioEffect
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel
import com.lhht.ai_assistant.BuildConfig
import com.lhht.ai_assistant.lockwake.RobotLockWakeDiagnostics as WakeDiag
import com.lhht.ai_assistant.lockwake.RobotLockWakeDiagnostics.Event
import com.lhht.ai_assistant.lockwake.RobotLockWakeDiagnostics.Reason

/** Process-local bridge. The foreground Activity must explicitly start it. */
internal object RobotLockWakeBridge {
    var channel: MethodChannel? = null
    @Volatile var activityVisible = false
    var requested = false
    var unsafeCapture = false
    var owner: RobotLockWakeService? = null

    var allowLocked = true
    var communicationProbe = false
        private set
    var cueEnabled = true

    fun start(context: Context, lock: Boolean = true, cue: Boolean = true, probe: Boolean = false): Boolean {
        if (probe && (!BuildConfig.DEBUG || lock || Build.VERSION.SDK_INT < 31)) return false
        if (!probe && !BuildConfig.ROBOTAI_LOCAL_KWS) {
            WakeDiag.reject(Reason.MODEL_FAILED)
            return false
        }
        val denial = when {
            unsafeCapture -> Reason.CAPTURE_UNCERTAIN
            !activityVisible -> Reason.INVALID_CONTEXT
            channel == null -> Reason.BRIDGE_UNAVAILABLE
            requested || owner != null -> Reason.ALREADY_ACTIVE
            else -> RobotLockWakeService.armDenial(context)
        }
        if (denial != null) {
            WakeDiag.reject(denial)
            return false
        }
        allowLocked = lock
        communicationProbe = probe
        cueEnabled = cue
        WakeDiag.begin()
        requested = true
        emit("state", "starting")
        return try {
            val intent = Intent(context, RobotLockWakeService::class.java)
                .setAction(RobotLockWakeService.START)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
            else context.startService(intent)
            true
        } catch (_: RuntimeException) {
            requested = false
            WakeDiag.emit(Event.STOP_REQUESTED, Reason.START_FAILED)
            WakeDiag.finish(Reason.NO_ACTIVE_RECORDER)
            emit("state", "error")
            false
        }
    }

    fun stop(context: Context, result: MethodChannel.Result? = null) {
        requested = false
        val service = owner
        if (service != null) service.requestStop(false, Reason.USER_OR_APP_STOP, result)
        else {
            WakeDiag.emit(Event.STOP_REQUESTED, Reason.USER_OR_APP_STOP)
            context.stopService(Intent(context, RobotLockWakeService::class.java))
            WakeDiag.finish(if (unsafeCapture) Reason.CAPTURE_UNCERTAIN else Reason.NO_ACTIVE_RECORDER)
            emit("state", if (unsafeCapture) "error" else "off")
            result?.success(!unsafeCapture)
        }
    }

    fun emit(method: String, value: Any? = null) {
        channel?.invokeMethod(method, value)
    }
}

class RobotLockWakeService : Service() {
    companion object {
        internal const val START = "robotai.lockwake.START"
        private const val STOP = "robotai.lockwake.STOP"
        private const val CH = "robotai_lock_wake_v1"
        private const val ID = 7309
        private const val RATE = 16000
        private const val FRAME = 320
        private const val ARM_MS = 10 * 60 * 1000L
        private const val COMMAND_MS = 8000L
        private const val TURN_MS = 60000L
        private const val CUE_MS = 340L
        private const val MAX_PENDING = 8

        internal fun armDenial(context: Context): Reason? {
            if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                PackageManager.PERMISSION_GRANTED) return Reason.MIC_PERMISSION
            if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED) return Reason.NOTIFICATION_PERMISSION
            val nm = context.getSystemService(NotificationManager::class.java)
            if (!nm.areNotificationsEnabled()) return Reason.NOTIFICATION_UNAVAILABLE
            if (Build.VERSION.SDK_INT >= 26 &&
                nm.getNotificationChannel(CH)?.importance == NotificationManager.IMPORTANCE_NONE) {
                return Reason.NOTIFICATION_UNAVAILABLE
            }
            return null
        }

        internal fun canArm(context: Context): Boolean = armDenial(context) == null
    }

    private enum class Mode(val label: String) {
        STARTING("starting"), ARMED("armed"), CUE("cue"), COMMAND("command"),
        HELD("held"), STOPPING("stopping")
    }

    private val main = Handler(Looper.getMainLooper())
    private val stopWaiters = ArrayList<MethodChannel.Result>()
    private val queued = java.util.concurrent.atomic.AtomicInteger()
    private val audio get() = getSystemService(AudioManager::class.java)
    private val power get() = getSystemService(PowerManager::class.java)
    private val keyguard get() = getSystemService(KeyguardManager::class.java)
    @Volatile private var mode = Mode.STARTING
    @Volatile private var generation = 0
    @Volatile private var recorder: AudioRecord? = null
    @Volatile private var captureEligible = false
    // Foreground debug trial only. AEC is attached to the existing recorder
    // session; no second mic and no overlapping frames on the command channel.
    @Volatile private var bargeCaptureEnabled = false
    private var bargeEcho: AcousticEchoCanceler? = null
    @Volatile private var probePathReady = false
    private var probeModeOwned = false
    private var probeDeviceOwned = false
    private var probeStartedAt = 0L

    private fun probeLog(event: String, details: String = "") {
        if (!BuildConfig.DEBUG || !RobotLockWakeBridge.communicationProbe) return
        Log.d("RobotAIWake", "wake_diag scope=comm_probe event=$event elapsed_ms=" +
            (SystemClock.elapsedRealtime() - probeStartedAt) + details)
    }
    private fun openProbeRoute(): Boolean {
        if (!RobotLockWakeBridge.communicationProbe) return true
        probeStartedAt = SystemClock.elapsedRealtime()
        if (Build.VERSION.SDK_INT < 31 || audio.mode != AudioManager.MODE_NORMAL) return false
        return try {
            val speaker = audio.availableCommunicationDevices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            } ?: return false
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            probeModeOwned = true
            probeDeviceOwned = audio.setCommunicationDevice(speaker)
            probePathReady = probeDeviceOwned &&
                audio.communicationDevice?.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            probeLog("route_setup", " ready=" + (if (probePathReady) 1 else 0))
            probePathReady
        } catch (_: RuntimeException) { false }
    }
    private fun closeProbeRoute() {
        probePathReady = false
        if (Build.VERSION.SDK_INT >= 31 && probeDeviceOwned) {
            try { audio.clearCommunicationDevice() } catch (_: RuntimeException) {}
        }
        probeDeviceOwned = false
        if (probeModeOwned) {
            try {
                if (audio.mode == AudioManager.MODE_IN_COMMUNICATION)
                    audio.mode = AudioManager.MODE_NORMAL
            } catch (_: RuntimeException) {}
        }
        probeModeOwned = false
    }
    private fun probeCaptureAecEffective(): Boolean = try {
        if (!RobotLockWakeBridge.communicationProbe) true
        else if (!probePathReady || Build.VERSION.SDK_INT < 29) false
        else recorder?.activeRecordingConfiguration?.let { config ->
            config.clientAudioSource == MediaRecorder.AudioSource.VOICE_COMMUNICATION &&
                config.audioSource == MediaRecorder.AudioSource.VOICE_COMMUNICATION &&
                !config.isClientSilenced &&
                config.effects.any { it.type == AudioEffect.EFFECT_TYPE_AEC }
        } == true
    } catch (_: RuntimeException) { false }

    private fun logProbeCapture(record: AudioRecord, event: String) {
        if (!probePathReady || Build.VERSION.SDK_INT < 29) return
        val config = record.activeRecordingConfiguration
        val effective = config?.effects?.any { it.type == AudioEffect.EFFECT_TYPE_AEC } == true
        val client = config?.clientEffects?.any { it.type == AudioEffect.EFFECT_TYPE_AEC } == true
        probeLog(event, " source=" + (config?.audioSource ?: -1) +
            " client_source=" + (config?.clientAudioSource ?: -1) +
            " route_type=" + (record.routedDevice?.type ?: -1) +
            " effective_aec=" + (if (effective) 1 else 0) +
            " client_aec=" + (if (client) 1 else 0) +
            " silenced=" + (if (config?.isClientSilenced == true) 1 else 0))
    }
    private var worker: Thread? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var tone: ToneGenerator? = null
    private var cueFocus: AudioFocusRequest? = null
    private var armedUntil = 0L
    private var nextDeadline = Long.MAX_VALUE
    private var outsideContextSince = 0L
    private var failed = false
    private var finished = false
    private var workerStopped = false
    private var releaseVerified = true
    private var recorderOpenedForDiagnostics = false
    private var platformStopFinished = true
    private var serviceDestroyed = false
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0 && mode == Mode.CUE) requestStop(true, Reason.FOCUS_LOST)
    }
    internal val state: String get() = mode.label

    private val watchdog = object : Runnable {
        override fun run() {
            if (mode == Mode.STOPPING) return
            val now = SystemClock.elapsedRealtime()
            val stopReason = armDenial(this@RobotLockWakeService) ?: when {
                RobotLockWakeBridge.channel == null -> Reason.BRIDGE_UNAVAILABLE
                audio.isMicrophoneMute -> Reason.MIC_MUTED
                now >= armedUntil -> Reason.ARM_TIMEOUT
                else -> null
            }
            if (stopReason != null) {
                requestStop(true, stopReason)
                return
            }
            if (now >= nextDeadline) {
                if (mode == Mode.COMMAND) {
                    WakeDiag.emit(Event.COMMAND_EXPIRED)
                    transition(Mode.HELD)
                    nextDeadline = now + TURN_MS
                    RobotLockWakeBridge.emit("commandExpired")
                } else {
                    requestStop(true, when (mode) {
                        Mode.STARTING -> Reason.START_TIMEOUT
                        Mode.CUE -> Reason.CUE_TIMEOUT
                        Mode.HELD -> Reason.TURN_TIMEOUT
                        else -> Reason.WATCHDOG_TIMEOUT
                    })
                    return
                }
            }
            if (probePathReady && Build.VERSION.SDK_INT >= 31 &&
                (audio.mode != AudioManager.MODE_IN_COMMUNICATION ||
                    audio.communicationDevice?.type != AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)) {
                requestStop(false, Reason.ROUTE_CHANGED)
                return
            }
            val eligible = allowedContext()
            if (eligible != captureEligible) {
                WakeDiag.emit(if (eligible) Event.CONTEXT_ALLOWED else Event.CONTEXT_SUSPENDED)
            }
            captureEligible = eligible
            if (bargeCaptureEnabled && (!bargeContext() || !probeCaptureAecEffective())) {
                stopBargeCapture(notify = true)
                probeLog("aec_path_lost")
            }
            if (captureEligible) {
                outsideContextSince = 0L
            } else {
                // Android may pause the Activity just before keyguard or
                // screen-off is observable. Discard audio during this grace;
                // don't keep a mic alive in another unlocked app.
                if (outsideContextSince == 0L) outsideContextSince = now
                if ((mode != Mode.ARMED && mode != Mode.STARTING) ||
                    now - outsideContextSince >= 1500L) {
                    requestStop(false, Reason.INVALID_CONTEXT)
                    return
                }
            }
            main.postDelayed(this, 200)
        }
    }

    private fun allowedContext(): Boolean {
        val locked = !power.isInteractive || keyguard.isKeyguardLocked
        // Activity pause and screen/keyguard signals may arrive in either order.
        // A stale visible Activity must not override explicit foreground-only consent.
        return if (locked) RobotLockWakeBridge.allowLocked else RobotLockWakeBridge.activityVisible
    }

    private fun contextDenial(): Reason? =
        if (!allowedContext()) Reason.INVALID_CONTEXT else armDenial(this)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            requestStop(false, Reason.NOTIFICATION_STOP)
            return START_NOT_STICKY
        }
        if (worker != null) return START_NOT_STICKY
        val denial = when {
            intent?.action != START || !RobotLockWakeBridge.requested -> Reason.INVALID_START
            !RobotLockWakeBridge.activityVisible -> Reason.INVALID_CONTEXT
            RobotLockWakeBridge.owner != null -> Reason.ALREADY_ACTIVE
            else -> armDenial(this)
        }
        if (denial != null) {
            if (RobotLockWakeBridge.owner == null) {
                WakeDiag.emit(Event.STOP_REQUESTED, denial)
                WakeDiag.finish(Reason.NO_ACTIVE_RECORDER)
            }
            RobotLockWakeBridge.requested = false
            RobotLockWakeBridge.emit("state", "error")
            stopSelf()
            return START_NOT_STICKY
        }
        RobotLockWakeBridge.owner = this
        WakeDiag.emit(Event.SERVICE_START)
        try {
            foreground(false)
            if (!openProbeRoute()) {
                requestStop(true, Reason.START_FAILED)
                return START_NOT_STICKY
            }
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "RobotAI:HeyRobot").apply {
                setReferenceCounted(false)
                acquire(ARM_MS)
            }
            armedUntil = SystemClock.elapsedRealtime() + ARM_MS
            nextDeadline = SystemClock.elapsedRealtime() + 20000L
            captureEligible = allowedContext()
            worker = Thread({ capture() }, "RobotAI-HeyRobot").also { it.start() }
            main.post(watchdog)
        } catch (_: RuntimeException) {
            requestStop(true, Reason.FOREGROUND_FAILED)
        }
        return START_NOT_STICKY
    }

    private fun foreground(withPlayback: Boolean, following: Boolean = false) {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(
                CH, "RobotAI đang bật", NotificationManager.IMPORTANCE_LOW))
        }
        check(canArm(this))
        val stop = PendingIntent.getService(this, ID, Intent(this, javaClass).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CH)
            else Notification.Builder(this)
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        val n = builder.setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("RobotAI đang bật")
            .setContentText(when { withPlayback -> "Robot đang trả lời. Mic tạm ngừng gửi."; following -> "Chờ câu nói tiếp tại máy. Chạm Dừng mic."; else -> "Mic chờ câu gọi tối đa 10 phút. Chạm Dừng mic." })
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true).setOnlyAlertOnce(true).setDeleteIntent(stop)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dừng mic", stop)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            val mic = if (Build.VERSION.SDK_INT >= 30)
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0
            val types = mic or
                (if (withPlayback) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK else 0)
            startForeground(ID, n, types)
        } else startForeground(ID, n)
    }

    private fun transition(next: Mode) {
        // Re-arm, command handoff, and stop all invalidate held PCM/effects.
        if (mode == Mode.HELD) stopBargeCapture()
        if (mode == Mode.COMMAND && next != Mode.COMMAND) WakeDiag.commandEnded()
        generation++
        mode = next
        RobotLockWakeBridge.emit("state", next.label)
    }

    @Suppress("MissingPermission")
    private fun capture() {
        var detector: RobotKeywordDetector? = null
        var record: AudioRecord? = null
        var route: AudioRouting.OnRoutingChangedListener? = null
        var recordCallback: AudioManager.AudioRecordingCallback? = null
        val samples = ShortArray(FRAME)
        val inputTotals = if (BuildConfig.DEBUG) RobotLockWakeInputTotals() else null
        var failureReason = Reason.MODEL_FAILED
        try {
            if (!RobotLockWakeBridge.communicationProbe) detector = RobotKeywordDetector(this)
            failureReason = Reason.RECORDER_FAILED
            if (mode == Mode.STOPPING) return
            armDenial(this)?.let {
                failureReason = it
                return
            }
            val minimum = AudioRecord.getMinBufferSize(RATE,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            check(minimum > 0)
            record = AudioRecord.Builder().setAudioSource(
                if (probePathReady) MediaRecorder.AudioSource.VOICE_COMMUNICATION
                else MediaRecorder.AudioSource.MIC)
                .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setBufferSizeInBytes(maxOf(minimum, FRAME * 2 * 4)).build()
            val localRecord = record
            recorder = localRecord
            check(localRecord.state == AudioRecord.STATE_INITIALIZED)
            if (mode == Mode.STOPPING) return
            armDenial(this)?.let {
                failureReason = it
                return
            }
            localRecord.startRecording()
            check(localRecord.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            logProbeCapture(localRecord, "capture_ready")
            var routeId = localRecord.routedDevice?.id
            route = AudioRouting.OnRoutingChangedListener {
                val id = localRecord.routedDevice?.id
                if (routeId != null && routeId != id && mode != Mode.STOPPING) {
                    requestStop(false, Reason.ROUTE_CHANGED)
                }
                routeId = id
            }
            localRecord.addOnRoutingChangedListener(route, main)
            if (Build.VERSION.SDK_INT >= 29) {
                recordCallback = object : AudioManager.AudioRecordingCallback() {
                    override fun onRecordingConfigChanged(configs: MutableList<android.media.AudioRecordingConfiguration>) {
                        if (configs.any { it.isClientSilenced } && mode != Mode.STOPPING) {
                            requestStop(true, Reason.MIC_SILENCED)
                        }
                    }
                }
                localRecord.registerAudioRecordingCallback({ command -> main.post(command) }, recordCallback)
            }
            main.post {
                if (mode == Mode.STARTING) {
                    WakeDiag.emit(Event.RECORDER_READY)
                    transition(Mode.ARMED)
                    nextDeadline = Long.MAX_VALUE
                }
            }
            var priorGeneration = -1
            var priorEligible = false
            var detected = false
            while (mode != Mode.STOPPING) {
                val at = generation
                val phase = mode
                val eligible = captureEligible
                failureReason = Reason.RECORDER_FAILED
                val count = localRecord.read(samples, 0, FRAME, AudioRecord.READ_BLOCKING)
                if (mode == Mode.STOPPING) break
                check(count > 0)
                if (at != generation || phase != mode || !eligible || !captureEligible || !allowedContext()) {
                    if (phase == Mode.ARMED) inputTotals?.discarded()
                    priorEligible = false
                    samples.fill(0)
                    continue
                }
                if (phase == Mode.ARMED) {
                    if (RobotLockWakeBridge.communicationProbe) {
                        // Manual probe: do not feed KWS or retain pre-trigger PCM.
                        samples.fill(0)
                        continue
                    }
                    val kws = detector ?: throw IllegalStateException("KWS missing")
                    failureReason = Reason.MODEL_FAILED
                    if (priorGeneration != at || !priorEligible) {
                        inputTotals?.contextReset()
                        kws.reset()
                        priorGeneration = at
                        detected = false
                    }
                    if (!detected) {
                        inputTotals?.fed(samples, count)
                        if (kws.accept(samples, count, inputTotals)) {
                            detected = true
                            main.post {
                                if (RobotManualCommandGuard.acceptsKeyword(mode == Mode.ARMED, at, generation)) keywordDetected()
                            }
                        }
                    }
                } else if (phase == Mode.COMMAND ||
                    (phase == Mode.HELD && bargeCaptureEnabled && bargeContext())) {
                    val barge = phase == Mode.HELD
                    if (queued.incrementAndGet() > MAX_PENDING) {
                        queued.decrementAndGet()
                        if (barge) {
                            // A gap invalidates the overlap candidate; fall back
                            // to tap interruption, without breaking playback.
                            main.post { if (at == generation) stopBargeCapture(notify = true) }
                            samples.fill(0)
                            continue
                        }
                        failureReason = Reason.BRIDGE_FAILED
                        throw IllegalStateException("PCM bridge stalled")
                    }
                    val pcm = ByteArray(count * 2)
                    for (i in 0 until count) {
                        pcm[i * 2] = samples[i].toByte()
                        pcm[i * 2 + 1] = (samples[i].toInt() shr 8).toByte()
                    }
                    main.post { if (barge) sendBargeFrame(at, pcm) else sendCommandFrame(at, pcm) }
                }
                priorEligible = true
                samples.fill(0)
            }
        } catch (_: Exception) {
            val reason = failureReason
            main.post { if (mode != Mode.STOPPING) requestStop(true, reason) }
        } catch (_: LinkageError) {
            val reason = failureReason
            main.post { if (mode != Mode.STOPPING) requestStop(true, reason) }
        } finally {
            samples.fill(0)
            try {
                if (record != null && route != null) record.removeOnRoutingChangedListener(route)
                if (Build.VERSION.SDK_INT >= 29 && record != null && recordCallback != null) {
                    record.unregisterAudioRecordingCallback(recordCallback)
                }
            } catch (_: RuntimeException) {}
            val hadRecorder = record != null
            val released = try { record?.release(); true } catch (_: RuntimeException) { false }
            recorder = null
            try { detector?.close() } catch (_: Exception) {}
            main.post {
                releaseVerified = released
                recorderOpenedForDiagnostics = hadRecorder
                if (!released) RobotLockWakeBridge.unsafeCapture = true
                failed = failed || !released
                WakeDiag.inputTotals(inputTotals)
                WakeDiag.emit(Event.RECORDER_RELEASE, when {
                    !hadRecorder -> Reason.NOT_OPENED
                    released -> Reason.RELEASED
                    else -> Reason.RELEASE_FAILED
                })
                workerStopped = true
                if (mode != Mode.STOPPING) requestStop(true, failureReason)
                else finishIfStopped()
            }
        }
    }

    private fun bargeContext(): Boolean =
        BuildConfig.DEBUG && RobotLockWakeBridge.activityVisible &&
            power.isInteractive && !keyguard.isKeyguardLocked &&
            (!RobotLockWakeBridge.communicationProbe || probePathReady)

    private fun stopBargeCapture(notify: Boolean = false) {
        val wasEnabled = bargeCaptureEnabled
        bargeCaptureEnabled = false
        val effect = bargeEcho
        bargeEcho = null
        try { effect?.release() } catch (_: RuntimeException) {}
        if (notify && wasEnabled) RobotLockWakeBridge.emit("bargeUnavailable")
    }

    private fun sendBargeFrame(at: Int, pcm: ByteArray) {
        val bridge = RobotLockWakeBridge.channel
        val valid = try {
            mode == Mode.HELD && at == generation && bargeCaptureEnabled &&
                bargeContext() && bridge != null && bargeEcho?.enabled == true &&
                bargeEcho?.hasControl() == true
        } catch (_: RuntimeException) { false }
        if (!valid) {
            if (mode == Mode.HELD && at == generation) stopBargeCapture(notify = true)
            pcm.fill(0)
            queued.decrementAndGet()
            return
        }
        try {
            bridge!!.invokeMethod("bargePcm", pcm, object : MethodChannel.Result {
                override fun success(result: Any?) { queued.decrementAndGet() }
                override fun error(code: String, message: String?, details: Any?) {
                    queued.decrementAndGet()
                    if (at == generation) stopBargeCapture(notify = true)
                }
                override fun notImplemented() {
                    queued.decrementAndGet()
                    if (at == generation) stopBargeCapture(notify = true)
                }
            })
        } catch (_: RuntimeException) {
            queued.decrementAndGet()
            if (at == generation) stopBargeCapture(notify = true)
        } finally { pcm.fill(0) }
    }

    private fun sendCommandFrame(at: Int, pcm: ByteArray) {
        val bridge = RobotLockWakeBridge.channel
        if (!RobotManualCommandGuard.acceptsFrame(mode == Mode.COMMAND, at, generation, allowedContext(), bridge != null)) {
            pcm.fill(0)
            queued.decrementAndGet()
            return
        }
        try {
            bridge!!.invokeMethod("pcm", pcm, object : MethodChannel.Result {
                override fun success(result: Any?) { queued.decrementAndGet() }
                override fun error(code: String, message: String?, details: Any?) {
                    queued.decrementAndGet()
                    requestStop(true, Reason.BRIDGE_FAILED)
                }
                override fun notImplemented() {
                    queued.decrementAndGet()
                    requestStop(true, Reason.BRIDGE_FAILED)
                }
            })
            WakeDiag.submitted(pcm.size)
        } catch (_: RuntimeException) {
            queued.decrementAndGet()
            requestStop(true, Reason.BRIDGE_FAILED)
        } finally {
            pcm.fill(0) // codec copied synchronously; app does not retain original bytes.
        }
    }

    private fun keywordDetected() {
        contextDenial()?.let { return requestStop(false, it) }
        WakeDiag.emit(Event.KEYWORD_ACCEPTED)
        transition(Mode.CUE)
        nextDeadline = SystemClock.elapsedRealtime() + 2000L
        var failureReason = Reason.FOREGROUND_FAILED
        try {
            foreground(true)
            failureReason = Reason.FOCUS_DENIED
            val gained = if (Build.VERSION.SDK_INT >= 26) {
                val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                    .setAudioAttributes(AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANT).build())
                    .setOnAudioFocusChangeListener(focusListener, main).build()
                cueFocus = focus
                audio.requestAudioFocus(focus)
            } else {
                @Suppress("DEPRECATION")
                audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            }
            check(gained == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
            failureReason = Reason.CUE_FAILED
            if (RobotLockWakeBridge.cueEnabled) tone = ToneGenerator(AudioManager.STREAM_MUSIC, 55).also {
                check(it.startTone(ToneGenerator.TONE_PROP_BEEP, 120))
            }
            WakeDiag.emit(Event.CUE_REQUESTED)
            main.postDelayed({
                if (mode != Mode.CUE) return@postDelayed
                releaseCue()
                contextDenial()?.let { return@postDelayed requestStop(false, it) }
                try {
                    foreground(false)
                    transition(Mode.COMMAND)
                    WakeDiag.commandStarted()
                    nextDeadline = SystemClock.elapsedRealtime() + COMMAND_MS
                    RobotLockWakeBridge.emit("keyword")
                } catch (_: RuntimeException) {
                    requestStop(true, Reason.FOREGROUND_FAILED)
                }
            }, CUE_MS)
        } catch (_: RuntimeException) {
            requestStop(true, failureReason)
        }
    }

    /** Main-thread transition: competing queued KWS callbacks lose by generation. */
    internal fun manualCommand(request: Long?): Boolean {
        if (!RobotManualCommandGuard.canOpen(request, mode == Mode.ARMED,
            RobotLockWakeBridge.requested, RobotLockWakeBridge.activityVisible,
            power.isInteractive, keyguard.isKeyguardLocked, RobotLockWakeBridge.channel != null,
            captureEligible, recorder != null)) return false
        contextDenial()?.let { requestStop(false, it); return false }
        return try {
            // No cue delay, focus change, recorder reopen, or queued pre-keyword PCM.
            // transition invalidates the in-flight read/KWS callback, at most one frame.
            foreground(false)
            transition(Mode.COMMAND)
            WakeDiag.commandStarted()
            nextDeadline = SystemClock.elapsedRealtime() + COMMAND_MS
            RobotLockWakeBridge.emit("manualCommand", request)
            true
        } catch (_: RuntimeException) {
            requestStop(true, Reason.FOREGROUND_FAILED)
            false
        }
    }

    internal fun hold(): Boolean {
        if (mode != Mode.COMMAND && mode != Mode.HELD) return false
        contextDenial()?.let {
            requestStop(false, it)
            return false
        }
        transition(Mode.HELD)
        nextDeadline = SystemClock.elapsedRealtime() + TURN_MS
        return try {
            foreground(true)
            WakeDiag.emit(Event.HELD)
            true
        } catch (_: RuntimeException) {
            requestStop(true, Reason.FOREGROUND_FAILED)
            false
        }
    }

    // Positive ACK certifies only that the AEC effect is enabled on this
    // AudioRecord session, not that speaker echo is adequately cancelled.
    internal fun holdBargeIn(): Boolean {
        if (!hold() || !bargeContext()) return false
        val session = recorder?.audioSessionId ?: return false
        return try {
            if (!AcousticEchoCanceler.isAvailable()) return false
            val effect = AcousticEchoCanceler.create(session) ?: return false
            bargeEcho = effect
            if (!effect.hasControl() ||
                effect.setEnabled(true) != AudioEffect.SUCCESS || !effect.enabled) {
                stopBargeCapture()
                false
            } else {
                recorder?.let { logProbeCapture(it, "capture_held") }
                if (!probeCaptureAecEffective()) {
                    probeLog("aec_path_unverified")
                    stopBargeCapture()
                    false
                } else {
                    bargeCaptureEnabled = true
                    true
                }
            }
        } catch (_: RuntimeException) {
            stopBargeCapture()
            false
        }
    }

    internal fun followup(waitMs: Long): Boolean {
        if (mode != Mode.HELD || waitMs !in listOf(5000L,10000L,15000L,30000L)) return false
        contextDenial()?.let { requestStop(false,it); return false }
        return try {
            foreground(false, following = true)
            transition(Mode.COMMAND)
            WakeDiag.commandStarted()
            nextDeadline = SystemClock.elapsedRealtime() + waitMs + 500L
            true
        } catch (_: RuntimeException) { requestStop(true,Reason.FOREGROUND_FAILED); false }
    }

    internal fun speechStarted(): Boolean {
        if (mode != Mode.COMMAND) return false
        contextDenial()?.let { requestStop(false,it); return false }
        nextDeadline = SystemClock.elapsedRealtime() + 16000L
        return true
    }

    internal fun rearm(): Boolean {
        if (mode != Mode.COMMAND && mode != Mode.HELD) return false
        contextDenial()?.let {
            requestStop(false, it)
            return false
        }
        return try {
            foreground(false)
            nextDeadline = Long.MAX_VALUE
            transition(Mode.ARMED)
            WakeDiag.emit(Event.REARMED)
            true
        } catch (_: RuntimeException) {
            requestStop(true, Reason.FOREGROUND_FAILED)
            false
        }
    }

    private fun releaseCue() {
        try { tone?.release() } catch (_: RuntimeException) {}
        tone = null
        try {
            if (Build.VERSION.SDK_INT >= 26) cueFocus?.let { audio.abandonAudioFocusRequest(it) }
            else {
                @Suppress("DEPRECATION")
                audio.abandonAudioFocus(focusListener)
            }
        } catch (_: RuntimeException) {}
        cueFocus = null
    }

    internal fun requestStop(error: Boolean, reason: Reason, result: MethodChannel.Result? = null) {
        if (finished) {
            result?.success(releaseVerified)
            return
        }
        result?.let { stopWaiters.add(it) }
        failed = failed || error
        RobotLockWakeBridge.requested = false
        if (mode == Mode.STOPPING) return
        WakeDiag.emit(Event.STOP_REQUESTED, reason)
        transition(Mode.STOPPING)
        closeProbeRoute()
        main.removeCallbacks(watchdog)
        releaseCue()
        val source = recorder
        if (source != null) {
            platformStopFinished = false
            Thread({
                try { source.stop() } catch (_: RuntimeException) {}
                main.post {
                    platformStopFinished = true
                    finishIfStopped()
                }
            }, "RobotAI-HeyRobot-stop").start()
        }
        finishIfStopped()
    }

    private fun finishIfStopped() {
        if (finished || !platformStopFinished || (worker != null && !workerStopped)) return
        finished = true
        closeProbeRoute()
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        if (RobotLockWakeBridge.owner === this) RobotLockWakeBridge.owner = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        WakeDiag.finish(when {
            !releaseVerified -> Reason.RELEASE_FAILED
            !recorderOpenedForDiagnostics -> Reason.NO_ACTIVE_RECORDER
            else -> Reason.RELEASED
        })
        RobotLockWakeBridge.emit("state", if (failed) "error" else "off")
        stopWaiters.forEach { it.success(releaseVerified) }
        stopWaiters.clear()
        if (!serviceDestroyed) stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        requestStop(false, Reason.TASK_REMOVED)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        serviceDestroyed = true
        requestStop(false, Reason.SERVICE_DESTROYED)
        super.onDestroy()
    }
}
