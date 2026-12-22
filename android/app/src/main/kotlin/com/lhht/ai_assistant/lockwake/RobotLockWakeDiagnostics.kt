package com.lhht.ai_assistant.lockwake

import android.os.SystemClock
import android.util.Log
import com.lhht.ai_assistant.BuildConfig

/** Main-thread only; all fields are numeric or closed enums. No capture data enters this sink. */
internal object RobotLockWakeDiagnostics {
    enum class Event {
        START_REJECTED, START_REQUESTED, SERVICE_START, RECORDER_READY,
        CONTEXT_ALLOWED, CONTEXT_SUSPENDED, KEYWORD_ACCEPTED, CUE_REQUESTED,
        COMMAND_OPEN, COMMAND_EXPIRED, COMMAND_PCM_TOTAL, HELD, REARMED,
        STOP_REQUESTED, ARMED_INPUT_TOTAL, RECORDER_RELEASE, STOP_FINISHED,
    }

    enum class Reason {
        ALREADY_ACTIVE, CAPTURE_UNCERTAIN, INVALID_CONTEXT, BRIDGE_UNAVAILABLE,
        MIC_PERMISSION, NOTIFICATION_PERMISSION, NOTIFICATION_UNAVAILABLE,
        START_FAILED, INVALID_START, FOREGROUND_FAILED, MIC_MUTED, ARM_TIMEOUT,
        START_TIMEOUT, CUE_TIMEOUT, TURN_TIMEOUT, WATCHDOG_TIMEOUT,
        USER_OR_APP_STOP, NOTIFICATION_STOP, FOCUS_LOST, FOCUS_DENIED, CUE_FAILED,
        ROUTE_CHANGED, MIC_SILENCED, MODEL_FAILED, RECORDER_FAILED, BRIDGE_FAILED,
        CAPTURE_ENDED, TASK_REMOVED, SERVICE_DESTROYED,
        RELEASED, RELEASE_FAILED, NOT_OPENED, NO_ACTIVE_RECORDER,
    }

    private var startedAt: Long? = null
    private var commandOpen = false
    private var chunks = 0
    private var bytes = 0

    fun begin() {
        if (!BuildConfig.DEBUG) return
        startedAt = SystemClock.elapsedRealtime()
        emit(Event.START_REQUESTED)
    }

    fun reject(reason: Reason) {
        if (BuildConfig.DEBUG) write(Event.START_REJECTED, 0, reason)
    }

    fun emit(event: Event, reason: Reason? = null) {
        if (!BuildConfig.DEBUG) return
        val start = startedAt ?: return
        write(event, (SystemClock.elapsedRealtime() - start).coerceAtLeast(0), reason)
    }

    fun commandStarted() {
        if (!BuildConfig.DEBUG || startedAt == null) return
        commandOpen = true
        chunks = 0
        bytes = 0
        emit(Event.COMMAND_OPEN)
    }

    /** Count native bridge submissions only; an ACK, upload or playback is not implied. */
    fun submitted(size: Int) {
        if (!BuildConfig.DEBUG || !commandOpen) return
        chunks = (chunks + 1).coerceAtMost(4096)
        bytes = (bytes + size.coerceIn(0, 640)).coerceAtMost(2_621_440)
    }

    fun commandEnded() {
        if (!BuildConfig.DEBUG || !commandOpen) return
        val start = startedAt ?: return
        commandOpen = false
        val elapsed = (SystemClock.elapsedRealtime() - start).coerceAtLeast(0)
        write(Event.COMMAND_PCM_TOTAL, elapsed, null, chunks, bytes)
    }

    fun inputTotals(totals: RobotLockWakeInputTotals?) {
        if (!BuildConfig.DEBUG || totals == null) return
        val start = startedAt ?: return
        write(Event.ARMED_INPUT_TOTAL, (SystemClock.elapsedRealtime() - start).coerceAtLeast(0),
            null, input = totals)
    }

    fun finish(reason: Reason) {
        if (!BuildConfig.DEBUG) return
        commandEnded()
        emit(Event.STOP_FINISHED, reason)
        startedAt = null
    }

    private fun write(event: Event, elapsedMs: Long, reason: Reason?,
                      chunkCount: Int? = null, byteCount: Int? = null,
                      input: RobotLockWakeInputTotals? = null) {
        val line = buildString {
            append("wake_diag scope=lock_native event=").append(event.name.lowercase())
            append(" elapsed_ms=").append(elapsedMs)
            if (reason != null) append(" reason=").append(reason.name.lowercase())
            if (chunkCount != null) append(" pcm_chunks=").append(chunkCount)
            if (byteCount != null) append(" pcm_bytes=").append(byteCount)
            if (input != null) append(' ').append(input.summary())
        }
        Log.d("RobotAIWake", line)
    }
}
