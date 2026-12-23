package `fun`.yunle.pad.protocol

object PadScreenCaptureLimits {
    const val MAX_PREVIEW_BYTES = 640 * 1024
    const val MAX_EXPORT_BYTES = 650 * 1024
    const val MAX_WINDOWS = 32
    const val MAX_ANNOTATIONS = 64
    const val MAX_POINTS_PER_STROKE = 512
    const val MIN_CROP_FRACTION = 0.005
}

data class PadNormalizedPoint(val x: Double, val y: Double) {
    fun clamped(): PadNormalizedPoint = PadNormalizedPoint(
        x = if (x.isFinite()) x.coerceIn(0.0, 1.0) else 0.0,
        y = if (y.isFinite()) y.coerceIn(0.0, 1.0) else 0.0
    )
}

data class PadNormalizedRect(
    val x: Double,
    val y: Double,
    val width: Double,
    val height: Double
) {
    val minX: Double get() = x
    val minY: Double get() = y
    val maxX: Double get() = x + width
    val maxY: Double get() = y + height

    val isValid: Boolean
        get() = x.isFinite() && y.isFinite() && width.isFinite() && height.isFinite() &&
            x >= -0.0001 && y >= -0.0001 &&
            width >= PadScreenCaptureLimits.MIN_CROP_FRACTION &&
            height >= PadScreenCaptureLimits.MIN_CROP_FRACTION &&
            x + width <= 1.0001 && y + height <= 1.0001

    fun clamped(): PadNormalizedRect {
        if (!x.isFinite() || !y.isFinite() || !width.isFinite() || !height.isFinite()) return FULL
        val left = x.coerceIn(0.0, 1.0)
        val top = y.coerceIn(0.0, 1.0)
        val right = (x + maxOf(width, 0.0)).coerceIn(left, 1.0)
        val bottom = (y + maxOf(height, 0.0)).coerceIn(top, 1.0)
        return PadNormalizedRect(left, top, right - left, bottom - top)
    }

    fun contains(point: PadNormalizedPoint): Boolean =
        point.x >= x && point.x <= x + width && point.y >= y && point.y <= y + height

    companion object {
        val FULL = PadNormalizedRect(0.0, 0.0, 1.0, 1.0)
    }
}

data class PadCaptureDisplay(
    val id: Long,
    val name: String,
    val pixelWidth: Int,
    val pixelHeight: Int,
    val isPrimary: Boolean
)

data class PadCaptureWindow(
    val title: String,
    val frame: PadNormalizedRect
)

enum class PadCaptureStrokeColor(val rawValue: String) {
    RED("red"),
    YELLOW("yellow"),
    BLUE("blue"),
    WHITE("white");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadCaptureStrokeColor = byRaw[raw] ?: RED
    }
}

data class PadCaptureAnnotation(
    val points: List<PadNormalizedPoint>,
    val color: PadCaptureStrokeColor = PadCaptureStrokeColor.RED,
    val lineWidthFraction: Double = 0.006
)

enum class PadCaptureAction(val rawValue: String) {
    COPY_TO_CLIPBOARD("copyToClipboard"),
    PASTE_TO_FRONTMOST_APP("pasteToFrontmostApp"),
    OCR_COPY("ocrCopy"),
    OCR_PASTE("ocrPaste"),
    EXPORT_TO_CLIENT("exportToClient");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadCaptureAction? = byRaw[raw]
    }
}

enum class PadCaptureFailureReason(val rawValue: String) {
    PERMISSION_DENIED("permissionDenied"),
    NO_DISPLAY("noDisplay"),
    CAPTURE_FAILED("captureFailed"),
    SESSION_EXPIRED("sessionExpired"),
    INVALID_REGION("invalidRegion");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadCaptureFailureReason = byRaw[raw] ?: CAPTURE_FAILED
    }
}
