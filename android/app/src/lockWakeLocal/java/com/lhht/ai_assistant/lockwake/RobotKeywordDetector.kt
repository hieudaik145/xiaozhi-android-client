package com.lhht.ai_assistant.lockwake

import android.content.Context
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.KeywordSpotter
import com.k2fsa.sherpa.onnx.KeywordSpotterConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineStream
import com.k2fsa.sherpa.onnx.OnlineTransducerModelConfig

/**
 * On-device, English *keyword spotting*, not open-ended speech recognition.
 * No audio, label, or token is retained outside this one service-owned instance.
 * Start/accept/reset/close belong on the microphone worker, never the UI thread.
 */
internal class RobotKeywordDetector(context: Context) : AutoCloseable {
    private val spotter = KeywordSpotter(
        assetManager = context.assets,
        config = KeywordSpotterConfig(
            featConfig = FeatureConfig(sampleRate = SAMPLE_RATE, featureDim = 80, dither = 0f),
            modelConfig = OnlineModelConfig(
                transducer = OnlineTransducerModelConfig(
                    encoder = "$ASSETS/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                    decoder = "$ASSETS/decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                    joiner = "$ASSETS/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                ),
                tokens = "$ASSETS/tokens.txt",
                provider = "cpu",
                numThreads = 1,
                debug = false,
                modelType = "zipformer2",
            ),
            keywordsFile = "$ASSETS/keywords.txt",
            maxActivePaths = ACTIVE_PATHS,
            keywordsScore = 1.0f,
            keywordsThreshold = 0.45f,
            numTrailingBlanks = 2,
        ),
    )

    private var stream: OnlineStream? = try {
        newStream()
    } catch (error: Throwable) {
        spotter.release()
        throw error
    }
    private val frame = FloatArray(FRAME_SAMPLES)
    private var consumed = 0
    private var remaining = 0
    private var closed = false

    @Synchronized
    fun accept(pcm: ShortArray, samples: Int, totals: RobotLockWakeInputTotals? = null): Boolean {
        if (closed) return false
        require(samples in 0..minOf(pcm.size, MAX_CALL_SAMPLES))
        for (i in 0 until samples) {
            frame[remaining++] = pcm[i] / 32768.0f
            if (remaining != FRAME_SAMPLES) continue
            remaining = 0
            val current = checkNotNull(stream)
            try {
                current.acceptWaveform(frame, SAMPLE_RATE)
            } finally {
                frame.fill(0f)
            }
            consumed += FRAME_SAMPLES
            var steps = 0
            while (spotter.isReady(current)) {
                check(++steps <= MAX_DECODE_STEPS) { "Keyword detector did not advance" }
                spotter.decode(current)
                totals?.decoded()
                val hit = spotter.getResult(current).keyword
                if (hit.isNotEmpty()) {
                    // A competitor can stop a false wake but cannot trigger
                    // capture. Discard all buffered pre-trigger input.
                    val accepted = hit == WAKE_LABEL
                    totals?.result(accepted)
                    reset()
                    return accepted
                }
            }
            // Bound any accumulated front-end state in RAM. This reset can
            // miss a phrase crossing the boundary; the caller can retry.
            if (consumed >= MAX_STREAM_SAMPLES) {
                totals?.timedReset()
                reset()
            }
        }
        return false
    }

    @Synchronized
    fun reset() {
        if (closed) return
        frame.fill(0f)
        consumed = 0
        remaining = 0
        stream?.release()
        stream = null
        stream = newStream()
    }

    @Synchronized
    override fun close() {
        if (closed) return
        closed = true
        frame.fill(0f)
        remaining = 0
        consumed = 0
        try {
            stream?.release()
        } finally {
            stream = null
            spotter.release()
        }
    }

    private fun newStream(): OnlineStream =
        spotter.createStream().also {
            check(it.ptr != 0L) { "Unable to start keyword stream" }
        }

    private companion object {
        const val ASSETS = "robot-keyword-en"
        const val WAKE_LABEL = "HEY_ROBOT"
        const val SAMPLE_RATE = 16_000
        const val FRAME_SAMPLES = 320
        const val MAX_CALL_SAMPLES = 16_000
        const val MAX_DECODE_STEPS = 8
        const val MAX_STREAM_SAMPLES = SAMPLE_RATE * 30
        const val ACTIVE_PATHS = 8
    }
}
