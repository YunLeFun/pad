package `fun`.yunle.pad.protocol

/**
 * Shared discovery and transport constants for YunPad LAN connections.
 */
object PadServiceConstants {
    const val BONJOUR_TCP_TYPE = "_yunpad._tcp"
    const val PROTOCOL_VERSION = 2
    const val MAX_IMAGE_BYTES = 700 * 1024
    const val MAX_IMAGE_SIDE = 2560
    const val MAX_FRAME_SIZE = 1_048_576
    const val MAX_CAPTURE_PREVIEW_BYTES = PadScreenCaptureLimits.MAX_PREVIEW_BYTES
    const val MAX_CAPTURE_EXPORT_BYTES = PadScreenCaptureLimits.MAX_EXPORT_BYTES
    const val MAX_CAPTURE_WINDOWS = PadScreenCaptureLimits.MAX_WINDOWS
    const val MAX_CAPTURE_ANNOTATIONS = PadScreenCaptureLimits.MAX_ANNOTATIONS
    const val MAX_CAPTURE_POINTS_PER_STROKE = PadScreenCaptureLimits.MAX_POINTS_PER_STROKE
}

/**
 * ANSI macOS virtual key codes used by YunPad commands.
 */
enum class PadKeyCode(val rawValue: Int) {
    RETURN_KEY(36),
    TAB(48),
    SPACE(49),
    DELETE(51),
    ESCAPE(53),
    COMMAND(55),
    LEFT_SHIFT(56),
    OPTION(58),
    CONTROL(59),
    SECONDARY_FN(63),
    F5(96),
    F6(97),
    FORWARD_DELETE(117),
    LEFT_ARROW(123),
    RIGHT_ARROW(124),
    DOWN_ARROW(125),
    UP_ARROW(126),
    A(0),
    S(1),
    D(2),
    F(3),
    H(4),
    G(5),
    X(7),
    B(11),
    Q(12),
    R(15),
    Y(16),
    T(17),
    ONE(18),
    TWO(19),
    THREE(20),
    FOUR(21),
    SIX(22),
    FIVE(23),
    NINE(25),
    SEVEN(26),
    EIGHT(28),
    ZERO(29),
    RIGHT_BRACKET(30),
    LEFT_BRACKET(33),
    O(31),
    I(34),
    P(35),
    L(37),
    J(38),
    K(40),
    N(45),
    M(46),
    Z(6),
    C(8),
    V(9),
    W(13),
    E(14),
    EQUAL(24),
    MINUS(27),
    U(32);

    val isModifier: Boolean
        get() = when (this) {
            COMMAND, LEFT_SHIFT, OPTION, CONTROL, SECONDARY_FN -> true
            else -> false
        }

    companion object {
        private val byRawValue = entries.associateBy { it.rawValue }
        fun fromRawValue(value: Int): PadKeyCode? = byRawValue[value]
    }
}

/**
 * Serializable modifier bitmask matching macOS virtual modifier keys.
 * Swift Codable encodes OptionSet as its raw integer value.
 */
@JvmInline
value class PadModifierFlags(val rawValue: Int) {
    operator fun plus(other: PadModifierFlags): PadModifierFlags = PadModifierFlags(rawValue or other.rawValue)
    fun contains(flag: PadModifierFlags): Boolean = (rawValue and flag.rawValue) == flag.rawValue
    fun isEmpty(): Boolean = rawValue == 0
    fun isSubsetOf(other: PadModifierFlags): Boolean = (rawValue and other.rawValue.inv()) == 0

    companion object {
        val NONE = PadModifierFlags(0)
        val COMMAND = PadModifierFlags(1 shl 0)
        val SHIFT = PadModifierFlags(1 shl 1)
        val CONTROL = PadModifierFlags(1 shl 2)
        val OPTION = PadModifierFlags(1 shl 3)
        val SECONDARY_FN = PadModifierFlags(1 shl 4)
    }
}

enum class PadMouseButton(val rawValue: String) {
    LEFT("left"),
    RIGHT("right"),
    MIDDLE("middle");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadMouseButton? = byRaw[raw]
    }
}

enum class PadScrollPhase(val rawValue: String) {
    BEGAN("began"),
    CHANGED("changed"),
    ENDED("ended");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadScrollPhase? = byRaw[raw]
    }
}

enum class PadMediaKey(val rawValue: String) {
    VOLUME_UP("volumeUp"),
    VOLUME_DOWN("volumeDown"),
    MUTE("mute");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadMediaKey? = byRaw[raw]
    }
}

enum class PadHandshakeStatus(val rawValue: String) {
    AUTHORIZED("authorized"),
    PENDING_APPROVAL("pendingApproval"),
    REJECTED("rejected"),
    PROTOCOL_MISMATCH("protocolMismatch"),
    CHALLENGE_REQUIRED("challengeRequired");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadHandshakeStatus? = byRaw[raw]
    }
}

enum class PadDialogAction(val rawValue: String) {
    CONFIRM("confirm"),
    CANCEL("cancel");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadDialogAction? = byRaw[raw]
    }
}

data class PadDialogPrompt(
    val id: String,
    val bundleID: String,
    val summary: String? = null,
    val confirm: String? = null,
    val cancel: String? = null
) {
    fun label(forAction: PadDialogAction): String? =
        if (forAction == PadDialogAction.CONFIRM) confirm else cancel
}

/**
 * Deterministic human-verifiable 6-character pairing code derived from a device ID.
 */
object PadDeviceIdentity {
    fun shortCode(clientID: String): String {
        val alnum = buildString {
            for (ch in clientID.uppercase()) {
                if (ch in 'A'..'Z' || ch in '0'..'9') append(ch)
            }
        }
        return when {
            alnum.length >= 6 -> alnum.substring(0, 6)
            alnum.isEmpty() -> "000000"
            else -> alnum + "0".repeat(6 - alnum.length)
        }
    }
}

/**
 * A regular macOS application exposed to the app switcher.
 */
data class PadRunningApp(
    val bundleIdentifier: String,
    val name: String,
    val isFrontmost: Boolean = false,
    val isHidden: Boolean = false,
    val iconPNG: ByteArray? = null
) {
    val id: String get() = bundleIdentifier

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is PadRunningApp) return false
        return bundleIdentifier == other.bundleIdentifier &&
            name == other.name &&
            isFrontmost == other.isFrontmost &&
            isHidden == other.isHidden &&
            iconPNG.contentEqualsNullable(other.iconPNG)
    }

    override fun hashCode(): Int {
        var result = bundleIdentifier.hashCode()
        result = 31 * result + name.hashCode()
        result = 31 * result + isFrontmost.hashCode()
        result = 31 * result + isHidden.hashCode()
        result = 31 * result + (iconPNG?.contentHashCode() ?: 0)
        return result
    }
}

data class PadCodexThread(
    val id: String,
    val projectID: String,
    val project: String,
    val title: String,
    val updatedAtEpochSeconds: Double
)

/**
 * Cumulative values within one ordered interval between TCP commands.
 */
data class PadMotionSnapshot(
    var epoch: Long,
    var sequence: Long = 0L,
    var x: Double = 0.0,
    var y: Double = 0.0,
    var scrollX: Double = 0.0,
    var scrollY: Double = 0.0
) {
    val valid: Boolean
        get() = x.isFinite() && y.isFinite() && scrollX.isFinite() && scrollY.isFinite() &&
            kotlin.math.abs(x) <= 1e8 && kotlin.math.abs(y) <= 1e8 &&
            kotlin.math.abs(scrollX) <= 1e8 && kotlin.math.abs(scrollY) <= 1e8

    fun append(command: PadCommand): Boolean {
        var nx = x
        var ny = y
        var nsx = scrollX
        var nsy = scrollY
        when (command) {
            is PadCommand.PointerDelta -> {
                nx += command.dx
                ny += command.dy
            }
            is PadCommand.ScrollDelta -> {
                if (command.phase != PadScrollPhase.CHANGED) return false
                nsx += command.dx
                nsy += command.dy
            }
            else -> return false
        }
        val next = PadMotionSnapshot(epoch, sequence, nx, ny, nsx, nsy)
        if (!next.valid || sequence.toULong() >= ULong.MAX_VALUE) return false
        x = nx
        y = ny
        scrollX = nsx
        scrollY = nsy
        sequence += 1L
        return true
    }

    fun consume(next: PadMotionSnapshot): List<PadCommand> {
        if (!next.valid || next.epoch != epoch || next.sequence.toULong() <= sequence.toULong()) {
            return emptyList()
        }
        val result = mutableListOf<PadCommand>()
        if (next.x != x || next.y != y) {
            result.add(PadCommand.PointerDelta(next.x - x, next.y - y))
        }
        if (next.scrollX != scrollX || next.scrollY != scrollY) {
            result.add(PadCommand.ScrollDelta(next.scrollX - scrollX, next.scrollY - scrollY, PadScrollPhase.CHANGED))
        }
        epoch = next.epoch
        sequence = next.sequence
        x = next.x
        y = next.y
        scrollX = next.scrollX
        scrollY = next.scrollY
        return result
    }
}

/**
 * One acknowledged segment of a single file attachment. Offsets are measured in bytes.
 */
data class PadFileChunk(
    val transferID: String,
    val name: String,
    val target: String,
    val total: Int,
    val offset: Int,
    val data: ByteArray
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is PadFileChunk) return false
        return transferID == other.transferID &&
            name == other.name &&
            target == other.target &&
            total == other.total &&
            offset == other.offset &&
            data.contentEquals(other.data)
    }

    override fun hashCode(): Int {
        var result = transferID.hashCode()
        result = 31 * result + name.hashCode()
        result = 31 * result + target.hashCode()
        result = 31 * result + total
        result = 31 * result + offset
        result = 31 * result + data.contentHashCode()
        return result
    }

    companion object {
        const val MAX_BYTES = 20 * 1024 * 1024
        const val CHUNK_BYTES = 512 * 1024

        fun validName(name: String): Boolean {
            if (name.isEmpty() || name.startsWith(".") || name.toByteArray(Charsets.UTF_8).size > 255) {
                return false
            }
            return name.none { ch ->
                ch.code < 0x20 || ch.code == 0x7F || ch == '/' || ch == ':' || ch == '\\'
            }
        }
    }
}

data class PadVoiceInput(val name: String, val shortcut: String?, val iconPNG: ByteArray? = null) {
    override fun equals(other: Any?): Boolean =
        other is PadVoiceInput && name == other.name && shortcut == other.shortcut &&
            iconPNG.contentEquals(other.iconPNG)

    override fun hashCode(): Int =
        31 * (31 * name.hashCode() + (shortcut?.hashCode() ?: 0)) + iconPNG.contentHashCode()
}

/**
 * Wire command exchanged between the Android controller and macOS host.
 */
sealed class PadCommand {
    data class Hello(
        val clientID: String,
        val clientName: String,
        val protocolVersion: Int,
        val motionV1: Boolean? = null,
        val identityPublicKey: ByteArray? = null,
        val ephemeralPublicKey: ByteArray? = null
    ) : PadCommand() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is Hello) return false
            return clientID == other.clientID &&
                clientName == other.clientName &&
                protocolVersion == other.protocolVersion &&
                motionV1 == other.motionV1 &&
                identityPublicKey.contentEqualsNullable(other.identityPublicKey) &&
                ephemeralPublicKey.contentEqualsNullable(other.ephemeralPublicKey)
        }
        override fun hashCode(): Int {
            var r = clientID.hashCode()
            r = 31 * r + clientName.hashCode()
            r = 31 * r + protocolVersion
            r = 31 * r + (motionV1?.hashCode() ?: 0)
            r = 31 * r + (identityPublicKey?.contentHashCode() ?: 0)
            r = 31 * r + (ephemeralPublicKey?.contentHashCode() ?: 0)
            return r
        }
    }

    data class AuthProof(val signature: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is AuthProof && signature.contentEquals(other.signature)
        override fun hashCode() = signature.contentHashCode()
    }

    data class MicrophoneStart(val id: String, val publicKey: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is MicrophoneStart && id == other.id && publicKey.contentEquals(other.publicKey)
        override fun hashCode() = 31 * id.hashCode() + publicKey.contentHashCode()
    }

    data class MicrophoneReady(val id: String, val publicKey: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is MicrophoneReady && id == other.id && publicKey.contentEquals(other.publicKey)
        override fun hashCode() = 31 * id.hashCode() + publicKey.contentHashCode()
    }

    data class MicrophoneAudio(val id: String, val packet: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is MicrophoneAudio && id == other.id && packet.contentEquals(other.packet)
        override fun hashCode() = 31 * id.hashCode() + packet.contentHashCode()
    }

    data class MicrophoneStop(val id: String, val error: String? = null) : PadCommand()

    data class MotionOffer(val port: Int, val key: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is MotionOffer && port == other.port && key.contentEquals(other.key)
        override fun hashCode() = 31 * port + key.contentHashCode()
    }

    data class MotionStart(val epoch: Long) : PadCommand()
    data class MotionSync(val snapshot: PadMotionSnapshot) : PadCommand()

    data class HelloAck(
        val accepted: Boolean,
        val status: PadHandshakeStatus,
        val hostName: String,
        val protocolVersion: Int,
        val reason: String? = null,
        val ephemeralPublicKey: ByteArray? = null,
        val challenge: ByteArray? = null,
        val hostID: String? = null
    ) : PadCommand() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is HelloAck) return false
            return accepted == other.accepted &&
                status == other.status &&
                hostName == other.hostName &&
                protocolVersion == other.protocolVersion &&
                reason == other.reason &&
                ephemeralPublicKey.contentEqualsNullable(other.ephemeralPublicKey) &&
                challenge.contentEqualsNullable(other.challenge) &&
                hostID == other.hostID
        }
        override fun hashCode(): Int {
            var r = accepted.hashCode()
            r = 31 * r + status.hashCode()
            r = 31 * r + hostName.hashCode()
            r = 31 * r + protocolVersion
            r = 31 * r + (reason?.hashCode() ?: 0)
            r = 31 * r + (ephemeralPublicKey?.contentHashCode() ?: 0)
            r = 31 * r + (challenge?.contentHashCode() ?: 0)
            r = 31 * r + (hostID?.hashCode() ?: 0)
            return r
        }
    }

    data class Ping(val id: String) : PadCommand()
    data class Pong(val id: String) : PadCommand()

    data class HostState(
        val hostName: String,
        val appName: String,
        val bundleIdentifier: String? = null,
        val iconPNG: ByteArray? = null,
        val extendedKeys: Boolean? = null,
        val mediaKeys: Boolean? = null,
        val imagePaste: Boolean? = null,
        val screenCapture: Boolean? = null,
        val liveView: Boolean? = null,
        val bracketKeys: Boolean? = null,
        val composerFocus: Boolean? = null,
        val voiceInputActive: Boolean? = null,
        val appSwitcher: Boolean? = null,
        val codexThreads: Boolean? = null,
        val phoneMicrophone: Boolean? = null,
        val codexSelection: Boolean? = null,
        val focusNavigation: Boolean? = null,
        val filePaste: Boolean? = null,
        val codexArchive: Boolean? = null,
        val smartAction: Boolean? = null,
        val dialogPrompts: Boolean? = null,
        val bluetoothReminders: Boolean? = null,
        val wakeDisplay: Boolean? = null,
        val sleepControl: Boolean? = null,
        val voiceInput: PadVoiceInput? = null
    ) : PadCommand() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is HostState) return false
            return hostName == other.hostName &&
                appName == other.appName &&
                bundleIdentifier == other.bundleIdentifier &&
                iconPNG.contentEqualsNullable(other.iconPNG) &&
                extendedKeys == other.extendedKeys &&
                mediaKeys == other.mediaKeys &&
                imagePaste == other.imagePaste &&
                screenCapture == other.screenCapture &&
                liveView == other.liveView &&
                bracketKeys == other.bracketKeys &&
                composerFocus == other.composerFocus &&
                voiceInputActive == other.voiceInputActive &&
                appSwitcher == other.appSwitcher &&
                codexThreads == other.codexThreads &&
                phoneMicrophone == other.phoneMicrophone &&
                codexSelection == other.codexSelection &&
                focusNavigation == other.focusNavigation &&
                filePaste == other.filePaste &&
                codexArchive == other.codexArchive &&
                smartAction == other.smartAction &&
                dialogPrompts == other.dialogPrompts &&
                bluetoothReminders == other.bluetoothReminders &&
                wakeDisplay == other.wakeDisplay &&
                sleepControl == other.sleepControl &&
                voiceInput == other.voiceInput
        }
        override fun hashCode(): Int {
            var r = hostName.hashCode()
            r = 31 * r + appName.hashCode()
            r = 31 * r + (bundleIdentifier?.hashCode() ?: 0)
            r = 31 * r + (iconPNG?.contentHashCode() ?: 0)
            r = 31 * r + (liveView?.hashCode() ?: 0)
            r = 31 * r + (focusNavigation?.hashCode() ?: 0)
            r = 31 * r + (voiceInput?.hashCode() ?: 0)
            return r
        }
    }

    data class ReminderPair(val request: String, val publicKey: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is ReminderPair && request == other.request && publicKey.contentEquals(other.publicKey)
        override fun hashCode() = 31 * request.hashCode() + publicKey.contentHashCode()
    }
    data class ReminderOffer(val request: String, val service: String, val publicKey: ByteArray) : PadCommand() {
        override fun equals(other: Any?) = other is ReminderOffer && request == other.request && service == other.service && publicKey.contentEquals(other.publicKey)
        override fun hashCode() = 31 * (31 * request.hashCode() + service.hashCode()) + publicKey.contentHashCode()
    }
    data class ReminderStop(val service: String) : PadCommand()

    data class DialogProbe(val request: String) : PadCommand()
    data class DialogState(val request: String, val prompt: PadDialogPrompt? = null) : PadCommand()
    data class DialogReply(val id: String, val action: PadDialogAction) : PadCommand()
    data class SmartAction(val action: PadDialogAction, val target: String) : PadCommand()
    data class SmartActionFailed(val message: String) : PadCommand()

    data object FocusCodexComposer : PadCommand()
    data object ComposerFocusFailed : PadCommand()
    data object FocusNavStart : PadCommand()
    data object FocusNavStop : PadCommand()
    data object FocusNavRefresh : PadCommand()
    data class FocusNavMove(val direction: PadFocusDirection) : PadCommand()
    data object FocusNavJumpToInput : PadCommand()
    data object FocusNavActivate : PadCommand()
    data class FocusNavState(val state: PadFocusNavState) : PadCommand()

    data class CodexSelectionRequest(val request: String) : PadCommand()
    data class CodexSelection(val request: String, val thread: PadCodexThread? = null) : PadCommand()
    data class CodexList(val request: String, val more: Boolean, val project: String? = null) : PadCommand()
    data class CodexPage(val request: String, val threads: List<PadCodexThread>, val hasMore: Boolean, val error: String? = null) : PadCommand()
    data class CodexArchive(val request: String, val thread: String) : PadCommand()
    data class CodexArchived(val request: String, val error: String? = null) : PadCommand()
    data class CodexOpen(val request: String, val thread: String) : PadCommand()
    data class CodexOpened(val request: String, val error: String? = null) : PadCommand()

    data class RunningAppsRequest(val requestID: String) : PadCommand()
    data class RunningAppsResponse(val requestID: String, val apps: List<PadRunningApp>) : PadCommand()
    data class ActivateApp(val bundleIdentifier: String) : PadCommand()

    data class KeyTap(
        val keyCode: PadKeyCode,
        val modifiers: PadModifierFlags,
        val emitModifierFlagsChanged: Boolean
    ) : PadCommand()

    data class KeyState(
        val keyCode: PadKeyCode,
        val modifiers: PadModifierFlags,
        val isDown: Boolean
    ) : PadCommand()

    data class ModifierTap(val keyCode: PadKeyCode) : PadCommand()
    data object SleepDisplay : PadCommand()
    data object SleepMac : PadCommand()
    data object WakeDisplay : PadCommand()
    data class MediaKey(val key: PadMediaKey) : PadCommand()

    data class PasteFile(val requestID: String, val chunk: PadFileChunk) : PadCommand()
    data class PasteImage(val requestID: String, val data: ByteArray, val targetBundleID: String) : PadCommand() {
        override fun equals(other: Any?) = other is PasteImage && requestID == other.requestID && data.contentEquals(other.data) && targetBundleID == other.targetBundleID
        override fun hashCode() = 31 * (31 * requestID.hashCode() + data.contentHashCode()) + targetBundleID.hashCode()
    }
    data class PasteText(val requestID: String, val text: String, val pressReturnAfter: Boolean) : PadCommand()
    data class PasteResult(val requestID: String, val ok: Boolean, val message: String? = null) : PadCommand()

    data class PointerDelta(val dx: Double, val dy: Double) : PadCommand()
    data class ScrollDelta(val dx: Double, val dy: Double, val phase: PadScrollPhase) : PadCommand()
    data class MouseClick(val button: PadMouseButton) : PadCommand()
    data class MouseButton(val button: PadMouseButton, val isDown: Boolean) : PadCommand()

    data class ApprovalRequest(
        val requestID: String,
        val title: String,
        val detail: String,
        val requireBiometric: Boolean
    ) : PadCommand()
    data class ApprovalResponse(
        val requestID: String,
        val approved: Boolean,
        val authenticatedWithBiometrics: Boolean,
        val message: String? = null
    ) : PadCommand()
    data class ApprovalCancelled(val requestID: String, val reason: String? = null) : PadCommand()

    data class ScreenCaptureRequest(
        val requestID: String,
        val displayID: Long? = null,
        val requestPermissionPrompt: Boolean = false
    ) : PadCommand()
    data class ScreenCaptureFrame(
        val requestID: String,
        val captureID: String,
        val displayID: Long,
        val displays: List<PadCaptureDisplay>,
        val pixelWidth: Int,
        val pixelHeight: Int,
        val windows: List<PadCaptureWindow>,
        val previewJPEG: ByteArray
    ) : PadCommand() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is ScreenCaptureFrame) return false
            return requestID == other.requestID &&
                captureID == other.captureID &&
                displayID == other.displayID &&
                displays == other.displays &&
                pixelWidth == other.pixelWidth &&
                pixelHeight == other.pixelHeight &&
                windows == other.windows &&
                previewJPEG.contentEquals(other.previewJPEG)
        }
        override fun hashCode() = 31 * captureID.hashCode() + previewJPEG.contentHashCode()
    }
    data class ScreenCaptureError(
        val requestID: String,
        val reason: PadCaptureFailureReason,
        val message: String
    ) : PadCommand()
    data class ScreenCaptureCommit(
        val requestID: String,
        val captureID: String,
        val cropRect: PadNormalizedRect,
        val annotations: List<PadCaptureAnnotation>,
        val action: PadCaptureAction,
        val targetBundleID: String? = null
    ) : PadCommand()
    data class ScreenCaptureCommitResult(
        val requestID: String,
        val ok: Boolean,
        val message: String? = null,
        val extractedText: String? = null,
        val exportedImage: ByteArray? = null
    ) : PadCommand() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is ScreenCaptureCommitResult) return false
            return requestID == other.requestID &&
                ok == other.ok &&
                message == other.message &&
                extractedText == other.extractedText &&
                exportedImage.contentEqualsNullable(other.exportedImage)
        }
        override fun hashCode() = 31 * requestID.hashCode() + ok.hashCode()
    }
    data class ScreenCaptureCancel(val captureID: String) : PadCommand()

    data class LiveViewTargetsRequest(val requestID: String) : PadCommand()
    data class LiveViewTargetsResponse(val requestID: String, val targets: List<PadLiveViewTargetItem>) : PadCommand()
    data class LiveViewStart(
        val requestID: String,
        val config: PadLiveViewConfig,
        val requestPermissionPrompt: Boolean = false
    ) : PadCommand()
    data class LiveViewOffer(
        val requestID: String,
        val streamID: String,
        val port: Int,
        val key: ByteArray,
        val metadata: PadLiveViewMetadata
    ) : PadCommand() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is LiveViewOffer) return false
            return requestID == other.requestID &&
                streamID == other.streamID &&
                port == other.port &&
                key.contentEquals(other.key) &&
                metadata == other.metadata
        }
        override fun hashCode() = 31 * streamID.hashCode() + key.contentHashCode()
    }
    data class LiveViewUpdate(val streamID: String, val config: PadLiveViewConfig) : PadCommand()
    data class LiveViewState(val metadata: PadLiveViewMetadata) : PadCommand()
    data class LiveViewError(
        val requestID: String? = null,
        val streamID: String? = null,
        val reason: PadLiveViewFailureReason,
        val message: String
    ) : PadCommand()
    data class LiveViewStop(val streamID: String? = null) : PadCommand()
    data class LiveViewRequestKeyframe(val streamID: String) : PadCommand()
    data class LiveViewPointer(
        val streamID: String,
        val point: PadNormalizedPoint,
        val action: PadLiveViewPointerAction
    ) : PadCommand()
    data class LiveViewScroll(
        val streamID: String,
        val point: PadNormalizedPoint,
        val dx: Double,
        val dy: Double,
        val phase: PadScrollPhase
    ) : PadCommand()
    data class LiveViewActivateTarget(val streamID: String) : PadCommand()
}

internal fun ByteArray?.contentEqualsNullable(other: ByteArray?): Boolean {
    if (this === other) return true
    if (this == null || other == null) return false
    return this.contentEquals(other)
}
