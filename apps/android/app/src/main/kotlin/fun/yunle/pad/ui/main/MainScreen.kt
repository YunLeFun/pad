package `fun`.yunle.pad.ui.main

import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.automirrored.rounded.KeyboardTab
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.DesktopWindows
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.ScreenRotation
import androidx.compose.material.icons.rounded.ScreenshotMonitor
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SelectAll
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.SmartScreen
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.SwapHoriz
import androidx.compose.material.icons.rounded.UploadFile
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import `fun`.yunle.pad.client.ConnectionState
import `fun`.yunle.pad.client.HapticEngine
import `fun`.yunle.pad.client.PadClientUiState
import `fun`.yunle.pad.client.PadLanClient
import `fun`.yunle.pad.protocol.PadActionColorToken
import `fun`.yunle.pad.protocol.PadActionPalette
import `fun`.yunle.pad.protocol.PadAppProfile
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadDeckButton
import `fun`.yunle.pad.protocol.PadDeckButtonStyle
import `fun`.yunle.pad.protocol.PadDeckProfile
import `fun`.yunle.pad.protocol.PadDialogAction
import `fun`.yunle.pad.protocol.PadDialogPrompt
import `fun`.yunle.pad.protocol.PadHostPlatform
import `fun`.yunle.pad.protocol.PadKeyCode
import `fun`.yunle.pad.protocol.PadModifierFlags
import `fun`.yunle.pad.protocol.PadShortcut
import `fun`.yunle.pad.ui.theme.PadGreen
import `fun`.yunle.pad.ui.theme.PadGreenDark
import `fun`.yunle.pad.ui.theme.PadOrange
import `fun`.yunle.pad.ui.theme.PadRed
import `fun`.yunle.pad.ui.theme.resolveActionKeyColors
import `fun`.yunle.pad.ui.touchpad.FocusNavigationPad
import `fun`.yunle.pad.ui.touchpad.PadTouchpadMode
import `fun`.yunle.pad.ui.touchpad.TouchpadView
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun MainScreen(
    client: PadLanClient,
    state: PadClientUiState,
    onOpenHosts: () -> Unit,
    onOpenAppSwitcher: () -> Unit,
    onOpenMore: () -> Unit,
    onOpenLiveView: () -> Unit,
    onOpenCapture: () -> Unit,
    onOpenSettings: () -> Unit,
    onPickImage: () -> Unit,
    onTakePhoto: () -> Unit,
    onPickFile: () -> Unit,
    onRequestPhoneMicPermissionAndToggle: () -> Unit,
    onPerformSensitiveAction: (label: String, action: () -> Unit) -> Unit,
    onRespondApproval: (requestID: String, approved: Boolean, requireBio: Boolean) -> Unit
) {
    val darkTheme = isSystemInDarkTheme()
    val focusManager = LocalFocusManager.current
    val colors = MaterialTheme.colorScheme

    var padMode by remember { mutableStateOf(PadTouchpadMode.POINTER) }
    var caretSelecting by remember { mutableStateOf(false) }
    var airMouseHeld by remember { mutableStateOf(false) }
    var padRatio by remember(state.settings.touchpadHeightRatio) {
        mutableFloatStateOf(state.settings.touchpadHeightRatio)
    }

    val appProfile = remember(state.hostFrontmostApp, state.hostFrontmostBundleID) {
        PadAppProfile.resolve(state.hostFrontmostApp, state.hostFrontmostBundleID)
    }
    val matchingShortcuts = remember(state.shortcuts, state.hostFrontmostBundleID) {
        PadAppProfile.matchingShortcuts(state.shortcuts, state.hostFrontmostBundleID)
    }

    // Start / stop Mac AX focus observer on demand when switching into/out of FOCUS mode
    // or leaving the main screen.
    DisposableEffect(padMode, state.isConnected, state.supportsFocusNavigation) {
        if (padMode == PadTouchpadMode.FOCUS && state.isConnected && state.supportsFocusNavigation) {
            client.startFocusNav()
        } else if (state.isConnected && state.supportsFocusNavigation) {
            client.stopFocusNav()
        }
        onDispose {
            if (padMode == PadTouchpadMode.FOCUS) {
                client.stopFocusNav()
            }
        }
    }

    fun triggerButton(button: PadDeckButton, sensitive: Boolean = false) {
        val run = {
            if (client.send(button.command)) {
                client.haptics.play(HapticEngine.Style.CLICK)
            }
        }
        val isSensitive = sensitive ||
            button.style == PadDeckButtonStyle.DESTRUCTIVE ||
            button.id in setOf("interrupt", "clear-line", "cut", "close-tab", "undo-voice", "lock-screen")
        if (isSensitive && state.settings.requireBiometricForSensitiveKeys) {
            onPerformSensitiveAction(button.title, run)
        } else {
            run()
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.background)
            .statusBarsPadding()
            .navigationBarsPadding()
            .imePadding()
            .padding(horizontal = 16.dp)
            .padding(top = 8.dp, bottom = 14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        TopStatusBar(
            state = state,
            darkTheme = darkTheme,
            onOpenHosts = onOpenHosts,
            onOpenAppSwitcher = onOpenAppSwitcher,
            onOpenSettings = onOpenSettings
        )

        PairingBanner(state.connectionState)

        DialogPromptBanner(
            visible = state.isConnected && state.dialogPrompt != null,
            prompt = state.dialogPrompt,
            appName = state.hostFrontmostApp,
            onReply = { prompt, action ->
                if (action == PadDialogAction.CONFIRM) {
                    onPerformSensitiveAction(prompt.confirm ?: "确认") {
                        client.replyDialog(prompt, action)
                    }
                } else {
                    client.replyDialog(prompt, action)
                }
            },
            onIgnore = { client.ignoreDialog(it) }
        )

        TouchpadHeaderBar(
            padMode = padMode,
            caretSelecting = caretSelecting,
            airMouseHeld = airMouseHeld,
            state = state,
            onModeChange = { padMode = it },
            onToggleCaretSelect = { caretSelecting = !caretSelecting },
            onOpenLiveView = onOpenLiveView,
            onOpenCapture = onOpenCapture,
            onAirMouseChange = { held ->
                airMouseHeld = held
                if (held) {
                    client.airMouse.start()
                    client.haptics.play(HapticEngine.Style.CARET_TICK)
                } else {
                    client.airMouse.stop()
                }
            }
        )

        // Touchpad / Focus / Keys Area (resizable)
        val touchpadSurface = colors.surfaceContainerLow.toArgb()
        val touchpadBorder = colors.outlineVariant.toArgb()
        val touchpadAccent = colors.primary.toArgb()
        val touchpadSecondary = colors.tertiary.toArgb()
        val touchpadHint = colors.onSurfaceVariant.copy(alpha = 0.72f).toArgb()

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(padRatio.coerceIn(0.32f, 0.68f))
        ) {
            when (padMode) {
                PadTouchpadMode.POINTER, PadTouchpadMode.CARET -> {
                    AndroidView(
                        factory = { ctx ->
                            TouchpadView(ctx).apply {
                                onCommand = { cmd -> client.send(cmd) }
                                onShortcut = { id ->
                                    PadDeckProfile.vibeCodingDefault.firstOrNull { it.id == id }?.let {
                                        triggerButton(it)
                                    }
                                }
                                onDismissKeyboard = { focusManager.clearFocus() }
                                onHaptic = { client.haptics.play(it) }
                            }
                        },
                        update = { view ->
                            view.mode = padMode
                            view.sessionID = state.activeSessionID
                            view.naturalScroll = state.settings.naturalScroll
                            view.isCaretSelecting = caretSelecting
                            view.pointerSensitivity = state.settings.pointerSensitivity.toDouble()
                            view.codingGesturesEnabled = state.settings.codingGestures
                            view.isDarkTheme = darkTheme
                            view.surfaceColor = touchpadSurface
                            view.borderColor = touchpadBorder
                            view.accentColor = touchpadAccent
                            view.secondaryAccentColor = touchpadSecondary
                            view.hintColor = touchpadHint
                        },
                        modifier = Modifier.fillMaxSize()
                    )
                }
                PadTouchpadMode.FOCUS -> {
                    FocusNavigationPad(
                        state = state.focusNavState,
                        enabled = state.isConnected && state.supportsFocusNavigation,
                        onMove = client::moveFocus,
                        onActivate = client::activateFocusedElement,
                        onJumpToInput = client::jumpFocusToInput,
                        onRefresh = client::refreshFocusNav
                    )
                }
                PadTouchpadMode.KEYS -> {
                    KeysGridSurface(
                        appProfile = appProfile,
                        state = state,
                        onTrigger = ::triggerButton
                    )
                }
            }
        }

        // Resize drag handle
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(8.dp)
                .pointerInput(Unit) {
                    detectVerticalDragGestures(
                        onDragEnd = {
                            client.updateSettings { it.copy(touchpadHeightRatio = padRatio) }
                        }
                    ) { change, dragAmount ->
                        change.consume()
                        padRatio = (padRatio + dragAmount / 1800f).coerceIn(0.32f, 0.68f)
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            Box(
                Modifier
                    .width(40.dp)
                    .height(4.dp)
                    .clip(CircleShape)
                    .background(colors.outlineVariant)
            )
        }

        QuickActionStrip(
            appProfile = appProfile,
            matchingShortcuts = matchingShortcuts,
            state = state,
            onOpenAppSwitcher = onOpenAppSwitcher,
            onTriggerButton = ::triggerButton,
            onSendCommand = { cmd ->
                client.send(cmd)
                client.haptics.play(HapticEngine.Style.CLICK)
            },
            onPerformSensitiveAction = onPerformSensitiveAction
        )

        val deckFactor = ((0.68f - padRatio.coerceIn(0.32f, 0.68f)) / (0.68f - 0.32f)).coerceIn(0f, 1f)
        val row1HeightDp = (52f + 22f * deckFactor).toInt()
        val row2HeightDp = (44f + 18f * deckFactor).toInt()
        val row3HeightDp = (42f + 14f * deckFactor).toInt()

        MacroDeckSection(
            appProfile = appProfile,
            state = state,
            row1HeightDp = row1HeightDp,
            row2HeightDp = row2HeightDp,
            row3HeightDp = row3HeightDp,
            onTriggerButton = ::triggerButton,
            onRequestPhoneMicPermissionAndToggle = onRequestPhoneMicPermissionAndToggle,
            onUpdatePhoneMic = { enabled ->
                client.updateSettings { it.copy(phoneMicrophone = enabled) }
            },
            onSendCommand = { cmd ->
                client.send(cmd)
                client.haptics.play(HapticEngine.Style.CLICK)
            },
            onBackspaceTick = {
                client.send(PadCommand.KeyTap(PadKeyCode.DELETE, PadModifierFlags.NONE, false))
                client.haptics.play(HapticEngine.Style.CARET_TICK)
            },
            onOpenMore = onOpenMore
        )

        Spacer(Modifier.height(2.dp))

        ComposerInputBar(
            state = state,
            onDraftChange = client::updateDraftText,
            onSendDraft = { client.submitDraft() },
            onPasteClipboard = { text -> client.submitDraft(clipboardText = text, pressReturnAfter = false) },
            onEmptyClipboard = { client.showToast("剪贴板为空或不包含文字") },
            onTogglePressReturn = {
                client.updateSettings { it.copy(pressReturnAfterPaste = !it.pressReturnAfterPaste) }
            },
            onTakePhoto = onTakePhoto,
            onPickImage = onPickImage,
            onPickFile = onPickFile
        )
    }

    // Mac-pushed approval dialog
    state.pendingApproval?.let { req ->
        AlertDialog(
            onDismissRequest = { onRespondApproval(req.id, false, false) },
            title = { Text(req.title) },
            text = { Text("${req.hostName}\n${req.detail}") },
            confirmButton = {
                TextButton(onClick = { onRespondApproval(req.id, true, req.requireBiometric) }) {
                    Text(if (req.requireBiometric) "验证并允许" else "允许")
                }
            },
            dismissButton = {
                OutlinedButton(onClick = { onRespondApproval(req.id, false, false) }) {
                    Text("拒绝", color = PadRed)
                }
            }
        )
    }
}

@Composable
private fun TopStatusBar(
    state: PadClientUiState,
    darkTheme: Boolean,
    onOpenHosts: () -> Unit,
    onOpenAppSwitcher: () -> Unit,
    onOpenSettings: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val green = if (darkTheme) PadGreenDark else PadGreen
    val dotColor = when (state.connectionState) {
        is ConnectionState.Connected -> green
        is ConnectionState.Connecting, is ConnectionState.AwaitingApproval -> PadOrange
        is ConnectionState.Failed -> PadRed
        ConnectionState.Disconnected -> colors.onSurfaceVariant
    }
    val hostLabel = when (val cs = state.connectionState) {
        is ConnectionState.Connected -> cs.hostName
        is ConnectionState.Connecting -> "连接 ${cs.hostName}…"
        is ConnectionState.AwaitingApproval -> "待确认 ${cs.deviceCode}"
        is ConnectionState.Failed -> "未连接"
        ConnectionState.Disconnected -> "连接电脑"
    }
    val connectedHostName = (state.connectionState as? ConnectionState.Connected)?.hostName
    val connectedIsWindows = connectedHostName != null && (
        PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID) ||
            state.savedHosts.firstOrNull { it.name == connectedHostName }?.isWindows == true ||
            state.discoveredHosts.firstOrNull { it.name == connectedHostName }?.isWindows == true
        )

    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Row(
            modifier = Modifier.weight(1f),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Surface(
                onClick = onOpenHosts,
                shape = CircleShape,
                color = colors.surfaceContainerHigh,
                modifier = Modifier.height(40.dp)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(dotColor))
                    if (connectedHostName != null) {
                        Icon(
                            if (connectedIsWindows) Icons.Rounded.DesktopWindows else Icons.Rounded.LaptopMac,
                            contentDescription = if (connectedIsWindows) "Windows" else "Mac",
                            tint = colors.onSurfaceVariant,
                            modifier = Modifier.size(15.dp)
                        )
                    }
                    Text(
                        hostLabel,
                        style = MaterialTheme.typography.labelLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (state.isEncrypted) {
                        Icon(
                            Icons.Rounded.Lock,
                            contentDescription = "已加密",
                            tint = green,
                            modifier = Modifier.size(14.dp)
                        )
                    }
                }
            }

            if (state.isConnected && !state.hostFrontmostApp.isNullOrBlank()) {
                val appBmp = remember(state.hostFrontmostBundleID, state.hostAppIcon) {
                    state.hostAppIcon?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
                }
                Surface(
                    onClick = onOpenAppSwitcher,
                    shape = CircleShape,
                    color = colors.surfaceContainerHigh,
                    modifier = Modifier
                        .weight(1f, fill = false)
                        .height(40.dp)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        if (appBmp != null) {
                            Image(
                                bitmap = appBmp,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp).clip(RoundedCornerShape(4.dp))
                            )
                        } else {
                            val isWin = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID)
                            Icon(if (isWin) Icons.Rounded.DesktopWindows else Icons.Rounded.LaptopMac, contentDescription = null, modifier = Modifier.size(16.dp))
                        }
                        Text(
                            state.hostFrontmostApp!!,
                            style = MaterialTheme.typography.labelMedium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }

        Surface(
            onClick = onOpenSettings,
            shape = CircleShape,
            color = colors.surfaceContainerHigh,
            modifier = Modifier.size(40.dp)
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    Icons.Rounded.Settings,
                    contentDescription = "设置",
                    tint = colors.onSurfaceVariant,
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }
}

@Composable
private fun PairingBanner(connectionState: ConnectionState) {
    AnimatedVisibility(visible = connectionState is ConnectionState.AwaitingApproval) {
        val await = connectionState as? ConnectionState.AwaitingApproval
        if (await != null) {
            Surface(
                shape = RoundedCornerShape(18.dp),
                color = MaterialTheme.colorScheme.primaryContainer,
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(Modifier.padding(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        "请在 ${await.hostName} 上允许连接",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onPrimaryContainer
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        await.deviceCode,
                        style = MaterialTheme.typography.headlineMedium.copy(fontFamily = FontFamily.Monospace),
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
            }
        }
    }
}

@Composable
private fun DialogPromptBanner(
    visible: Boolean,
    prompt: PadDialogPrompt?,
    appName: String?,
    onReply: (PadDialogPrompt, PadDialogAction) -> Unit,
    onIgnore: (String) -> Unit
) {
    AnimatedVisibility(visible = visible && prompt != null) {
        if (prompt != null) {
            Surface(
                shape = RoundedCornerShape(18.dp),
                color = MaterialTheme.colorScheme.secondaryContainer,
                modifier = Modifier.fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            appName ?: prompt.bundleID,
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSecondaryContainer.copy(alpha = 0.72f)
                        )
                        Text(
                            prompt.summary ?: "Mac 有可操作弹窗",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSecondaryContainer,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    prompt.cancel?.let { label ->
                        TextButton(onClick = { onReply(prompt, PadDialogAction.CANCEL) }) {
                            Text(label)
                        }
                    }
                    prompt.confirm?.let { label ->
                        TextButton(onClick = { onReply(prompt, PadDialogAction.CONFIRM) }) {
                            Text(label, fontWeight = FontWeight.Bold)
                        }
                    }
                    IconButton(onClick = { onIgnore(prompt.id) }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.Rounded.Close, contentDescription = "忽略", modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun TouchpadHeaderBar(
    padMode: PadTouchpadMode,
    caretSelecting: Boolean,
    airMouseHeld: Boolean,
    state: PadClientUiState,
    onModeChange: (PadTouchpadMode) -> Unit,
    onToggleCaretSelect: () -> Unit,
    onOpenLiveView: () -> Unit,
    onOpenCapture: () -> Unit,
    onAirMouseChange: (Boolean) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Surface(
            shape = CircleShape,
            color = colors.surfaceContainerHigh
        ) {
            Row(
                modifier = Modifier.padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                listOf(
                    PadTouchpadMode.POINTER to "指针",
                    PadTouchpadMode.CARET to "光标",
                    PadTouchpadMode.FOCUS to "焦点",
                    PadTouchpadMode.KEYS to "按键"
                ).forEach { (mode, label) ->
                    val selected = padMode == mode
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (selected) colors.primary else Color.Transparent)
                            .clickable { onModeChange(mode) }
                            .padding(horizontal = 12.dp, vertical = 7.dp)
                    ) {
                        Text(
                            label,
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                            color = if (selected) colors.onPrimary else colors.onSurfaceVariant
                        )
                    }
                }
            }
        }

        Row(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (padMode == PadTouchpadMode.CARET) {
                Surface(
                    onClick = onToggleCaretSelect,
                    shape = CircleShape,
                    color = if (caretSelecting) colors.primary else colors.surfaceContainerHigh
                ) {
                    Text(
                        "选区",
                        style = MaterialTheme.typography.labelSmall,
                        color = if (caretSelecting) colors.onPrimary else colors.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp)
                    )
                }
            }
            ToolCircleButton(Icons.Rounded.SmartScreen, "看屏", state.supportsLiveView, onOpenLiveView)
            ToolCircleButton(Icons.Rounded.ScreenshotMonitor, "截屏", state.supportsScreenCapture, onOpenCapture)
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(if (airMouseHeld) colors.primary else colors.surfaceContainerHigh)
                    .pointerInput(state.isConnected) {
                        if (!state.isConnected) return@pointerInput
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false)
                            onAirMouseChange(true)
                            waitForUpOrCancellation()
                            onAirMouseChange(false)
                        }
                    },
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    Icons.Rounded.ScreenRotation,
                    contentDescription = "按住飞鼠",
                    tint = when {
                        airMouseHeld -> colors.onPrimary
                        state.isConnected -> colors.onSurface
                        else -> colors.onSurfaceVariant.copy(alpha = 0.4f)
                    },
                    modifier = Modifier.size(18.dp)
                )
            }
        }
    }
}

@Composable
private fun KeysGridSurface(
    appProfile: PadAppProfile,
    state: PadClientUiState,
    onTrigger: (PadDeckButton) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val darkTheme = isSystemInDarkTheme()
    val palette = state.settings.actionPalette
    val isWindows = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID)
    val gridButtons = remember(appProfile) {
        appProfile.deck + listOf(
            PadDeckProfile.copy,
            PadDeckProfile.paste,
            PadDeckProfile.cut,
            PadDeckProfile.redo,
            PadDeckProfile.find,
            PadDeckProfile.save,
            PadDeckProfile.newTab,
            PadDeckProfile.closeTab
        )
    }
    Surface(
        shape = RoundedCornerShape(28.dp),
        color = colors.surfaceContainerLow,
        border = BorderStroke(1.dp, colors.outlineVariant),
        modifier = Modifier.fillMaxSize()
    ) {
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            modifier = Modifier.fillMaxSize().padding(12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            items(gridButtons, key = { it.id }) { btn ->
                val enabled = state.isConnected && PadDeckProfile.isSupported(btn, state.supportsExtendedKeys)
                val keyStyle = if (btn.id == "voice-f6" || btn.id == "return") btn.style else PadDeckButtonStyle.STANDARD
                val keyColors = resolveActionKeyColors(
                    token = PadActionColorToken.categoryColor(btn.id),
                    palette = palette,
                    style = keyStyle,
                    enabled = enabled,
                    colorScheme = colors,
                    darkTheme = darkTheme
                )
                Surface(
                    onClick = { onTrigger(btn) },
                    enabled = enabled,
                    shape = RoundedCornerShape(16.dp),
                    color = keyColors.container,
                    border = keyColors.border?.let { BorderStroke(1.dp, it) }
                ) {
                    Column(
                        modifier = Modifier.padding(vertical = 12.dp, horizontal = 8.dp),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp)
                        ) {
                            if (enabled && keyStyle == PadDeckButtonStyle.STANDARD && palette != PadActionPalette.MINIMAL) {
                                Box(
                                    modifier = Modifier
                                        .size(6.dp)
                                        .clip(CircleShape)
                                        .background(keyColors.icon)
                                )
                            }
                            Text(
                                btn.title,
                                style = MaterialTheme.typography.labelMedium,
                                color = keyColors.label,
                                maxLines = 1
                            )
                        }
                        Text(
                            PadHostPlatform.adaptLegend(btn.subtitle, isWindows),
                            style = MaterialTheme.typography.labelSmall,
                            color = keyColors.subtitle,
                            maxLines = 1
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun QuickActionStrip(
    appProfile: PadAppProfile,
    matchingShortcuts: List<PadShortcut>,
    state: PadClientUiState,
    onOpenAppSwitcher: () -> Unit,
    onTriggerButton: (PadDeckButton) -> Unit,
    onSendCommand: (PadCommand) -> Unit,
    onPerformSensitiveAction: (String, () -> Unit) -> Unit
) {
    val isWindows = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID)
    val palette = state.settings.actionPalette
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        StripChip(
            label = "切换应用",
            icon = Icons.Rounded.SwapHoriz,
            enabled = state.isConnected,
            colorToken = PadActionColorToken.Accent,
            palette = palette
        ) {
            if (state.supportsAppSwitcher) onOpenAppSwitcher()
            else onSendCommand(PadCommand.KeyTap(PadKeyCode.TAB, PadModifierFlags.COMMAND, true))
        }
        if (state.supportsSmartAction && state.hostFrontmostBundleID != null) {
            StripChip(
                label = "智能确认",
                icon = Icons.Rounded.AutoAwesome,
                enabled = state.isConnected,
                colorToken = PadActionColorToken.categoryColor("smart-confirm"),
                palette = palette
            ) {
                onPerformSensitiveAction("智能确认") {
                    onSendCommand(PadCommand.SmartAction(PadDialogAction.CONFIRM, state.hostFrontmostBundleID))
                }
            }
        }
        StripChip(
            label = "查找 ${PadHostPlatform.adaptLegend("⌘F", isWindows)}",
            icon = Icons.Rounded.Search,
            enabled = state.isConnected && state.supportsExtendedKeys,
            colorToken = PadActionColorToken.categoryColor("find"),
            palette = palette
        ) {
            onTriggerButton(PadDeckProfile.find)
        }
        appProfile.stripShortcuts.forEach { strip ->
            val cmd = strip.command(state.supportsExtendedKeys)
            StripChip(
                label = "${strip.title} ${PadHostPlatform.adaptLegend(strip.legend, isWindows)}",
                icon = null,
                enabled = state.isConnected && cmd != null,
                colorToken = PadActionColorToken.stripColor(strip.id),
                palette = palette
            ) {
                if (cmd != null) {
                    val run = { onSendCommand(cmd) }
                    if (strip.sensitive && state.settings.requireBiometricForSensitiveKeys) {
                        onPerformSensitiveAction(strip.title, run)
                    } else run()
                }
            }
        }
        matchingShortcuts.forEach { shortcut ->
            val cmd = shortcut.command(state.supportsExtendedKeys)
            StripChip(
                label = "${shortcut.title} ${PadHostPlatform.adaptLegend(shortcut.legend, isWindows)}",
                icon = null,
                enabled = state.isConnected && cmd != null,
                colorToken = PadActionColorToken.stripColor("custom-${shortcut.id}", shortcut.colorID),
                palette = palette
            ) {
                if (cmd != null) onSendCommand(cmd)
            }
        }
    }
}

@Composable
private fun MacroDeckSection(
    appProfile: PadAppProfile,
    state: PadClientUiState,
    row1HeightDp: Int = 64,
    row2HeightDp: Int = 54,
    row3HeightDp: Int = 50,
    onTriggerButton: (PadDeckButton) -> Unit,
    onRequestPhoneMicPermissionAndToggle: () -> Unit,
    onUpdatePhoneMic: (Boolean) -> Unit,
    onSendCommand: (PadCommand) -> Unit,
    onBackspaceTick: () -> Unit,
    onOpenMore: () -> Unit
) {
    var showVoiceMenu by remember { mutableStateOf(false) }
    var showReturnMenu by remember { mutableStateOf(false) }
    var showCopyMenu by remember { mutableStateOf(false) }
    var showEscapeMenu by remember { mutableStateOf(false) }
    val isWindows = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID)
    val palette = state.settings.actionPalette

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // Row 1: Voice + Return (tall primary targets)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.weight(1f)) {
                val voiceActive = state.voiceInputActive || state.phoneMicActive
                val voiceKey = state.voiceInput?.let { it.shortcut ?: "待配置" } ?: "F6"
                val voiceIcon = remember(state.voiceInput) {
                    state.voiceInput?.iconPNG?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
                }
                DeckKeyButton(
                    title = when {
                        state.phoneMicRecording -> "停止录音"
                        state.phoneMicActive -> "正在连接…"
                        state.voiceInputActive -> "停止听写"
                        state.settings.phoneMicrophone -> "手机语音"
                        else -> state.voiceInput?.name ?: "语音输入"
                    },
                    subtitle = if (state.settings.phoneMicrophone && !state.voiceInputActive) "手机麦克风" else voiceKey,
                    icon = if (voiceActive) Icons.Rounded.Stop else Icons.Rounded.Mic,
                    appIcon = voiceIcon.takeUnless { voiceActive || state.settings.phoneMicrophone },
                    style = if (voiceActive) PadDeckButtonStyle.DESTRUCTIVE else PadDeckButtonStyle.ACCENT,
                    colorToken = PadActionColorToken.categoryColor("voice-f6"),
                    palette = palette,
                    isActiveHero = voiceActive,
                    enabled = state.isConnected,
                    heightDp = row1HeightDp,
                    onClick = {
                        if (state.settings.phoneMicrophone && !state.voiceInputActive) {
                            onRequestPhoneMicPermissionAndToggle()
                        } else {
                            onTriggerButton(PadDeckProfile.vibeCodingDefault.first { it.id == "voice-f6" })
                        }
                    },
                    onLongClick = { showVoiceMenu = true }
                )
                DropdownMenu(expanded = showVoiceMenu, onDismissRequest = { showVoiceMenu = false }) {
                    DropdownMenuItem(
                        leadingIcon = voiceIcon?.let { { Image(it, null, Modifier.size(24.dp)) } },
                        text = { Text("Mac 麦克风 ($voiceKey)${if (!state.settings.phoneMicrophone) " ✓" else ""}") },
                        onClick = { onUpdatePhoneMic(false); showVoiceMenu = false }
                    )
                    DropdownMenuItem(
                        text = { Text("手机麦克风${if (state.settings.phoneMicrophone) " ✓" else ""}") },
                        onClick = { onUpdatePhoneMic(true); showVoiceMenu = false }
                    )
                }
            }
            Box(Modifier.weight(1f)) {
                val primary = state.settings.primaryReturn
                DeckKeyButton(
                    title = if (primary.rawValue == "↩") "回车发送" else primary.displayName,
                    subtitle = PadHostPlatform.adaptLegend(primary.rawValue, isWindows),
                    icon = Icons.AutoMirrored.Rounded.KeyboardReturn,
                    style = PadDeckButtonStyle.PRIMARY,
                    colorToken = PadActionColorToken.categoryColor("return"),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row1HeightDp,
                    onClick = { onSendCommand(primary.command) },
                    onLongClick = { showReturnMenu = true }
                )
                DropdownMenu(expanded = showReturnMenu, onDismissRequest = { showReturnMenu = false }) {
                    primary.alternatives(primary).forEach { alt ->
                        DropdownMenuItem(
                            text = { Text("${alt.displayName}  ${PadHostPlatform.adaptLegend(alt.rawValue, isWindows)}") },
                            onClick = { onSendCommand(alt.command); showReturnMenu = false }
                        )
                    }
                }
            }
        }

        // Row 2: Tab + Undo/ClearLine + Repeatable Backspace
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val undoBtn = if (appProfile.isTerminal) {
                PadDeckProfile.terminalClearLine
            } else {
                PadDeckProfile.vibeCodingDefault.first { it.id == "undo-voice" }
            }
            Box(Modifier.weight(1f)) {
                DeckKeyButton(
                    title = "Tab",
                    subtitle = "补全/确认",
                    icon = Icons.AutoMirrored.Rounded.KeyboardTab,
                    colorToken = PadActionColorToken.categoryColor("tab"),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row2HeightDp,
                    onClick = { onTriggerButton(PadDeckProfile.vibeCodingDefault.first { it.id == "tab" }) }
                )
            }
            Box(Modifier.weight(1f)) {
                DeckKeyButton(
                    title = undoBtn.title,
                    subtitle = PadHostPlatform.adaptLegend(undoBtn.subtitle, isWindows),
                    icon = Icons.AutoMirrored.Rounded.Undo,
                    style = PadDeckButtonStyle.STANDARD,
                    colorToken = PadActionColorToken.categoryColor(undoBtn.id),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row2HeightDp,
                    onClick = { onTriggerButton(undoBtn) },
                    onLongClick = { onTriggerButton(PadDeckProfile.redo) }
                )
            }
            Box(Modifier.weight(1.1f)) {
                RepeatableDeckKeyButton(
                    title = "退格",
                    subtitle = "⌫",
                    icon = Icons.AutoMirrored.Rounded.Backspace,
                    colorToken = PadActionColorToken.categoryColor("backspace"),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row2HeightDp,
                    onFire = onBackspaceTick
                )
            }
        }

        // Row 3: 4 comfortable balanced actions (Esc/Interrupt, Select All, Copy, More)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val escBtn = if (appProfile.isTerminal) PadDeckProfile.interrupt else PadDeckProfile.escape
            Box(Modifier.weight(1f)) {
                DeckKeyButton(
                    title = escBtn.title,
                    subtitle = escBtn.subtitle,
                    icon = Icons.Rounded.Close,
                    colorToken = PadActionColorToken.categoryColor(escBtn.id),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row3HeightDp,
                    onClick = { onTriggerButton(escBtn) },
                    onLongClick = { showEscapeMenu = true }
                )
                DropdownMenu(expanded = showEscapeMenu, onDismissRequest = { showEscapeMenu = false }) {
                    PadDeckProfile.secondaryActions(escBtn.id, state.hostFrontmostBundleID).forEach { alt ->
                        DropdownMenuItem(
                            text = { Text("${alt.title}  ${PadHostPlatform.adaptLegend(alt.subtitle, isWindows)}") },
                            onClick = { onTriggerButton(alt); showEscapeMenu = false }
                        )
                    }
                }
            }
            Box(Modifier.weight(1f)) {
                DeckKeyButton(
                    title = "全选",
                    subtitle = PadHostPlatform.adaptLegend("⌘A", isWindows),
                    icon = Icons.Rounded.SelectAll,
                    colorToken = PadActionColorToken.categoryColor("select-all"),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row3HeightDp,
                    onClick = { onTriggerButton(PadDeckProfile.vibeCodingDefault.first { it.id == "select-all" }) }
                )
            }
            Box(Modifier.weight(1f)) {
                DeckKeyButton(
                    title = "复制",
                    subtitle = PadHostPlatform.adaptLegend("⌘C", isWindows),
                    icon = Icons.Rounded.ContentCopy,
                    colorToken = PadActionColorToken.categoryColor("copy"),
                    palette = palette,
                    enabled = state.isConnected,
                    heightDp = row3HeightDp,
                    onClick = { onTriggerButton(PadDeckProfile.copy) },
                    onLongClick = { showCopyMenu = true }
                )
                DropdownMenu(expanded = showCopyMenu, onDismissRequest = { showCopyMenu = false }) {
                    DropdownMenuItem(
                        text = { Text("粘贴 ${PadHostPlatform.adaptLegend("⌘V", isWindows)}") },
                        onClick = { onTriggerButton(PadDeckProfile.paste); showCopyMenu = false }
                    )
                    DropdownMenuItem(
                        text = { Text("剪切 ${PadHostPlatform.adaptLegend("⌘X", isWindows)}") },
                        onClick = { onTriggerButton(PadDeckProfile.cut); showCopyMenu = false }
                    )
                }
            }
            Box(Modifier.weight(1f)) {
                DeckKeyButton(
                    title = "更多",
                    subtitle = "",
                    icon = Icons.Rounded.MoreHoriz,
                    colorToken = PadActionColorToken.Gray,
                    palette = palette,
                    enabled = true,
                    heightDp = row3HeightDp,
                    onClick = onOpenMore
                )
            }
        }
    }
}

@Composable
private fun ComposerInputBar(
    state: PadClientUiState,
    onDraftChange: (String) -> Unit,
    onSendDraft: () -> Unit,
    onPasteClipboard: (String) -> Unit,
    onEmptyClipboard: () -> Unit,
    onTogglePressReturn: () -> Unit,
    onTakePhoto: () -> Unit,
    onPickImage: () -> Unit,
    onPickFile: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    @Suppress("DEPRECATION")
    val clipboard = LocalClipboardManager.current
    var showAttachMenu by remember { mutableStateOf(false) }
    val canSend = state.isConnected && state.draftText.trim().isNotEmpty() && !state.isSendingDraft

    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Surface(
            shape = RoundedCornerShape(28.dp),
            color = colors.surfaceContainerHigh,
            tonalElevation = 1.dp,
            border = BorderStroke(1.dp, colors.outlineVariant),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 6.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                // Attach button
                Box {
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.surfaceContainerHighest)
                            .clickable { showAttachMenu = true },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            Icons.Rounded.Add,
                            contentDescription = "附件",
                            tint = colors.onSurface,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                    DropdownMenu(expanded = showAttachMenu, onDismissRequest = { showAttachMenu = false }) {
                        DropdownMenuItem(
                            text = { Text("拍照") },
                            leadingIcon = { Icon(Icons.Rounded.PhotoCamera, null) },
                            onClick = { showAttachMenu = false; onTakePhoto() }
                        )
                        DropdownMenuItem(
                            text = { Text("选择图片") },
                            leadingIcon = { Icon(Icons.Rounded.PhotoLibrary, null) },
                            onClick = { showAttachMenu = false; onPickImage() }
                        )
                        DropdownMenuItem(
                            text = { Text("选择文件") },
                            leadingIcon = { Icon(Icons.Rounded.UploadFile, null) },
                            onClick = { showAttachMenu = false; onPickFile() }
                        )
                        if (state.isConnected) {
                            DropdownMenuItem(
                                text = { Text("粘贴剪贴板文字") },
                                leadingIcon = { Icon(Icons.Rounded.ContentPaste, null) },
                                onClick = {
                                    showAttachMenu = false
                                    val text = clipboard.getText()?.text
                                    if (text.isNullOrEmpty()) onEmptyClipboard() else onPasteClipboard(text)
                                }
                            )
                        }
                    }
                }

                // Compact clipboard paste icon
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .clickable(enabled = state.isConnected) {
                            val text = clipboard.getText()?.text
                            if (text.isNullOrEmpty()) onEmptyClipboard() else onPasteClipboard(text)
                        },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        Icons.Rounded.ContentPaste,
                        contentDescription = "粘贴剪贴板",
                        tint = if (state.isConnected) colors.onSurfaceVariant else colors.onSurfaceVariant.copy(alpha = 0.4f),
                        modifier = Modifier.size(18.dp)
                    )
                }

                // Borderless Material 3 composer input
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 4.dp, vertical = 6.dp),
                    contentAlignment = Alignment.CenterStart
                ) {
                    if (state.draftText.isEmpty()) {
                        Text(
                            "输入或语音听写…",
                            style = MaterialTheme.typography.bodyMedium,
                            color = colors.onSurfaceVariant.copy(alpha = 0.72f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    BasicTextField(
                        value = state.draftText,
                        onValueChange = onDraftChange,
                        textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface),
                        cursorBrush = SolidColor(colors.primary),
                        maxLines = 3,
                        modifier = Modifier.fillMaxWidth()
                    )
                }

                // Paste mode toggle chip
                Surface(
                    onClick = onTogglePressReturn,
                    shape = RoundedCornerShape(14.dp),
                    color = if (state.settings.pressReturnAfterPaste) colors.primaryContainer else colors.surfaceContainerHighest
                ) {
                    Text(
                        if (state.settings.pressReturnAfterPaste) "并回车" else "仅粘贴",
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Medium,
                        color = if (state.settings.pressReturnAfterPaste) colors.onPrimaryContainer else colors.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp)
                    )
                }

                // Send button
                Surface(
                    onClick = onSendDraft,
                    enabled = canSend,
                    shape = CircleShape,
                    color = if (canSend) colors.primary else colors.surfaceContainerHighest,
                    modifier = Modifier.size(40.dp)
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(
                            Icons.AutoMirrored.Rounded.Send,
                            contentDescription = "发送",
                            tint = if (canSend) colors.onPrimary else colors.onSurfaceVariant.copy(alpha = 0.45f),
                            modifier = Modifier.size(18.dp)
                        )
                    }
                }
            }
        }

        val feedback = state.draftError ?: state.statusToast ?: state.draftNotice
        if (!feedback.isNullOrBlank()) {
            Text(
                feedback,
                style = MaterialTheme.typography.labelSmall,
                color = if (state.draftError != null) PadRed else colors.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 12.dp)
            )
        }
    }
}

@Composable
private fun ToolCircleButton(icon: ImageVector, label: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = CircleShape,
        color = colors.surfaceContainerHigh.copy(alpha = if (enabled) 1f else 0.6f),
        modifier = Modifier.size(36.dp)
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                icon,
                contentDescription = label,
                tint = if (enabled) colors.primary else colors.onSurfaceVariant.copy(alpha = 0.4f),
                modifier = Modifier.size(18.dp)
            )
        }
    }
}

@Composable
private fun StripChip(
    label: String,
    icon: ImageVector?,
    enabled: Boolean,
    colorToken: PadActionColorToken = PadActionColorToken.Accent,
    palette: PadActionPalette = PadActionPalette.COLORFUL,
    onClick: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val keyColors = resolveActionKeyColors(
        token = colorToken,
        palette = palette,
        style = PadDeckButtonStyle.STANDARD,
        enabled = enabled,
        colorScheme = colors,
        darkTheme = isSystemInDarkTheme()
    )
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(12.dp),
        color = keyColors.container,
        border = keyColors.border?.let { BorderStroke(0.75.dp, it) }
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp)
        ) {
            if (icon != null) {
                Icon(
                    icon,
                    contentDescription = null,
                    tint = keyColors.icon,
                    modifier = Modifier.size(15.dp)
                )
            }
            Text(
                label,
                style = MaterialTheme.typography.labelSmall,
                color = keyColors.label,
                maxLines = 1
            )
        }
    }
}

@Composable
private fun DeckKeyButton(
    title: String,
    subtitle: String,
    icon: ImageVector,
    appIcon: ImageBitmap? = null,
    style: PadDeckButtonStyle = PadDeckButtonStyle.STANDARD,
    colorToken: PadActionColorToken = PadActionColorToken.Blue,
    palette: PadActionPalette = PadActionPalette.COLORFUL,
    isActiveHero: Boolean = false,
    enabled: Boolean = true,
    heightDp: Int = 52,
    onClick: () -> Unit,
    onLongClick: (() -> Unit)? = null
) {
    val colors = MaterialTheme.colorScheme
    val keyColors = resolveActionKeyColors(
        token = colorToken,
        palette = palette,
        style = style,
        enabled = enabled,
        isActiveHero = isActiveHero,
        colorScheme = colors,
        darkTheme = isSystemInDarkTheme()
    )
    val scope = rememberCoroutineScope()
    val interactionSource = remember { MutableInteractionSource() }

    Surface(
        shape = RoundedCornerShape(18.dp),
        color = keyColors.container,
        border = keyColors.border?.let { BorderStroke(1.dp, it) },
        modifier = Modifier
            .fillMaxWidth()
            .height(heightDp.dp)
            .clip(RoundedCornerShape(18.dp))
            .indication(interactionSource, ripple(color = keyColors.icon))
            .pointerInput(enabled, onClick, onLongClick) {
                if (!enabled) return@pointerInput
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val press = PressInteraction.Press(down.position)
                    interactionSource.tryEmit(press)
                    var longFired = false
                    val timer = if (onLongClick != null) {
                        scope.launch {
                            delay(420L)
                            longFired = true
                            onLongClick()
                        }
                    } else null
                    val up = try {
                        waitForUpOrCancellation()
                    } finally {
                        timer?.cancel()
                    }
                    if (up != null) {
                        interactionSource.tryEmit(PressInteraction.Release(press))
                        if (!longFired) onClick()
                    } else {
                        interactionSource.tryEmit(PressInteraction.Cancel(press))
                    }
                }
            }
    ) {
        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 8.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp)
            ) {
                if (appIcon != null) {
                    Image(appIcon, contentDescription = null, modifier = Modifier.size(22.dp))
                } else {
                    Icon(icon, contentDescription = title, tint = keyColors.icon, modifier = Modifier.size(16.dp))
                }
                Text(
                    title,
                    color = keyColors.label,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1
                )
            }
            if (subtitle.isNotBlank()) {
                Text(
                    subtitle,
                    color = keyColors.subtitle,
                    style = MaterialTheme.typography.labelSmall,
                    maxLines = 1
                )
            }
        }
    }
}

@Composable
private fun RepeatableDeckKeyButton(
    title: String,
    subtitle: String,
    icon: ImageVector,
    colorToken: PadActionColorToken = PadActionColorToken.Blue,
    palette: PadActionPalette = PadActionPalette.COLORFUL,
    enabled: Boolean,
    heightDp: Int = 54,
    onFire: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val keyColors = resolveActionKeyColors(
        token = colorToken,
        palette = palette,
        style = PadDeckButtonStyle.STANDARD,
        enabled = enabled,
        colorScheme = colors,
        darkTheme = isSystemInDarkTheme()
    )
    val scope = rememberCoroutineScope()
    val interactionSource = remember { MutableInteractionSource() }

    Surface(
        shape = RoundedCornerShape(18.dp),
        color = keyColors.container,
        border = keyColors.border?.let { BorderStroke(1.dp, it) },
        modifier = Modifier
            .fillMaxWidth()
            .height(heightDp.dp)
            .clip(RoundedCornerShape(18.dp))
            .indication(interactionSource, ripple(color = keyColors.icon))
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val press = PressInteraction.Press(down.position)
                    interactionSource.tryEmit(press)
                    onFire()
                    val job = scope.launch {
                        delay(380L)
                        while (true) {
                            onFire()
                            delay(75L)
                        }
                    }
                    val up = try {
                        waitForUpOrCancellation()
                    } finally {
                        job.cancel()
                    }
                    if (up != null) {
                        interactionSource.tryEmit(PressInteraction.Release(press))
                    } else {
                        interactionSource.tryEmit(PressInteraction.Cancel(press))
                    }
                }
            }
    ) {
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp)
            ) {
                Icon(icon, contentDescription = title, tint = keyColors.icon, modifier = Modifier.size(16.dp))
                Text(
                    title,
                    color = keyColors.label,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1
                )
            }
            Text(
                subtitle,
                color = keyColors.subtitle,
                style = MaterialTheme.typography.labelSmall,
                maxLines = 1
            )
        }
    }
}
