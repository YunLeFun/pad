package `fun`.yunle.pad.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import `fun`.yunle.pad.BuildConfig
import `fun`.yunle.pad.client.ConnectionDiagnostics
import `fun`.yunle.pad.client.PadClientUiState
import `fun`.yunle.pad.client.PadLanClient
import `fun`.yunle.pad.protocol.PadActionColorToken
import `fun`.yunle.pad.protocol.PadActionPalette
import `fun`.yunle.pad.protocol.PadKeyCode
import `fun`.yunle.pad.protocol.PadModifierFlags
import `fun`.yunle.pad.protocol.PadQueueShortcut
import `fun`.yunle.pad.protocol.PadShortcut
import `fun`.yunle.pad.ui.theme.PadGreen
import `fun`.yunle.pad.ui.theme.toMaterialAccent
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    client: PadLanClient,
    state: PadClientUiState,
    onClose: () -> Unit
) {
    val s = state.settings
    var diagnostics by remember { mutableStateOf(ConnectionDiagnostics()) }
    var showAddShortcut by remember { mutableStateOf(false) }

    LaunchedEffect(state.isConnected) {
        while (true) {
            diagnostics = client.diagnostics()
            delay(1_000L)
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("设置", fontWeight = FontWeight.Bold) },
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回")
                    }
                },
                modifier = Modifier.statusBarsPadding()
            )
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            // Connection Quality
            SectionCard("连接质量与安全") {
                val timing = diagnostics.timing
                InfoRow("控制通道", if (diagnostics.encrypted) "V2 加密 (ChaCha20-Poly1305)" else if (state.isConnected) "明文兼容" else "未连接")
                InfoRow("指针通道", if (diagnostics.usingUdpMotion) "UDP 极速通道 (80B)" else "TCP 可靠通道")
                if (timing != null) {
                    InfoRow("中位 RTT", "${"%.1f".format(timing.medianMs)} ms (${timing.count} 样本)")
                    InfoRow("P95 RTT", "${"%.1f".format(timing.p95Ms)} ms")
                    InfoRow("抖动", timing.jitterMs?.let { "${"%.1f".format(it)} ms" } ?: "—")
                } else {
                    Text(
                        "连接后在触控板滑动数秒即可查看实时往返延迟与抖动。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                HorizontalDivider(Modifier.padding(vertical = 4.dp))
                ToggleRow("敏感按键二次确认", "执行敏感操作或 Mac 确认请求时调用锁屏验证", s.requireBiometricForSensitiveKeys) { v ->
                    client.updateSettings { it.copy(requireBiometricForSensitiveKeys = v) }
                }
                ToggleRow("Mac 弹窗快捷提示", "前台约每 1.5 秒检查可操作弹窗", s.showDialogPrompts) { v ->
                    client.updateSettings { it.copy(showDialogPrompts = v) }
                }
            }

            // Appearance
            SectionCard("外观") {
                Text("按键配色风格", style = MaterialTheme.typography.bodyMedium)
                SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                    PadActionPalette.entries.forEachIndexed { index, palette ->
                        SegmentedButton(
                            selected = s.actionPalette == palette,
                            onClick = { client.updateSettings { it.copy(actionPalette = palette) } },
                            shape = SegmentedButtonDefaults.itemShape(index, PadActionPalette.entries.size),
                            label = { Text(palette.title) }
                        )
                    }
                }
                Text(
                    s.actionPalette.subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            // Touch & Gestures
            SectionCard("触控与手势") {
                ToggleRow("自然滚动", "内容随手指方向移动", s.naturalScroll) { v ->
                    client.updateSettings { it.copy(naturalScroll = v) }
                }
                ToggleRow("编程多指手势", "取代三指中键，提供 Tab/回车/撤回/语音快捷手势", s.codingGestures) { v ->
                    client.updateSettings { it.copy(codingGestures = v) }
                }
                ToggleRow("连接时屏幕常亮", "防止遥控过程中息屏断流", s.keepAwake) { v ->
                    client.updateSettings { it.copy(keepAwake = v) }
                }
                Text("指针灵敏度：${"%.2f".format(s.pointerSensitivity)}x", style = MaterialTheme.typography.bodyMedium)
                Slider(
                    value = s.pointerSensitivity,
                    onValueChange = { v -> client.updateSettings { it.copy(pointerSensitivity = v) } },
                    valueRange = 0.7f..2.6f
                )
                Text("飞鼠速度：${(s.airMouseSpeed * 100).toInt()}%", style = MaterialTheme.typography.bodyMedium)
                Slider(
                    value = s.airMouseSpeed,
                    onValueChange = { v -> client.updateSettings { it.copy(airMouseSpeed = v) } },
                    valueRange = 0.5f..2.0f
                )
            }

            // Voice & Return
            SectionCard("语音、回车与文字") {
                Text("主回车键默认动作", style = MaterialTheme.typography.bodyMedium)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    listOf(PadQueueShortcut.ENTER, PadQueueShortcut.SHIFT_ENTER, PadQueueShortcut.COMMAND_ENTER).forEach { q ->
                        FilterChip(
                            selected = s.primaryReturn == q,
                            onClick = { client.updateSettings { it.copy(primaryReturn = q) } },
                            label = { Text(q.rawValue) }
                        )
                    }
                }
                ToggleRow("文字粘贴后自动回车", "纸飞机发送时默认附带回车", s.pressReturnAfterPaste) { v ->
                    client.updateSettings { it.copy(pressReturnAfterPaste = v) }
                }
                ToggleRow("默认使用手机麦克风", "需要 macOS 14.2+ 并在豆包或微信输入法选用「云板 iPhone 麦克风」", s.phoneMicrophone) { v ->
                    client.updateSettings { it.copy(phoneMicrophone = v) }
                }
                Text(
                    "在 Mac 云板的「语音配置」中选择豆包或微信输入法，可自动读取开关快捷键。豆包请设置「免按模式」。也可以在手机键盘听写后点纸飞机发送。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            // Custom Shortcuts
            SectionCard("自定义快捷键") {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("共 ${state.shortcuts.size} 项", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    OutlinedButton(onClick = { showAddShortcut = true }) {
                        Icon(Icons.Rounded.Add, null)
                        Spacer(Modifier.width(4.dp))
                        Text("添加")
                    }
                }
                state.shortcuts.forEach { shortcut ->
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(shortcut.title, fontWeight = FontWeight.Medium)
                            Text(
                                "${shortcut.legend} · ${shortcut.scopeLabel}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        IconButton(onClick = { client.deleteShortcut(shortcut.id) }) {
                            Icon(Icons.Rounded.Delete, contentDescription = "删除")
                        }
                    }
                }
            }

            // About
            SectionCard("关于云板 Android") {
                InfoRow("版本", BuildConfig.VERSION_NAME)
                InfoRow("包名", BuildConfig.APPLICATION_ID)
                InfoRow("协议版本", "v2 (_yunpad._tcp)")
                InfoRow("本机设备码", state.deviceShortCode, mono = true)
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    if (showAddShortcut) {
        AddShortcutDialog(
            onDismiss = { showAddShortcut = false },
            onSave = {
                client.saveShortcut(it)
                showAddShortcut = false
            }
        )
    }
}

@Composable
private fun SectionCard(title: String, content: @Composable () -> Unit) {
    Surface(
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
            content()
        }
    }
}

@Composable
private fun InfoRow(label: String, value: String, mono: Boolean = false) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(
            value,
            style = if (mono) MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace) else MaterialTheme.typography.bodyMedium,
            color = if (value.startsWith("V2") || value.startsWith("UDP")) PadGreen else MaterialTheme.colorScheme.onSurface
        )
    }
}

@Composable
private fun ToggleRow(title: String, subtitle: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyMedium)
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Spacer(Modifier.width(8.dp))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

@Composable
private fun AddShortcutDialog(
    onDismiss: () -> Unit,
    onSave: (PadShortcut) -> Unit
) {
    var title by remember { mutableStateOf("") }
    var useCmd by remember { mutableStateOf(true) }
    var useShift by remember { mutableStateOf(false) }
    var useOpt by remember { mutableStateOf(false) }
    var useCtrl by remember { mutableStateOf(false) }
    var keyChar by remember { mutableStateOf("D") }
    var selectedColorID by remember { mutableStateOf("indigo") }
    val colorScheme = MaterialTheme.colorScheme
    val darkTheme = isSystemInDarkTheme()

    val selectedKey = remember(keyChar) {
        val k = keyChar.trim().uppercase()
        if (k.isEmpty()) null
        else PadShortcut.KEYS.firstOrNull { PadShortcut.LEGENDS[it]?.uppercase() == k }
    }
    var mods = PadModifierFlags.NONE
    if (useCmd) mods += PadModifierFlags.COMMAND
    if (useShift) mods += PadModifierFlags.SHIFT
    if (useOpt) mods += PadModifierFlags.OPTION
    if (useCtrl) mods += PadModifierFlags.CONTROL

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("添加自定义快捷键") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(value = title, onValueChange = { title = it }, label = { Text("名称") }, singleLine = true)
                OutlinedTextField(
                    value = keyChar,
                    onValueChange = { keyChar = it.take(1) },
                    label = { Text("按键（A-Z / 0-9）") },
                    isError = keyChar.isNotBlank() && selectedKey == null,
                    supportingText = if (keyChar.isNotBlank() && selectedKey == null) {
                        { Text("请输入受支持的字母或数字按键（A–Z / 0–9）") }
                    } else null,
                    singleLine = true
                )
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    FilterChip(useCmd, { useCmd = !useCmd }, { Text("⌘") })
                    FilterChip(useShift, { useShift = !useShift }, { Text("⇧") })
                    FilterChip(useOpt, { useOpt = !useOpt }, { Text("⌥") })
                    FilterChip(useCtrl, { useCtrl = !useCtrl }, { Text("⌃") })
                }
                Text("强调色", style = MaterialTheme.typography.labelMedium, color = colorScheme.onSurfaceVariant)
                Row(
                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    PadActionColorToken.PRESET_IDS.forEach { preset ->
                        val swatch = preset.token.toMaterialAccent(colorScheme, darkTheme)
                        val selected = selectedColorID == preset.id
                        Box(
                            modifier = Modifier
                                .size(28.dp)
                                .clip(CircleShape)
                                .background(swatch)
                                .then(
                                    if (selected) {
                                        Modifier.border(2.dp, colorScheme.onSurface, CircleShape)
                                    } else {
                                        Modifier
                                    }
                                )
                                .clickable { selectedColorID = preset.id }
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = title.isNotBlank() && !mods.isEmpty() && selectedKey != null,
                onClick = {
                    val key = selectedKey ?: return@TextButton
                    onSave(
                        PadShortcut(
                            title = title.trim(),
                            key = key,
                            modifiers = mods,
                            colorID = selectedColorID
                        )
                    )
                }
            ) { Text("保存") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}
