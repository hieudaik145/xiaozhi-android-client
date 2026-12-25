package com.lhht.ai_assistant.lockwake

import android.content.Context

/** Clean checkout/profile: never create a detector or open a microphone. */
@Suppress("UNUSED_PARAMETER")
internal class RobotKeywordDetector(context: Context) : AutoCloseable {
    init { throw IllegalStateException("Local keyword detector not prepared") }
    fun accept(pcm: ShortArray, samples: Int, totals: RobotLockWakeInputTotals? = null): Boolean = false
    fun reset() = Unit
    override fun close() = Unit
}
