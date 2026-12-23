package com.lhht.ai_assistant.lockwake

/** Pure predicates used by the real native owner, testable without Android hardware. */
internal object RobotManualCommandGuard {
    fun canOpen(request: Long?, armed: Boolean, requested: Boolean,
                visible: Boolean, interactive: Boolean, locked: Boolean,
                bridgeReady: Boolean, captureReady: Boolean, recorderReady: Boolean): Boolean =
        request != null && request > 0 && armed && requested && visible && interactive &&
            !locked && bridgeReady && captureReady && recorderReady

    fun acceptsKeyword(armed: Boolean, capturedGeneration: Int, currentGeneration: Int): Boolean =
        armed && capturedGeneration == currentGeneration

    fun acceptsFrame(command: Boolean, capturedGeneration: Int, currentGeneration: Int,
                     contextAllowed: Boolean, bridgeReady: Boolean): Boolean =
        command && capturedGeneration == currentGeneration && contextAllowed && bridgeReady
}
