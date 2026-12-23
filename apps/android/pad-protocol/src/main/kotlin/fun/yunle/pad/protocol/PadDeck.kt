package `fun`.yunle.pad.protocol

import java.util.UUID

enum class PadDeckButtonStyle {
    ACCENT,
    PRIMARY,
    DESTRUCTIVE,
    STANDARD
}

data class PadDeckButton(
    val id: String,
    val title: String,
    val subtitle: String,
    val command: PadCommand,
    val style: PadDeckButtonStyle = PadDeckButtonStyle.STANDARD,
    val repeatable: Boolean = false
)

enum class PadQueueShortcut(val rawValue: String, val displayName: String) {
    ENTER("↩", "回车"),
    COMMAND_ENTER("⌘↩", "Command + 回车"),
    SHIFT_ENTER("⇧↩", "Shift + 回车"),
    OPTION_ENTER("⌥↩", "Option + 回车"),
    COMMAND_SHIFT_ENTER("⌘⇧↩", "Command + Shift + 回车"),
    TAB("⇥", "Tab");

    val command: PadCommand
        get() {
            val mods = when (this) {
                ENTER, TAB -> PadModifierFlags.NONE
                COMMAND_ENTER -> PadModifierFlags.COMMAND
                SHIFT_ENTER -> PadModifierFlags.SHIFT
                OPTION_ENTER -> PadModifierFlags.OPTION
                COMMAND_SHIFT_ENTER -> PadModifierFlags.COMMAND + PadModifierFlags.SHIFT
            }
            return PadCommand.KeyTap(
                keyCode = if (this == TAB) PadKeyCode.TAB else PadKeyCode.RETURN_KEY,
                modifiers = mods,
                emitModifierFlagsChanged = !mods.isEmpty()
            )
        }

    val longPressChoices: List<PadQueueShortcut>
        get() {
            val defaults = listOf(SHIFT_ENTER, COMMAND_ENTER, OPTION_ENTER, COMMAND_SHIFT_ENTER)
            return if (this == ENTER) defaults else listOf(this) + defaults.filter { it != this }
        }

    fun alternatives(pinned: PadQueueShortcut): List<PadQueueShortcut> =
        (listOf(ENTER) + pinned.longPressChoices).filter { it != this }

    companion object {
        fun fromRaw(raw: String?): PadQueueShortcut =
            entries.firstOrNull { it.rawValue == raw } ?: ENTER
    }
}

data class PadShortcut(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val title: String,
    val key: PadKeyCode,
    val modifiers: PadModifierFlags,
    val appBundleID: String? = null,
    val appName: String? = null,
    val colorID: String? = null
) {
    val normalizedBundleID: String?
        get() = appBundleID?.trim()?.takeIf { it.isNotEmpty() }?.lowercase()

    val isGlobal: Boolean get() = normalizedBundleID == null

    val scopeLabel: String
        get() = appName?.trim()?.takeIf { it.isNotEmpty() }
            ?: appBundleID?.trim()?.takeIf { it.isNotEmpty() }
            ?: "全部应用"

    val legend: String
        get() = buildString {
            if (modifiers.contains(PadModifierFlags.CONTROL)) append("⌃")
            if (modifiers.contains(PadModifierFlags.OPTION)) append("⌥")
            if (modifiers.contains(PadModifierFlags.SHIFT)) append("⇧")
            if (modifiers.contains(PadModifierFlags.COMMAND)) append("⌘")
            append(LEGENDS[key].orEmpty())
        }

    val isValid: Boolean
        get() = title.trim().isNotEmpty() &&
            KEYS.contains(key) &&
            !modifiers.isEmpty() &&
            modifiers.isSubsetOf(ALLOWED_MODIFIERS)

    fun appliesTo(frontmostBundleID: String?): Boolean {
        val expected = normalizedBundleID ?: return true
        val actual = frontmostBundleID?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: return false
        return actual == expected
    }

    fun command(extendedKeys: Boolean): PadCommand? {
        if (!isValid) return null
        if (!extendedKeys && key !in LEGACY_KEYS) return null
        return PadCommand.KeyTap(keyCode = key, modifiers = modifiers, emitModifierFlagsChanged = true)
    }

    companion object {
        private val ALLOWED_MODIFIERS =
            PadModifierFlags.COMMAND + PadModifierFlags.OPTION + PadModifierFlags.CONTROL + PadModifierFlags.SHIFT

        val KEYS: List<PadKeyCode> = listOf(
            PadKeyCode.A, PadKeyCode.B, PadKeyCode.C, PadKeyCode.D, PadKeyCode.E, PadKeyCode.F,
            PadKeyCode.G, PadKeyCode.H, PadKeyCode.I, PadKeyCode.J, PadKeyCode.K, PadKeyCode.L,
            PadKeyCode.M, PadKeyCode.N, PadKeyCode.O, PadKeyCode.P, PadKeyCode.Q, PadKeyCode.R,
            PadKeyCode.S, PadKeyCode.T, PadKeyCode.U, PadKeyCode.V, PadKeyCode.W, PadKeyCode.X,
            PadKeyCode.Y, PadKeyCode.Z,
            PadKeyCode.ZERO, PadKeyCode.ONE, PadKeyCode.TWO, PadKeyCode.THREE, PadKeyCode.FOUR,
            PadKeyCode.FIVE, PadKeyCode.SIX, PadKeyCode.SEVEN, PadKeyCode.EIGHT, PadKeyCode.NINE,
            PadKeyCode.TAB, PadKeyCode.RETURN_KEY, PadKeyCode.SPACE, PadKeyCode.ESCAPE,
            PadKeyCode.LEFT_ARROW, PadKeyCode.RIGHT_ARROW, PadKeyCode.UP_ARROW, PadKeyCode.DOWN_ARROW,
            PadKeyCode.MINUS, PadKeyCode.EQUAL, PadKeyCode.F5, PadKeyCode.F6,
            PadKeyCode.LEFT_BRACKET, PadKeyCode.RIGHT_BRACKET
        )

        private val LEGACY_KEYS = setOf(
            PadKeyCode.A, PadKeyCode.Z, PadKeyCode.C, PadKeyCode.V, PadKeyCode.W, PadKeyCode.E,
            PadKeyCode.U, PadKeyCode.EQUAL, PadKeyCode.MINUS, PadKeyCode.TAB, PadKeyCode.RETURN_KEY,
            PadKeyCode.SPACE, PadKeyCode.ESCAPE, PadKeyCode.LEFT_ARROW, PadKeyCode.RIGHT_ARROW,
            PadKeyCode.UP_ARROW, PadKeyCode.DOWN_ARROW, PadKeyCode.F5, PadKeyCode.F6
        )

        val LEGENDS: Map<PadKeyCode, String> = KEYS.zip(
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map { it.toString() } +
                listOf("Tab", "↩", "␣", "Esc", "←", "→", "↑", "↓", "−", "=", "F5", "F6", "[", "]")
        ).toMap()
    }
}

data class PadStripShortcut(
    val id: String,
    val title: String,
    val key: PadKeyCode,
    val modifiers: PadModifierFlags,
    val sensitive: Boolean = false
) {
    val shortcut = PadShortcut(id = id, title = title, key = key, modifiers = modifiers)
    val legend: String get() = shortcut.legend
    fun command(extendedKeys: Boolean): PadCommand? = shortcut.command(extendedKeys)
}

enum class PadAppProfileKind {
    STANDARD,
    TERMINAL,
    CODEX,
    PASEO,
    ANTIGRAVITY
}

data class PadAppProfile(
    val kind: PadAppProfileKind,
    val statusHint: String? = null,
    val stripShortcuts: List<PadStripShortcut>
) {
    val isTerminal: Boolean get() = kind == PadAppProfileKind.TERMINAL
    val deck: List<PadDeckButton>
        get() = if (isTerminal) PadDeckProfile.terminalDeck else PadDeckProfile.vibeCodingDefault

    companion object {
        const val CODEX_BUNDLE_ID = "com.openai.codex"

        val appSwitch = PadStripShortcut("app-switch", "切换应用", PadKeyCode.TAB, PadModifierFlags.COMMAND)
        private val prevTab = PadStripShortcut("prev-tab", "上一标签", PadKeyCode.TAB, PadModifierFlags.CONTROL + PadModifierFlags.SHIFT)
        private val nextTab = PadStripShortcut("next-tab", "下一标签", PadKeyCode.TAB, PadModifierFlags.CONTROL)

        val standard = PadAppProfile(PadAppProfileKind.STANDARD, null, listOf(prevTab, nextTab))
        val terminal = PadAppProfile(PadAppProfileKind.TERMINAL, "终端模式", listOf(prevTab, nextTab))

        val paseo = PadAppProfile(
            PadAppProfileKind.PASEO,
            stripShortcuts = listOf(
                PadStripShortcut("paseo-prev", "上一会话", PadKeyCode.LEFT_BRACKET, PadModifierFlags.COMMAND),
                PadStripShortcut("paseo-next", "下一会话", PadKeyCode.RIGHT_BRACKET, PadModifierFlags.COMMAND),
                PadStripShortcut("prev-tab", "上一标签", PadKeyCode.LEFT_BRACKET, PadModifierFlags.COMMAND + PadModifierFlags.SHIFT),
                PadStripShortcut("next-tab", "下一标签", PadKeyCode.RIGHT_BRACKET, PadModifierFlags.COMMAND + PadModifierFlags.SHIFT),
                PadStripShortcut("paseo-recent", "最近会话", PadKeyCode.TAB, PadModifierFlags.CONTROL)
            )
        )

        val codex = PadAppProfile(
            PadAppProfileKind.CODEX,
            stripShortcuts = listOf(
                PadStripShortcut("prev-chat", "上一标签", PadKeyCode.TAB, PadModifierFlags.CONTROL + PadModifierFlags.SHIFT),
                PadStripShortcut("next-chat", "下一标签", PadKeyCode.TAB, PadModifierFlags.CONTROL),
                PadStripShortcut("new-chat", "新建会话", PadKeyCode.N, PadModifierFlags.COMMAND),
                PadStripShortcut("recent-chat", "最近会话", PadKeyCode.TWO, PadModifierFlags.COMMAND + PadModifierFlags.OPTION),
                PadStripShortcut("history-back", "后退", PadKeyCode.LEFT_BRACKET, PadModifierFlags.COMMAND),
                PadStripShortcut("history-forward", "前进", PadKeyCode.RIGHT_BRACKET, PadModifierFlags.COMMAND),
                PadStripShortcut("attention-chat", "待处理会话", PadKeyCode.A, PadModifierFlags.COMMAND + PadModifierFlags.OPTION),
                PadStripShortcut("search-chat", "搜索会话", PadKeyCode.K, PadModifierFlags.COMMAND)
            )
        )

        val antigravity = PadAppProfile(
            PadAppProfileKind.ANTIGRAVITY,
            stripShortcuts = listOf(
                PadStripShortcut("prev-chat", "上一会话", PadKeyCode.UP_ARROW, PadModifierFlags.OPTION),
                PadStripShortcut("next-chat", "下一会话", PadKeyCode.DOWN_ARROW, PadModifierFlags.OPTION),
                PadStripShortcut("new-chat", "新建会话", PadKeyCode.N, PadModifierFlags.COMMAND),
                PadStripShortcut("search-chat", "搜索会话", PadKeyCode.K, PadModifierFlags.COMMAND),
                PadStripShortcut("archive-chat", "归档会话", PadKeyCode.A, PadModifierFlags.COMMAND + PadModifierFlags.OPTION, sensitive = true)
            )
        )

        fun resolve(frontmostAppName: String?, bundleIdentifier: String?): PadAppProfile {
            val bid = bundleIdentifier?.trim()?.lowercase().orEmpty()
            val name = frontmostAppName?.trim()?.lowercase().orEmpty()
            return when {
                bid == "com.google.antigravity" || bid.startsWith("com.google.antigravity.") -> antigravity
                bid == "sh.paseo.desktop" || (bid.isEmpty() && name == "paseo") -> paseo
                bid == CODEX_BUNDLE_ID -> codex
                PadDeckProfile.isTerminalApp(frontmostAppName, bundleIdentifier) -> terminal
                bid.isEmpty() && name == "antigravity" -> antigravity
                bid.isEmpty() && name == "codex" -> codex
                else -> standard
            }
        }

        fun matchingShortcuts(shortcuts: List<PadShortcut>, frontmostBundleID: String?): List<PadShortcut> =
            shortcuts.filter { it.isValid && it.appliesTo(frontmostBundleID) }
    }
}

object PadDeckProfile {
    val escape = PadDeckButton(
        "escape", "取消", "Esc",
        PadCommand.KeyTap(PadKeyCode.ESCAPE, PadModifierFlags.NONE, false)
    )
    val interrupt = PadDeckButton(
        "interrupt", "中断", "⌃C",
        PadCommand.KeyTap(PadKeyCode.C, PadModifierFlags.CONTROL, true),
        PadDeckButtonStyle.DESTRUCTIVE
    )
    val copy = PadDeckButton(
        "copy", "复制", "⌘C",
        PadCommand.KeyTap(PadKeyCode.C, PadModifierFlags.COMMAND, true)
    )
    val paste = PadDeckButton(
        "paste", "粘贴", "⌘V",
        PadCommand.KeyTap(PadKeyCode.V, PadModifierFlags.COMMAND, true)
    )
    val cut = PadDeckButton(
        "cut", "剪切", "⌘X",
        PadCommand.KeyTap(PadKeyCode.X, PadModifierFlags.COMMAND, true),
        PadDeckButtonStyle.DESTRUCTIVE
    )
    val redo = PadDeckButton(
        "redo", "重做", "⇧⌘Z",
        PadCommand.KeyTap(PadKeyCode.Z, PadModifierFlags.COMMAND + PadModifierFlags.SHIFT, true)
    )
    val find = PadDeckButton(
        "find", "查找", "⌘F",
        PadCommand.KeyTap(PadKeyCode.F, PadModifierFlags.COMMAND, true)
    )
    val save = PadDeckButton(
        "save", "保存", "⌘S",
        PadCommand.KeyTap(PadKeyCode.S, PadModifierFlags.COMMAND, true)
    )
    val newTab = PadDeckButton(
        "new-tab", "新建标签", "⌘T",
        PadCommand.KeyTap(PadKeyCode.T, PadModifierFlags.COMMAND, true)
    )
    val closeTab = PadDeckButton(
        "close-tab", "关闭标签", "⌘W",
        PadCommand.KeyTap(PadKeyCode.W, PadModifierFlags.COMMAND, true),
        PadDeckButtonStyle.DESTRUCTIVE
    )
    val reopenTab = PadDeckButton(
        "reopen-tab", "恢复标签", "⇧⌘T",
        PadCommand.KeyTap(PadKeyCode.T, PadModifierFlags.COMMAND + PadModifierFlags.SHIFT, true)
    )
    val spotlight = PadDeckButton(
        "spotlight", "聚焦搜索", "⌘Space",
        PadCommand.KeyTap(PadKeyCode.SPACE, PadModifierFlags.COMMAND, true)
    )
    val lockScreen = PadDeckButton(
        "lock-screen", "锁屏", "⌃⌘Q",
        PadCommand.KeyTap(PadKeyCode.Q, PadModifierFlags.CONTROL + PadModifierFlags.COMMAND, true)
    )
    val shiftReturn = PadDeckButton(
        "shift-return", "Shift + 回车", "⇧↩",
        PadQueueShortcut.SHIFT_ENTER.command
    )
    val bareShift = PadDeckButton(
        "bare-shift", "中/英", "Shift",
        PadCommand.ModifierTap(PadKeyCode.LEFT_SHIFT)
    )
    val shiftTab = PadDeckButton(
        "shift-tab", "Shift+Tab", "切模式",
        PadCommand.KeyTap(PadKeyCode.TAB, PadModifierFlags.SHIFT, true)
    )
    val terminalClearLine = PadDeckButton(
        "clear-line", "清空行", "⌃U",
        PadCommand.KeyTap(PadKeyCode.U, PadModifierFlags.CONTROL, true),
        PadDeckButtonStyle.DESTRUCTIVE
    )

    val vibeCodingDefault: List<PadDeckButton> = listOf(
        PadDeckButton(
            "voice-f6", "语音输入", "F6",
            PadCommand.KeyTap(PadKeyCode.F6, PadModifierFlags.NONE, false),
            PadDeckButtonStyle.ACCENT
        ),
        PadDeckButton(
            "return", "回车发送", "⏎",
            PadCommand.KeyTap(PadKeyCode.RETURN_KEY, PadModifierFlags.NONE, false),
            PadDeckButtonStyle.PRIMARY
        ),
        PadDeckButton(
            "backspace", "退格", "⌫",
            PadCommand.KeyTap(PadKeyCode.DELETE, PadModifierFlags.NONE, false),
            repeatable = true
        ),
        PadDeckButton(
            "tab", "Tab", "补全/确认",
            PadCommand.KeyTap(PadKeyCode.TAB, PadModifierFlags.NONE, false)
        ),
        shiftTab,
        PadDeckButton(
            "undo-voice", "撤回语音", "⌘Z",
            PadCommand.KeyTap(PadKeyCode.Z, PadModifierFlags.COMMAND, true),
            PadDeckButtonStyle.DESTRUCTIVE
        ),
        escape,
        bareShift,
        interrupt,
        PadDeckButton(
            "select-all", "全选", "⌘A",
            PadCommand.KeyTap(PadKeyCode.A, PadModifierFlags.COMMAND, true)
        ),
        PadDeckButton(
            "zoom-in", "放大", "⌘+",
            PadCommand.KeyTap(PadKeyCode.EQUAL, PadModifierFlags.COMMAND, true)
        ),
        PadDeckButton(
            "zoom-out", "缩小", "⌘-",
            PadCommand.KeyTap(PadKeyCode.MINUS, PadModifierFlags.COMMAND, true)
        )
    )

    val terminalDeck: List<PadDeckButton> = vibeCodingDefault.map {
        if (it.id == "undo-voice") terminalClearLine else it
    }

    private val terminalNames = setOf(
        "terminal", "iterm", "iterm2", "ghostty", "warp", "tabby", "weterm", "alacritty", "kitty", "终端"
    )
    private val terminalBundleIDs = setOf(
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.warp-stable", "org.tabby", "net.kovidgoyal.kitty", "org.alacritty"
    )

    fun isTerminalApp(name: String?, bundleIdentifier: String?): Boolean {
        val bid = bundleIdentifier?.lowercase()
        if (bid != null && bid in terminalBundleIDs) return true
        val n = name?.lowercase()
        if (n != null && terminalNames.any { n.contains(it) }) return true
        return false
    }

    fun isSupported(button: PadDeckButton, extendedKeys: Boolean): Boolean {
        val cmd = button.command
        if (cmd is PadCommand.KeyTap && !cmd.modifiers.isEmpty()) {
            return PadShortcut(title = button.title, key = cmd.keyCode, modifiers = cmd.modifiers)
                .command(extendedKeys) != null
        }
        return true
    }

    fun secondaryActions(buttonID: String, target: String? = null): List<PadDeckButton> {
        if (!target.isNullOrEmpty() && (buttonID == "escape" || buttonID == "interrupt")) {
            val smartCancel = PadDeckButton(
                "smart-cancel", "智能取消", "弹窗/问答",
                PadCommand.SmartAction(PadDialogAction.CANCEL, target),
                PadDeckButtonStyle.DESTRUCTIVE
            )
            return listOf(smartCancel, if (buttonID == "escape") interrupt else escape)
        }
        return when (buttonID) {
            "copy" -> listOf(paste, cut)
            "undo-voice" -> listOf(redo)
            "escape" -> listOf(interrupt)
            "interrupt" -> listOf(escape)
            else -> emptyList()
        }
    }
}

/**
 * Host platform detection and shortcut legend adaptation for macOS vs Windows hosts.
 */
object PadHostPlatform {
    fun isWindowsBundleID(bundleID: String?): Boolean {
        val id = bundleID?.trim()?.lowercase().orEmpty()
        return id.startsWith("win:") || id.startsWith("windows.")
    }

    /**
     * Converts macOS modifier glyphs (`⌘`, `⌃`, `⌥`, `⇧`) into idiomatic Windows legends
     * (`Ctrl+`, `Alt+`, `Shift+`, `Win+L`, `Alt+Tab`, etc.) when connected to a Windows host.
     */
    fun adaptLegend(legend: String, isWindows: Boolean): String {
        if (!isWindows || legend.isEmpty()) return legend
        when (legend) {
            "⌃⌘Q" -> return "Win+L"
            "⌘Space", "⌘␣" -> return "Win"
            "⌘Tab" -> return "Alt+Tab"
            "⇧⌘Tab", "⌘⇧Tab" -> return "Alt+Shift+Tab"
            "⌘Q" -> return "Alt+F4"
        }
        var hasCtrl = false
        var hasAlt = false
        var hasShift = false
        val rest = StringBuilder()
        for (ch in legend) {
            when (ch) {
                '⌘', '⌃' -> hasCtrl = true
                '⌥' -> hasAlt = true
                '⇧' -> hasShift = true
                else -> rest.append(ch)
            }
        }
        if (!hasCtrl && !hasAlt && !hasShift) return legend
        val parts = mutableListOf<String>()
        if (hasCtrl) parts.add("Ctrl")
        if (hasAlt) parts.add("Alt")
        if (hasShift) parts.add("Shift")
        val key = rest.toString().trim()
        if (key.isNotEmpty()) parts.add(key)
        return parts.joinToString("+")
    }
}
