package `fun`.yunle.pad.input

import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadKeyCode
import `fun`.yunle.pad.protocol.PadModifierFlags
import `fun`.yunle.pad.protocol.PadMouseButton
import java.util.UUID
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Velocity-based pointer acceleration matching Swift `PadTouchpadKinematics`.
 * Inputs are in dp (equivalent to iOS points).
 */
object PadTouchpadKinematics {
    enum class ScrollEdge { LEFT, RIGHT }

    /**
     * Keep at least 70% of the usable width for pointer movement.
     */
    fun scrollStrip(width: Float, trailingInset: Float = 0f, edge: ScrollEdge = ScrollEdge.RIGHT): IntRange {
        val end = (width - maxOf(0f, trailingInset)).coerceAtLeast(0f)
        val size = minOf(48f, end * 0.15f)
        return if (edge == ScrollEdge.LEFT) {
            0 until size.toInt()
        } else {
            (end - size).toInt() until end.toInt()
        }
    }

    fun pointerDelta(
        rawDX: Double,
        rawDY: Double,
        dt: Double,
        baseSensitivity: Double = 1.45
    ): Pair<Double, Double>? {
        if (!rawDX.isFinite() || !rawDY.isFinite() || !dt.isFinite() || !baseSensitivity.isFinite()) return null
        if (dt <= 0.0 || baseSensitivity <= 0.0) return null

        val clampedDt = dt.coerceIn(1.0 / 240.0, 0.05)
        val distance = hypot(rawDX, rawDY)
        val speed = distance / clampedDt
        val boost = if (speed > 120.0) minOf(2.4, ((speed - 120.0) / 520.0).pow(1.15) * 1.45) else 0.0
        val acceleration = 1.0 + boost

        val dx = rawDX * baseSensitivity * acceleration
        val dy = rawDY * baseSensitivity * acceleration
        if (hypot(dx, dy) < 0.08) return null
        return dx to dy
    }
}

/**
 * Converts smooth drag deltas into discrete character/word/line cursor commands
 * with axis hysteresis.
 */
class PadCaretScrubber(
    var horizontalStep: Double = 16.0,
    var verticalStep: Double = 24.0,
    var wordHorizontalStep: Double = 26.0,
    var axisLockRatio: Double = 2.2,
    var axisLockThreshold: Double = 8.0
) {
    private enum class LockedAxis { HORIZONTAL, VERTICAL }

    private var accumX = 0.0
    private var accumY = 0.0
    private var lockedAxis: LockedAxis? = null

    fun reset() {
        accumX = 0.0
        accumY = 0.0
        lockedAxis = null
    }

    fun feed(dx: Double, dy: Double, isSelecting: Boolean, wordJump: Boolean): List<PadCommand> {
        if (!dx.isFinite() || !dy.isFinite()) return emptyList()
        if (wordJump) {
            lockedAxis = LockedAxis.HORIZONTAL
            accumY = 0.0
        }
        when (lockedAxis) {
            null -> {
                accumX += dx
                accumY += dy
                val absX = abs(accumX)
                val absY = abs(accumY)
                if (absX >= axisLockThreshold && absX > absY * axisLockRatio) {
                    lockedAxis = LockedAxis.HORIZONTAL
                    accumY = 0.0
                } else if (absY >= axisLockThreshold && absY > absX * axisLockRatio) {
                    lockedAxis = LockedAxis.VERTICAL
                    accumX = 0.0
                }
            }
            LockedAxis.HORIZONTAL -> {
                accumX += dx
                accumY = 0.0
            }
            LockedAxis.VERTICAL -> {
                accumY += dy
                accumX = 0.0
            }
        }

        val commands = mutableListOf<PadCommand>()
        val hStep = maxOf(1.0, if (wordJump) wordHorizontalStep else horizontalStep)
        var hMods = PadModifierFlags.NONE
        if (isSelecting) hMods += PadModifierFlags.SHIFT
        if (wordJump) hMods += PadModifierFlags.OPTION

        while (abs(accumX) >= hStep) {
            val moveRight = accumX > 0
            accumX += if (moveRight) -hStep else hStep
            commands.add(
                PadCommand.KeyTap(
                    keyCode = if (moveRight) PadKeyCode.RIGHT_ARROW else PadKeyCode.LEFT_ARROW,
                    modifiers = hMods,
                    emitModifierFlagsChanged = !hMods.isEmpty()
                )
            )
        }
        if (!wordJump) {
            val vStep = maxOf(1.0, verticalStep)
            val vMods = if (isSelecting) PadModifierFlags.SHIFT else PadModifierFlags.NONE
            while (abs(accumY) >= vStep) {
                val moveDown = accumY > 0
                accumY += if (moveDown) -vStep else vStep
                commands.add(
                    PadCommand.KeyTap(
                        keyCode = if (moveDown) PadKeyCode.DOWN_ARROW else PadKeyCode.UP_ARROW,
                        modifiers = vMods,
                        emitModifierFlagsChanged = !vMods.isEmpty()
                    )
                )
            }
        }
        return commands
    }
}

/**
 * Stationary two-finger / three-finger press click resolver.
 */
class PadTouchpadClick {
    private var count = 0
    private var consumed = false

    fun reset() {
        count = 0
        consumed = false
    }

    fun begin(count: Int, travel: Double, elapsed: Double) {
        if (consumed) return
        this.count = count
        if (travel >= 5.0 || elapsed > 0.15 || count > 3) consumed = true
    }

    fun resolve(travel: Double, elapsed: Double, lifting: Boolean): PadMouseButton? {
        if (consumed || travel >= 5.0) return null
        if (!lifting && count != 2) return null
        consumed = true
        return when {
            count == 2 -> PadMouseButton.RIGHT
            count == 3 && elapsed < 0.3 -> PadMouseButton.MIDDLE
            else -> null
        }
    }

    companion object {
        const val HOLD_MILLISECONDS = 180L
    }
}

/**
 * Optional pointer-mode coding gestures.
 */
class PadCodingGestures {
    private var lastThreeFingerTap: Double? = null

    fun reset() {
        lastThreeFingerTap = null
    }

    fun finish(
        count: Int,
        duration: Double,
        time: Double,
        travel: Double,
        tipOffset: Double? = null
    ): String? {
        val previous = lastThreeFingerTap
        lastThreeFingerTap = null
        if (travel >= 5.0 || duration < 0.0 || duration >= 1.5) return null
        return when (count) {
            2 -> {
                if (tipOffset == null || abs(tipOffset) < 12.0 || duration >= 0.28) null
                else if (tipOffset > 0) "tab" else "shift-tab"
            }
            3 -> {
                if (duration >= 0.36) "return"
                else if (previous != null && time > previous && time - previous <= 0.45) "undo-voice"
                else {
                    lastThreeFingerTap = time
                    null
                }
            }
            4 -> if (duration >= 0.36) "escape" else "voice-f6"
            5 -> if (duration < 0.3) "backspace" else null
            else -> null
        }
    }
}

/**
 * Maps device gyroscope + gravity vectors (iOS convention: gravity points DOWN)
 * to smooth pointer deltas. On Android, negate `Sensor.TYPE_GRAVITY` before calling.
 */
data class Vec3(val x: Double, val y: Double, val z: Double)

class PadAirMouseMapper(
    var sensitivity: Double = 520.0,
    var deadZone: Double = 0.06
) {
    fun delta(rotationRate: Vec3, gravity: Vec3, dt: Double): Pair<Double, Double>? {
        if (!rotationRate.x.isFinite() || !rotationRate.y.isFinite() || !rotationRate.z.isFinite()) return null
        if (!gravity.x.isFinite() || !gravity.y.isFinite() || !gravity.z.isFinite()) return null
        if (!dt.isFinite() || dt <= 0.0) return null

        val gLen = sqrt(gravity.x * gravity.x + gravity.y * gravity.y + gravity.z * gravity.z)
        if (!gLen.isFinite() || gLen <= 1e-6) return null
        val gx = gravity.x / gLen
        val gy = gravity.y / gLen
        val gz = gravity.z / gLen

        val horizontal = rotationRate.x * gx + rotationRate.y * gy + rotationRate.z * gz
        val xyLen = hypot(gx, gy)
        val pitchAxis = if (xyLen > 0.15) {
            Vec3(-gy / xyLen, gx / xyLen, 0.0)
        } else {
            val rx = 1.0 - gx * gx
            val ry = -gx * gy
            val rz = -gx * gz
            val rLen = sqrt(rx * rx + ry * ry + rz * rz)
            if (rLen > 1e-6) Vec3(rx / rLen, ry / rLen, rz / rLen) else Vec3(1.0, 0.0, 0.0)
        }
        val vertical = -(rotationRate.x * pitchAxis.x + rotationRate.y * pitchAxis.y + rotationRate.z * pitchAxis.z)
        val speed = hypot(horizontal, vertical)
        if (!speed.isFinite() || speed <= deadZone) return null
        val acceleration = 1.0 + minOf(1.8, speed * 0.45)
        val ramp = minOf(1.0, (speed - deadZone) / 0.14)
        val scale = sensitivity * minOf(dt, 0.1) * acceleration * ramp
        return (horizontal * scale) to (vertical * scale)
    }
}

/**
 * Revision-safe draft submission state machine matching Swift `PadDraftSubmissionController`.
 */
class PadDraftSubmissionController(initialDraft: String = "") {
    data class ActiveSubmission(
        val requestID: String,
        val sessionID: String,
        val submittedRevision: Long?
    )

    var draftText: String = initialDraft
        set(value) {
            if (value == field) return
            field = value
            draftRevision += 1L
            if (!suppressFeedbackClearOnEdit) {
                errorMessage = null
                warningMessage = null
            }
        }

    var draftRevision: Long = 0L
        private set
    var isSending: Boolean = false
        private set
    var errorMessage: String? = null
        private set
    var warningMessage: String? = null
        private set
    var activeSubmission: ActiveSubmission? = null
        private set

    private var suppressFeedbackClearOnEdit = false

    val hasSendableDraft: Boolean
        get() = draftText.trim().isNotEmpty()

    fun beginSubmission(
        sessionID: String,
        requestID: String = UUID.randomUUID().toString().uppercase(),
        clipboardText: String? = null
    ): Pair<String, String>? {
        if (isSending) return null
        val text = clipboardText ?: draftText
        if (text.trim().isEmpty()) {
            if (clipboardText != null) {
                warningMessage = null
                errorMessage = "剪贴板没有可发送的文字"
            }
            return null
        }
        activeSubmission = ActiveSubmission(
            requestID = requestID,
            sessionID = sessionID,
            submittedRevision = if (clipboardText == null) draftRevision else null
        )
        isSending = true
        errorMessage = null
        warningMessage = null
        return requestID to text
    }

    fun completeSubmission(
        requestID: String,
        sessionID: String,
        ok: Boolean,
        message: String?
    ): Boolean {
        val submission = activeSubmission ?: return false
        if (submission.requestID != requestID || submission.sessionID != sessionID) return false
        activeSubmission = null
        isSending = false
        if (ok) {
            if (draftRevision == submission.submittedRevision) {
                suppressFeedbackClearOnEdit = true
                draftText = ""
                suppressFeedbackClearOnEdit = false
            }
            warningMessage = message
        } else {
            errorMessage = message ?: "发送失败，草稿已保留"
        }
        return true
    }

    fun cancelIfSessionChanged(activeSessionID: String?) {
        val submission = activeSubmission ?: return
        if (submission.sessionID == activeSessionID) return
        activeSubmission = null
        isSending = false
        errorMessage = "连接已切换或断开，草稿已保留"
    }

    fun clearDraft() {
        draftText = ""
        errorMessage = null
        warningMessage = null
    }
}

data class MotionTimingReport(
    val count: Int,
    val medianMs: Double,
    val p95Ms: Double,
    val jitterMs: Double?
)

/**
 * Recent UDP echo RTT & jitter tracker matching Swift `MotionTiming`.
 */
class MotionTiming {
    private class Stamp(val epoch: Long, val sequence: Long, val nanos: Long)

    private val pending = arrayOfNulls<Stamp>(64)
    private val values = DoubleArray(120)
    private var index = 0
    private var count = 0

    @Synchronized
    fun sent(epoch: Long, sequence: Long, nowNanos: Long) {
        if (sequence <= 0L) return
        pending[(sequence.toULong() % 64u).toInt()] = Stamp(epoch, sequence, nowNanos)
    }

    @Synchronized
    fun discard(epoch: Long, sequence: Long) {
        val slot = (sequence.toULong() % 64u).toInt()
        val s = pending[slot]
        if (s != null && s.sequence == sequence && s.epoch == epoch) pending[slot] = null
    }

    @Synchronized
    fun received(epoch: Long, sequence: Long, nowNanos: Long) {
        val slot = (sequence.toULong() % 64u).toInt()
        val s = pending[slot] ?: return
        if (s.epoch != epoch || s.sequence != sequence) return
        pending[slot] = null
        val ms = (nowNanos - s.nanos) / 1_000_000.0
        if (ms < 0.0) return
        values[index] = ms
        index = (index + 1) % values.size
        count = minOf(values.size, count + 1)
    }

    @Synchronized
    fun report(): MotionTimingReport? {
        if (count == 0) return null
        val ordered = DoubleArray(count)
        if (count == values.size) {
            val tail = values.size - index
            System.arraycopy(values, index, ordered, 0, tail)
            System.arraycopy(values, 0, ordered, tail, index)
        } else {
            System.arraycopy(values, 0, ordered, 0, count)
        }
        val sorted = ordered.copyOf().also { it.sort() }
        val diffs = if (count >= 2) {
            DoubleArray(count - 1) { i -> abs(ordered[i + 1] - ordered[i]) }.also { it.sort() }
        } else {
            null
        }
        fun median(arr: DoubleArray): Double = (arr[(arr.size - 1) / 2] + arr[arr.size / 2]) / 2.0
        return MotionTimingReport(
            count = count,
            medianMs = median(sorted),
            p95Ms = sorted[(95 * count - 1) / 100],
            jitterMs = diffs?.let { median(it) }
        )
    }

    @Synchronized
    fun reset() {
        pending.fill(null)
        values.fill(0.0)
        index = 0
        count = 0
    }
}

data class PadSavedHost(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val name: String,
    val installationID: String? = null,
    val directHost: String? = null,
    val directPort: Int? = null,
    val platform: String? = null
) {
    val isDirect: Boolean get() = !directHost.isNullOrBlank() && (directPort ?: 0) in 1..65535
    val isWindows: Boolean get() = platform.equals("windows", ignoreCase = true)

    companion object {
        fun authorized(
            name: String,
            installationID: String?,
            hosts: List<PadSavedHost>,
            directHost: String? = null,
            directPort: Int? = null,
            platform: String? = null
        ): List<PadSavedHost> {
            val previous = installationID?.let { id -> hosts.firstOrNull { it.installationID == id } }
                ?: hosts.firstOrNull { it.name == name && it.installationID == null }
            val host = PadSavedHost(
                id = previous?.id ?: UUID.randomUUID().toString().uppercase(),
                name = name,
                installationID = installationID,
                directHost = directHost ?: previous?.directHost,
                directPort = directPort ?: previous?.directPort,
                platform = platform ?: previous?.platform
            )
            return listOf(host) + hosts.filter { it.id != host.id && it.name != name }
        }
    }
}
