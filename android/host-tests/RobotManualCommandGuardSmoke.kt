package com.lhht.ai_assistant.lockwake

/** Executes production predicates. This is not an Android AudioRecord/FGS test. */
fun main() {
    var checks = 0
    fun verify(value: Boolean) { check(value); checks++ }
    fun open(request: Long? = 1L, armed: Boolean = true, requested: Boolean = true,
             visible: Boolean = true, interactive: Boolean = true, locked: Boolean = false,
             bridge: Boolean = true, capture: Boolean = true, recorder: Boolean = true) =
        RobotManualCommandGuard.canOpen(request, armed, requested, visible, interactive,
            locked, bridge, capture, recorder)
    verify(open())
    verify(!open(request = null)); verify(!open(request = 0)); verify(!open(request = -1))
    verify(!open(armed = false)); verify(!open(requested = false)); verify(!open(visible = false))
    verify(!open(interactive = false)); verify(!open(locked = true)); verify(!open(bridge = false))
    verify(!open(capture = false)); verify(!open(recorder = false))
    // Main-thread service makes one guarded transition, incrementing generation.
    var armed = true; var generation = 7; val oldRead = generation; var transitions = 0
    if (open(armed = armed)) { armed = false; generation++; transitions++ }
    if (open(armed = armed)) transitions++ // duplicate tap cannot transition twice.
    if (RobotManualCommandGuard.acceptsKeyword(armed, oldRead, generation)) transitions++
    verify(transitions == 1)
    verify(!RobotManualCommandGuard.acceptsFrame(true, oldRead, generation, true, true))
    verify(RobotManualCommandGuard.acceptsFrame(true, generation, generation, true, true))
    verify(!RobotManualCommandGuard.acceptsFrame(false, generation, generation, true, true))
    verify(!RobotManualCommandGuard.acceptsFrame(true, generation, generation, false, true))
    verify(!RobotManualCommandGuard.acceptsFrame(true, generation, generation, true, false))
    // Keyword wins first: the same manual predicate rejects CUE/HELD/STOPPING.
    armed = true; val keywordAt = generation
    if (RobotManualCommandGuard.acceptsKeyword(armed, keywordAt, generation)) {
        armed = false; generation++
    }
    verify(!open(armed = armed))
    verify(!RobotManualCommandGuard.acceptsKeyword(true, keywordAt, generation))
    println("RobotManualCommandGuard: $checks checks passed (pure JVM; no hardware)")
}
