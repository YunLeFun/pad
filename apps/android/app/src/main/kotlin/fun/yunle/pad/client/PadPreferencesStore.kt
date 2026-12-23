package `fun`.yunle.pad.client

import android.content.Context
import android.content.SharedPreferences
import `fun`.yunle.pad.input.PadSavedHost
import `fun`.yunle.pad.protocol.PadActionPalette
import `fun`.yunle.pad.protocol.PadAppPins
import `fun`.yunle.pad.protocol.PadAppSort
import `fun`.yunle.pad.protocol.PadKeyCode
import `fun`.yunle.pad.protocol.PadModifierFlags
import `fun`.yunle.pad.protocol.PadQueueShortcut
import `fun`.yunle.pad.protocol.PadShortcut
import `fun`.yunle.pad.transport.ControlIdentity
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.Base64
import java.util.UUID

@Serializable
private data class SavedHostDto(
    val id: String,
    val name: String,
    val installationID: String? = null,
    val directHost: String? = null,
    val directPort: Int? = null,
    val platform: String? = null
)

@Serializable
private data class ShortcutDto(
    val id: String,
    val title: String,
    val keyRaw: Int,
    val modifiersRaw: Int,
    val appBundleID: String? = null,
    val appName: String? = null,
    val colorID: String? = null
)

data class PadSettingsSnapshot(
    val naturalScroll: Boolean = true,
    val pointerSensitivity: Float = 1.45f,
    val codingGestures: Boolean = false,
    val airMouseSpeed: Float = 1.0f,
    val keepAwake: Boolean = true,
    val pressReturnAfterPaste: Boolean = false,
    val primaryReturn: PadQueueShortcut = PadQueueShortcut.ENTER,
    val showDialogPrompts: Boolean = true,
    val phoneMicrophone: Boolean = false,
    val requireBiometricForSensitiveKeys: Boolean = false,
    val touchpadHeightRatio: Float = 0.44f,
    val actionPalette: PadActionPalette = PadActionPalette.COLORFUL
)

/**
 * Persistent preferences and device identity store backed by SharedPreferences.
 */
class PadPreferencesStore(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    val clientID: String by lazy {
        val existing = prefs.getString(KEY_CLIENT_ID, null)
        if (!existing.isNullOrBlank()) return@lazy existing
        val created = UUID.randomUUID().toString().uppercase()
        prefs.edit().putString(KEY_CLIENT_ID, created).apply()
        created
    }

    val controlIdentity: ControlIdentity by lazy {
        val encoded = prefs.getString(KEY_IDENTITY_SEED, null)
        if (!encoded.isNullOrBlank()) {
            try {
                val raw = Base64.getDecoder().decode(encoded)
                return@lazy ControlIdentity.fromRawRepresentation(raw)
            } catch (_: Throwable) {
                // Regenerate corrupted seed cleanly.
            }
        }
        val created = ControlIdentity.generate()
        prefs.edit()
            .putString(KEY_IDENTITY_SEED, Base64.getEncoder().encodeToString(created.rawRepresentation))
            .apply()
        created
    }

    fun loadLastHostName(): String? = prefs.getString(KEY_LAST_HOST_NAME, null)

    fun saveLastHostName(name: String?) {
        val edit = prefs.edit()
        if (name == null) edit.remove(KEY_LAST_HOST_NAME) else edit.putString(KEY_LAST_HOST_NAME, name)
        edit.apply()
    }

    fun loadSavedHosts(): List<PadSavedHost> {
        val raw = prefs.getString(KEY_SAVED_HOSTS, null) ?: return emptyList()
        return try {
            json.decodeFromString<List<SavedHostDto>>(raw).map {
                PadSavedHost(it.id, it.name, it.installationID, it.directHost, it.directPort, it.platform)
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    fun saveHosts(hosts: List<PadSavedHost>) {
        val dtos = hosts.map {
            SavedHostDto(it.id, it.name, it.installationID, it.directHost, it.directPort, it.platform)
        }
        prefs.edit().putString(KEY_SAVED_HOSTS, json.encodeToString(dtos)).apply()
    }

    fun loadShortcuts(): List<PadShortcut> {
        val raw = prefs.getString(KEY_SHORTCUTS, null) ?: return DEFAULT_SHORTCUTS
        return try {
            json.decodeFromString<List<ShortcutDto>>(raw).mapNotNull { dto ->
                val key = PadKeyCode.fromRawValue(dto.keyRaw) ?: return@mapNotNull null
                PadShortcut(
                    id = dto.id,
                    title = dto.title,
                    key = key,
                    modifiers = PadModifierFlags(dto.modifiersRaw),
                    appBundleID = dto.appBundleID,
                    appName = dto.appName,
                    colorID = dto.colorID
                )
            }
        } catch (_: Throwable) {
            DEFAULT_SHORTCUTS
        }
    }

    fun saveShortcuts(shortcuts: List<PadShortcut>) {
        val dtos = shortcuts.map {
            ShortcutDto(
                id = it.id,
                title = it.title,
                keyRaw = it.key.rawValue,
                modifiersRaw = it.modifiers.rawValue,
                appBundleID = it.appBundleID,
                appName = it.appName,
                colorID = it.colorID
            )
        }
        prefs.edit().putString(KEY_SHORTCUTS, json.encodeToString(dtos)).apply()
    }

    fun loadAppPins(): PadAppPins {
        val raw = prefs.getString(KEY_APP_SWITCHER_PINS, null) ?: return PadAppPins()
        return try {
            val ids = json.decodeFromString<List<String>>(raw)
                .map { it.trim().lowercase() }
                .filter { it.isNotEmpty() }
                .distinct()
            PadAppPins(ids)
        } catch (_: Throwable) {
            PadAppPins()
        }
    }

    fun saveAppPins(pins: PadAppPins) {
        prefs.edit().putString(KEY_APP_SWITCHER_PINS, json.encodeToString(pins.ids)).apply()
    }

    fun loadAppSort(): PadAppSort =
        PadAppSort.fromRaw(prefs.getString(KEY_APP_SWITCHER_SORT, null))

    fun saveAppSort(sort: PadAppSort) {
        prefs.edit().putString(KEY_APP_SWITCHER_SORT, sort.rawValue).apply()
    }

    fun loadSettings(): PadSettingsSnapshot = PadSettingsSnapshot(
        naturalScroll = prefs.getBoolean(KEY_NATURAL_SCROLL, true),
        pointerSensitivity = prefs.getFloat(KEY_POINTER_SENSITIVITY, 1.45f).coerceIn(0.6f, 2.8f),
        codingGestures = prefs.getBoolean(KEY_CODING_GESTURES, false),
        airMouseSpeed = prefs.getFloat(KEY_AIR_MOUSE_SPEED, 1.0f).coerceIn(0.5f, 2.0f),
        keepAwake = prefs.getBoolean(KEY_KEEP_AWAKE, true),
        pressReturnAfterPaste = prefs.getBoolean(KEY_PRESS_RETURN_AFTER_PASTE, false),
        primaryReturn = PadQueueShortcut.fromRaw(prefs.getString(KEY_PRIMARY_RETURN, null)),
        showDialogPrompts = prefs.getBoolean(KEY_SHOW_DIALOG_PROMPTS, true),
        phoneMicrophone = prefs.getBoolean(KEY_PHONE_MICROPHONE, false),
        requireBiometricForSensitiveKeys = prefs.getBoolean(KEY_REQUIRE_BIOMETRIC, false),
        touchpadHeightRatio = prefs.getFloat(KEY_TOUCHPAD_HEIGHT_RATIO, 0.44f).coerceIn(0.28f, 0.65f),
        actionPalette = PadActionPalette.fromRaw(prefs.getString(KEY_ACTION_PALETTE, null))
    )

    fun saveSettings(s: PadSettingsSnapshot) {
        prefs.edit()
            .putBoolean(KEY_NATURAL_SCROLL, s.naturalScroll)
            .putFloat(KEY_POINTER_SENSITIVITY, s.pointerSensitivity)
            .putBoolean(KEY_CODING_GESTURES, s.codingGestures)
            .putFloat(KEY_AIR_MOUSE_SPEED, s.airMouseSpeed)
            .putBoolean(KEY_KEEP_AWAKE, s.keepAwake)
            .putBoolean(KEY_PRESS_RETURN_AFTER_PASTE, s.pressReturnAfterPaste)
            .putString(KEY_PRIMARY_RETURN, s.primaryReturn.rawValue)
            .putBoolean(KEY_SHOW_DIALOG_PROMPTS, s.showDialogPrompts)
            .putBoolean(KEY_PHONE_MICROPHONE, s.phoneMicrophone)
            .putBoolean(KEY_REQUIRE_BIOMETRIC, s.requireBiometricForSensitiveKeys)
            .putFloat(KEY_TOUCHPAD_HEIGHT_RATIO, s.touchpadHeightRatio)
            .putString(KEY_ACTION_PALETTE, s.actionPalette.rawValue)
            .apply()
    }

    companion object {
        private const val PREFS_NAME = "yunpad_prefs"
        private const val KEY_CLIENT_ID = "yunpad.clientID"
        private const val KEY_IDENTITY_SEED = "yunpad.identitySeed"
        private const val KEY_LAST_HOST_NAME = "yunpad.lastHostName"
        private const val KEY_SAVED_HOSTS = "yunpad.savedHosts"
        private const val KEY_SHORTCUTS = "yunpad.shortcuts"
        private const val KEY_NATURAL_SCROLL = "yunpad.naturalScroll"
        private const val KEY_POINTER_SENSITIVITY = "yunpad.pointerSensitivity"
        private const val KEY_CODING_GESTURES = "yunpad.codingGestures"
        private const val KEY_AIR_MOUSE_SPEED = "yunpad.airMouseSpeed"
        private const val KEY_KEEP_AWAKE = "yunpad.keepAwake"
        private const val KEY_PRESS_RETURN_AFTER_PASTE = "yunpad.pressReturnAfterPaste"
        private const val KEY_PRIMARY_RETURN = "yunpad.primaryReturn"
        private const val KEY_SHOW_DIALOG_PROMPTS = "yunpad.showDialogPrompts"
        private const val KEY_PHONE_MICROPHONE = "yunpad.phoneMicrophone"
        private const val KEY_REQUIRE_BIOMETRIC = "yunpad.requireBiometricForSensitiveKeys"
        private const val KEY_TOUCHPAD_HEIGHT_RATIO = "yunpad.touchpadHeightRatio"
        private const val KEY_ACTION_PALETTE = PadActionPalette.STORAGE_KEY
        private const val KEY_APP_SWITCHER_PINS = PadAppPins.STORAGE_KEY
        private const val KEY_APP_SWITCHER_SORT = PadAppSort.STORAGE_KEY

        val DEFAULT_SHORTCUTS = listOf(
            PadShortcut(
                id = "D9748F7E-96C0-4F38-92FF-C907258A92EB",
                title = "Skydive",
                key = PadKeyCode.D,
                modifiers = PadModifierFlags.COMMAND
            )
        )
    }
}
