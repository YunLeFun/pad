package `fun`.yunle.pad.protocol

import `fun`.yunle.pad.input.MotionTiming
import `fun`.yunle.pad.input.PadAirMouseMapper
import `fun`.yunle.pad.input.PadCaretScrubber
import `fun`.yunle.pad.input.PadCodingGestures
import `fun`.yunle.pad.input.PadDraftSubmissionController
import `fun`.yunle.pad.input.PadTouchpadClick
import `fun`.yunle.pad.input.PadTouchpadKinematics
import `fun`.yunle.pad.input.Vec3
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.UUID

class PadProtocolTest {
    @Test
    fun roundTripsAllCoreCommandsThroughFraming() {
        val uid1 = "11111111-2222-3333-4444-555555555555"
        val uid2 = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        val samples = listOf<PadCommand>(
            PadCommand.Hello(
                clientID = "ABCDEF12-3456-7890-ABCD-EF1234567890",
                clientName = "Pixel 9",
                protocolVersion = PadServiceConstants.PROTOCOL_VERSION,
                motionV1 = true,
                identityPublicKey = ByteArray(32) { it.toByte() },
                ephemeralPublicKey = ByteArray(32) { (it + 32).toByte() }
            ),
            PadCommand.AuthProof(ByteArray(64) { 7 }),
            PadCommand.HelloAck(
                accepted = true,
                status = PadHandshakeStatus.AUTHORIZED,
                hostName = "MacBook Pro",
                protocolVersion = 2,
                hostID = uid1
            ),
            PadCommand.MotionOffer(port = 12345, key = ByteArray(32) { 3 }),
            PadCommand.MotionStart(epoch = 2L),
            PadCommand.MotionSync(PadMotionSnapshot(epoch = 2L, sequence = 5L, x = 1.5, y = -2.5, scrollX = 0.0, scrollY = 3.0)),
            PadCommand.Ping(uid1),
            PadCommand.Pong(uid1),
            PadCommand.HostState(
                hostName = "Mac",
                appName = "Codex",
                bundleIdentifier = "com.openai.codex",
                iconPNG = byteArrayOf(1, 2, 3),
                extendedKeys = true,
                mediaKeys = true,
                imagePaste = true,
                screenCapture = true,
                liveView = true,
                focusNavigation = true,
                filePaste = true,
                smartAction = true,
                dialogPrompts = true,
                wakeDisplay = true,
                sleepControl = true,
                voiceInput = PadVoiceInput("豆包输入法", "右⌥", byteArrayOf(4, 5, 6))
            ),
            PadCommand.DialogProbe(uid1),
            PadCommand.DialogState(uid1, PadDialogPrompt(uid2, "com.apple.Finder", "Allow?", "允许", "取消")),
            PadCommand.DialogReply(uid2, PadDialogAction.CONFIRM),
            PadCommand.SmartAction(PadDialogAction.CANCEL, "com.apple.Finder"),
            PadCommand.FocusNavStart,
            PadCommand.FocusNavStop,
            PadCommand.FocusNavRefresh,
            PadCommand.FocusNavMove(PadFocusDirection.DOWN),
            PadCommand.FocusNavJumpToInput,
            PadCommand.FocusNavActivate,
            PadCommand.FocusNavState(
                PadFocusNavState(
                    status = PadFocusNavStatus.ACTIVE,
                    appName = "Finder",
                    current = PadFocusElementSummary("允许", PadFocusElementRole.BUTTON, 1, 6, true),
                    boundaryHit = true
                )
            ),
            PadCommand.KeyTap(PadKeyCode.TAB, PadModifierFlags.SHIFT, true),
            PadCommand.KeyState(PadKeyCode.LEFT_SHIFT, PadModifierFlags.SHIFT, true),
            PadCommand.ModifierTap(PadKeyCode.LEFT_SHIFT),
            PadCommand.SleepDisplay,
            PadCommand.SleepMac,
            PadCommand.WakeDisplay,
            PadCommand.MediaKey(PadMediaKey.VOLUME_UP),
            PadCommand.PasteText("req-1", "你好，世界\nHello", true),
            PadCommand.PasteResult("req-1", true, null),
            PadCommand.PasteImage("img-1", byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47), "com.openai.codex"),
            PadCommand.PasteFile("f-1", PadFileChunk(uid1, "doc.pdf", "com.openai.codex", 4, 0, byteArrayOf(1, 2, 3, 4))),
            PadCommand.PointerDelta(12.5, -4.25),
            PadCommand.ScrollDelta(-3.0, 18.0, PadScrollPhase.CHANGED),
            PadCommand.MouseClick(PadMouseButton.RIGHT),
            PadCommand.MouseButton(PadMouseButton.LEFT, true),
            PadCommand.ApprovalRequest("ap-1", "确认", "详情", true),
            PadCommand.ApprovalResponse("ap-1", true, true, null),
            PadCommand.ApprovalCancelled("ap-1", "cancelled"),
            PadCommand.RunningAppsRequest("apps-1"),
            PadCommand.RunningAppsResponse("apps-1", listOf(PadRunningApp("com.openai.codex", "Codex", true, false, byteArrayOf(1)))),
            PadCommand.ActivateApp("com.openai.codex"),
            PadCommand.ScreenCaptureRequest("r1", 2L, true),
            PadCommand.ScreenCaptureFrame(
                "r1", "c1", 1L,
                listOf(PadCaptureDisplay(1L, "Built-in", 3024, 1964, true)),
                3024, 1964,
                listOf(PadCaptureWindow("Win", PadNormalizedRect(0.1, 0.2, 0.4, 0.5))),
                byteArrayOf(0xFF.toByte(), 0xD8.toByte())
            ),
            PadCommand.ScreenCaptureCommit(
                "r2", "c1",
                PadNormalizedRect(0.1, 0.1, 0.5, 0.5),
                listOf(PadCaptureAnnotation(listOf(PadNormalizedPoint(0.2, 0.2), PadNormalizedPoint(0.4, 0.4)), PadCaptureStrokeColor.RED)),
                PadCaptureAction.PASTE_TO_FRONTMOST_APP,
                "com.openai.codex"
            ),
            PadCommand.ScreenCaptureCommitResult("r2", true, null, "OCR text", byteArrayOf(5, 6)),
            PadCommand.ScreenCaptureCancel("c1"),
            PadCommand.LiveViewTargetsRequest("lv-1"),
            PadCommand.LiveViewTargetsResponse(
                "lv-1",
                listOf(PadLiveViewTargetItem("win:42", PadLiveViewTarget.Window(42L, "com.openai.codex"), "Codex", isFrontmost = true))
            ),
            PadCommand.LiveViewStart("lv-2", PadLiveViewConfig(PadLiveViewTarget.FollowFrontmost, PadLiveViewQuality.SHARP, 1600, 1000, 24, true), true),
            PadCommand.LiveViewOffer(
                "lv-2", "s-1", 54321, ByteArray(32) { 9 },
                PadLiveViewMetadata("s-1", PadLiveViewTarget.FollowFrontmost, "Codex", "com.openai.codex", 42L, 1L, 1280, 800, PadLiveViewStatus.STREAMING)
            ),
            PadCommand.LiveViewUpdate("s-1", PadLiveViewConfig(PadLiveViewTarget.Display(null), PadLiveViewQuality.SAVER)),
            PadCommand.LiveViewState(PadLiveViewMetadata("s-1", PadLiveViewTarget.Application("com.openai.codex"), "Codex", "com.openai.codex", null, 1L, 1280, 800, PadLiveViewStatus.PAUSED_MINIMIZED)),
            PadCommand.LiveViewError("lv-2", "s-1", PadLiveViewFailureReason.PERMISSION_DENIED, "denied"),
            PadCommand.LiveViewStop("s-1"),
            PadCommand.LiveViewRequestKeyframe("s-1"),
            PadCommand.LiveViewPointer("s-1", PadNormalizedPoint(0.25, 0.75), PadLiveViewPointerAction.DOUBLE_CLICK),
            PadCommand.LiveViewScroll("s-1", PadNormalizedPoint(0.5, 0.5), -4.0, 12.0, PadScrollPhase.CHANGED),
            PadCommand.LiveViewActivateTarget("s-1")
        )

        val stream = ByteArrayOutputStream()
        for (cmd in samples) {
            stream.write(PadFrameCodec.encode(cmd))
        }
        val wire = stream.toByteArray()
        val buf = PadFrameBuffer()
        val decoded = mutableListOf<PadCommand>()
        for (b in wire) {
            decoded.addAll(buf.append(byteArrayOf(b)))
        }
        assertEquals(samples, decoded)
    }

    @Test
    fun matchesSwiftCodableWireFormat() {
        assertEquals("""{"sleepDisplay":{}}""", String(PadFrameCodec.encodePayload(PadCommand.SleepDisplay)))
        assertEquals("""{"focusNavStart":{}}""", String(PadFrameCodec.encodePayload(PadCommand.FocusNavStart)))
        assertEquals("""{"mediaKey":{"_0":"volumeUp"}}""", String(PadFrameCodec.encodePayload(PadCommand.MediaKey(PadMediaKey.VOLUME_UP))))
        assertEquals(
            """{"keyTap":{"keyCode":48,"modifiers":2,"emitModifierFlagsChanged":true}}""",
            String(PadFrameCodec.encodePayload(PadCommand.KeyTap(PadKeyCode.TAB, PadModifierFlags.SHIFT, true)))
        )
        assertEquals(
            """{"smartAction":{"_0":"cancel","target":"com.apple.Finder"}}""",
            String(PadFrameCodec.encodePayload(PadCommand.SmartAction(PadDialogAction.CANCEL, "com.apple.Finder")))
        )
        assertEquals(
            """{"motionSync":{"_0":{"epoch":2,"sequence":0,"x":0.0,"y":0.0,"scrollX":0.0,"scrollY":0.0}}}""",
            String(PadFrameCodec.encodePayload(PadCommand.MotionSync(PadMotionSnapshot(epoch = 2L))))
        )
        val voice = """{"hostState":{"hostName":"Mac","appName":"Finder","voiceInput":{"name":"豆包输入法","shortcut":"右⌥","iconPNG":"AQID"}}}"""
        val state = PadFrameCodec.decodePayload(voice.toByteArray()) as PadCommand.HostState
        assertEquals(PadVoiceInput("豆包输入法", "右⌥", byteArrayOf(1, 2, 3)), state.voiceInput)
        assertNull(state.iconPNG)

        // Legacy hostState missing optional fields
        val legacy = """{"hostState":{"hostName":"OldMac","appName":"Finder"}}""".toByteArray()
        val decoded = PadFrameCodec.decodePayload(legacy) as PadCommand.HostState
        assertEquals("OldMac", decoded.hostName)
        assertEquals("Finder", decoded.appName)
        assertNull(decoded.voiceInput)
        assertNull(decoded.liveView)
        assertNull(decoded.focusNavigation)
    }

    @Test(expected = PadFrameTooLargeException::class)
    fun rejectsOversizedFrame() {
        val len = PadServiceConstants.MAX_FRAME_SIZE + 1
        val header = byteArrayOf(
            ((len ushr 24) and 0xFF).toByte(),
            ((len ushr 16) and 0xFF).toByte(),
            ((len ushr 8) and 0xFF).toByte(),
            (len and 0xFF).toByte()
        )
        PadFrameBuffer().append(header)
    }

    @Test
    fun deviceShortCodeAndAppProfiles() {
        assertEquals("AB12CD", PadDeviceIdentity.shortCode("ab12cd34-5678-90ef"))
        assertEquals("A90000", PadDeviceIdentity.shortCode("a9"))
        assertEquals("000000", PadDeviceIdentity.shortCode("---"))

        assertEquals(PadAppProfileKind.TERMINAL, PadAppProfile.resolve("Ghostty", "com.mitchellh.ghostty").kind)
        assertEquals(PadAppProfileKind.CODEX, PadAppProfile.resolve("Codex", "com.openai.codex").kind)
        assertEquals(PadAppProfileKind.PASEO, PadAppProfile.resolve("Paseo", "sh.paseo.desktop").kind)
        assertEquals(PadAppProfileKind.ANTIGRAVITY, PadAppProfile.resolve("Antigravity", "com.google.antigravity").kind)
        assertEquals(PadAppProfileKind.STANDARD, PadAppProfile.resolve("Chrome", "com.google.Chrome").kind)

        assertTrue(PadHostPlatform.isWindowsBundleID("win:code.exe"))
        assertTrue(PadHostPlatform.isWindowsBundleID("windows.desktop"))
        assertFalse(PadHostPlatform.isWindowsBundleID("com.openai.codex"))
        assertEquals("⌘Z", PadHostPlatform.adaptLegend("⌘Z", isWindows = false))
        assertEquals("Ctrl+Z", PadHostPlatform.adaptLegend("⌘Z", isWindows = true))
        assertEquals("Ctrl+Shift+Z", PadHostPlatform.adaptLegend("⇧⌘Z", isWindows = true))
        assertEquals("Ctrl+C", PadHostPlatform.adaptLegend("⌃C", isWindows = true))
        assertEquals("Alt+Tab", PadHostPlatform.adaptLegend("⌘Tab", isWindows = true))
        assertEquals("Win+L", PadHostPlatform.adaptLegend("⌃⌘Q", isWindows = true))
        assertEquals("Win", PadHostPlatform.adaptLegend("⌘Space", isWindows = true))
        assertEquals("Alt+F4", PadHostPlatform.adaptLegend("⌘Q", isWindows = true))
        assertEquals("Ctrl+Shift+Tab", PadHostPlatform.adaptLegend("⌃⇧Tab", isWindows = true))
        assertEquals("Ctrl+↩", PadHostPlatform.adaptLegend("⌘↩", isWindows = true))
        assertEquals("Alt+↩", PadHostPlatform.adaptLegend("⌥↩", isWindows = true))
        assertEquals("Shift+↩", PadHostPlatform.adaptLegend("⇧↩", isWindows = true))
    }

    @Test
    fun inputKinematicsAndDraftController() {
        val delta = PadTouchpadKinematics.pointerDelta(10.0, 0.0, 1.0 / 120.0)
        assertNotNull(delta)
        assertTrue(delta!!.first > 14.5) // Velocity boost applies

        val scrubber = PadCaretScrubber()
        val cmds = scrubber.feed(40.0, 2.0, isSelecting = true, wordJump = false)
        assertEquals(2, cmds.size)
        assertTrue(cmds.all { it is PadCommand.KeyTap && it.keyCode == PadKeyCode.RIGHT_ARROW })

        val click = PadTouchpadClick()
        click.begin(2, 0.0, 0.01)
        assertEquals(PadMouseButton.RIGHT, click.resolve(1.0, 0.2, lifting = false))
        assertNull(click.resolve(1.0, 0.21, lifting = true))

        val coding = PadCodingGestures()
        assertEquals("tab", coding.finish(2, 0.1, 1.0, 1.0, tipOffset = 20.0))
        assertEquals("shift-tab", coding.finish(2, 0.1, 2.0, 1.0, tipOffset = -20.0))
        assertEquals("return", coding.finish(3, 0.4, 3.0, 1.0))

        val airMouse = PadAirMouseMapper()
        val air = airMouse.delta(Vec3(0.0, -0.5, 0.0), Vec3(0.0, -1.0, 0.0), 0.016)
        assertNotNull(air)
        assertTrue(air!!.first > 0.0)

        val draft = PadDraftSubmissionController("hello")
        val sub = draft.beginSubmission("sess-1")
        assertNotNull(sub)
        draft.draftText = "hello world" // Edit while in-flight
        assertTrue(draft.completeSubmission(sub!!.first, "sess-1", true, null))
        assertEquals("hello world", draft.draftText) // Must NOT clear newer revision!

        val timing = MotionTiming()
        timing.sent(1L, 1L, 1_000_000L)
        timing.received(1L, 1L, 6_000_000L)
        timing.sent(1L, 2L, 10_000_000L)
        timing.received(1L, 2L, 17_000_000L)
        val report = timing.report()
        assertNotNull(report)
        assertEquals(2, report!!.count)
        assertEquals(6.0, report.medianMs, 0.01)
        assertEquals(2.0, report.jitterMs!!, 0.01)
        assertFalse(PadNormalizedRect(0.9, 0.9, 0.2, 0.2).isValid)
    }

    @Test
    fun actionPaletteAndColorTokens() {
        assertEquals(PadActionPalette.COLORFUL, PadActionPalette.fromRaw(null))
        assertEquals(PadActionPalette.COLORFUL, PadActionPalette.fromRaw("unknown"))
        assertEquals(PadActionPalette.COLORFUL, PadActionPalette.fromRaw("colorful"))
        assertEquals(PadActionPalette.MONOCHROME, PadActionPalette.fromRaw("monochrome"))
        assertEquals(PadActionPalette.MINIMAL, PadActionPalette.fromRaw("minimal"))
        assertEquals("yunpad.actionPalette", PadActionPalette.STORAGE_KEY)

        assertEquals(PadActionColorToken.Hex(0x3366CC), PadActionColorToken.from("#3366CC"))
        assertEquals(PadActionColorToken.Teal, PadActionColorToken.from("teal"))
        assertEquals(PadActionColorToken.Indigo, PadActionColorToken.from("invalid"))
        assertEquals(PadActionColorToken.Indigo, PadActionColorToken.from("#12345"))
        assertEquals(PadActionColorToken.Indigo, PadActionColorToken.from(null))

        assertEquals(PadActionColorToken.Red, PadActionColorToken.categoryColor("interrupt"))
        assertEquals(PadActionColorToken.Red, PadActionColorToken.categoryColor("close-tab"))
        assertEquals(PadActionColorToken.Red, PadActionColorToken.categoryColor("sleep-mac"))
        assertEquals(PadActionColorToken.Teal, PadActionColorToken.categoryColor("copy"))
        assertEquals(PadActionColorToken.Teal, PadActionColorToken.categoryColor("undo-voice"))
        assertEquals(PadActionColorToken.Teal, PadActionColorToken.categoryColor("clear-line"))
        assertEquals(PadActionColorToken.Indigo, PadActionColorToken.categoryColor("tab"))
        assertEquals(PadActionColorToken.Indigo, PadActionColorToken.categoryColor("lock-screen"))
        assertEquals(PadActionColorToken.Orange, PadActionColorToken.categoryColor("find"))
        assertEquals(PadActionColorToken.Orange, PadActionColorToken.categoryColor("archive-chat"))
        assertEquals(PadActionColorToken.Blue, PadActionColorToken.categoryColor("escape"))
        assertEquals(PadActionColorToken.Blue, PadActionColorToken.categoryColor("select-all"))
        assertEquals(PadActionColorToken.Accent, PadActionColorToken.categoryColor("voice-f6"))
        assertEquals(PadActionColorToken.Accent, PadActionColorToken.categoryColor("return"))

        assertEquals(PadActionColorToken.Orange, PadActionColorToken.stripColor("archive-chat"))
        assertEquals(PadActionColorToken.Accent, PadActionColorToken.stripColor("prev-tab"))
        assertEquals(PadActionColorToken.Green, PadActionColorToken.stripColor("custom-123", "green"))
        assertEquals(PadActionColorToken.Hex(0xABCDEF), PadActionColorToken.stripColor("custom-456", "#ABCDEF"))

        assertEquals(PadActionColorToken.Teal, PadActionColorToken.Teal.resolved(PadActionPalette.COLORFUL))
        assertEquals(PadActionColorToken.Accent, PadActionColorToken.Teal.resolved(PadActionPalette.MONOCHROME))
        assertEquals(PadActionColorToken.Primary, PadActionColorToken.Teal.resolved(PadActionPalette.MINIMAL))
    }

    @Test
    fun appSwitcherPinsSortSearchAndWindowsStability() {
        val zoom = PadRunningApp("us.zoom", "Zoom", isFrontmost = true)
        val notes = PadRunningApp("com.apple.Notes", "Notes")
        val mail = PadRunningApp("com.apple.mail", "Mail")
        val safari = PadRunningApp("com.apple.Safari", "Safari")
        val apps = listOf(zoom, notes, mail, safari)

        var pins = PadAppPins()
        assertEquals(apps, pins.ordered(apps, PadAppSort.RECENT))
        assertEquals(listOf(mail, notes, safari, zoom), pins.ordered(apps, PadAppSort.NAME))

        pins = pins.toggle(safari).toggle(notes)
        assertTrue(pins.contains(safari))
        assertTrue(pins.contains(notes))
        assertFalse(pins.contains(zoom))
        assertEquals(listOf(safari, notes, zoom, mail), pins.ordered(apps, PadAppSort.RECENT))
        assertEquals(listOf(safari, notes, mail, zoom), pins.ordered(apps, PadAppSort.NAME))
        assertEquals(listOf(safari, notes, mail), pins.ordered(apps, PadAppSort.NAME, query = " APPLE "))
        assertEquals(listOf(zoom), pins.ordered(apps, PadAppSort.RECENT, query = "zoo"))
        assertEquals(listOf(notes, zoom), pins.ordered(listOf(zoom, notes), PadAppSort.RECENT))

        // Hidden/closed pin slots remain intact when reordering visible pins.
        var slotPins = PadAppPins().toggle(zoom).toggle(mail).toggle(safari)
        slotPins = slotPins.reorderVisiblePins(listOf(safari, zoom))
        assertEquals(listOf(safari, mail, zoom, notes), slotPins.ordered(apps, PadAppSort.RECENT))
        assertEquals(listOf(safari, mail, zoom, notes), slotPins.ordered(apps, PadAppSort.NAME))

        // moveVisiblePin up/down and boundary no-ops.
        assertEquals(slotPins, slotPins.moveVisiblePin(listOf(safari, mail, zoom), safari, -1))
        assertEquals(slotPins, slotPins.moveVisiblePin(listOf(safari, mail, zoom), zoom, +1))
        slotPins = slotPins.moveVisiblePin(listOf(safari, mail, zoom), zoom, -1)
        assertEquals(listOf(safari, zoom, mail, notes), slotPins.ordered(apps, PadAppSort.RECENT))

        pins = pins.toggle(notes)
        assertEquals(listOf(safari, zoom, notes, mail), pins.ordered(apps, PadAppSort.RECENT))

        // Windows stability across hwnd changes and multi-window process grouping.
        val codeOld = PadRunningApp("hwnd:1001", "Code · main.go")
        val codeRestarted = PadRunningApp("hwnd:9999", "Code · settings.json")
        val chrome1 = PadRunningApp("hwnd:2001", "chrome · GitHub")
        val chrome2 = PadRunningApp("hwnd:2002", "chrome · Docs")
        val notepad = PadRunningApp("hwnd:3001", "Untitled - Notepad")

        assertEquals("winapp:code", PadAppPins.pinKey(codeOld))
        assertEquals("winapp:code", PadAppPins.pinKey(codeRestarted))
        assertEquals("winapp:chrome", PadAppPins.pinKey(chrome1))
        assertEquals("winapp:chrome", PadAppPins.pinKey(chrome2))
        assertEquals("winapp:untitled - notepad", PadAppPins.pinKey(notepad))
        assertEquals(
            PadAppPins.pinKey(PadRunningApp("hwnd:4001", "微信")),
            PadAppPins.pinKey(PadRunningApp("hwnd:4002", "微信 · 朋友圈"))
        )
        assertEquals("winapp:微信", PadAppPins.pinKey(PadRunningApp("hwnd:4001", "微信")))

        var winPins = PadAppPins().toggle(codeOld).toggle(chrome1)
        assertTrue(winPins.contains(codeRestarted))
        assertTrue(winPins.contains(chrome2))
        val restartedList = listOf(notepad, chrome2, codeRestarted, chrome1)
        assertEquals(
            listOf(codeRestarted, chrome2, chrome1, notepad),
            winPins.ordered(restartedList, PadAppSort.RECENT)
        )
        winPins = winPins.moveVisiblePin(listOf(codeRestarted, chrome2, chrome1), chrome2, -1)
        assertEquals(
            listOf(chrome2, chrome1, codeRestarted, notepad),
            winPins.ordered(restartedList, PadAppSort.RECENT)
        )
        winPins = winPins.reorderVisiblePins(listOf(codeRestarted, chrome1, chrome2))
        assertEquals(
            listOf(codeRestarted, chrome2, chrome1, notepad),
            winPins.ordered(restartedList, PadAppSort.RECENT)
        )
    }
}
