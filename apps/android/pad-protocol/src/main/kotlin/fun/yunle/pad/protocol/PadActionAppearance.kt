package `fun`.yunle.pad.protocol

/**
 * Cross-platform icon and tonal color palette preference aligned with iOS and macOS.
 */
enum class PadActionPalette(
    val rawValue: String,
    val title: String,
    val subtitle: String
) {
    COLORFUL("colorful", "多彩", "按功能类别赋予柔和的 Material 色调与图标色，兼顾辨识度与克制质感。"),
    MONOCHROME("monochrome", "单色", "所有功能按键图标统一跟随系统 Material You 主题色。"),
    MINIMAL("minimal", "极简", "所有功能按键统一使用中性黑白灰，保持纯粹克制。");

    companion object {
        const val STORAGE_KEY = "yunpad.actionPalette"

        fun fromRaw(raw: String?): PadActionPalette =
            entries.firstOrNull { it.rawValue == raw } ?: COLORFUL
    }
}

/**
 * Platform-neutral semantic color token resolved into Material 3 colors on Android.
 */
sealed class PadActionColorToken {
    data object Blue : PadActionColorToken()
    data object Teal : PadActionColorToken()
    data object Indigo : PadActionColorToken()
    data object Orange : PadActionColorToken()
    data object Red : PadActionColorToken()
    data object Green : PadActionColorToken()
    data object Pink : PadActionColorToken()
    data object Purple : PadActionColorToken()
    data object Gray : PadActionColorToken()
    data object Accent : PadActionColorToken()
    data object Primary : PadActionColorToken()
    data class Hex(val rgb: Int) : PadActionColorToken()

    /**
     * Resolves this token under the active palette preference.
     */
    fun resolved(palette: PadActionPalette): PadActionColorToken = when (palette) {
        PadActionPalette.COLORFUL -> this
        PadActionPalette.MONOCHROME -> Accent
        PadActionPalette.MINIMAL -> Primary
    }

    companion object {
        data class ColorPreset(
            val id: String,
            val name: String,
            val token: PadActionColorToken
        )

        val PRESET_IDS: List<ColorPreset> = listOf(
            ColorPreset("indigo", "靛蓝", Indigo),
            ColorPreset("blue", "蓝色", Blue),
            ColorPreset("teal", "青色", Teal),
            ColorPreset("green", "绿色", Green),
            ColorPreset("orange", "橙色", Orange),
            ColorPreset("red", "红色", Red),
            ColorPreset("pink", "粉色", Pink),
            ColorPreset("purple", "紫色", Purple),
            ColorPreset("gray", "灰色", Gray)
        )

        /**
         * Parses a `#RRGGBB` hex string or preset color identifier, defaulting to [Indigo].
         */
        fun from(colorID: String?): PadActionColorToken {
            if (colorID != null && colorID.startsWith("#") && colorID.length == 7) {
                val rgb = colorID.substring(1).toIntOrNull(16)
                if (rgb != null) return Hex(rgb)
            }
            return PRESET_IDS.firstOrNull { it.id == colorID }?.token ?: Indigo
        }

        /**
         * Semantic category color aligned across iOS, macOS, and Android macro decks.
         */
        fun categoryColor(actionID: String): PadActionColorToken = when (actionID) {
            "interrupt", "close-tab", "sleep-mac" -> Red
            "paste", "copy", "cut", "redo", "undo-voice", "clear-line" -> Teal
            "bare-shift", "shift-return", "spotlight", "tab", "shift-tab", "lock-screen" -> Indigo
            "find", "save", "archive-chat" -> Orange
            "escape" -> Blue
            "voice-f6", "return", "smart-confirm" -> Accent
            else -> Blue
        }

        /**
         * Semantic color for quick-strip shortcuts and custom actions.
         */
        fun stripColor(itemID: String, customColorID: String? = null): PadActionColorToken {
            if (itemID.startsWith("custom-")) {
                return from(customColorID)
            }
            return when (itemID) {
                "archive-chat" -> Orange
                else -> Accent
            }
        }
    }
}
