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
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRouting
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel

/** Process-local bridge. The foreground Activity must explicitly start it. */
internal object RobotLockWakeBridge {
    var channel: MethodChannel? = null
    @Volatile var activityVisible = false
    var requested = false
    var unsafeCapture = false
    var owner: RobotLockWakeService? = null

    fun start(context: Context): Boolean {
        if (unsafeCapture || !activityVisible || channel == null || requested || owner != null ||
            !RobotLockWakeService.canArm(context)) return false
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
            emit("state", "error")
            false
        }
    }

    fun stop(context: Context, result: MethodChannel.Result? = null) {
        requested = false
        val service = owner
        if (service != null) service.requestStop(false, result)
        else {
            context.stopService(Intent(context, RobotLockWakeService::class.java))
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

        internal fun canArm(context: Context): Boolean {
            if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                PackageManager.PERMISSION_GRANTED) return false
            if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED) return false
            val nm = context.getSystemService(NotificationManager::class.java)
            if (!nm.areNotificationsEnabled()) return false
            return Build.VERSION.SDK_INT < 26 ||
                nm.getNotificationChannel(CH)?.importance != NotificationManager.IMPORTANCE_NONE
        }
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
    private var platformStopFinished = true
    private var serviceDestroyed = false
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0 && mode == Mode.CUE) requestStop(true)
    }
    internal val state: String get() = mode.label

    private val watchdog = object : Runnable {
        override fun run() {
            if (mode == Mode.STOPPING) return
            val now = SystemClock.elapsedRealtime()
            if (!canArm(this@RobotLockWakeService) || RobotLockWakeBridge.channel == null ||
                audio.isMicrophoneMute || now >= armedUntil) {
                requestStop(true)
                return
            }
            if (now >= nextDeadline) {
                if (mode == Mode.COMMAND) {
                    transition(Mode.HELD)
                    nextDeadline = now + TURN_MS
                    RobotLockWakeBridge.emit("commandExpired")
                } else {
                    requestStop(true)
                    return
                }
            }
            captureEligible = allowedContext()
            if (captureEligible) {
                outsideContextSince = 0L
            } else {
                // Android may pause the Activity just before keyguard or
                // screen-off is observable. Discard audio during this grace;
                // don't keep a mic alive in another unlocked app.
                if (outsideContextSince == 0L) outsideContextSince = now
                if ((mode != Mode.ARMED && mode != Mode.STARTING) ||
                    now - outsideContextSince >= 1500L) {
                    requestStop(false)
                    return
                }
            }
            main.postDelayed(this, 200)
        }
    }

    private fun allowedContext(): Boolean =
        RobotLockWakeBridge.activityVisible || !power.isInteractive || keyguard.isKeyguardLocked

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            requestStop(false)
            return START_NOT_STICKY
        }
        if (worker != null) return START_NOT_STICKY
        if (intent?.action != START || !RobotLockWakeBridge.requested ||
            !RobotLockWakeBridge.activityVisible || RobotLockWakeBridge.owner != null ||
            !canArm(this)) {
            RobotLockWakeBridge.requested = false
            RobotLockWakeBridge.emit("state", "error")
            stopSelf()
            return START_NOT_STICKY
        }
        RobotLockWakeBridge.owner = this
        try {
            foreground(false)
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
            requestStop(true)
        }
        return START_NOT_STICKY
    }

    private fun foreground(withPlayback: Boolean) {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(
                CH, "Hey Robot đang bật", NotificationManager.IMPORTANCE_LOW))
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
            .setContentTitle("Hey Robot đang bật")
            .setContentText("Mic chờ câu gọi tối đa 10 phút. Chạm Dừng mic.")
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
        try {
            detector = RobotKeywordDetector(this)
            if (mode == Mode.STOPPING || !canArm(this)) return
            val minimum = AudioRecord.getMinBufferSize(RATE,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            check(minimum > 0)
            record = AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.MIC)
                .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setBufferSizeInBytes(maxOf(minimum, FRAME * 2 * 4)).build()
            val localRecord = record
            recorder = localRecord
            check(localRecord.state == AudioRecord.STATE_INITIALIZED)
            if (mode == Mode.STOPPING || !canArm(this)) return
            localRecord.startRecording()
            check(localRecord.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            var routeId = localRecord.routedDevice?.id
            route = AudioRouting.OnRoutingChangedListener {
                val id = localRecord.routedDevice?.id
                if (routeId != null && routeId != id && mode != Mode.STOPPING) {
                    requestStop(false)
                }
                routeId = id
            }
            localRecord.addOnRoutingChangedListener(route, main)
            if (Build.VERSION.SDK_INT >= 29) {
                recordCallback = object : AudioManager.AudioRecordingCallback() {
                    override fun onRecordingConfigChanged(configs: MutableList<android.media.AudioRecordingConfiguration>) {
                        if (configs.any { it.isClientSilenced } && mode != Mode.STOPPING) {
                            requestStop(true)
                        }
                    }
                }
                localRecord.registerAudioRecordingCallback({ command -> main.post(command) }, recordCallback)
            }
            main.post {
                if (mode == Mode.STARTING) {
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
                val count = localRecord.read(samples, 0, FRAME, AudioRecord.READ_BLOCKING)
                if (mode == Mode.STOPPING) break
                check(count > 0)
                if (at != generation || phase != mode || !eligible || !captureEligible) {
                    priorEligible = false
                    samples.fill(0)
                    continue
                }
                if (phase == Mode.ARMED) {
                    if (priorGeneration != at || !priorEligible) {
                        detector.reset()
                        priorGeneration = at
                        detected = false
                    }
                    if (!detected && detector.accept(samples, count)) {
                        detected = true
                        main.post {
                            if (mode == Mode.ARMED && generation == at) keywordDetected()
                        }
                    }
                } else if (phase == Mode.COMMAND) {
                    if (queued.incrementAndGet() > MAX_PENDING) {
                        queued.decrementAndGet()
                        throw IllegalStateException("PCM bridge stalled")
                    }
                    val pcm = ByteArray(count * 2)
                    for (i in 0 until count) {
                        pcm[i * 2] = samples[i].toByte()
                        pcm[i * 2 + 1] = (samples[i].toInt() shr 8).toByte()
                    }
                    main.post { sendCommandFrame(at, pcm) }
                }
                priorEligible = true
                samples.fill(0)
            }
        } catch (_: Exception) {
            main.post { if (mode != Mode.STOPPING) requestStop(true) }
        } catch (_: LinkageError) {
            main.post { if (mode != Mode.STOPPING) requestStop(true) }
        } finally {
            samples.fill(0)
            try {
                if (record != null && route != null) record.removeOnRoutingChangedListener(route)
                if (Build.VERSION.SDK_INT >= 29 && record != null && recordCallback != null) {
                    record.unregisterAudioRecordingCallback(recordCallback)
                }
            } catch (_: RuntimeException) {}
            val released = try { record?.release(); true } catch (_: RuntimeException) { false }
            recorder = null
            try { detector?.close() } catch (_: Exception) {}
            main.post {
                workerStopped = true
                releaseVerified = released
                if (!released) RobotLockWakeBridge.unsafeCapture = true
                failed = failed || !released
                if (mode != Mode.STOPPING) requestStop(true)
                else finishIfStopped()
            }
        }
    }

    private fun sendCommandFrame(at: Int, pcm: ByteArray) {
        val bridge = RobotLockWakeBridge.channel
        if (mode != Mode.COMMAND || generation != at || !allowedContext() || bridge == null) {
            pcm.fill(0)
            queued.decrementAndGet()
            return
        }
        try {
            bridge.invokeMethod("pcm", pcm, object : MethodChannel.Result {
                override fun success(result: Any?) { queued.decrementAndGet() }
                override fun error(code: String, message: String?, details: Any?) {
                    queued.decrementAndGet()
                    requestStop(true)
                }
                override fun notImplemented() {
                    queued.decrementAndGet()
                    requestStop(true)
                }
            })
        } catch (_: RuntimeException) {
            queued.decrementAndGet()
            requestStop(true)
        } finally {
            pcm.fill(0) // codec copied synchronously; app does not retain original bytes.
        }
    }

    private fun keywordDetected() {
        if (!allowedContext() || !canArm(this)) return requestStop(false)
        transition(Mode.CUE)
        nextDeadline = SystemClock.elapsedRealtime() + 2000L
        try {
            foreground(true)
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
            tone = ToneGenerator(AudioManager.STREAM_MUSIC, 55).also {
                check(it.startTone(ToneGenerator.TONE_PROP_BEEP, 120))
            }
            main.postDelayed({
                if (mode != Mode.CUE) return@postDelayed
                releaseCue()
                if (!allowedContext() || !canArm(this)) return@postDelayed requestStop(false)
                try {
                    foreground(false)
                    transition(Mode.COMMAND)
                    nextDeadline = SystemClock.elapsedRealtime() + COMMAND_MS
                    RobotLockWakeBridge.emit("keyword")
                } catch (_: RuntimeException) {
                    requestStop(true)
                }
            }, CUE_MS)
        } catch (_: RuntimeException) {
            requestStop(true)
        }
    }

    internal fun hold(): Boolean {
        if (mode != Mode.COMMAND && mode != Mode.HELD) return false
        if (!allowedContext() || !canArm(this)) {
            requestStop(false)
            return false
        }
        transition(Mode.HELD)
        nextDeadline = SystemClock.elapsedRealtime() + TURN_MS
        return try {
            foreground(true)
            true
        } catch (_: RuntimeException) {
            requestStop(true)
            false
        }
    }

    internal fun rearm(): Boolean {
        if (mode != Mode.COMMAND && mode != Mode.HELD) return false
        if (!allowedContext() || !canArm(this)) {
            requestStop(false)
            return false
        }
        return try {
            foreground(false)
            nextDeadline = Long.MAX_VALUE
            transition(Mode.ARMED)
            true
        } catch (_: RuntimeException) {
            requestStop(true)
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

    internal fun requestStop(error: Boolean, result: MethodChannel.Result? = null) {
        if (finished) {
            result?.success(releaseVerified)
            return
        }
        result?.let { stopWaiters.add(it) }
        failed = failed || error
        RobotLockWakeBridge.requested = false
        if (mode == Mode.STOPPING) return
        transition(Mode.STOPPING)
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
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        if (RobotLockWakeBridge.owner === this) RobotLockWakeBridge.owner = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        RobotLockWakeBridge.emit("state", if (failed) "error" else "off")
        stopWaiters.forEach { it.success(releaseVerified) }
        stopWaiters.clear()
        if (!serviceDestroyed) stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        requestStop(false)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        serviceDestroyed = true
        requestStop(false)
        super.onDestroy()
    }
}
