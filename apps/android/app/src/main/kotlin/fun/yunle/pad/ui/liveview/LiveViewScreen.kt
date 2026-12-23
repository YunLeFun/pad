package `fun`.yunle.pad.ui.liveview

import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.FullscreenExit
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.automirrored.rounded.KeyboardTab
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.ScreenshotMonitor
import androidx.compose.material.icons.rounded.SpaceBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import `fun`.yunle.pad.client.LiveViewUiState
import `fun`.yunle.pad.client.PadClientUiState
import `fun`.yunle.pad.client.PadLanClient
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadKeyCode
import `fun`.yunle.pad.protocol.PadLiveViewConfig
import `fun`.yunle.pad.protocol.PadLiveViewPointerAction
import `fun`.yunle.pad.protocol.PadLiveViewQuality
import `fun`.yunle.pad.protocol.PadLiveViewTarget
import `fun`.yunle.pad.protocol.PadModifierFlags
import `fun`.yunle.pad.protocol.PadNormalizedPoint
import `fun`.yunle.pad.protocol.PadScrollPhase
import kotlin.math.min

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LiveViewScreen(
    client: PadLanClient,
    state: PadClientUiState,
    onOpenCapture: () -> Unit,
    onClose: () -> Unit
) {
    var quality by remember { mutableStateOf(PadLiveViewQuality.BALANCED) }
    var target by remember { mutableStateOf<PadLiveViewTarget>(PadLiveViewTarget.FollowFrontmost) }
    var immersive by remember { mutableStateOf(false) }
    var showTargetSheet by remember { mutableStateOf(false) }
    var showKeyboard by remember { mutableStateOf(false) }
    var zoom by remember { mutableFloatStateOf(1f) }
    var panX by remember { mutableFloatStateOf(0f) }
    var panY by remember { mutableFloatStateOf(0f) }
    var containerSize by remember { mutableStateOf(IntSize(1, 1)) }
    val latestNaturalScroll by rememberUpdatedState(state.settings.naturalScroll)

    val metadata = (state.liveViewState as? LiveViewUiState.Streaming)?.metadata
    val videoW = metadata?.sourcePixelWidth?.takeIf { it > 0 } ?: 1280
    val videoH = metadata?.sourcePixelHeight?.takeIf { it > 0 } ?: 800

    fun buildConfig(t: PadLiveViewTarget = target, q: PadLiveViewQuality = quality) = PadLiveViewConfig(
        target = t,
        quality = q,
        maxPixelWidth = q.maxSide,
        maxPixelHeight = q.maxSide,
        maxFPS = q.maxFPS,
        showsCursor = true
    )

    LaunchedEffect(Unit) {
        client.requestLiveViewTargets()
        client.startLiveView(buildConfig())
    }

    DisposableEffect(Unit) {
        onDispose {
            client.attachLiveViewSurface(null)
            client.stopLiveView()
        }
    }

    fun mapPoint(px: Float, py: Float): PadNormalizedPoint? {
        val cw = containerSize.width.toFloat()
        val ch = containerSize.height.toFloat()
        if (cw <= 1f || ch <= 1f) return null
        val scale = min(cw / videoW.toFloat(), ch / videoH.toFloat())
        val dw = videoW * scale
        val dh = videoH * scale
        val left = (cw - dw) / 2f
        val top = (ch - dh) / 2f
        // Undo zoom/pan transform around container center.
        val ux = (px - cw / 2f - panX) / zoom + cw / 2f
        val uy = (py - ch / 2f - panY) / zoom + ch / 2f
        val nx = (ux - left) / dw
        val ny = (uy - top) / dh
        if (nx !in 0f..1f || ny !in 0f..1f) return null
        return PadNormalizedPoint(nx.toDouble(), ny.toDouble())
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
    ) {
        // Aspect-fitted hardware-decoded SurfaceView matching hit-testing coordinates
        Box(
            modifier = Modifier
                .fillMaxSize()
                .onSizeChanged { containerSize = it }
                .pointerInput(videoW, videoH) {
                    detectTransformGestures { centroid, pan, zoomChange, _ ->
                        val nextZoom = (zoom * zoomChange).coerceIn(1f, 4f)
                        if (nextZoom > 1.01f) {
                            val maxPanX = (containerSize.width * (nextZoom - 1f)) / 2f
                            val maxPanY = (containerSize.height * (nextZoom - 1f)) / 2f
                            panX = (panX + pan.x).coerceIn(-maxPanX, maxPanX)
                            panY = (panY + pan.y).coerceIn(-maxPanY, maxPanY)
                            zoom = nextZoom
                        } else {
                            // When unzoomed, 1-finger drag scrolls remotely at the gesture centroid.
                            if (zoom <= 1.01f && (pan.x != 0f || pan.y != 0f)) {
                                mapPoint(centroid.x, centroid.y)?.let { targetPoint ->
                                    val sign = if (latestNaturalScroll) 1.0 else -1.0
                                    client.sendLiveViewScroll(targetPoint, pan.x * sign, pan.y * sign, PadScrollPhase.CHANGED)
                                }
                            }
                            zoom = 1f
                            panX = 0f
                            panY = 0f
                        }
                    }
                }
                .pointerInput(videoW, videoH) {
                    detectTapGestures(
                        onTap = { offset ->
                            mapPoint(offset.x, offset.y)?.let {
                                client.sendLiveViewPointer(it, PadLiveViewPointerAction.LEFT_CLICK)
                            }
                        },
                        onDoubleTap = { offset ->
                            mapPoint(offset.x, offset.y)?.let {
                                client.sendLiveViewPointer(it, PadLiveViewPointerAction.DOUBLE_CLICK)
                            }
                        },
                        onLongPress = { offset ->
                            mapPoint(offset.x, offset.y)?.let {
                                client.sendLiveViewPointer(it, PadLiveViewPointerAction.RIGHT_CLICK)
                            }
                        }
                    )
                },
            contentAlignment = Alignment.Center
        ) {
            AndroidView(
                factory = { ctx ->
                    SurfaceView(ctx).apply {
                        holder.addCallback(object : SurfaceHolder.Callback {
                            override fun surfaceCreated(holder: SurfaceHolder) {
                                client.attachLiveViewSurface(holder.surface)
                            }
                            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
                                client.attachLiveViewSurface(holder.surface)
                            }
                            override fun surfaceDestroyed(holder: SurfaceHolder) {
                                client.attachLiveViewSurface(null)
                            }
                        })
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(videoW.toFloat() / videoH.toFloat(), matchHeightConstraintsFirst = false)
                    .graphicsLayer {
                        scaleX = zoom
                        scaleY = zoom
                        translationX = panX
                        translationY = panY
                    }
            )
        }

        // Loading / error overlay
        when (val lv = state.liveViewState) {
            is LiveViewUiState.Idle, LiveViewUiState.Connecting -> {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        CircularProgressIndicator(color = Color.White)
                        Spacer(Modifier.height(10.dp))
                        Text("正在建立加密看屏通道…", color = Color.White.copy(alpha = 0.85f))
                    }
                }
            }
            is LiveViewUiState.Streaming -> {
                if (!lv.firstFrameReady) {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            CircularProgressIndicator(color = Color.White)
                            Spacer(Modifier.height(10.dp))
                            Text("等待首帧画面…", color = Color.White.copy(alpha = 0.85f))
                        }
                    }
                }
            }
            is LiveViewUiState.Error -> {
                Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Surface(shape = RoundedCornerShape(16.dp), color = Color(0xCC1C1C1E)) {
                        Column(
                            modifier = Modifier.padding(20.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Text(
                                if (lv.permissionDenied) "需要 Mac 屏幕录制权限" else "看屏连接失败",
                                color = Color.White,
                                fontWeight = FontWeight.Bold
                            )
                            Text(lv.message, color = Color.White.copy(alpha = 0.75f))
                            Surface(onClick = { client.startLiveView(buildConfig()) }, shape = RoundedCornerShape(10.dp), color = MaterialTheme.colorScheme.primary) {
                                Text("重试", color = Color.White, modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp))
                            }
                        }
                    }
                }
            }
        }

        // Top HUD bar
        if (!immersive) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 12.dp, vertical = 8.dp)
                    .background(Color(0x99000000), RoundedCornerShape(16.dp))
                    .padding(horizontal = 8.dp, vertical = 4.dp)
                    .align(Alignment.TopCenter),
                verticalAlignment = Alignment.CenterVertically
            ) {
                IconButton(onClick = onClose) {
                    Icon(Icons.Rounded.Close, contentDescription = "关闭", tint = Color.White)
                }
                Column(Modifier.weight(1f)) {
                    Text(
                        metadata?.resolvedTitle ?: "随身看屏",
                        color = Color.White,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1
                    )
                    val s = state.liveViewStats
                    Text(
                        if (s.fps > 0) "${"%.0f".format(s.fps)} fps · ${"%.0f".format(s.bitrateKbps)} kbps · ${s.pixelWidth}×${s.pixelHeight}"
                        else "AES-256-GCM 加密 H.264",
                        color = Color.White.copy(alpha = 0.7f),
                        style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace)
                    )
                }
                IconButton(onClick = {
                    client.requestLiveViewTargets()
                    showTargetSheet = true
                }) {
                    Icon(Icons.Rounded.Layers, contentDescription = "切换目标", tint = Color.White)
                }
                IconButton(onClick = { client.requestLiveViewKeyframe() }) {
                    Icon(Icons.Rounded.Refresh, contentDescription = "刷新关键帧", tint = Color.White)
                }
                IconButton(onClick = { immersive = true }) {
                    Icon(Icons.Rounded.Fullscreen, contentDescription = "沉浸全屏", tint = Color.White)
                }
            }
        } else {
            IconButton(
                onClick = { immersive = false },
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .statusBarsPadding()
                    .padding(12.dp)
                    .background(Color(0x88000000), RoundedCornerShape(20.dp))
            ) {
                Icon(Icons.Rounded.FullscreenExit, contentDescription = "退出全屏", tint = Color.White)
            }
        }

        // Bottom controls
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            if (showKeyboard) {
                val canSendQuick = state.isConnected && state.draftText.trim().isNotEmpty() && !state.isSendingDraft
                Surface(shape = RoundedCornerShape(16.dp), color = Color(0xDD1C1C1E)) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        OutlinedTextField(
                            value = state.draftText,
                            onValueChange = client::updateDraftText,
                            placeholder = { Text("输入文字直传电脑…") },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        Spacer(Modifier.width(6.dp))
                        IconButton(
                            enabled = canSendQuick,
                            onClick = { client.submitDraft() }
                        ) {
                            Icon(
                                Icons.AutoMirrored.Rounded.Send,
                                contentDescription = "发送",
                                tint = if (canSendQuick) MaterialTheme.colorScheme.primary else Color.White.copy(alpha = 0.4f)
                            )
                        }
                    }
                }
            }
            if (!immersive) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(Color(0x99000000), RoundedCornerShape(16.dp))
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        PadLiveViewQuality.entries.forEach { q ->
                            FilterChip(
                                selected = quality == q,
                                onClick = {
                                    quality = q
                                    client.updateLiveView(buildConfig(target, q))
                                },
                                label = { Text(q.displayName, style = MaterialTheme.typography.labelSmall) }
                            )
                        }
                    }
                    Row {
                        IconButton(onClick = { client.send(PadCommand.KeyTap(PadKeyCode.TAB, PadModifierFlags.NONE, false)) }) {
                            Icon(Icons.AutoMirrored.Rounded.KeyboardTab, contentDescription = "Tab", tint = Color.White, modifier = Modifier.size(20.dp))
                        }
                        IconButton(onClick = { client.send(PadCommand.KeyTap(PadKeyCode.SPACE, PadModifierFlags.NONE, false)) }) {
                            Icon(Icons.Rounded.SpaceBar, contentDescription = "空格", tint = Color.White, modifier = Modifier.size(20.dp))
                        }
                        IconButton(onClick = { client.send(PadCommand.KeyTap(PadKeyCode.RETURN_KEY, PadModifierFlags.NONE, false)) }) {
                            Icon(Icons.AutoMirrored.Rounded.KeyboardReturn, contentDescription = "回车", tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
                        }
                        IconButton(onClick = { showKeyboard = !showKeyboard }) {
                            Icon(Icons.Rounded.Keyboard, contentDescription = "键盘", tint = Color.White, modifier = Modifier.size(20.dp))
                        }
                        IconButton(onClick = {
                            onClose()
                            onOpenCapture()
                        }) {
                            Icon(Icons.Rounded.ScreenshotMonitor, contentDescription = "截屏", tint = Color.White, modifier = Modifier.size(20.dp))
                        }
                    }
                }
            }
        }
    }

    if (showTargetSheet) {
        ModalBottomSheet(onDismissRequest = { showTargetSheet = false }) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 24.dp)) {
                Text("选择看屏目标", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(10.dp))
                Surface(
                    onClick = {
                        target = PadLiveViewTarget.FollowFrontmost
                        client.updateLiveView(buildConfig(target, quality))
                        showTargetSheet = false
                    },
                    shape = RoundedCornerShape(12.dp),
                    color = if (target is PadLiveViewTarget.FollowFrontmost) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("跟随前台应用（推荐）", modifier = Modifier.padding(14.dp), fontWeight = FontWeight.Medium)
                }
                Spacer(Modifier.height(8.dp))
                LazyColumn(Modifier.heightIn(max = 360.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(state.liveViewTargets, key = { it.id }) { item ->
                        Surface(
                            onClick = {
                                target = item.target
                                client.updateLiveView(buildConfig(item.target, quality))
                                showTargetSheet = false
                            },
                            shape = RoundedCornerShape(12.dp),
                            color = MaterialTheme.colorScheme.surfaceVariant,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Column(Modifier.padding(14.dp)) {
                                Text(item.title, fontWeight = FontWeight.Medium, maxLines = 1)
                                if (!item.subtitle.isNullOrBlank()) {
                                    Text(item.subtitle!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
