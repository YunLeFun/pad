package `fun`.yunle.pad.protocol

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import java.io.ByteArrayOutputStream
import java.util.Base64

class PadFrameException(message: String, cause: Throwable? = null) : RuntimeException(message, cause)

class PadFrameTooLargeException(val size: Int, val limit: Int) :
    RuntimeException("Frame size $size exceeds limit $limit")

/**
 * Encodes and decodes 4-byte big-endian length-prefixed JSON frames matching Swift's
 * synthesized `Codable` wire format for `PadCommand`.
 */
object PadFrameCodec {
    private const val APPLE_REFERENCE_EPOCH_OFFSET = 978_307_200.0
    private val json = Json { ignoreUnknownKeys = true }
    private val b64Encoder = Base64.getEncoder()
    private val b64Decoder = Base64.getDecoder()

    fun encodePayload(command: PadCommand): ByteArray {
        val obj = encodeCommand(command)
        val payload = json.encodeToString(JsonObject.serializer(), obj).toByteArray(Charsets.UTF_8)
        if (payload.size > PadServiceConstants.MAX_FRAME_SIZE) {
            throw PadFrameTooLargeException(payload.size, PadServiceConstants.MAX_FRAME_SIZE)
        }
        return payload
    }

    fun encode(command: PadCommand): ByteArray {
        val payload = encodePayload(command)
        return frameBytes(payload)
    }

    fun frameBytes(payload: ByteArray): ByteArray {
        val len = payload.size
        val out = ByteArray(4 + len)
        out[0] = ((len ushr 24) and 0xFF).toByte()
        out[1] = ((len ushr 16) and 0xFF).toByte()
        out[2] = ((len ushr 8) and 0xFF).toByte()
        out[3] = (len and 0xFF).toByte()
        System.arraycopy(payload, 0, out, 4, len)
        return out
    }

    fun decodePayload(payload: ByteArray): PadCommand {
        return try {
            val text = String(payload, Charsets.UTF_8)
            val obj = json.parseToJsonElement(text).jsonObject
            decodeCommand(obj)
        } catch (e: PadFrameException) {
            throw e
        } catch (e: Throwable) {
            throw PadFrameException("Failed to decode PadCommand: ${e.message}", e)
        }
    }

    private fun b64(bytes: ByteArray): String = b64Encoder.encodeToString(bytes)
    private fun unb64(str: String): ByteArray = b64Decoder.decode(str)

    private fun encodeMotionSnapshot(s: PadMotionSnapshot): JsonObject = buildJsonObject {
        put("epoch", s.epoch)
        put("sequence", s.sequence)
        put("x", s.x)
        put("y", s.y)
        put("scrollX", s.scrollX)
        put("scrollY", s.scrollY)
    }

    private fun decodeMotionSnapshot(o: JsonObject): PadMotionSnapshot = PadMotionSnapshot(
        epoch = o.reqLong("epoch"),
        sequence = o.reqLong("sequence"),
        x = o.reqDouble("x"),
        y = o.reqDouble("y"),
        scrollX = o.reqDouble("scrollX"),
        scrollY = o.reqDouble("scrollY")
    )

    private fun encodePoint(p: PadNormalizedPoint): JsonObject = buildJsonObject {
        put("x", p.x)
        put("y", p.y)
    }

    private fun decodePoint(o: JsonObject): PadNormalizedPoint = PadNormalizedPoint(
        x = o.reqDouble("x"),
        y = o.reqDouble("y")
    )

    private fun encodeRect(r: PadNormalizedRect): JsonObject = buildJsonObject {
        put("x", r.x)
        put("y", r.y)
        put("width", r.width)
        put("height", r.height)
    }

    private fun decodeRect(o: JsonObject): PadNormalizedRect = PadNormalizedRect(
        x = o.reqDouble("x"),
        y = o.reqDouble("y"),
        width = o.reqDouble("width"),
        height = o.reqDouble("height")
    )

    private fun encodeLiveViewTarget(t: PadLiveViewTarget): JsonObject = when (t) {
        is PadLiveViewTarget.FollowFrontmost -> buildJsonObject {
            put("followFrontmost", JsonObject(emptyMap()))
        }
        is PadLiveViewTarget.Application -> buildJsonObject {
            put("application", buildJsonObject {
                put("bundleID", t.bundleID)
            })
        }
        is PadLiveViewTarget.Window -> buildJsonObject {
            put("window", buildJsonObject {
                put("windowID", t.windowID)
                t.bundleID?.let { put("bundleID", it) }
            })
        }
        is PadLiveViewTarget.Display -> buildJsonObject {
            put("display", buildJsonObject {
                t.displayID?.let { put("displayID", it) }
            })
        }
    }

    private fun decodeLiveViewTarget(o: JsonObject): PadLiveViewTarget {
        val (key, value) = o.entries.firstOrNull()
            ?: throw PadFrameException("Empty PadLiveViewTarget")
        val body = value.jsonObject
        return when (key) {
            "followFrontmost" -> PadLiveViewTarget.FollowFrontmost
            "application" -> PadLiveViewTarget.Application(body.reqString("bundleID"))
            "window" -> PadLiveViewTarget.Window(
                windowID = body.reqLong("windowID"),
                bundleID = body.optString("bundleID")
            )
            "display" -> PadLiveViewTarget.Display(displayID = body.optLong("displayID"))
            else -> throw PadFrameException("Unknown PadLiveViewTarget: $key")
        }
    }

    private fun encodeLiveViewConfig(c: PadLiveViewConfig): JsonObject = buildJsonObject {
        put("target", encodeLiveViewTarget(c.target))
        put("quality", c.quality.rawValue)
        put("maxPixelWidth", c.maxPixelWidth)
        put("maxPixelHeight", c.maxPixelHeight)
        put("maxFPS", c.maxFPS)
        put("showsCursor", c.showsCursor)
    }

    private fun decodeLiveViewConfig(o: JsonObject): PadLiveViewConfig = PadLiveViewConfig(
        target = decodeLiveViewTarget(o.reqObj("target")),
        quality = PadLiveViewQuality.fromRaw(o.reqString("quality")) ?: PadLiveViewQuality.BALANCED,
        maxPixelWidth = o.reqInt("maxPixelWidth"),
        maxPixelHeight = o.reqInt("maxPixelHeight"),
        maxFPS = o.reqInt("maxFPS"),
        showsCursor = o.reqBool("showsCursor")
    )

    private fun encodeLiveViewMetadata(m: PadLiveViewMetadata): JsonObject = buildJsonObject {
        put("streamID", m.streamID)
        put("target", encodeLiveViewTarget(m.target))
        put("resolvedTitle", m.resolvedTitle)
        m.resolvedBundleID?.let { put("resolvedBundleID", it) }
        m.resolvedWindowID?.let { put("resolvedWindowID", it) }
        put("resolvedDisplayID", m.resolvedDisplayID)
        put("sourcePixelWidth", m.sourcePixelWidth)
        put("sourcePixelHeight", m.sourcePixelHeight)
        put("status", m.status.rawValue)
        m.statusMessage?.let { put("statusMessage", it) }
    }

    private fun decodeLiveViewMetadata(o: JsonObject): PadLiveViewMetadata = PadLiveViewMetadata(
        streamID = o.reqString("streamID"),
        target = decodeLiveViewTarget(o.reqObj("target")),
        resolvedTitle = o.reqString("resolvedTitle"),
        resolvedBundleID = o.optString("resolvedBundleID"),
        resolvedWindowID = o.optLong("resolvedWindowID"),
        resolvedDisplayID = o.reqLong("resolvedDisplayID"),
        sourcePixelWidth = o.reqInt("sourcePixelWidth"),
        sourcePixelHeight = o.reqInt("sourcePixelHeight"),
        status = PadLiveViewStatus.fromRaw(o.reqString("status")),
        statusMessage = o.optString("statusMessage")
    )

    private fun encodeLiveViewTargetItem(item: PadLiveViewTargetItem): JsonObject = buildJsonObject {
        put("id", item.id)
        put("target", encodeLiveViewTarget(item.target))
        put("title", item.title)
        item.subtitle?.let { put("subtitle", it) }
        item.bundleID?.let { put("bundleID", it) }
        item.windowID?.let { put("windowID", it) }
        item.displayID?.let { put("displayID", it) }
        put("isFrontmost", item.isFrontmost)
        put("isMinimized", item.isMinimized)
        item.iconPNG?.let { put("iconPNG", b64(it)) }
    }

    private fun decodeLiveViewTargetItem(o: JsonObject): PadLiveViewTargetItem = PadLiveViewTargetItem(
        id = o.reqString("id"),
        target = decodeLiveViewTarget(o.reqObj("target")),
        title = o.reqString("title"),
        subtitle = o.optString("subtitle"),
        bundleID = o.optString("bundleID"),
        windowID = o.optLong("windowID"),
        displayID = o.optLong("displayID"),
        isFrontmost = o.optBool("isFrontmost") ?: false,
        isMinimized = o.optBool("isMinimized") ?: false,
        iconPNG = o.optBytes("iconPNG")
    )

    private fun encodeRunningApp(app: PadRunningApp): JsonObject = buildJsonObject {
        put("bundleIdentifier", app.bundleIdentifier)
        put("name", app.name)
        put("isFrontmost", app.isFrontmost)
        put("isHidden", app.isHidden)
        app.iconPNG?.let { put("iconPNG", b64(it)) }
    }

    private fun decodeRunningApp(o: JsonObject): PadRunningApp = PadRunningApp(
        bundleIdentifier = o.reqString("bundleIdentifier"),
        name = o.reqString("name"),
        isFrontmost = o.optBool("isFrontmost") ?: false,
        isHidden = o.optBool("isHidden") ?: false,
        iconPNG = o.optBytes("iconPNG")
    )

    private fun encodeCodexThread(t: PadCodexThread): JsonObject = buildJsonObject {
        put("id", t.id.uppercase())
        put("projectID", t.projectID.uppercase())
        put("project", t.project)
        put("title", t.title)
        put("updatedAt", t.updatedAtEpochSeconds - APPLE_REFERENCE_EPOCH_OFFSET)
    }

    private fun decodeCodexThread(o: JsonObject): PadCodexThread = PadCodexThread(
        id = o.reqString("id"),
        projectID = o.reqString("projectID"),
        project = o.reqString("project"),
        title = o.reqString("title"),
        updatedAtEpochSeconds = o.reqDouble("updatedAt") + APPLE_REFERENCE_EPOCH_OFFSET
    )

    private fun encodeDialogPrompt(p: PadDialogPrompt): JsonObject = buildJsonObject {
        put("id", p.id.uppercase())
        put("bundleID", p.bundleID)
        p.summary?.let { put("summary", it) }
        p.confirm?.let { put("confirm", it) }
        p.cancel?.let { put("cancel", it) }
    }

    private fun decodeDialogPrompt(o: JsonObject): PadDialogPrompt = PadDialogPrompt(
        id = o.reqString("id"),
        bundleID = o.reqString("bundleID"),
        summary = o.optString("summary"),
        confirm = o.optString("confirm"),
        cancel = o.optString("cancel")
    )

    private fun encodeFocusNavState(s: PadFocusNavState): JsonObject = buildJsonObject {
        put("status", s.status.rawValue)
        s.appName?.let { put("appName", it) }
        s.current?.let { c ->
            put("current", buildJsonObject {
                put("title", c.title)
                put("role", c.role.rawValue)
                put("index", c.index)
                put("totalCount", c.totalCount)
                put("isEnabled", c.isEnabled)
            })
        }
        s.message?.let { put("message", it) }
        s.boundaryHit?.let { put("boundaryHit", it) }
    }

    private fun decodeFocusNavState(o: JsonObject): PadFocusNavState = PadFocusNavState(
        status = PadFocusNavStatus.fromRaw(o.reqString("status")),
        appName = o.optString("appName"),
        current = o.optObj("current")?.let { c ->
            PadFocusElementSummary(
                title = c.reqString("title"),
                role = PadFocusElementRole.fromRaw(c.reqString("role")),
                index = c.reqInt("index"),
                totalCount = c.reqInt("totalCount"),
                isEnabled = c.optBool("isEnabled") ?: true
            )
        },
        message = o.optString("message"),
        boundaryHit = o.optBool("boundaryHit")
    )

    private fun encodeFileChunk(c: PadFileChunk): JsonObject = buildJsonObject {
        put("transferID", c.transferID.uppercase())
        put("name", c.name)
        put("target", c.target)
        put("total", c.total)
        put("offset", c.offset)
        put("data", b64(c.data))
    }

    private fun decodeFileChunk(o: JsonObject): PadFileChunk = PadFileChunk(
        transferID = o.reqString("transferID"),
        name = o.reqString("name"),
        target = o.reqString("target"),
        total = o.reqInt("total"),
        offset = o.reqInt("offset"),
        data = unb64(o.reqString("data"))
    )

    private fun encodeCaptureAnnotation(a: PadCaptureAnnotation): JsonObject = buildJsonObject {
        put("points", buildJsonArray { a.points.forEach { add(encodePoint(it)) } })
        put("color", a.color.rawValue)
        put("lineWidthFraction", a.lineWidthFraction)
    }

    private fun decodeCaptureAnnotation(o: JsonObject): PadCaptureAnnotation = PadCaptureAnnotation(
        points = o.reqArray("points").map { decodePoint(it.jsonObject) },
        color = PadCaptureStrokeColor.fromRaw(o.reqString("color")),
        lineWidthFraction = o.optDouble("lineWidthFraction") ?: 0.006
    )

    private fun encodeCaptureDisplay(d: PadCaptureDisplay): JsonObject = buildJsonObject {
        put("id", d.id)
        put("name", d.name)
        put("pixelWidth", d.pixelWidth)
        put("pixelHeight", d.pixelHeight)
        put("isPrimary", d.isPrimary)
    }

    private fun decodeCaptureDisplay(o: JsonObject): PadCaptureDisplay = PadCaptureDisplay(
        id = o.reqLong("id"),
        name = o.reqString("name"),
        pixelWidth = o.reqInt("pixelWidth"),
        pixelHeight = o.reqInt("pixelHeight"),
        isPrimary = o.reqBool("isPrimary")
    )

    private fun encodeCaptureWindow(w: PadCaptureWindow): JsonObject = buildJsonObject {
        put("title", w.title)
        put("frame", encodeRect(w.frame))
    }

    private fun decodeCaptureWindow(o: JsonObject): PadCaptureWindow = PadCaptureWindow(
        title = o.reqString("title"),
        frame = decodeRect(o.reqObj("frame"))
    )

    private fun wrap(caseName: String, body: JsonObject = JsonObject(emptyMap())): JsonObject =
        JsonObject(mapOf(caseName to body))

    fun encodeCommand(command: PadCommand): JsonObject = when (command) {
        is PadCommand.Hello -> wrap("hello", buildJsonObject {
            put("clientID", command.clientID)
            put("clientName", command.clientName)
            put("protocolVersion", command.protocolVersion)
            command.motionV1?.let { put("motionV1", it) }
            command.identityPublicKey?.let { put("identityPublicKey", b64(it)) }
            command.ephemeralPublicKey?.let { put("ephemeralPublicKey", b64(it)) }
        })
        is PadCommand.AuthProof -> wrap("authProof", buildJsonObject {
            put("signature", b64(command.signature))
        })
        is PadCommand.MicrophoneStart -> wrap("microphoneStart", buildJsonObject {
            put("id", command.id.uppercase())
            put("publicKey", b64(command.publicKey))
        })
        is PadCommand.MicrophoneReady -> wrap("microphoneReady", buildJsonObject {
            put("id", command.id.uppercase())
            put("publicKey", b64(command.publicKey))
        })
        is PadCommand.MicrophoneAudio -> wrap("microphoneAudio", buildJsonObject {
            put("id", command.id.uppercase())
            put("packet", b64(command.packet))
        })
        is PadCommand.MicrophoneStop -> wrap("microphoneStop", buildJsonObject {
            put("id", command.id.uppercase())
            command.error?.let { put("error", it) }
        })
        is PadCommand.MotionOffer -> wrap("motionOffer", buildJsonObject {
            put("port", command.port)
            put("key", b64(command.key))
        })
        is PadCommand.MotionStart -> wrap("motionStart", buildJsonObject {
            put("epoch", command.epoch)
        })
        is PadCommand.MotionSync -> wrap("motionSync", buildJsonObject {
            put("_0", encodeMotionSnapshot(command.snapshot))
        })
        is PadCommand.HelloAck -> wrap("helloAck", buildJsonObject {
            put("accepted", command.accepted)
            put("status", command.status.rawValue)
            put("hostName", command.hostName)
            put("protocolVersion", command.protocolVersion)
            command.reason?.let { put("reason", it) }
            command.ephemeralPublicKey?.let { put("ephemeralPublicKey", b64(it)) }
            command.challenge?.let { put("challenge", b64(it)) }
            command.hostID?.let { put("hostID", it.uppercase()) }
        })
        is PadCommand.Ping -> wrap("ping", buildJsonObject {
            put("id", command.id.uppercase())
        })
        is PadCommand.Pong -> wrap("pong", buildJsonObject {
            put("id", command.id.uppercase())
        })
        is PadCommand.HostState -> wrap("hostState", buildJsonObject {
            put("hostName", command.hostName)
            put("appName", command.appName)
            command.bundleIdentifier?.let { put("bundleIdentifier", it) }
            command.iconPNG?.let { put("iconPNG", b64(it)) }
            command.extendedKeys?.let { put("extendedKeys", it) }
            command.mediaKeys?.let { put("mediaKeys", it) }
            command.imagePaste?.let { put("imagePaste", it) }
            command.screenCapture?.let { put("screenCapture", it) }
            command.liveView?.let { put("liveView", it) }
            command.bracketKeys?.let { put("bracketKeys", it) }
            command.composerFocus?.let { put("composerFocus", it) }
            command.voiceInputActive?.let { put("voiceInputActive", it) }
            command.voiceInput?.let { input ->
                put("voiceInput", buildJsonObject {
                    put("name", input.name)
                    input.shortcut?.let { put("shortcut", it) }
                    input.iconPNG?.let { put("iconPNG", b64(it)) }
                })
            }
            command.appSwitcher?.let { put("appSwitcher", it) }
            command.codexThreads?.let { put("codexThreads", it) }
            command.phoneMicrophone?.let { put("phoneMicrophone", it) }
            command.codexSelection?.let { put("codexSelection", it) }
            command.focusNavigation?.let { put("focusNavigation", it) }
            command.filePaste?.let { put("filePaste", it) }
            command.codexArchive?.let { put("codexArchive", it) }
            command.smartAction?.let { put("smartAction", it) }
            command.dialogPrompts?.let { put("dialogPrompts", it) }
            command.bluetoothReminders?.let { put("bluetoothReminders", it) }
            command.wakeDisplay?.let { put("wakeDisplay", it) }
            command.sleepControl?.let { put("sleepControl", it) }
        })
        is PadCommand.ReminderPair -> wrap("reminderPair", buildJsonObject {
            put("request", command.request.uppercase())
            put("publicKey", b64(command.publicKey))
        })
        is PadCommand.ReminderOffer -> wrap("reminderOffer", buildJsonObject {
            put("request", command.request.uppercase())
            put("service", command.service.uppercase())
            put("publicKey", b64(command.publicKey))
        })
        is PadCommand.ReminderStop -> wrap("reminderStop", buildJsonObject {
            put("service", command.service.uppercase())
        })
        is PadCommand.DialogProbe -> wrap("dialogProbe", buildJsonObject {
            put("request", command.request.uppercase())
        })
        is PadCommand.DialogState -> wrap("dialogState", buildJsonObject {
            put("request", command.request.uppercase())
            command.prompt?.let { put("prompt", encodeDialogPrompt(it)) }
        })
        is PadCommand.DialogReply -> wrap("dialogReply", buildJsonObject {
            put("id", command.id.uppercase())
            put("action", command.action.rawValue)
        })
        is PadCommand.SmartAction -> wrap("smartAction", buildJsonObject {
            put("_0", command.action.rawValue)
            put("target", command.target)
        })
        is PadCommand.SmartActionFailed -> wrap("smartActionFailed", buildJsonObject {
            put("message", command.message)
        })
        is PadCommand.FocusCodexComposer -> wrap("focusCodexComposer")
        is PadCommand.ComposerFocusFailed -> wrap("composerFocusFailed")
        is PadCommand.FocusNavStart -> wrap("focusNavStart")
        is PadCommand.FocusNavStop -> wrap("focusNavStop")
        is PadCommand.FocusNavRefresh -> wrap("focusNavRefresh")
        is PadCommand.FocusNavMove -> wrap("focusNavMove", buildJsonObject {
            put("direction", command.direction.rawValue)
        })
        is PadCommand.FocusNavJumpToInput -> wrap("focusNavJumpToInput")
        is PadCommand.FocusNavActivate -> wrap("focusNavActivate")
        is PadCommand.FocusNavState -> wrap("focusNavState", buildJsonObject {
            put("_0", encodeFocusNavState(command.state))
        })
        is PadCommand.CodexSelectionRequest -> wrap("codexSelectionRequest", buildJsonObject {
            put("request", command.request.uppercase())
        })
        is PadCommand.CodexSelection -> wrap("codexSelection", buildJsonObject {
            put("request", command.request.uppercase())
            command.thread?.let { put("thread", encodeCodexThread(it)) }
        })
        is PadCommand.CodexList -> wrap("codexList", buildJsonObject {
            put("request", command.request.uppercase())
            put("more", command.more)
            command.project?.let { put("project", it.uppercase()) }
        })
        is PadCommand.CodexPage -> wrap("codexPage", buildJsonObject {
            put("request", command.request.uppercase())
            put("threads", buildJsonArray { command.threads.forEach { add(encodeCodexThread(it)) } })
            put("hasMore", command.hasMore)
            command.error?.let { put("error", it) }
        })
        is PadCommand.CodexArchive -> wrap("codexArchive", buildJsonObject {
            put("request", command.request.uppercase())
            put("thread", command.thread.uppercase())
        })
        is PadCommand.CodexArchived -> wrap("codexArchived", buildJsonObject {
            put("request", command.request.uppercase())
            command.error?.let { put("error", it) }
        })
        is PadCommand.CodexOpen -> wrap("codexOpen", buildJsonObject {
            put("request", command.request.uppercase())
            put("thread", command.thread.uppercase())
        })
        is PadCommand.CodexOpened -> wrap("codexOpened", buildJsonObject {
            put("request", command.request.uppercase())
            command.error?.let { put("error", it) }
        })
        is PadCommand.RunningAppsRequest -> wrap("runningAppsRequest", buildJsonObject {
            put("requestID", command.requestID)
        })
        is PadCommand.RunningAppsResponse -> wrap("runningAppsResponse", buildJsonObject {
            put("requestID", command.requestID)
            put("apps", buildJsonArray { command.apps.forEach { add(encodeRunningApp(it)) } })
        })
        is PadCommand.ActivateApp -> wrap("activateApp", buildJsonObject {
            put("bundleIdentifier", command.bundleIdentifier)
        })
        is PadCommand.KeyTap -> wrap("keyTap", buildJsonObject {
            put("keyCode", command.keyCode.rawValue)
            put("modifiers", command.modifiers.rawValue)
            put("emitModifierFlagsChanged", command.emitModifierFlagsChanged)
        })
        is PadCommand.KeyState -> wrap("keyState", buildJsonObject {
            put("keyCode", command.keyCode.rawValue)
            put("modifiers", command.modifiers.rawValue)
            put("isDown", command.isDown)
        })
        is PadCommand.ModifierTap -> wrap("modifierTap", buildJsonObject {
            put("keyCode", command.keyCode.rawValue)
        })
        is PadCommand.SleepDisplay -> wrap("sleepDisplay")
        is PadCommand.SleepMac -> wrap("sleepMac")
        is PadCommand.WakeDisplay -> wrap("wakeDisplay")
        is PadCommand.MediaKey -> wrap("mediaKey", buildJsonObject {
            put("_0", command.key.rawValue)
        })
        is PadCommand.PasteFile -> wrap("pasteFile", buildJsonObject {
            put("requestID", command.requestID)
            put("chunk", encodeFileChunk(command.chunk))
        })
        is PadCommand.PasteImage -> wrap("pasteImage", buildJsonObject {
            put("requestID", command.requestID)
            put("data", b64(command.data))
            put("targetBundleID", command.targetBundleID)
        })
        is PadCommand.PasteText -> wrap("pasteText", buildJsonObject {
            put("requestID", command.requestID)
            put("text", command.text)
            put("pressReturnAfter", command.pressReturnAfter)
        })
        is PadCommand.PasteResult -> wrap("pasteResult", buildJsonObject {
            put("requestID", command.requestID)
            put("ok", command.ok)
            command.message?.let { put("message", it) }
        })
        is PadCommand.PointerDelta -> wrap("pointerDelta", buildJsonObject {
            put("dx", command.dx)
            put("dy", command.dy)
        })
        is PadCommand.ScrollDelta -> wrap("scrollDelta", buildJsonObject {
            put("dx", command.dx)
            put("dy", command.dy)
            put("phase", command.phase.rawValue)
        })
        is PadCommand.MouseClick -> wrap("mouseClick", buildJsonObject {
            put("button", command.button.rawValue)
        })
        is PadCommand.MouseButton -> wrap("mouseButton", buildJsonObject {
            put("button", command.button.rawValue)
            put("isDown", command.isDown)
        })
        is PadCommand.ApprovalRequest -> wrap("approvalRequest", buildJsonObject {
            put("requestID", command.requestID)
            put("title", command.title)
            put("detail", command.detail)
            put("requireBiometric", command.requireBiometric)
        })
        is PadCommand.ApprovalResponse -> wrap("approvalResponse", buildJsonObject {
            put("requestID", command.requestID)
            put("approved", command.approved)
            put("authenticatedWithBiometrics", command.authenticatedWithBiometrics)
            command.message?.let { put("message", it) }
        })
        is PadCommand.ApprovalCancelled -> wrap("approvalCancelled", buildJsonObject {
            put("requestID", command.requestID)
            command.reason?.let { put("reason", it) }
        })
        is PadCommand.ScreenCaptureRequest -> wrap("screenCaptureRequest", buildJsonObject {
            put("requestID", command.requestID)
            command.displayID?.let { put("displayID", it) }
            put("requestPermissionPrompt", command.requestPermissionPrompt)
        })
        is PadCommand.ScreenCaptureFrame -> wrap("screenCaptureFrame", buildJsonObject {
            put("requestID", command.requestID)
            put("captureID", command.captureID)
            put("displayID", command.displayID)
            put("displays", buildJsonArray { command.displays.forEach { add(encodeCaptureDisplay(it)) } })
            put("pixelWidth", command.pixelWidth)
            put("pixelHeight", command.pixelHeight)
            put("windows", buildJsonArray { command.windows.forEach { add(encodeCaptureWindow(it)) } })
            put("previewJPEG", b64(command.previewJPEG))
        })
        is PadCommand.ScreenCaptureError -> wrap("screenCaptureError", buildJsonObject {
            put("requestID", command.requestID)
            put("reason", command.reason.rawValue)
            put("message", command.message)
        })
        is PadCommand.ScreenCaptureCommit -> wrap("screenCaptureCommit", buildJsonObject {
            put("requestID", command.requestID)
            put("captureID", command.captureID)
            put("cropRect", encodeRect(command.cropRect))
            put("annotations", buildJsonArray { command.annotations.forEach { add(encodeCaptureAnnotation(it)) } })
            put("action", command.action.rawValue)
            command.targetBundleID?.let { put("targetBundleID", it) }
        })
        is PadCommand.ScreenCaptureCommitResult -> wrap("screenCaptureCommitResult", buildJsonObject {
            put("requestID", command.requestID)
            put("ok", command.ok)
            command.message?.let { put("message", it) }
            command.extractedText?.let { put("extractedText", it) }
            command.exportedImage?.let { put("exportedImage", b64(it)) }
        })
        is PadCommand.ScreenCaptureCancel -> wrap("screenCaptureCancel", buildJsonObject {
            put("captureID", command.captureID)
        })
        is PadCommand.LiveViewTargetsRequest -> wrap("liveViewTargetsRequest", buildJsonObject {
            put("requestID", command.requestID)
        })
        is PadCommand.LiveViewTargetsResponse -> wrap("liveViewTargetsResponse", buildJsonObject {
            put("requestID", command.requestID)
            put("targets", buildJsonArray { command.targets.forEach { add(encodeLiveViewTargetItem(it)) } })
        })
        is PadCommand.LiveViewStart -> wrap("liveViewStart", buildJsonObject {
            put("requestID", command.requestID)
            put("config", encodeLiveViewConfig(command.config))
            put("requestPermissionPrompt", command.requestPermissionPrompt)
        })
        is PadCommand.LiveViewOffer -> wrap("liveViewOffer", buildJsonObject {
            put("requestID", command.requestID)
            put("streamID", command.streamID)
            put("port", command.port)
            put("key", b64(command.key))
            put("metadata", encodeLiveViewMetadata(command.metadata))
        })
        is PadCommand.LiveViewUpdate -> wrap("liveViewUpdate", buildJsonObject {
            put("streamID", command.streamID)
            put("config", encodeLiveViewConfig(command.config))
        })
        is PadCommand.LiveViewState -> wrap("liveViewState", buildJsonObject {
            put("metadata", encodeLiveViewMetadata(command.metadata))
        })
        is PadCommand.LiveViewError -> wrap("liveViewError", buildJsonObject {
            command.requestID?.let { put("requestID", it) }
            command.streamID?.let { put("streamID", it) }
            put("reason", command.reason.rawValue)
            put("message", command.message)
        })
        is PadCommand.LiveViewStop -> wrap("liveViewStop", buildJsonObject {
            command.streamID?.let { put("streamID", it) }
        })
        is PadCommand.LiveViewRequestKeyframe -> wrap("liveViewRequestKeyframe", buildJsonObject {
            put("streamID", command.streamID)
        })
        is PadCommand.LiveViewPointer -> wrap("liveViewPointer", buildJsonObject {
            put("streamID", command.streamID)
            put("point", encodePoint(command.point))
            put("action", command.action.rawValue)
        })
        is PadCommand.LiveViewScroll -> wrap("liveViewScroll", buildJsonObject {
            put("streamID", command.streamID)
            put("point", encodePoint(command.point))
            put("dx", command.dx)
            put("dy", command.dy)
            put("phase", command.phase.rawValue)
        })
        is PadCommand.LiveViewActivateTarget -> wrap("liveViewActivateTarget", buildJsonObject {
            put("streamID", command.streamID)
        })
    }

    fun decodeCommand(obj: JsonObject): PadCommand {
        val (caseName, value) = obj.entries.firstOrNull()
            ?: throw PadFrameException("Empty PadCommand object")
        val b = value.jsonObject
        return when (caseName) {
            "hello" -> PadCommand.Hello(
                clientID = b.reqString("clientID"),
                clientName = b.reqString("clientName"),
                protocolVersion = b.reqInt("protocolVersion"),
                motionV1 = b.optBool("motionV1"),
                identityPublicKey = b.optBytes("identityPublicKey"),
                ephemeralPublicKey = b.optBytes("ephemeralPublicKey")
            )
            "authProof" -> PadCommand.AuthProof(unb64(b.reqString("signature")))
            "microphoneStart" -> PadCommand.MicrophoneStart(b.reqString("id"), unb64(b.reqString("publicKey")))
            "microphoneReady" -> PadCommand.MicrophoneReady(b.reqString("id"), unb64(b.reqString("publicKey")))
            "microphoneAudio" -> PadCommand.MicrophoneAudio(b.reqString("id"), unb64(b.reqString("packet")))
            "microphoneStop" -> PadCommand.MicrophoneStop(b.reqString("id"), b.optString("error"))
            "motionOffer" -> PadCommand.MotionOffer(b.reqInt("port"), unb64(b.reqString("key")))
            "motionStart" -> PadCommand.MotionStart(b.reqLong("epoch"))
            "motionSync" -> PadCommand.MotionSync(decodeMotionSnapshot(b.reqObj("_0")))
            "helloAck" -> PadCommand.HelloAck(
                accepted = b.reqBool("accepted"),
                status = PadHandshakeStatus.fromRaw(b.reqString("status"))
                    ?: throw PadFrameException("Unknown handshake status"),
                hostName = b.reqString("hostName"),
                protocolVersion = b.reqInt("protocolVersion"),
                reason = b.optString("reason"),
                ephemeralPublicKey = b.optBytes("ephemeralPublicKey"),
                challenge = b.optBytes("challenge"),
                hostID = b.optString("hostID")
            )
            "ping" -> PadCommand.Ping(b.reqString("id"))
            "pong" -> PadCommand.Pong(b.reqString("id"))
            "hostState" -> PadCommand.HostState(
                hostName = b.reqString("hostName"),
                appName = b.reqString("appName"),
                bundleIdentifier = b.optString("bundleIdentifier"),
                iconPNG = b.optBytes("iconPNG"),
                extendedKeys = b.optBool("extendedKeys"),
                mediaKeys = b.optBool("mediaKeys"),
                imagePaste = b.optBool("imagePaste"),
                screenCapture = b.optBool("screenCapture"),
                liveView = b.optBool("liveView"),
                bracketKeys = b.optBool("bracketKeys"),
                composerFocus = b.optBool("composerFocus"),
                voiceInputActive = b.optBool("voiceInputActive"),
                voiceInput = b.optObj("voiceInput")?.let {
                    PadVoiceInput(it.reqString("name"), it.optString("shortcut"), it.optBytes("iconPNG"))
                },
                appSwitcher = b.optBool("appSwitcher"),
                codexThreads = b.optBool("codexThreads"),
                phoneMicrophone = b.optBool("phoneMicrophone"),
                codexSelection = b.optBool("codexSelection"),
                focusNavigation = b.optBool("focusNavigation"),
                filePaste = b.optBool("filePaste"),
                codexArchive = b.optBool("codexArchive"),
                smartAction = b.optBool("smartAction"),
                dialogPrompts = b.optBool("dialogPrompts"),
                bluetoothReminders = b.optBool("bluetoothReminders"),
                wakeDisplay = b.optBool("wakeDisplay"),
                sleepControl = b.optBool("sleepControl")
            )
            "reminderPair" -> PadCommand.ReminderPair(b.reqString("request"), unb64(b.reqString("publicKey")))
            "reminderOffer" -> PadCommand.ReminderOffer(
                b.reqString("request"),
                b.reqString("service"),
                unb64(b.reqString("publicKey"))
            )
            "reminderStop" -> PadCommand.ReminderStop(b.reqString("service"))
            "dialogProbe" -> PadCommand.DialogProbe(b.reqString("request"))
            "dialogState" -> PadCommand.DialogState(
                b.reqString("request"),
                b.optObj("prompt")?.let { decodeDialogPrompt(it) }
            )
            "dialogReply" -> PadCommand.DialogReply(
                b.reqString("id"),
                PadDialogAction.fromRaw(b.reqString("action")) ?: throw PadFrameException("Unknown dialog action")
            )
            "smartAction" -> PadCommand.SmartAction(
                PadDialogAction.fromRaw(b.reqString("_0")) ?: throw PadFrameException("Unknown dialog action"),
                b.reqString("target")
            )
            "smartActionFailed" -> PadCommand.SmartActionFailed(b.reqString("message"))
            "focusCodexComposer" -> PadCommand.FocusCodexComposer
            "composerFocusFailed" -> PadCommand.ComposerFocusFailed
            "focusNavStart" -> PadCommand.FocusNavStart
            "focusNavStop" -> PadCommand.FocusNavStop
            "focusNavRefresh" -> PadCommand.FocusNavRefresh
            "focusNavMove" -> PadCommand.FocusNavMove(
                PadFocusDirection.fromRaw(b.reqString("direction"))
                    ?: throw PadFrameException("Unknown focus direction")
            )
            "focusNavJumpToInput" -> PadCommand.FocusNavJumpToInput
            "focusNavActivate" -> PadCommand.FocusNavActivate
            "focusNavState" -> PadCommand.FocusNavState(decodeFocusNavState(b.reqObj("_0")))
            "codexSelectionRequest" -> PadCommand.CodexSelectionRequest(b.reqString("request"))
            "codexSelection" -> PadCommand.CodexSelection(
                b.reqString("request"),
                b.optObj("thread")?.let { decodeCodexThread(it) }
            )
            "codexList" -> PadCommand.CodexList(b.reqString("request"), b.reqBool("more"), b.optString("project"))
            "codexPage" -> PadCommand.CodexPage(
                b.reqString("request"),
                b.reqArray("threads").map { decodeCodexThread(it.jsonObject) },
                b.reqBool("hasMore"),
                b.optString("error")
            )
            "codexArchive" -> PadCommand.CodexArchive(b.reqString("request"), b.reqString("thread"))
            "codexArchived" -> PadCommand.CodexArchived(b.reqString("request"), b.optString("error"))
            "codexOpen" -> PadCommand.CodexOpen(b.reqString("request"), b.reqString("thread"))
            "codexOpened" -> PadCommand.CodexOpened(b.reqString("request"), b.optString("error"))
            "runningAppsRequest" -> PadCommand.RunningAppsRequest(b.reqString("requestID"))
            "runningAppsResponse" -> PadCommand.RunningAppsResponse(
                b.reqString("requestID"),
                b.reqArray("apps").map { decodeRunningApp(it.jsonObject) }
            )
            "activateApp" -> PadCommand.ActivateApp(b.reqString("bundleIdentifier"))
            "keyTap" -> PadCommand.KeyTap(
                keyCode = PadKeyCode.fromRawValue(b.reqInt("keyCode"))
                    ?: throw PadFrameException("Unknown keyCode"),
                modifiers = PadModifierFlags(b.reqInt("modifiers")),
                emitModifierFlagsChanged = b.reqBool("emitModifierFlagsChanged")
            )
            "keyState" -> PadCommand.KeyState(
                keyCode = PadKeyCode.fromRawValue(b.reqInt("keyCode"))
                    ?: throw PadFrameException("Unknown keyCode"),
                modifiers = PadModifierFlags(b.reqInt("modifiers")),
                isDown = b.reqBool("isDown")
            )
            "modifierTap" -> PadCommand.ModifierTap(
                PadKeyCode.fromRawValue(b.reqInt("keyCode"))
                    ?: throw PadFrameException("Unknown modifier keyCode")
            )
            "sleepDisplay" -> PadCommand.SleepDisplay
            "sleepMac" -> PadCommand.SleepMac
            "wakeDisplay" -> PadCommand.WakeDisplay
            "mediaKey" -> PadCommand.MediaKey(
                PadMediaKey.fromRaw(b.reqString("_0")) ?: throw PadFrameException("Unknown mediaKey")
            )
            "pasteFile" -> PadCommand.PasteFile(b.reqString("requestID"), decodeFileChunk(b.reqObj("chunk")))
            "pasteImage" -> PadCommand.PasteImage(
                b.reqString("requestID"),
                unb64(b.reqString("data")),
                b.reqString("targetBundleID")
            )
            "pasteText" -> PadCommand.PasteText(
                b.reqString("requestID"),
                b.reqString("text"),
                b.reqBool("pressReturnAfter")
            )
            "pasteResult" -> PadCommand.PasteResult(
                b.reqString("requestID"),
                b.reqBool("ok"),
                b.optString("message")
            )
            "pointerDelta" -> PadCommand.PointerDelta(b.reqDouble("dx"), b.reqDouble("dy"))
            "scrollDelta" -> PadCommand.ScrollDelta(
                b.reqDouble("dx"),
                b.reqDouble("dy"),
                PadScrollPhase.fromRaw(b.reqString("phase")) ?: throw PadFrameException("Unknown scroll phase")
            )
            "mouseClick" -> PadCommand.MouseClick(
                PadMouseButton.fromRaw(b.reqString("button")) ?: throw PadFrameException("Unknown mouse button")
            )
            "mouseButton" -> PadCommand.MouseButton(
                PadMouseButton.fromRaw(b.reqString("button")) ?: throw PadFrameException("Unknown mouse button"),
                b.reqBool("isDown")
            )
            "approvalRequest" -> PadCommand.ApprovalRequest(
                b.reqString("requestID"),
                b.reqString("title"),
                b.reqString("detail"),
                b.reqBool("requireBiometric")
            )
            "approvalResponse" -> PadCommand.ApprovalResponse(
                b.reqString("requestID"),
                b.reqBool("approved"),
                b.reqBool("authenticatedWithBiometrics"),
                b.optString("message")
            )
            "approvalCancelled" -> PadCommand.ApprovalCancelled(b.reqString("requestID"), b.optString("reason"))
            "screenCaptureRequest" -> PadCommand.ScreenCaptureRequest(
                b.reqString("requestID"),
                b.optLong("displayID"),
                b.optBool("requestPermissionPrompt") ?: false
            )
            "screenCaptureFrame" -> PadCommand.ScreenCaptureFrame(
                requestID = b.reqString("requestID"),
                captureID = b.reqString("captureID"),
                displayID = b.reqLong("displayID"),
                displays = b.reqArray("displays").map { decodeCaptureDisplay(it.jsonObject) },
                pixelWidth = b.reqInt("pixelWidth"),
                pixelHeight = b.reqInt("pixelHeight"),
                windows = b.reqArray("windows").map { decodeCaptureWindow(it.jsonObject) },
                previewJPEG = unb64(b.reqString("previewJPEG"))
            )
            "screenCaptureError" -> PadCommand.ScreenCaptureError(
                b.reqString("requestID"),
                PadCaptureFailureReason.fromRaw(b.reqString("reason")),
                b.reqString("message")
            )
            "screenCaptureCommit" -> PadCommand.ScreenCaptureCommit(
                requestID = b.reqString("requestID"),
                captureID = b.reqString("captureID"),
                cropRect = decodeRect(b.reqObj("cropRect")),
                annotations = b.reqArray("annotations").map { decodeCaptureAnnotation(it.jsonObject) },
                action = PadCaptureAction.fromRaw(b.reqString("action"))
                    ?: throw PadFrameException("Unknown capture action"),
                targetBundleID = b.optString("targetBundleID")
            )
            "screenCaptureCommitResult" -> PadCommand.ScreenCaptureCommitResult(
                requestID = b.reqString("requestID"),
                ok = b.reqBool("ok"),
                message = b.optString("message"),
                extractedText = b.optString("extractedText"),
                exportedImage = b.optBytes("exportedImage")
            )
            "screenCaptureCancel" -> PadCommand.ScreenCaptureCancel(b.reqString("captureID"))
            "liveViewTargetsRequest" -> PadCommand.LiveViewTargetsRequest(b.reqString("requestID"))
            "liveViewTargetsResponse" -> PadCommand.LiveViewTargetsResponse(
                b.reqString("requestID"),
                b.reqArray("targets").map { decodeLiveViewTargetItem(it.jsonObject) }
            )
            "liveViewStart" -> PadCommand.LiveViewStart(
                b.reqString("requestID"),
                decodeLiveViewConfig(b.reqObj("config")),
                b.optBool("requestPermissionPrompt") ?: false
            )
            "liveViewOffer" -> PadCommand.LiveViewOffer(
                b.reqString("requestID"),
                b.reqString("streamID"),
                b.reqInt("port"),
                unb64(b.reqString("key")),
                decodeLiveViewMetadata(b.reqObj("metadata"))
            )
            "liveViewUpdate" -> PadCommand.LiveViewUpdate(
                b.reqString("streamID"),
                decodeLiveViewConfig(b.reqObj("config"))
            )
            "liveViewState" -> PadCommand.LiveViewState(decodeLiveViewMetadata(b.reqObj("metadata")))
            "liveViewError" -> PadCommand.LiveViewError(
                b.optString("requestID"),
                b.optString("streamID"),
                PadLiveViewFailureReason.fromRaw(b.reqString("reason")),
                b.reqString("message")
            )
            "liveViewStop" -> PadCommand.LiveViewStop(b.optString("streamID"))
            "liveViewRequestKeyframe" -> PadCommand.LiveViewRequestKeyframe(b.reqString("streamID"))
            "liveViewPointer" -> PadCommand.LiveViewPointer(
                b.reqString("streamID"),
                decodePoint(b.reqObj("point")),
                PadLiveViewPointerAction.fromRaw(b.reqString("action"))
                    ?: throw PadFrameException("Unknown live view pointer action")
            )
            "liveViewScroll" -> PadCommand.LiveViewScroll(
                b.reqString("streamID"),
                decodePoint(b.reqObj("point")),
                b.reqDouble("dx"),
                b.reqDouble("dy"),
                PadScrollPhase.fromRaw(b.reqString("phase")) ?: throw PadFrameException("Unknown scroll phase")
            )
            "liveViewActivateTarget" -> PadCommand.LiveViewActivateTarget(b.reqString("streamID"))
            else -> throw PadFrameException("Unknown PadCommand: $caseName")
        }
    }

    private fun JsonObject.reqString(key: String): String =
        this[key]?.jsonPrimitive?.contentOrNull ?: throw PadFrameException("Missing string '$key'")
    private fun JsonObject.optString(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { !it.contentOrNull.isNullOrEmpty() || it.isString }?.let {
            if (it == kotlinx.serialization.json.JsonNull) null else it.contentOrNull
        }
    private fun JsonObject.optBytes(key: String): ByteArray? = optString(key)?.let { unb64(it) }
    private fun JsonObject.reqInt(key: String): Int =
        this[key]?.jsonPrimitive?.int ?: throw PadFrameException("Missing int '$key'")
    private fun JsonObject.reqLong(key: String): Long =
        this[key]?.jsonPrimitive?.long ?: throw PadFrameException("Missing long '$key'")
    private fun JsonObject.optLong(key: String): Long? {
        val el = this[key] ?: return null
        if (el == kotlinx.serialization.json.JsonNull) return null
        return el.jsonPrimitive.long
    }
    private fun JsonObject.reqDouble(key: String): Double =
        this[key]?.jsonPrimitive?.double ?: throw PadFrameException("Missing double '$key'")
    private fun JsonObject.optDouble(key: String): Double? {
        val el = this[key] ?: return null
        if (el == kotlinx.serialization.json.JsonNull) return null
        return el.jsonPrimitive.double
    }
    private fun JsonObject.reqBool(key: String): Boolean =
        this[key]?.jsonPrimitive?.boolean ?: throw PadFrameException("Missing bool '$key'")
    private fun JsonObject.optBool(key: String): Boolean? {
        val el = this[key] ?: return null
        if (el == kotlinx.serialization.json.JsonNull) return null
        return el.jsonPrimitive.booleanOrNull
    }
    private fun JsonObject.reqObj(key: String): JsonObject =
        this[key]?.jsonObject ?: throw PadFrameException("Missing object '$key'")
    private fun JsonObject.optObj(key: String): JsonObject? {
        val el = this[key] ?: return null
        if (el == kotlinx.serialization.json.JsonNull) return null
        return el.jsonObject
    }
    private fun JsonObject.reqArray(key: String): JsonArray =
        this[key]?.jsonArray ?: throw PadFrameException("Missing array '$key'")
}

/**
 * Streaming reassembly buffer for arbitrary TCP chunk boundaries.
 */
class PadFrameBuffer(val maxFrameSize: Int = PadServiceConstants.MAX_FRAME_SIZE) {
    private var storage = ByteArray(0)

    fun appendBytes(chunk: ByteArray, offset: Int = 0, length: Int = chunk.size) {
        if (length <= 0) return
        val combined = ByteArray(storage.size + length)
        System.arraycopy(storage, 0, combined, 0, storage.size)
        System.arraycopy(chunk, offset, combined, storage.size, length)
        storage = combined
    }

    fun nextRawPayload(maxLength: Int = maxFrameSize): ByteArray? {
        if (storage.size < 4) return null
        val frameLength = ((storage[0].toInt() and 0xFF) shl 24) or
            ((storage[1].toInt() and 0xFF) shl 16) or
            ((storage[2].toInt() and 0xFF) shl 8) or
            (storage[3].toInt() and 0xFF)

        if (frameLength < 0 || frameLength > maxLength) {
            storage = ByteArray(0)
            throw PadFrameTooLargeException(frameLength, maxLength)
        }
        val totalNeeded = 4 + frameLength
        if (storage.size < totalNeeded) return null

        val payload = storage.copyOfRange(4, totalNeeded)
        storage = if (storage.size == totalNeeded) ByteArray(0) else storage.copyOfRange(totalNeeded, storage.size)
        return payload
    }

    fun append(chunk: ByteArray, offset: Int = 0, length: Int = chunk.size): List<PadCommand> {
        appendBytes(chunk, offset, length)
        val commands = mutableListOf<PadCommand>()
        while (true) {
            val raw = nextRawPayload() ?: break
            commands.add(PadFrameCodec.decodePayload(raw))
        }
        return commands
    }

    fun reset() {
        storage = ByteArray(0)
    }
}
