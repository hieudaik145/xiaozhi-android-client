package com.lhht.ai_assistant.lockwake

/**
 * Debug-only instance confined to the capture worker. Counts coarse RMS
 * buckets, not speech; never stores samples, energies or frame timestamps.
 */
internal class RobotLockWakeInputTotals {
    private val totals = IntArray(10)

    fun discarded() = increment(0)

    fun fed(pcm: ShortArray, count: Int) {
        if (count == 0) return
        var squares = 0L
        repeat(count) {
            val value = pcm[it].toInt()
            squares += value * value.toLong()
        }
        // RMS at 180 PCM units is approximately -45 dBFS. This is a neutral
        // diagnostic split; it is not calibrated mic sensitivity or VAD.
        val bucket = when {
            squares == 0L -> 2
            squares < 180L * 180 * count -> 3
            else -> 4
        }
        increment(1)
        increment(bucket)
    }

    fun decoded() = increment(5)
    fun result(accepted: Boolean) = increment(if (accepted) 6 else 7)
    fun timedReset() = increment(8)
    fun contextReset() = increment(9)

    /** Numeric fields are a fixed allowlist, in the same order as the runbook. */
    fun summary(): String = LABELS.indices.joinToString(" ") { i -> "${LABELS[i]}=${totals[i]}" }

    private fun increment(bucket: Int) {
        if (totals[bucket] < LIMIT) totals[bucket]++
    }

    private companion object {
        const val LIMIT = 65_535
        val LABELS = arrayOf(
            "context_drops", "kws_chunks", "zero_chunks", "quiet_chunks", "signal_chunks",
            "decode_steps", "target_hits", "other_hits", "timed_resets", "context_resets",
        )
    }
}
