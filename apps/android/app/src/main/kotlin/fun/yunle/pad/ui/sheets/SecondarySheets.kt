package `fun`.yunle.pad.ui.sheets

import android.graphics.BitmapFactory
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Cable
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DesktopWindows
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.DesktopAccessDisabled
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Save
import androidx.compose.material.icons.rounded.ScreenshotMonitor
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SmartScreen
import androidx.compose.material.icons.rounded.SwapVert
import androidx.compose.material.icons.automirrored.rounded.VolumeDown
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Translate
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material.icons.rounded.ZoomIn
import androidx.compose.material.icons.rounded.ZoomOut
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import `fun`.yunle.pad.client.ConnectionState
import `fun`.yunle.pad.client.DiscoveredHost
import `fun`.yunle.pad.client.PadClientUiState
import `fun`.yunle.pad.input.PadSavedHost
import `fun`.yunle.pad.protocol.PadActionColorToken
import `fun`.yunle.pad.protocol.PadActionPalette
import `fun`.yunle.pad.protocol.PadAppPins
import `fun`.yunle.pad.protocol.PadAppSort
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadDeckButton
import `fun`.yunle.pad.protocol.PadDeckButtonStyle
import `fun`.yunle.pad.protocol.PadDeckProfile
import `fun`.yunle.pad.protocol.PadHostPlatform
import `fun`.yunle.pad.protocol.PadMediaKey
import `fun`.yunle.pad.protocol.PadRunningApp
import `fun`.yunle.pad.protocol.PadShortcut
import `fun`.yunle.pad.ui.theme.PadGreen
import `fun`.yunle.pad.ui.theme.PadRed
import `fun`.yunle.pad.ui.theme.resolveActionKeyColors

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HostPickerSheet(
    state: PadClientUiState,
    onDismiss: () -> Unit,
    onRetryDiscovery: () -> Unit,
    onConnectDiscovered: (DiscoveredHost) -> Unit,
    onConnectSaved: (PadSavedHost) -> Unit,
    onForgetSaved: (PadSavedHost) -> Unit,
    onConnectDirect: (host: String, port: Int, label: String?) -> Unit,
    onDisconnect: () -> Unit
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var directHost by remember { mutableStateOf("") }
    var directPort by remember { mutableStateOf("") }
    var directLabel by remember { mutableStateOf("") }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("连接电脑", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Row {
                    val hasActiveAttempt = state.isConnected ||
                        state.activeSessionID != null ||
                        state.connectionState is ConnectionState.Connecting ||
                        state.connectionState is ConnectionState.AwaitingApproval
                    if (hasActiveAttempt) {
                        TextButton(onClick = {
                            onDisconnect()
                            onDismiss()
                        }) {
                            Text(if (state.isConnected) "断开" else "取消", color = PadRed)
                        }
                    }
                    IconButton(onClick = onRetryDiscovery) {
                        Icon(Icons.Rounded.Refresh, contentDescription = "刷新")
                    }
                }
            }

            if (state.discoveryError != null) {
                Text(state.discoveryError, style = MaterialTheme.typography.bodySmall, color = PadRed)
            }

            if (state.savedHosts.isNotEmpty()) {
                Text("常用设备", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                state.savedHosts.forEach { saved ->
                    val isCurrent = (state.connectionState as? ConnectionState.Connected)?.hostName == saved.name
                    val online = saved.isDirect || state.discoveredHosts.any { it.name == saved.name }
                    val isWin = saved.isWindows ||
                        state.discoveredHosts.any { it.name == saved.name && it.isWindows } ||
                        (isCurrent && PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID))
                    val osLabel = if (isWin) "Windows" else "Mac"
                    Surface(
                        onClick = {
                            onConnectSaved(saved)
                            onDismiss()
                        },
                        shape = RoundedCornerShape(14.dp),
                        color = MaterialTheme.colorScheme.surfaceVariant,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                if (isWin) Icons.Rounded.DesktopWindows else Icons.Rounded.LaptopMac,
                                contentDescription = osLabel,
                                tint = if (isCurrent) PadGreen else if (online) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(saved.name, fontWeight = FontWeight.Medium)
                                Text(
                                    when {
                                        isCurrent -> "$osLabel · 已连接"
                                        saved.isDirect -> "$osLabel · 直连 ${saved.directHost}:${saved.directPort}"
                                        online -> "$osLabel · 在线 · 点击连接"
                                        else -> "$osLabel · 暂未发现"
                                    },
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            IconButton(onClick = { onForgetSaved(saved) }) {
                                Icon(Icons.Rounded.Delete, contentDescription = "移除", modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }

            Text("附近的电脑（Mac / Windows）", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (state.discoveredHosts.isEmpty()) {
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(
                        "正在搜索 _yunpad._tcp 服务…\n请确认电脑已运行「云板」且与手机在同一 Wi-Fi。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(14.dp)
                    )
                }
            } else {
                state.discoveredHosts.forEach { host ->
                    val isCurrent = (state.connectionState as? ConnectionState.Connected)?.hostName == host.name
                    val osLabel = if (host.isWindows) "Windows" else "Mac"
                    Surface(
                        onClick = {
                            onConnectDiscovered(host)
                            onDismiss()
                        },
                        shape = RoundedCornerShape(14.dp),
                        color = MaterialTheme.colorScheme.surfaceVariant,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                if (host.isWindows) Icons.Rounded.DesktopWindows else Icons.Rounded.LaptopMac,
                                contentDescription = osLabel,
                                tint = if (isCurrent) PadGreen else MaterialTheme.colorScheme.primary
                            )
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(host.name, fontWeight = FontWeight.Medium)
                                Text(
                                    "$osLabel · ${host.hostAddress}:${host.port}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            if (isCurrent) {
                                Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = PadGreen)
                            }
                        }
                    }
                }
            }

            HorizontalDivider()

            Text("直连 / USB-C 有线模式", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(
                "Wi-Fi 拥挤或 AP 隔离时，可输入电脑 IP 与端口直连，或通过 USB-C 执行：\nadb reverse tcp:<手机端口> tcp:<电脑云板端口>，然后连接 127.0.0.1。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = directHost,
                    onValueChange = { directHost = it },
                    label = { Text("IP / 主机名") },
                    placeholder = { Text("192.168.1.10 或 127.0.0.1") },
                    singleLine = true,
                    modifier = Modifier.weight(1.7f)
                )
                OutlinedTextField(
                    value = directPort,
                    onValueChange = { directPort = it.filter { ch -> ch.isDigit() } },
                    label = { Text("端口") },
                    placeholder = { Text("端口") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier.weight(1f)
                )
            }
            OutlinedTextField(
                value = directLabel,
                onValueChange = { directLabel = it },
                label = { Text("备注名称（可选）") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
            Button(
                onClick = {
                    val port = directPort.toIntOrNull() ?: 0
                    onConnectDirect(directHost, port, directLabel.takeIf { it.isNotBlank() })
                    onDismiss()
                },
                enabled = directHost.isNotBlank() && (directPort.toIntOrNull() ?: 0) in 1..65535,
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(Icons.Rounded.Cable, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("直连此地址")
            }

            Text(
                "本机设备码：${state.deviceShortCode}",
                style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppSwitcherSheet(
    apps: List<PadRunningApp>,
    frontmostBundleID: String?,
    pins: PadAppPins,
    sort: PadAppSort,
    isLoading: Boolean,
    isWindows: Boolean = false,
    onRefresh: () -> Unit,
    onActivate: (String) -> Unit,
    onTogglePin: (PadRunningApp) -> Unit,
    onMovePin: (List<PadRunningApp>, PadRunningApp, Int) -> Unit,
    onSortChange: (PadAppSort) -> Unit,
    onDismiss: () -> Unit
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var query by remember { mutableStateOf("") }
    var reordering by remember { mutableStateOf(false) }
    var sortMenuExpanded by remember { mutableStateOf(false) }

    val filteredApps = remember(apps, pins, sort, query) {
        pins.ordered(apps, sort, query)
    }
    val pinnedApps = remember(filteredApps, pins) {
        filteredApps.takeWhile { pins.contains(it) }
    }
    val unpinnedApps = remember(filteredApps, pinnedApps) {
        filteredApps.drop(pinnedApps.size)
    }
    val uniquePinnedApps = remember(pinnedApps) {
        pinnedApps.distinctBy { PadAppPins.pinKey(it) }
    }

    LaunchedEffect(uniquePinnedApps.size) {
        if (uniquePinnedApps.size < 2) reordering = false
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    when {
                        reordering -> "调整置顶顺序"
                        isWindows -> "切换 Windows 应用"
                        else -> "切换 Mac 应用"
                    },
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (reordering) {
                        TextButton(onClick = { reordering = false }) {
                            Text("完成")
                        }
                    } else {
                        Box {
                            IconButton(onClick = { sortMenuExpanded = true }) {
                                Icon(Icons.Rounded.SwapVert, contentDescription = "排序与置顶")
                            }
                            DropdownMenu(
                                expanded = sortMenuExpanded,
                                onDismissRequest = { sortMenuExpanded = false }
                            ) {
                                if (uniquePinnedApps.size > 1) {
                                    DropdownMenuItem(
                                        text = { Text("调整置顶顺序") },
                                        leadingIcon = {
                                            Icon(Icons.Rounded.PushPin, contentDescription = null, modifier = Modifier.size(18.dp))
                                        },
                                        onClick = {
                                            sortMenuExpanded = false
                                            reordering = true
                                        }
                                    )
                                    HorizontalDivider()
                                }
                                DropdownMenuItem(
                                    text = { Text("最近使用") },
                                    trailingIcon = if (sort == PadAppSort.RECENT) {
                                        { Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                                    } else null,
                                    onClick = {
                                        sortMenuExpanded = false
                                        onSortChange(PadAppSort.RECENT)
                                    }
                                )
                                DropdownMenuItem(
                                    text = { Text("按名称排序") },
                                    trailingIcon = if (sort == PadAppSort.NAME) {
                                        { Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                                    } else null,
                                    onClick = {
                                        sortMenuExpanded = false
                                        onSortChange(PadAppSort.NAME)
                                    }
                                )
                            }
                        }
                        IconButton(onClick = onRefresh, enabled = !isLoading) {
                            Icon(Icons.Rounded.Refresh, contentDescription = "刷新")
                        }
                    }
                }
            }

            if (!reordering) {
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("搜索运行中的应用") },
                    leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null, modifier = Modifier.size(18.dp)) },
                    trailingIcon = if (query.isNotEmpty()) {
                        {
                            IconButton(onClick = { query = "" }) {
                                Icon(Icons.Rounded.Close, contentDescription = "清除", modifier = Modifier.size(18.dp))
                            }
                        }
                    } else null,
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
            }

            Spacer(Modifier.height(10.dp))
            if (isLoading && apps.isEmpty()) {
                Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            } else if (apps.isEmpty()) {
                Box(Modifier.fillMaxWidth().height(100.dp), contentAlignment = Alignment.Center) {
                    Text("暂无可切换的应用", color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else if (filteredApps.isEmpty()) {
                Box(Modifier.fillMaxWidth().height(100.dp), contentAlignment = Alignment.Center) {
                    Text("未找到匹配「${query.trim()}」的应用", color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else {
                LazyColumn(
                    modifier = Modifier.heightIn(max = 460.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    if (reordering) {
                        itemsIndexed(
                            items = uniquePinnedApps,
                            key = { _, app -> "reorder:${PadAppPins.pinKey(app)}" }
                        ) { index, app ->
                            val (title, _) = formatAppDisplay(app)
                            val iconBmp = remember(app.bundleIdentifier, app.iconPNG) {
                                app.iconPNG?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
                            }
                            Surface(
                                shape = RoundedCornerShape(14.dp),
                                color = MaterialTheme.colorScheme.surfaceVariant,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .animateItem()
                            ) {
                                Row(
                                    modifier = Modifier.padding(start = 14.dp, end = 6.dp, top = 10.dp, bottom = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    AppIconAvatar(iconBmp = iconBmp, fallbackText = title.take(1))
                                    Spacer(Modifier.width(12.dp))
                                    Text(
                                        title,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f)
                                    )
                                    IconButton(
                                        onClick = { onMovePin(uniquePinnedApps, app, -1) },
                                        enabled = index > 0
                                    ) {
                                        Icon(Icons.Rounded.KeyboardArrowUp, contentDescription = "上移")
                                    }
                                    IconButton(
                                        onClick = { onMovePin(uniquePinnedApps, app, +1) },
                                        enabled = index < uniquePinnedApps.lastIndex
                                    ) {
                                        Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = "下移")
                                    }
                                }
                            }
                        }
                    } else {
                        if (pinnedApps.isNotEmpty()) {
                            item(key = "header:pinned") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 4.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Text(
                                        "已置顶",
                                        style = MaterialTheme.typography.labelLarge,
                                        color = MaterialTheme.colorScheme.primary
                                    )
                                    if (uniquePinnedApps.size > 1) {
                                        TextButton(onClick = { reordering = true }) {
                                            Text("调整顺序", style = MaterialTheme.typography.labelMedium)
                                        }
                                    }
                                }
                            }
                            items(pinnedApps, key = { it.bundleIdentifier }) { app ->
                                AppSwitcherRow(
                                    app = app,
                                    frontmostBundleID = frontmostBundleID,
                                    pinned = true,
                                    onActivate = {
                                        onActivate(app.bundleIdentifier)
                                        onDismiss()
                                    },
                                    onTogglePin = { onTogglePin(app) },
                                    modifier = Modifier.animateItem()
                                )
                            }
                            if (unpinnedApps.isNotEmpty()) {
                                item(key = "header:others") {
                                    Text(
                                        "其他应用",
                                        style = MaterialTheme.typography.labelLarge,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.padding(start = 4.dp, top = 6.dp)
                                    )
                                }
                            }
                        }
                        items(unpinnedApps, key = { it.bundleIdentifier }) { app ->
                            AppSwitcherRow(
                                app = app,
                                frontmostBundleID = frontmostBundleID,
                                pinned = false,
                                onActivate = {
                                    onActivate(app.bundleIdentifier)
                                    onDismiss()
                                },
                                onTogglePin = { onTogglePin(app) },
                                modifier = Modifier.animateItem()
                            )
                        }
                    }
                }
            }
        }
    }
}

private fun isFrontmostApp(app: PadRunningApp, frontmostBundleID: String?): Boolean {
    if (app.bundleIdentifier.startsWith("hwnd:", ignoreCase = true)) {
        return app.isFrontmost
    }
    val trimmed = frontmostBundleID?.trim()
    if (!trimmed.isNullOrEmpty()) {
        return app.bundleIdentifier.equals(trimmed, ignoreCase = true)
    }
    return app.isFrontmost
}

private fun formatAppDisplay(app: PadRunningApp): Pair<String, String?> {
    if (app.bundleIdentifier.startsWith("hwnd:", ignoreCase = true)) {
        val sep = app.name.indexOf(" · ")
        if (sep > 0) {
            val proc = app.name.substring(0, sep).trim()
            val windowTitle = app.name.substring(sep + 3).trim()
            if (proc.isNotEmpty()) {
                return proc to windowTitle.takeIf { it.isNotEmpty() }
            }
        }
        return app.name to null
    }
    val subtitle = (if (app.isHidden) "已隐藏 · " else "") + app.bundleIdentifier
    return app.name to subtitle
}

@Composable
private fun AppIconAvatar(
    iconBmp: androidx.compose.ui.graphics.ImageBitmap?,
    fallbackText: String
) {
    if (iconBmp != null) {
        Image(
            bitmap = iconBmp,
            contentDescription = null,
            modifier = Modifier.size(32.dp).clip(RoundedCornerShape(8.dp))
        )
    } else {
        Box(
            Modifier.size(32.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary.copy(alpha = 0.2f)),
            contentAlignment = Alignment.Center
        ) {
            Text(fallbackText)
        }
    }
}

@Composable
private fun AppSwitcherRow(
    app: PadRunningApp,
    frontmostBundleID: String?,
    pinned: Boolean,
    onActivate: () -> Unit,
    onTogglePin: () -> Unit,
    modifier: Modifier = Modifier
) {
    val frontmost = isFrontmostApp(app, frontmostBundleID)
    val (title, subtitle) = remember(app.bundleIdentifier, app.name, app.isHidden) {
        formatAppDisplay(app)
    }
    val iconBmp = remember(app.bundleIdentifier, app.iconPNG) {
        app.iconPNG?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
    }
    Surface(
        onClick = onActivate,
        shape = RoundedCornerShape(14.dp),
        color = if (frontmost) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
        modifier = modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier.padding(start = 14.dp, end = 6.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            AppIconAvatar(iconBmp = iconBmp, fallbackText = title.take(1))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    fontWeight = if (frontmost) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
            if (frontmost) {
                Text(
                    "当前",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(horizontal = 4.dp)
                )
            }
            IconButton(onClick = onTogglePin) {
                Icon(
                    imageVector = if (pinned) Icons.Rounded.PushPin else Icons.Outlined.PushPin,
                    contentDescription = if (pinned) "取消置顶" else "置顶",
                    tint = if (pinned) MaterialTheme.colorScheme.primary
                    else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f),
                    modifier = Modifier.size(18.dp)
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MoreActionsSheet(
    state: PadClientUiState,
    shortcuts: List<PadShortcut>,
    onDeckCommand: (PadDeckButton) -> Unit,
    onRawCommand: (PadCommand) -> Unit,
    onOpenLiveView: () -> Unit,
    onOpenCapture: () -> Unit,
    onDismiss: () -> Unit
) {
    var confirmSleep by remember { mutableStateOf(false) }
    val isWindows = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID)
    val palette = state.settings.actionPalette

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text("更多功能", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)

            // Tools
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionTile(
                    title = "随身看屏",
                    subtitle = "实时画面",
                    icon = Icons.Rounded.SmartScreen,
                    enabled = state.supportsLiveView,
                    colorToken = PadActionColorToken.Accent,
                    palette = palette,
                    modifier = Modifier.weight(1f)
                ) {
                    onDismiss()
                    onOpenLiveView()
                }
                ActionTile(
                    title = "远程截屏",
                    subtitle = "定格标注",
                    icon = Icons.Rounded.ScreenshotMonitor,
                    enabled = state.supportsScreenCapture,
                    colorToken = PadActionColorToken.Indigo,
                    palette = palette,
                    modifier = Modifier.weight(1f)
                ) {
                    onDismiss()
                    onOpenCapture()
                }
            }

            // Edit
            Text("文本与编辑", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            ActionGrid(
                items = listOf(
                    Triple(PadDeckProfile.shiftTab, Icons.Rounded.Translate, true),
                    Triple(PadDeckProfile.bareShift, Icons.Rounded.Translate, true),
                    Triple(PadDeckProfile.shiftReturn, Icons.Rounded.Add, true),
                    Triple(PadDeckProfile.paste, Icons.Rounded.ContentPaste, true),
                    Triple(PadDeckProfile.cut, Icons.Rounded.ContentCut, state.supportsExtendedKeys),
                    Triple(PadDeckProfile.redo, Icons.Rounded.Refresh, true),
                    Triple(PadDeckProfile.save, Icons.Rounded.Save, state.supportsExtendedKeys),
                    Triple(PadDeckProfile.spotlight, Icons.Rounded.Search, true),
                    Triple(PadDeckProfile.vibeCodingDefault.first { it.id == "zoom-in" }, Icons.Rounded.ZoomIn, true),
                    Triple(PadDeckProfile.vibeCodingDefault.first { it.id == "zoom-out" }, Icons.Rounded.ZoomOut, true),
                    Triple(PadDeckProfile.newTab, Icons.Rounded.Add, state.supportsExtendedKeys),
                    Triple(PadDeckProfile.closeTab, Icons.Rounded.Close, true),
                    Triple(PadDeckProfile.reopenTab, Icons.Rounded.Refresh, state.supportsExtendedKeys)
                ),
                connected = state.isConnected,
                isWindows = isWindows,
                palette = palette
            ) { btn ->
                onDeckCommand(btn)
                onDismiss()
            }

            // Media
            Text("音量控制", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ActionTile("静音", null, Icons.AutoMirrored.Rounded.VolumeOff, state.isConnected && state.supportsMediaKeys, PadActionColorToken.Blue, palette, Modifier.weight(1f)) {
                    onRawCommand(PadCommand.MediaKey(PadMediaKey.MUTE))
                }
                ActionTile("音量 -", null, Icons.AutoMirrored.Rounded.VolumeDown, state.isConnected && state.supportsMediaKeys, PadActionColorToken.Blue, palette, Modifier.weight(1f)) {
                    onRawCommand(PadCommand.MediaKey(PadMediaKey.VOLUME_DOWN))
                }
                ActionTile("音量 +", null, Icons.AutoMirrored.Rounded.VolumeUp, state.isConnected && state.supportsMediaKeys, PadActionColorToken.Blue, palette, Modifier.weight(1f)) {
                    onRawCommand(PadCommand.MediaKey(PadMediaKey.VOLUME_UP))
                }
            }

            // System
            Text(if (isWindows) "Windows 系统" else "Mac 系统", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ActionTile("锁屏", PadHostPlatform.adaptLegend("⌃⌘Q", isWindows), Icons.Rounded.Lock, state.isConnected, PadActionColorToken.categoryColor("lock-screen"), palette, Modifier.weight(1f)) {
                    onDeckCommand(PadDeckProfile.lockScreen)
                    onDismiss()
                }
                ActionTile("熄屏", null, Icons.Rounded.DesktopAccessDisabled, state.isConnected && state.supportsSleepControl, PadActionColorToken.Orange, palette, Modifier.weight(1f)) {
                    onRawCommand(PadCommand.SleepDisplay)
                    onDismiss()
                }
                ActionTile("亮屏", null, Icons.Rounded.WbSunny, state.isConnected && state.supportsWakeDisplay, PadActionColorToken.Green, palette, Modifier.weight(1f)) {
                    onRawCommand(PadCommand.WakeDisplay)
                    onDismiss()
                }
                ActionTile("睡眠", null, Icons.Rounded.Bedtime, state.isConnected && state.supportsSleepControl, PadActionColorToken.Red, palette, Modifier.weight(1f)) {
                    confirmSleep = true
                }
            }

            if (shortcuts.isNotEmpty()) {
                Text("自定义快捷键", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                shortcuts.chunked(3).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEach { s ->
                            val cmd = s.command(state.supportsExtendedKeys)
                            ActionTile(
                                title = s.title,
                                subtitle = PadHostPlatform.adaptLegend(s.legend, isWindows),
                                icon = Icons.Rounded.Add,
                                enabled = state.isConnected && cmd != null,
                                colorToken = PadActionColorToken.from(s.colorID),
                                palette = palette,
                                modifier = Modifier.weight(1f)
                            ) {
                                if (cmd != null) onRawCommand(cmd)
                                onDismiss()
                            }
                        }
                        repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }
    }

    if (confirmSleep) {
        AlertDialog(
            onDismissRequest = { confirmSleep = false },
            title = { Text("让 Mac 进入睡眠？") },
            text = { Text("睡眠会暂停任务并可能断开当前控制连接。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmSleep = false
                    onRawCommand(PadCommand.SleepMac)
                    onDismiss()
                }) { Text("睡眠", color = PadRed) }
            },
            dismissButton = {
                OutlinedButton(onClick = { confirmSleep = false }) { Text("取消") }
            }
        )
    }
}

@Composable
private fun ActionGrid(
    items: List<Triple<PadDeckButton, ImageVector, Boolean>>,
    connected: Boolean,
    isWindows: Boolean,
    palette: PadActionPalette,
    onClick: (PadDeckButton) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items.chunked(3).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { (btn, icon, supported) ->
                    ActionTile(
                        title = btn.title,
                        subtitle = PadHostPlatform.adaptLegend(btn.subtitle, isWindows),
                        icon = icon,
                        enabled = connected && supported,
                        colorToken = PadActionColorToken.categoryColor(btn.id),
                        palette = palette,
                        modifier = Modifier.weight(1f)
                    ) {
                        onClick(btn)
                    }
                }
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun ActionTile(
    title: String,
    subtitle: String?,
    icon: ImageVector,
    enabled: Boolean,
    colorToken: PadActionColorToken = PadActionColorToken.Accent,
    palette: PadActionPalette = PadActionPalette.COLORFUL,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    val keyColors = resolveActionKeyColors(
        token = colorToken,
        palette = palette,
        style = PadDeckButtonStyle.STANDARD,
        enabled = enabled,
        colorScheme = MaterialTheme.colorScheme,
        darkTheme = isSystemInDarkTheme()
    )
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(14.dp),
        color = keyColors.container,
        border = keyColors.border?.let { BorderStroke(1.dp, it) },
        modifier = modifier
    ) {
        Column(
            modifier = Modifier.padding(vertical = 12.dp, horizontal = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Icon(
                icon,
                contentDescription = title,
                tint = keyColors.icon,
                modifier = Modifier.size(20.dp)
            )
            Spacer(Modifier.height(4.dp))
            Text(title, style = MaterialTheme.typography.labelMedium, color = keyColors.label, maxLines = 1)
            if (!subtitle.isNullOrBlank()) {
                Text(subtitle, style = MaterialTheme.typography.labelSmall, color = keyColors.subtitle, maxLines = 1)
            }
        }
    }
}
