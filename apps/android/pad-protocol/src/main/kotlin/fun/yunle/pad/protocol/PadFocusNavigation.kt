package `fun`.yunle.pad.protocol

/**
 * Navigation direction for on-demand macOS accessibility focus movement.
 */
enum class PadFocusDirection(val rawValue: String) {
    UP("up"),
    DOWN("down"),
    LEFT("left"),
    RIGHT("right"),
    NEXT("next"),
    PREVIOUS("previous");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadFocusDirection? = byRaw[raw]
    }
}

/**
 * Normalized accessibility role category for a focusable macOS control.
 */
enum class PadFocusElementRole(val rawValue: String, val displayName: String) {
    BUTTON("button", "按钮"),
    TEXT_INPUT("textInput", "输入框"),
    LINK("link", "链接"),
    CHECKBOX("checkbox", "复选框"),
    RADIO_BUTTON("radioButton", "单选项"),
    POP_UP_BUTTON("popUpButton", "下拉菜单"),
    TAB("tab", "标签"),
    MENU_ITEM("menuItem", "菜单项"),
    LIST_ITEM("listItem", "列表项"),
    SLIDER("slider", "滑块"),
    OTHER("other", "控件");

    val isTextInput: Boolean get() = this == TEXT_INPUT

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadFocusElementRole = byRaw[raw] ?: OTHER
    }
}

data class PadFocusElementSummary(
    val title: String,
    val role: PadFocusElementRole,
    val index: Int,
    val totalCount: Int,
    val isEnabled: Boolean = true
)

enum class PadFocusNavStatus(val rawValue: String) {
    INACTIVE("inactive"),
    ACTIVE("active"),
    EMPTY("empty"),
    PERMISSION_DENIED("permissionDenied"),
    UNAVAILABLE("unavailable");

    companion object {
        private val byRaw = entries.associateBy { it.rawValue }
        fun fromRaw(raw: String): PadFocusNavStatus = byRaw[raw] ?: UNAVAILABLE
    }
}

data class PadFocusNavState(
    val status: PadFocusNavStatus,
    val appName: String? = null,
    val current: PadFocusElementSummary? = null,
    val message: String? = null,
    val boundaryHit: Boolean? = null
) {
    companion object {
        val INACTIVE = PadFocusNavState(status = PadFocusNavStatus.INACTIVE)
    }
}
