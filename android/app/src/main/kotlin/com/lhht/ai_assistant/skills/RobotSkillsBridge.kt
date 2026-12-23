package com.lhht.ai_assistant.skills

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.*
import android.net.Uri
import android.os.*
import android.provider.AlarmClock
import android.provider.MediaStore
import android.speech.*
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.AtomicFile
import com.lhht.ai_assistant.lockwake.RobotLockWakeBridge
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.util.Locale
import kotlin.math.PI
import kotlin.math.sin

/** Typed local-only bridge. No reflection, arbitrary URLs, shell, or cloud ASR. */
internal class RobotSkillsBridge(private val activity: Activity, private val channel: MethodChannel) {
    private val main = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var pending: MethodChannel.Result? = null
    private var generation = 0
    private var timeout: Runnable? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var track: AudioTrack? = null
    private var steps: SensorEventListener? = null
    private var stepsBase: Float? = null
    private var stepCount = 0
    private val sensors get() = activity.getSystemService(SensorManager::class.java)
    private val audio get() = activity.getSystemService(AudioManager::class.java)
    private val file get() = AtomicFile(File(activity.noBackupFilesDir, "robotai-skills-v1.json"))
    private var focus: AudioFocusRequest? = null
    private var legacyFocus: AudioManager.OnAudioFocusChangeListener? = null
    private var speechGeneration = 0
    private var playbackGeneration = 0
    private var pendingSpeech: MethodChannel.Result? = null
    private var speechTimeout: Runnable? = null
    private var playbackTimeout: Runnable? = null
    private var destroyed = false

    companion object {
        // Main-thread confined. Survives Activity recreation until destroy confirms stop.
        var activeOwner: RobotSkillsBridge? = null
            private set
        val microphoneBusy get() = activeOwner != null
    }

    private fun foreground() = !destroyed && activity.hasWindowFocus() && RobotLockWakeBridge.activityVisible
    private fun released() = activeOwner == null && !RobotLockWakeBridge.unsafeCapture
    private fun releaseState(state: String) = mapOf("state" to state, "released" to released())
    private fun captureAllowed() = foreground() && !RobotLockWakeBridge.requested &&
        RobotLockWakeBridge.owner == null && !RobotLockWakeBridge.unsafeCapture

    fun handle(method: String, args: Any?, result: MethodChannel.Result) {
        try {
            when (method) {
                "listen" -> listen(result)
                "stop" -> { stop(); result.success(released()) }
                "speak" -> speak(args, result)
                "load" -> {
                    result.success(try {
                        file.openRead().use {
                            // openRead also restores the AtomicFile backup after interrupted writes.
                            require(it.available() <= 160_000); it.readBytes().toString(Charsets.UTF_8)
                        }
                    } catch (e: FileNotFoundException) {
                        if (file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()) throw e
                        ""
                    })
                }
                "save" -> {
                    require(args is String && args.toByteArray(Charsets.UTF_8).size <= 160_000)
                    // Shape validation in Dart; preserve bytes atomically, no user-selectable path.
                    val stream = file.startWrite()
                    try { stream.write(args.toByteArray(Charsets.UTF_8)); file.finishWrite(stream) }
                    catch (e: Exception) { file.failWrite(stream); throw e }
                    result.success(true)
                }
                "battery" -> {
                    val level = activity.getSystemService(BatteryManager::class.java)
                        .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                    result.success(if (level in 0..100) level else -1)
                }
                "volume" -> {
                    check(foreground())
                    require(args in listOf("up", "down", "mute"))
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val before = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
                    val target = when(args) { "up" -> minOf(max, before+1); "down" -> maxOf(0,before-1); else -> 0 }
                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, target, AudioManager.FLAG_SHOW_UI)
                    result.success(if (max > 0) audio.getStreamVolume(AudioManager.STREAM_MUSIC) * 100 / max else 0)
                }
                "timer" -> {
                    require(args is Int && args in 1..86400)
                    result.success(open(Intent(AlarmClock.ACTION_SET_TIMER).putExtra(AlarmClock.EXTRA_LENGTH,args)
                        .putExtra(AlarmClock.EXTRA_MESSAGE,"RobotAI").putExtra(AlarmClock.EXTRA_SKIP_UI,false)))
                }
                "alarm" -> {
                    require(args is Map<*, *> && args.keys == setOf("hour","minute"))
                    val h = args["hour"]; val m = args["minute"]
                    require(h is Int && h in 0..23 && m is Int && m in 0..59)
                    result.success(open(Intent(AlarmClock.ACTION_SET_ALARM).putExtra(AlarmClock.EXTRA_HOUR,h)
                        .putExtra(AlarmClock.EXTRA_MINUTES,m).putExtra(AlarmClock.EXTRA_MESSAGE,"RobotAI")
                        .putExtra(AlarmClock.EXTRA_SKIP_UI,false)))
                }
                "maps" -> {
                    require(args is String && args.isNotBlank() && args.length <= 160 &&
                        args.none { it in ":/\\<>" })
                    result.success(open(Intent(Intent.ACTION_VIEW,Uri.parse("geo:0,0?q=" + Uri.encode(args)))))
                }
                "camera" -> result.success(open(Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)))
                "photos" -> result.success(open(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_GALLERY)))
                "music" -> result.success(open(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_MUSIC)))
                "updates" -> result.success(open(Intent(Intent.ACTION_VIEW,
                    Uri.parse("https://github.com/hieudaik145/xiaozhi-android-client/releases"))))
                "stepsStart" -> result.success(startSteps())
                "stepsStop" -> { stopSteps(); result.success(true) }
                "melody" -> { check(foreground()); result.success(melody()) }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            if(method=="melody") stopPlayback()
            result.error("skill_unavailable", "Không thực hiện được thao tác tại máy.", null) }
    }

    private fun open(intent: Intent): Boolean {
        if (!foreground()) return false
        return try { activity.startActivity(intent); true } catch (_: Exception) { false }
    }

    private fun releaseRecognizer() {
        timeout?.let { main.removeCallbacks(it) }; timeout = null
        val r = recognizer
        var safe = true
        try { r?.cancel() } catch (_: Exception) {}
        try { r?.destroy() } catch (_: Exception) { safe = false }
        if (safe) {
            recognizer = null
            if(activeOwner === this) activeOwner = null
        }
        if (!safe) RobotLockWakeBridge.unsafeCapture = true
    }

    private fun finish(value: Map<String, Any?>) {
        val r = pending; pending = null
        generation++
        releaseRecognizer()
        r?.success(value + ("released" to released()))
    }

    @Suppress("NewApi")
    private fun listen(result: MethodChannel.Result) {
        if (!captureAllowed() || microphoneBusy ||
            activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            result.success(releaseState("unavailable")); return
        }
        if (Build.VERSION.SDK_INT < 33 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
            result.success(releaseState("no_offline_vi")); return
        }
        cancelSpeech()
        stopPlayback()
        activeOwner = this
        pending = result
        val g = ++generation
        var listeningStarted = false
        try {
            val r = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            recognizer = r
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE,"vi-VN")
                .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS,1)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS,false)
            r.setRecognitionListener(object: RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    if (g == generation && foreground()) channel.invokeMethod("listening",null)
                }
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {} // Never retained.
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
                override fun onError(error: Int) {
                    if(g == generation) finish(mapOf("state" to "not_recognized"))
                }
                override fun onResults(results: Bundle?) {
                    if(g != generation) return
                    if(!captureAllowed()) { finish(mapOf("state" to "cancelled")); return }
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    val score = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)?.firstOrNull()
                    finish(mapOf("state" to "result", "text" to text?.take(1500),
                        "confidence" to score?.takeIf { it.isFinite() && it in 0f..1f }?.toDouble()))
                }
            })
            timeout = Runnable { if(g == generation) finish(mapOf("state" to "timeout")) }
                .also { main.postDelayed(it,15000) }
            r.checkRecognitionSupport(intent, activity.mainExecutor, object: RecognitionSupportCallback {
                override fun onSupportResult(support: RecognitionSupport) {
                    if(g != generation || listeningStarted) return
                    if(!captureAllowed()) { finish(mapOf("state" to "cancelled")); return }
                    val installed = support.installedOnDeviceLanguages.any {
                        val locale = Locale.forLanguageTag(it.replace('_','-'))
                        locale.language == "vi" && (locale.country.isEmpty() || locale.country == "VN")
                    }
                    if(!installed) { finish(mapOf("state" to "no_offline_vi")); return }
                    try { listeningStarted=true; r.startListening(intent) }
                    catch(_: Exception) { finish(mapOf("state" to "unavailable")) }
                }
                override fun onError(error: Int) {
                    if(g == generation) finish(mapOf("state" to "no_offline_vi"))
                }
            })
        } catch(_: Exception) { finish(mapOf("state" to "unavailable")) }
    }

    private fun acquirePlayback(contentType: Int): Boolean {
        stopPlayback()
        // Late focus callbacks from an abandoned request must not cancel a new one.
        val epoch = ++playbackGeneration
        val listener = AudioManager.OnAudioFocusChangeListener { change ->
            main.post { if(change < 0 && epoch == playbackGeneration) stopPlayback() }
        }
        val request = if(Build.VERSION.SDK_INT >= 26) {
            AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(contentType).build())
                .setOnAudioFocusChangeListener(listener,main).build()
        } else null
        val ok = if(request != null) audio.requestAudioFocus(request) else
            audio.requestAudioFocus(listener,AudioManager.STREAM_MUSIC,AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        if(ok != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus=request
        if(request == null) legacyFocus=listener
        return true
    }

    private fun finishSpeech(success: Boolean) {
        speechTimeout?.let(main::removeCallbacks); speechTimeout=null
        val result=pendingSpeech; pendingSpeech=null
        result?.success(success)
    }

    private fun cancelSpeech() {
        speechGeneration++
        finishSpeech(false)
        // A partially initialized TTS object must not prevent a later explicit retry.
        if(!ttsReady) {
            try { tts?.shutdown() } catch(_: Exception) {}
            tts=null
        }
    }

    private fun speak(args: Any?, result: MethodChannel.Result) {
        require(args is String && args.isNotBlank() && args.length <= 1000)
        if(!captureAllowed() || microphoneBusy || pendingSpeech != null) { result.success(false); return }
        val epoch = ++speechGeneration
        pendingSpeech=result
        fun emit() {
            if(epoch != speechGeneration || pendingSpeech == null) return
            try {
                val engine=tts
                val voice=engine?.voices?.firstOrNull {
                    it.locale.language == "vi" &&
                        (it.locale.country.isEmpty() || it.locale.country == "VN") &&
                        !it.isNetworkConnectionRequired && it.features?.contains("notInstalled") != true
                }
                if(!captureAllowed() || microphoneBusy || engine == null || voice == null || !ttsReady ||
                    engine.setVoice(voice) != TextToSpeech.SUCCESS ||
                    engine.voice?.isNetworkConnectionRequired != false ||
                    engine.voice?.name != voice.name ||
                    !acquirePlayback(AudioAttributes.CONTENT_TYPE_SPEECH)) {
                    finishSpeech(false); return
                }
                val playEpoch=playbackGeneration
                val utterance="robotai-local-$playEpoch"
                fun completed(id: String?) {
                    main.post { if(id==utterance && playEpoch==playbackGeneration) stopPlayback() }
                }
                val listener=object: UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) = completed(utteranceId)
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) = completed(utteranceId)
                    override fun onStop(utteranceId: String?, interrupted: Boolean) = completed(utteranceId)
                }
                val accepted=engine.setOnUtteranceProgressListener(listener)==TextToSpeech.SUCCESS &&
                    engine.speak(args,TextToSpeech.QUEUE_FLUSH,null,utterance)==TextToSpeech.SUCCESS
                if(!accepted) stopPlayback()
                else playbackTimeout=Runnable { if(playEpoch==playbackGeneration) stopPlayback() }
                    .also { main.postDelayed(it,120_000) }
                // A successful queue result is not proof that the engine has emitted audio.
                finishSpeech(accepted)
            } catch(_: Exception) { stopPlayback(); finishSpeech(false) }
        }
        if(ttsReady && tts != null) { emit(); return }
        speechTimeout=Runnable {
            if(epoch==speechGeneration) cancelSpeech()
        }.also { main.postDelayed(it,5_000) }
        try {
            tts = TextToSpeech(activity.applicationContext) { code ->
                main.post {
                    if(epoch != speechGeneration || pendingSpeech == null) return@post
                    ttsReady = code == TextToSpeech.SUCCESS
                    if(ttsReady) emit() else cancelSpeech()
                }
            }
        } catch(_: Exception) { cancelSpeech() }
    }

    private fun melody(): Boolean {
        cancelSpeech()
        if(!captureAllowed() || microphoneBusy || !acquirePlayback(AudioAttributes.CONTENT_TYPE_MUSIC)) return false
        val rate=16000; val seconds=3; val pcm=ShortArray(rate*seconds)
        val notes=doubleArrayOf(440.0,554.37,659.25,554.37,493.88,587.33,739.99,659.25)
        for(i in pcm.indices) {
            val segment = i * notes.size / pcm.size
            val within=(i % (pcm.size / notes.size)).toDouble()/(pcm.size / notes.size)
            val envelope=sin(PI*within)
            pcm[i]=(sin(2*PI*notes[segment]*i/rate)*envelope*2500).toInt().toShort()
        }
        val t=AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
            .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(pcm.size*2).build()
        track=t
        val n=t.write(pcm,0,pcm.size);pcm.fill(0)
        if(n != rate*seconds){stopPlayback();return false}
        t.play()
        playbackTimeout=Runnable { if(track === t) stopPlayback() }
            .also { main.postDelayed(it,3300) }
        return true
    }

    private fun stopPlayback() {
        playbackGeneration++
        playbackTimeout?.let(main::removeCallbacks); playbackTimeout=null
        try { tts?.stop() } catch(_: Exception) {}
        val oldTrack=track; track=null
        try { oldTrack?.stop() } catch(_: Exception) {}
        try { oldTrack?.release() } catch(_: Exception) {}
        try { if(Build.VERSION.SDK_INT >= 26) focus?.let { audio.abandonAudioFocusRequest(it) } } catch(_: Exception) {}
        focus=null
        try { legacyFocus?.let { audio.abandonAudioFocus(it) } } catch(_: Exception) {}
        legacyFocus=null
    }

    private fun startSteps(): Boolean {
        if(!foreground()) return false
        if(Build.VERSION.SDK_INT >= 29 && activity.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION)
            != PackageManager.PERMISSION_GRANTED) return false
        stopSteps()
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_STEP_COUNTER) ?: return false
        stepsBase=null; stepCount=0
        val listener=object: SensorEventListener {
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            override fun onSensorChanged(event: SensorEvent) {
                if(steps !== this) return
                if(!foreground()) {stopSteps();return}
                val value=event.values.firstOrNull() ?: return
                if(!value.isFinite() || value < 0) return
                if(stepsBase == null || value < stepsBase!!) stepsBase=value
                stepCount=maxOf(0,(value-stepsBase!!).toInt())
                channel.invokeMethod("steps",stepCount)
            }
        }
        if(!sensors.registerListener(listener,sensor,SensorManager.SENSOR_DELAY_NORMAL))return false
        steps=listener
        channel.invokeMethod("steps",0)
        return true
    }
    private fun stopSteps() {
        val old=steps; steps=null
        try { old?.let { sensors.unregisterListener(it) } } catch(_: Exception) {}
    }
    fun stop() {
        cancelSpeech()
        generation++
        val r=pending; pending=null
        releaseRecognizer(); stopPlayback(); stopSteps()
        r?.success(releaseState("cancelled"))
    }
    fun destroy() {
        destroyed=true
        stop()
        try { tts?.shutdown() } catch(_: Exception) {}
        tts=null; ttsReady=false
    }
}