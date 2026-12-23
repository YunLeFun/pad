package `fun`.yunle.pad.protocol

object PadLiveViewLimits {
    const val MAX_TARGETS = 48
    const val MAX_TARGET_ICON_BYTES = 10 * 1024
    const val MIN_DIMENSION = 320
    const val MAX_DIMENSION = 1920
    const val MIN_FPS = 5
    const val MAX_FPS = 30
    const val MAX_PACKET_BYTES = 2 * 1024 * 1024
}

sealed class PadLiveViewTarget {
    data object FollowFrontmost : PadLiveViewTarget()
    data class Application(val bundleID: String) : PadLiveViewTarget()
    data class Window(val windowID: Long, val bundleID: String? = null) : PadLiveViewTarget()
    data class Display(val displayID: Long? = null) : PadLiveViewTarget()
}

enum class PadLiveViewQuality(
    val rawValue: String,
    val displayName: String,
    val maxSide: Int,
    val maxFPS: Int,
    val targetBitrate: Int
) {
    SAVER("saver", "省流", 960, 15, 1_000_000),
    BALANCED("balanced", "均衡", 1280, 24, 2_000_000),
    SHARP("sharp", "高清", 1600, 24, 3_500_000);

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadLiveViewQuality? = byRaw[raw]
    }
}

data class PadLiveViewConfig(
    val target: PadLiveViewTarget = PadLiveViewTarget.FollowFrontmost,
    val quality: PadLiveViewQuality = PadLiveViewQuality.BALANCED,
    val maxPixelWidth: Int = 1280,
    val maxPixelHeight: Int = 1280,
    val maxFPS: Int = 24,
    val showsCursor: Boolean = true
) {
    fun sanitized(): PadLiveViewConfig {
        val cw = maxPixelWidth.coerceIn(PadLiveViewLimits.MIN_DIMENSION, PadLiveViewLimits.MAX_DIMENSION)
        val ch = maxPixelHeight.coerceIn(PadLiveViewLimits.MIN_DIMENSION, PadLiveViewLimits.MAX_DIMENSION)
        return copy(
            maxPixelWidth = maxOf(2, cw and 1.inv()),
            maxPixelHeight = maxOf(2, ch and 1.inv()),
            maxFPS = maxFPS.coerceIn(PadLiveViewLimits.MIN_FPS, PadLiveViewLimits.MAX_FPS)
        )
    }
}

data class PadLiveViewTargetItem(
    val id: String,
    val target: PadLiveViewTarget,
    val title: String,
    val subtitle: String? = null,
    val bundleID: String? = null,
    val windowID: Long? = null,
    val displayID: Long? = null,
    val isFrontmost: Boolean = false,
    val isMinimized: Boolean = false,
    val iconPNG: ByteArray? = null
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is PadLiveViewTargetItem) return false
        return id == other.id &&
            target == other.target &&
            title == other.title &&
            subtitle == other.subtitle &&
            bundleID == other.bundleID &&
            windowID == other.windowID &&
            displayID == other.displayID &&
            isFrontmost == other.isFrontmost &&
            isMinimized == other.isMinimized &&
            iconPNG.contentEqualsNullable(other.iconPNG)
    }

    override fun hashCode(): Int {
        var r = id.hashCode()
        r = 31 * r + target.hashCode()
        r = 31 * r + title.hashCode()
        r = 31 * r + (iconPNG?.contentHashCode() ?: 0)
        return r
    }
}

enum class PadLiveViewStatus(val rawValue: String) {
    STARTING("starting"),
    STREAMING("streaming"),
    PAUSED_MINIMIZED("pausedMinimized"),
    TARGET_UNAVAILABLE("targetUnavailable"),
    STOPPED("stopped");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadLiveViewStatus = byRaw[raw] ?: STOPPED
    }
}

enum class PadLiveViewFailureReason(val rawValue: String) {
    PERMISSION_DENIED("permissionDenied"),
    TARGET_UNAVAILABLE("targetUnavailable"),
    NO_DISPLAY("noDisplay"),
    ENCODER_FAILED("encoderFailed"),
    STREAM_FAILED("streamFailed");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadLiveViewFailureReason = byRaw[raw] ?: STREAM_FAILED
    }
}

data class PadLiveViewMetadata(
    val streamID: String,
    val target: PadLiveViewTarget,
    val resolvedTitle: String,
    val resolvedBundleID: String? = null,
    val resolvedWindowID: Long? = null,
    val resolvedDisplayID: Long,
    val sourcePixelWidth: Int,
    val sourcePixelHeight: Int,
    val status: PadLiveViewStatus,
    val statusMessage: String? = null
)

enum class PadLiveViewPointerAction(val rawValue: String) {
    MOVE("move"),
    LEFT_CLICK("leftClick"),
    DOUBLE_CLICK("doubleClick"),
    RIGHT_CLICK("rightClick"),
    LEFT_DOWN("leftDown"),
    LEFT_DRAG("leftDrag"),
    LEFT_UP("leftUp");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadLiveViewPointerAction? = byRaw[raw]
    }
}
