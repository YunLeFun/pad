package `fun`.yunle.pad.protocol

import java.text.Collator
import java.util.Locale

enum class PadAppSort(val rawValue: String) {
    RECENT("recent"),
    NAME("name");

    companion object {
        const val STORAGE_KEY = "yunpad.appSwitcher.sort"

        fun fromRaw(raw: String?): PadAppSort =
            entries.firstOrNull { it.rawValue == raw } ?: RECENT
    }
}

/**
 * Persistent app switcher pin order shared semantically with Apple's `PadAppPins`.
 *
 * For Windows hosts, `bundleIdentifier` is currently a transient window handle (`hwnd:<n>`),
 * so pin keys derive a stable process key (`winapp:<proc>`) or window title key (`wintitle:<title>`).
 */
data class PadAppPins(val ids: List<String> = emptyList()) {

    fun contains(app: PadRunningApp): Boolean = pinKey(app) in ids

    fun toggle(app: PadRunningApp): PadAppPins {
        val key = pinKey(app)
        return if (key in ids) {
            PadAppPins(ids.filterNot { it == key })
        } else {
            PadAppPins(ids.distinct() + key)
        }
    }

    /**
     * Replace only visible slots so filtered-out and closed apps retain their positions.
     */
    fun reorderVisiblePins(apps: List<PadRunningApp>): PadAppPins {
        val reordered = apps.map(::pinKey).distinct()
        val visible = reordered.toSet()
        val slots = ids.indices.filter { ids[it] in visible }
        if (slots.size != reordered.size) return this
        val updated = ids.toMutableList()
        for (i in slots.indices) {
            updated[slots[i]] = reordered[i]
        }
        return PadAppPins(updated)
    }

    /**
     * Move a pinned app up (`delta = -1`) or down (`delta = +1`) within the visible pinned list.
     */
    fun moveVisiblePin(
        visiblePinnedApps: List<PadRunningApp>,
        app: PadRunningApp,
        delta: Int
    ): PadAppPins {
        val unique = visiblePinnedApps.distinctBy(::pinKey).toMutableList()
        val targetKey = pinKey(app)
        val from = unique.indexOfFirst { pinKey(it) == targetKey }
        val to = from + delta
        if (from < 0 || to !in unique.indices || from == to) return this
        val moved = unique.removeAt(from)
        unique.add(to, moved)
        return reorderVisiblePins(unique)
    }

    fun ordered(
        apps: List<PadRunningApp>,
        by: PadAppSort,
        query: String = ""
    ): List<PadRunningApp> {
        val search = query.trim()
        val matches = if (search.isEmpty()) {
            apps
        } else {
            apps.filter {
                it.name.contains(search, ignoreCase = true) ||
                    it.bundleIdentifier.contains(search, ignoreCase = true)
            }
        }
        val ranks = LinkedHashMap<String, Int>(ids.size)
        for ((index, id) in ids.withIndex()) {
            if (!ranks.containsKey(id)) ranks[id] = index
        }
        val collator = if (by == PadAppSort.NAME) {
            Collator.getInstance(Locale.getDefault())
        } else {
            null
        }
        // Kotlin's sortedWith uses a stable sort, preserving host recency for tied items.
        return matches.sortedWith { lhs, rhs ->
            val leftRank = ranks[pinKey(lhs)] ?: Int.MAX_VALUE
            val rightRank = ranks[pinKey(rhs)] ?: Int.MAX_VALUE
            if (leftRank != rightRank) return@sortedWith leftRank.compareTo(rightRank)
            if (by == PadAppSort.RECENT) return@sortedWith 0
            val nameCmp = collator?.compare(lhs.name, rhs.name) ?: 0
            if (nameCmp != 0) return@sortedWith nameCmp
            val fallbackCmp = lhs.name.compareTo(rhs.name, ignoreCase = true)
            if (fallbackCmp != 0) return@sortedWith fallbackCmp
            lhs.bundleIdentifier.compareTo(rhs.bundleIdentifier)
        }
    }

    companion object {
        const val STORAGE_KEY = "yunpad.appSwitcher.pins"
        private const val WIN_SEPARATOR = " · "

        fun pinKey(app: PadRunningApp): String {
            val rawId = app.bundleIdentifier.trim().lowercase()
            if (rawId.startsWith("hwnd:")) {
                val sep = app.name.indexOf(WIN_SEPARATOR)
                if (sep > 0) {
                    val proc = app.name.substring(0, sep).trim()
                    if (proc.isNotEmpty()) {
                        return "winapp:${proc.lowercase()}"
                    }
                }
                val title = app.name.trim()
                if (title.isNotEmpty()) {
                    return "winapp:${title.lowercase()}"
                }
            }
            return rawId
        }
    }
}
