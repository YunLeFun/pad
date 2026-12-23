package `fun`.yunle.pad.ui.touchpad

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Choreographer
import android.view.MotionEvent
import android.view.View
import androidx.core.view.ViewCompat
import `fun`.yunle.pad.client.HapticEngine
import `fun`.yunle.pad.input.PadCaretScrubber
import `fun`.yunle.pad.input.PadCodingGestures
import `fun`.yunle.pad.input.PadTouchpadClick
import `fun`.yunle.pad.input.PadTouchpadKinematics
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadMouseButton
import `fun`.yunle.pad.protocol.PadScrollPhase
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.round

enum class PadTouchpadMode {
    POINTER,
    CARET,
    FOCUS,
    KEYS
}

/**
 * Native 120Hz/240Hz multitouch surface that never triggers Compose recomposition during movement.
 * Supports coalesced history samples, velocity-based acceleration, edge single-finger scrolling
 * excluded from system back gestures, double-tap drag with lease heartbeat, 2-finger right click
 * (lift or 180ms hold), 3-finger middle click, inertial Choreographer scrolling, optional coding
 * gestures, and caret scrubbing.
 */
class TouchpadView(context: Context) : View(context) {
    var mode: PadTouchpadMode = PadTouchpadMode.POINTER
        set(value) {
            if (field != value) {
                resetTransientState()
                field = value
                invalidate()
            }
        }

    var sessionID: String? = null
        set(value) {
            if (field != value) {
                resetTransientState()
                field = value
                invalidate()
            }
        }

    var naturalScroll: Boolean = true
    var isCaretSelecting: Boolean = false
    var pointerSensitivity: Double = 1.45
    var codingGesturesEnabled: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var isDarkTheme: Boolean = true
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var surfaceColor: Int = 0xFF1E1F25.toInt()
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var borderColor: Int = 0x33FFFFFF
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var accentColor: Int = 0xFF1A73E8.toInt()
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var secondaryAccentColor: Int = 0xFF5F6368.toInt()
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var hintColor: Int = 0x999EA0AA.toInt()
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }

    var onCommand: ((PadCommand) -> Unit)? = null
    var onShortcut: ((String) -> Unit)? = null
    var onDismissKeyboard: (() -> Unit)? = null
    var onHaptic: ((HapticEngine.Style) -> Unit)? = null

    private val density = resources.displayMetrics.density.coerceAtLeast(1f)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val choreographer = Choreographer.getInstance()

    private val chord = PadTouchpadClick()
    private val coding = PadCodingGestures()
    private val scrubber = PadCaretScrubber()

    // Tracking state (dp coordinates for parity with iOS points)
    private var activePointerCount = 0
    private var peakCount = 0
    private var chordClicked = false
    private var startTimeMs = 0L
    private var chordStartMs = 0L
    private var lastTimeMs = 0L
    private var lastX = 0f
    private var lastY = 0f
    private var travelDp = 0f
    private var tipId: Int = MotionEvent.INVALID_POINTER_ID
    private var tipOffsetDp: Double? = null
    private var edgeTouch: PadTouchpadKinematics.ScrollEdge? = null
    private var edgeStartYDp = 0f
    private var previousTapX = 0f
    private var previousTapY = 0f
    private var previousTapTimeMs = 0L
    private var dragging = false

    // Scroll & inertia
    private var scrolling = false
    private var scrollVelX = 0.0
    private var scrollVelY = 0.0
    private var scrollRemX = 0.0
    private var scrollRemY = 0.0
    private var inertiaRunning = false
    private var lastInertiaFrameNanos = 0L

    // Ripple visual feedback
    private var rippleX = 0f
    private var rippleY = 0f
    private var rippleSecondary = false
    private var rippleStartMs = 0L
    private var rippleActive = false

    // Paints
    private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val stripPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val guidePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val hintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val chevronPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val ripplePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val tempRect = RectF()
    private val leftExclusion = Rect()
    private val rightExclusion = Rect()

    private val twoFingerHoldRunnable = Runnable {
        if (activePointerCount == 2 && !scrolling && mode == PadTouchpadMode.POINTER) {
            resolveChord(lifting = false, timeMs = System.currentTimeMillis())
        }
    }

    private val dragHeartbeatRunnable = object : Runnable {
        override fun run() {
            if (dragging && sessionID != null) {
                onCommand?.invoke(PadCommand.MouseButton(PadMouseButton.LEFT, true))
                mainHandler.postDelayed(this, 1_000L)
            }
        }
    }

    private val inertiaFrameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            if (!inertiaRunning) return
            val dt = if (lastInertiaFrameNanos == 0L) 1.0 / 60.0
            else ((frameTimeNanos - lastInertiaFrameNanos) / 1_000_000_000.0).coerceIn(0.0, 0.05)
            lastInertiaFrameNanos = frameTimeNanos
            val decay = 0.92.pow(dt * 60.0)
            emitScroll(scrollVelX * dt, scrollVelY * dt)
            scrollVelX *= decay
            scrollVelY *= decay
            if (hypot(scrollVelX, scrollVelY) < 10.0) {
                stopScroll()
            } else {
                choreographer.postFrameCallback(this)
            }
        }
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val wDp = width / density
            val leftRange = PadTouchpadKinematics.scrollStrip(wDp, 0f, PadTouchpadKinematics.ScrollEdge.LEFT)
            val rightRange = PadTouchpadKinematics.scrollStrip(wDp, 0f, PadTouchpadKinematics.ScrollEdge.RIGHT)
            val maxExclusionHeight = minOf(height, (190 * density).toInt())
            val exclTop = (height - maxExclusionHeight) / 2
            val exclBottom = exclTop + maxExclusionHeight
            leftExclusion.set(
                (leftRange.first * density).toInt(),
                exclTop,
                (leftRange.last * density).toInt(),
                exclBottom
            )
            rightExclusion.set(
                (rightRange.first * density).toInt(),
                exclTop,
                (rightRange.last * density).toInt(),
                exclBottom
            )
            ViewCompat.setSystemGestureExclusionRects(this, listOf(leftExclusion, rightExclusion))
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val corner = 28f * density
        val accent = accentColor
        val isTouching = activePointerCount > 0 && sessionID != null

        bgPaint.color = surfaceColor
        tempRect.set(0f, 0f, w, h)
        canvas.drawRoundRect(tempRect, corner, corner, bgPaint)

        // Subtle edge scroll strips in pointer mode
        if (mode == PadTouchpadMode.POINTER) {
            val wDp = w / density
            val leftRange = PadTouchpadKinematics.scrollStrip(wDp, 0f, PadTouchpadKinematics.ScrollEdge.LEFT)
            val rightRange = PadTouchpadKinematics.scrollStrip(wDp, 0f, PadTouchpadKinematics.ScrollEdge.RIGHT)
            drawStrip(canvas, leftRange.first * density, leftRange.last * density, h, PadTouchpadKinematics.ScrollEdge.LEFT, isTouching, accent)
            drawStrip(canvas, rightRange.first * density, rightRange.last * density, h, PadTouchpadKinematics.ScrollEdge.RIGHT, isTouching, accent)
            if (isTouching && edgeTouch == null) {
                stripPaint.color = (accent and 0x00FFFFFF) or (0x12 shl 24)
                tempRect.set(leftRange.last * density + 2f * density, 5f * density, rightRange.first * density - 2f * density, h - 5f * density)
                canvas.drawRoundRect(tempRect, 18f * density, 18f * density, stripPaint)
            }
        }

        // Caret crosshair guide
        if (mode == PadTouchpadMode.CARET) {
            guidePaint.color = (accent and 0x00FFFFFF) or (0x55 shl 24)
            guidePaint.strokeWidth = 1f * density
            val cx = w / 2f
            val cy = h / 2f
            canvas.drawLine(24f * density, cy, cx - 28f * density, cy, guidePaint)
            canvas.drawLine(cx + 28f * density, cy, w - 24f * density, cy, guidePaint)
            if (cy > 80f * density) {
                canvas.drawLine(cx, 24f * density, cx, cy - 28f * density, guidePaint)
                canvas.drawLine(cx, cy + 28f * density, cx, h - 24f * density, guidePaint)
            }
        }

        // Center hint text when idle
        if (!isTouching && h > 110f * density) {
            hintPaint.color = hintColor
            hintPaint.textSize = 12.5f * density
            val line1 = if (mode == PadTouchpadMode.CARET) {
                "单指滑移光标 · 双指按词跳转"
            } else {
                "轻点左键 · 双击按住拖拽 · 边缘单指滚动"
            }
            val line2 = if (mode == PadTouchpadMode.CARET) {
                if (isCaretSelecting) "选区模式已开启" else "点击工具栏可开启选区"
            } else {
                val extra = if (codingGesturesEnabled) "编程手势已开启" else "三指轻点中键"
                "双指轻点右键 · 双指滚动 · $extra"
            }
            canvas.drawText(line1, w / 2f, h / 2f - 6f * density, hintPaint)
            canvas.drawText(line2, w / 2f, h / 2f + 13f * density, hintPaint)
        }

        // Click ripple
        if (rippleActive) {
            val elapsed = (System.currentTimeMillis() - rippleStartMs) / 300f
            if (elapsed >= 1f) {
                rippleActive = false
            } else {
                val color = if (rippleSecondary) secondaryAccentColor else accent
                val radius = (12f + elapsed * (if (rippleSecondary) 26f else 20f)) * density
                val alpha = ((1f - elapsed) * 180).toInt().coerceIn(0, 255)
                ripplePaint.style = Paint.Style.FILL
                ripplePaint.color = (color and 0x00FFFFFF) or ((alpha / 4) shl 24)
                canvas.drawCircle(rippleX, rippleY, radius, ripplePaint)
                ripplePaint.style = Paint.Style.STROKE
                ripplePaint.strokeWidth = 1.6f * density
                ripplePaint.color = (color and 0x00FFFFFF) or (alpha shl 24)
                canvas.drawCircle(rippleX, rippleY, radius, ripplePaint)
                postInvalidateOnAnimation()
            }
        }

        // Outer border
        borderPaint.strokeWidth = (if (isTouching) 1.5f else 1f) * density
        borderPaint.color = if (isTouching) (accent and 0x00FFFFFF) or (0x88 shl 24) else borderColor
        tempRect.set(0.5f * density, 0.5f * density, w - 0.5f * density, h - 0.5f * density)
        canvas.drawRoundRect(tempRect, corner, corner, borderPaint)
    }

    private fun drawStrip(
        canvas: Canvas,
        startPx: Float,
        endPx: Float,
        h: Float,
        edge: PadTouchpadKinematics.ScrollEdge,
        touching: Boolean,
        accent: Int
    ) {
        if (endPx <= startPx) return
        val selected = touching && edgeTouch == edge
        if (touching) {
            stripPaint.color = (accent and 0x00FFFFFF) or ((if (selected) 0x30 else 0x16) shl 24)
            tempRect.set(startPx + 2f * density, 5f * density, endPx - 2f * density, h - 5f * density)
            canvas.drawRoundRect(tempRect, 16f * density, 16f * density, stripPaint)
        }
        val cx = (startPx + endPx) / 2f
        val cy = h / 2f
        val dx = 4.5f * density
        val dy = 4.5f * density
        val gap = 4.5f * density
        chevronPaint.strokeWidth = 1.6f * density
        chevronPaint.color = if (selected) accent else (hintColor and 0x00FFFFFF) or (0x66 shl 24)
        // Up chevron
        canvas.drawLine(cx - dx, cy - gap, cx, cy - gap - dy, chevronPaint)
        canvas.drawLine(cx, cy - gap - dy, cx + dx, cy - gap, chevronPaint)
        // Down chevron
        canvas.drawLine(cx - dx, cy + gap, cx, cy + gap + dy, chevronPaint)
        canvas.drawLine(cx, cy + gap + dy, cx + dx, cy + gap, chevronPaint)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (mode != PadTouchpadMode.POINTER && mode != PadTouchpadMode.CARET) return false
        val action = event.actionMasked
        val timeMs = event.eventTime

        when (action) {
            MotionEvent.ACTION_DOWN -> {
                parent?.requestDisallowInterceptTouchEvent(true)
                stopScroll()
                startTimeMs = timeMs
                chordStartMs = timeMs
                travelDp = 0f
                chordClicked = false
                tipId = MotionEvent.INVALID_POINTER_ID
                tipOffsetDp = null
                activePointerCount = 1
                peakCount = 1
                lastX = event.x / density
                lastY = event.y / density
                lastTimeMs = timeMs
                scrubber.reset()
                chord.reset()

                if (mode == PadTouchpadMode.POINTER &&
                    previousTapTimeMs > 0L &&
                    timeMs - previousTapTimeMs <= 280L &&
                    hypot(lastX - previousTapX, lastY - previousTapY) <= 28f
                ) {
                    dragging = true
                    onCommand?.invoke(PadCommand.MouseButton(PadMouseButton.LEFT, true))
                    mainHandler.postDelayed(dragHeartbeatRunnable, 1_000L)
                    onHaptic?.invoke(HapticEngine.Style.CARET_TICK)
                }
                edgeTouch = null
                if (mode == PadTouchpadMode.POINTER && !dragging) {
                    val wDp = width / density
                    edgeTouch = PadTouchpadKinematics.ScrollEdge.entries.firstOrNull {
                        lastX.toInt() in PadTouchpadKinematics.scrollStrip(wDp, 0f, it)
                    }
                    if (edgeTouch != null) edgeStartYDp = lastY
                }
                previousTapTimeMs = 0L
                invalidate()
                return true
            }

            MotionEvent.ACTION_POINTER_DOWN -> {
                val idx = event.actionIndex
                val prevCount = activePointerCount
                activePointerCount = event.pointerCount
                peakCount = maxOf(peakCount, activePointerCount)
                if (codingGesturesEnabled && mode == PadTouchpadMode.POINTER && prevCount == 1 &&
                    timeMs - startTimeMs >= 200L && travelDp < 5f
                ) {
                    tipId = event.getPointerId(idx)
                    tipOffsetDp = (event.getX(idx) / density - lastX).toDouble()
                } else {
                    tipId = MotionEvent.INVALID_POINTER_ID
                    tipOffsetDp = null
                }
                chordStartMs = timeMs
                if (dragging) travelDp = Float.POSITIVE_INFINITY
                releaseButton()
                edgeTouch = null
                val (cx, cy) = centroidDp(event)
                lastX = cx
                lastY = cy
                lastTimeMs = timeMs
                scrubber.reset()
                mainHandler.removeCallbacks(twoFingerHoldRunnable)
                if (mode == PadTouchpadMode.POINTER) {
                    chord.begin(activePointerCount, travelDp.toDouble(), (timeMs - startTimeMs) / 1000.0)
                    if (activePointerCount == 2) {
                        mainHandler.postDelayed(twoFingerHoldRunnable, PadTouchpadClick.HOLD_MILLISECONDS)
                    }
                }
                invalidate()
                return true
            }

            MotionEvent.ACTION_MOVE -> {
                if (chordClicked || event.pointerCount != peakCount) return true
                if (event.pointerCount == 1 && edgeTouch == null) {
                    var totalDx = 0.0
                    var totalDy = 0.0
                    for (h in 0 until event.historySize) {
                        val hx = event.getHistoricalX(0, h) / density
                        val hy = event.getHistoricalY(0, h) / density
                        val ht = event.getHistoricalEventTime(h)
                        val dx = (hx - lastX).toDouble()
                        val dy = (hy - lastY).toDouble()
                        val dt = ((ht - lastTimeMs).coerceAtLeast(1L)) / 1000.0
                        lastX = hx
                        lastY = hy
                        lastTimeMs = ht
                        travelDp += hypot(dx, dy).toFloat()
                        if (mode == PadTouchpadMode.CARET) {
                            scrub(dx, dy, words = false)
                        } else {
                            PadTouchpadKinematics.pointerDelta(dx, dy, dt, pointerSensitivity)?.let {
                                totalDx += it.first
                                totalDy += it.second
                            }
                        }
                    }
                    val cx = event.x / density
                    val cy = event.y / density
                    val dx = (cx - lastX).toDouble()
                    val dy = (cy - lastY).toDouble()
                    val dt = ((timeMs - lastTimeMs).coerceAtLeast(1L)) / 1000.0
                    lastX = cx
                    lastY = cy
                    lastTimeMs = timeMs
                    travelDp += hypot(dx, dy).toFloat()
                    if (mode == PadTouchpadMode.CARET) {
                        scrub(dx, dy, words = false)
                    } else {
                        PadTouchpadKinematics.pointerDelta(dx, dy, dt, pointerSensitivity)?.let {
                            totalDx += it.first
                            totalDy += it.second
                        }
                        if (totalDx != 0.0 || totalDy != 0.0) {
                            onCommand?.invoke(PadCommand.PointerDelta(totalDx, totalDy))
                        }
                    }
                } else {
                    val (cx, cy) = centroidDp(event)
                    val dx = (cx - lastX).toDouble()
                    val dy = (cy - lastY).toDouble()
                    val dt = ((timeMs - lastTimeMs).coerceAtLeast(1L)) / 1000.0
                    lastX = cx
                    lastY = cy
                    lastTimeMs = timeMs
                    travelDp += hypot(dx, dy).toFloat()

                    if (edgeTouch != null) {
                        if (!scrolling && abs(cy - edgeStartYDp) < 5f) return true
                    } else if (event.pointerCount != 2) {
                        return true
                    }
                    if (mode == PadTouchpadMode.CARET) {
                        scrub(dx, dy, words = true)
                    } else if (travelDp >= 5f) {
                        mainHandler.removeCallbacks(twoFingerHoldRunnable)
                        if (!scrolling) {
                            scrolling = true
                            if (edgeTouch != null && sessionID != null) {
                                onHaptic?.invoke(HapticEngine.Style.CARET_TICK)
                            }
                            onCommand?.invoke(PadCommand.ScrollDelta(0.0, 0.0, PadScrollPhase.BEGAN))
                        }
                        val horizontal = if (edgeTouch == null) dx else 0.0
                        val scale = if (naturalScroll) 1.4 else -1.4
                        emitScroll(horizontal * scale, dy * scale)
                        val dur = dt.coerceAtLeast(1.0 / 240.0)
                        scrollVelX = 0.7 * scrollVelX + 0.3 * horizontal * scale / dur
                        scrollVelY = 0.7 * scrollVelY + 0.3 * dy * scale / dur
                    }
                }
                return true
            }

            MotionEvent.ACTION_POINTER_UP -> {
                mainHandler.removeCallbacks(twoFingerHoldRunnable)
                val upIdx = event.actionIndex
                val upId = event.getPointerId(upIdx)
                if (codingGesturesEnabled && mode == PadTouchpadMode.POINTER && event.pointerCount == peakCount) {
                    val offset = if (upId == tipId) tipOffsetDp else null
                    val id = coding.finish(
                        count = peakCount,
                        duration = (timeMs - chordStartMs) / 1000.0,
                        time = timeMs / 1000.0,
                        travel = travelDp.toDouble(),
                        tipOffset = offset
                    )
                    if (id != null) {
                        chordClicked = true
                        onShortcut?.invoke(id)
                    }
                }
                if (!codingGesturesEnabled || peakCount == 2) {
                    resolveChord(lifting = true, timeMs = timeMs)
                }
                activePointerCount = (event.pointerCount - 1).coerceAtLeast(0)
                if (scrolling && !inertiaRunning) {
                    if (timeMs - lastTimeMs < 80L && hypot(scrollVelX, scrollVelY) > 60.0) {
                        startInertia()
                    } else {
                        stopScroll()
                    }
                }
                invalidate()
                return true
            }

            MotionEvent.ACTION_UP -> {
                mainHandler.removeCallbacks(twoFingerHoldRunnable)
                val endX = event.x / density
                val endY = event.y / density
                if (peakCount == 1) {
                    travelDp += hypot(endX - lastX, endY - lastY)
                }
                val wasDragging = dragging
                releaseButton()
                if (scrolling && !inertiaRunning) {
                    if (timeMs - lastTimeMs < 80L && hypot(scrollVelX, scrollVelY) > 60.0) {
                        startInertia()
                    } else {
                        stopScroll()
                    }
                }
                if (peakCount == 1 && !wasDragging && travelDp < 5f && timeMs - startTimeMs < 250L) {
                    if (mode == PadTouchpadMode.POINTER) {
                        previousTapX = endX
                        previousTapY = endY
                        previousTapTimeMs = timeMs
                        onCommand?.invoke(PadCommand.MouseClick(PadMouseButton.LEFT))
                        showRipple(event.x, event.y, secondary = false)
                        onHaptic?.invoke(HapticEngine.Style.CLICK)
                    }
                    onDismissKeyboard?.invoke()
                }
                endTracking()
                return true
            }

            MotionEvent.ACTION_CANCEL -> {
                resetTransientState()
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun resolveChord(lifting: Boolean, timeMs: Long) {
        if (mode != PadTouchpadMode.POINTER || scrolling || peakCount < 2 || activePointerCount != peakCount) return
        val button = chord.resolve(travelDp.toDouble(), (timeMs - startTimeMs) / 1000.0, lifting) ?: return
        chordClicked = true
        onCommand?.invoke(PadCommand.MouseClick(button))
        showRipple(lastX * density, lastY * density, secondary = true)
        onHaptic?.invoke(HapticEngine.Style.RIGHT_CLICK)
    }

    private fun scrub(dx: Double, dy: Double, words: Boolean) {
        for (cmd in scrubber.feed(dx, dy, isCaretSelecting, words)) {
            onCommand?.invoke(cmd)
            onHaptic?.invoke(HapticEngine.Style.CARET_TICK)
        }
    }

    private fun emitScroll(dx: Double, dy: Double) {
        scrollRemX += dx
        scrollRemY += dy
        val rx = round(scrollRemX)
        val ry = round(scrollRemY)
        scrollRemX -= rx
        scrollRemY -= ry
        if (rx != 0.0 || ry != 0.0) {
            onCommand?.invoke(PadCommand.ScrollDelta(rx, ry, PadScrollPhase.CHANGED))
        }
    }

    private fun startInertia() {
        inertiaRunning = true
        lastInertiaFrameNanos = 0L
        choreographer.postFrameCallback(inertiaFrameCallback)
    }

    private fun stopScroll() {
        inertiaRunning = false
        choreographer.removeFrameCallback(inertiaFrameCallback)
        scrollVelX = 0.0
        scrollVelY = 0.0
        scrollRemX = 0.0
        scrollRemY = 0.0
        if (scrolling) {
            scrolling = false
            onCommand?.invoke(PadCommand.ScrollDelta(0.0, 0.0, PadScrollPhase.ENDED))
        }
    }

    private fun releaseButton() {
        mainHandler.removeCallbacks(dragHeartbeatRunnable)
        if (dragging) {
            dragging = false
            onCommand?.invoke(PadCommand.MouseButton(PadMouseButton.LEFT, false))
        }
    }

    private fun showRipple(xPx: Float, yPx: Float, secondary: Boolean) {
        if (sessionID == null) return
        rippleX = xPx
        rippleY = yPx
        rippleSecondary = secondary
        rippleStartMs = System.currentTimeMillis()
        rippleActive = true
        invalidate()
    }

    private fun endTracking() {
        activePointerCount = 0
        peakCount = 0
        edgeTouch = null
        tipId = MotionEvent.INVALID_POINTER_ID
        tipOffsetDp = null
        chordClicked = false
        chord.reset()
        scrubber.reset()
        mainHandler.removeCallbacks(twoFingerHoldRunnable)
        invalidate()
    }

    fun resetTransientState() {
        releaseButton()
        stopScroll()
        previousTapTimeMs = 0L
        coding.reset()
        endTracking()
    }

    override fun onDetachedFromWindow() {
        resetTransientState()
        super.onDetachedFromWindow()
    }

    private fun centroidDp(event: MotionEvent): Pair<Float, Float> {
        val count = event.pointerCount.coerceAtLeast(1)
        var sx = 0f
        var sy = 0f
        for (i in 0 until count) {
            sx += event.getX(i)
            sy += event.getY(i)
        }
        return (sx / count / density) to (sy / count / density)
    }
}
