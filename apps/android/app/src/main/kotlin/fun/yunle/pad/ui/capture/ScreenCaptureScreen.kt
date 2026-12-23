package `fun`.yunle.pad.ui.capture

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Brush
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Crop
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.TextFields
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import `fun`.yunle.pad.client.CaptureUiState
import `fun`.yunle.pad.client.PadClientUiState
import `fun`.yunle.pad.client.PadLanClient
import `fun`.yunle.pad.protocol.PadCaptureAction
import `fun`.yunle.pad.protocol.PadCaptureAnnotation
import `fun`.yunle.pad.protocol.PadCaptureStrokeColor
import `fun`.yunle.pad.protocol.PadHostPlatform
import `fun`.yunle.pad.protocol.PadNormalizedPoint
import `fun`.yunle.pad.protocol.PadNormalizedRect
import `fun`.yunle.pad.protocol.PadScreenCaptureLimits
import kotlin.math.abs
import kotlin.math.min

private fun PadCaptureStrokeColor.toComposeColor(): Color = when (this) {
    PadCaptureStrokeColor.RED -> Color(0xFFFF453A)
    PadCaptureStrokeColor.YELLOW -> Color(0xFFFFD60A)
    PadCaptureStrokeColor.BLUE -> Color(0xFF0A84FF)
    PadCaptureStrokeColor.WHITE -> Color.White
}

@Composable
fun ScreenCaptureScreen(
    client: PadLanClient,
    state: PadClientUiState,
    onShareExportedImage: (ByteArray) -> Unit,
    onClose: () -> Unit
) {
    var drawMode by remember { mutableStateOf(false) }
    var strokeColor by remember { mutableStateOf(PadCaptureStrokeColor.RED) }
    var cropRect by remember { mutableStateOf(PadNormalizedRect.FULL) }
    val annotations = remember { mutableStateListOf<PadCaptureAnnotation>() }
    val currentStroke = remember { mutableStateListOf<PadNormalizedPoint>() }
    var canvasSize by remember { mutableStateOf(IntSize(1, 1)) }
    var cropDragStart by remember { mutableStateOf<PadNormalizedPoint?>(null) }
    var ocrPreview by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) {
        client.requestScreenCapture()
    }

    val frame = (state.captureState as? CaptureUiState.Ready)?.frame

    fun toNorm(offset: Offset): PadNormalizedPoint? {
        if (frame == null || canvasSize.width <= 1 || canvasSize.height <= 1) return null
        val cw = canvasSize.width.toFloat()
        val ch = canvasSize.height.toFloat()
        val iw = frame.bitmap.width.toFloat()
        val ih = frame.bitmap.height.toFloat()
        val scale = min(cw / iw, ch / ih)
        val dw = iw * scale
        val dh = ih * scale
        val left = (cw - dw) / 2f
        val top = (ch - dh) / 2f
        return PadNormalizedPoint(((offset.x - left) / dw).toDouble(), ((offset.y - top) / dh).toDouble()).clamped()
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        // Top Bar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 8.dp, vertical = 8.dp)
                .align(Alignment.TopCenter),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = {
                client.cancelScreenCapture()
                onClose()
            }) {
                Icon(Icons.Rounded.Close, contentDescription = "关闭", tint = Color.White)
            }
            Text("远程截屏与标注", color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            IconButton(onClick = {
                annotations.clear()
                cropRect = PadNormalizedRect.FULL
                client.requestScreenCapture(frame?.displayID)
            }) {
                Icon(Icons.Rounded.Refresh, contentDescription = "重截", tint = Color.White)
            }
        }

        // Body
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(top = 84.dp, bottom = 140.dp, start = 10.dp, end = 10.dp),
            contentAlignment = Alignment.Center
        ) {
            when (val cs = state.captureState) {
                CaptureUiState.Idle, CaptureUiState.Loading -> {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        CircularProgressIndicator(color = Color.White)
                        Spacer(Modifier.height(10.dp))
                        Text("正在截取 Mac 画面…", color = Color.White.copy(alpha = 0.8f))
                    }
                }
                is CaptureUiState.Error -> {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(if (cs.permissionDenied) "请在 Mac 授予屏幕录制权限" else "截屏失败", color = Color.White, fontWeight = FontWeight.Bold)
                        Text(cs.message, color = Color.White.copy(alpha = 0.7f))
                        Button(onClick = { client.requestScreenCapture() }) { Text("重试") }
                    }
                }
                is CaptureUiState.Ready -> {
                    val bmp = remember(cs.frame.bitmap) { cs.frame.bitmap.asImageBitmap() }
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .onSizeChanged { canvasSize = it }
                            .pointerInput(drawMode, strokeColor, cs.frame.captureID) {
                                detectTapGestures { offset ->
                                    if (!drawMode) {
                                        val p = toNorm(offset) ?: return@detectTapGestures
                                        // Snap crop rect to tapped window if any.
                                        val hit = cs.frame.windows.firstOrNull { it.frame.contains(p) }
                                        cropRect = hit?.frame?.clamped() ?: PadNormalizedRect.FULL
                                    }
                                }
                            }
                            .pointerInput(drawMode, strokeColor, cs.frame.captureID) {
                                detectDragGestures(
                                    onDragStart = { offset ->
                                        val p = toNorm(offset) ?: return@detectDragGestures
                                        if (drawMode) {
                                            currentStroke.clear()
                                            currentStroke.add(p)
                                        } else {
                                            cropDragStart = p
                                        }
                                    },
                                    onDrag = { change, _ ->
                                        change.consume()
                                        val p = toNorm(change.position) ?: return@detectDragGestures
                                        if (drawMode) {
                                            if (currentStroke.size < 512) currentStroke.add(p)
                                        } else {
                                            val start = cropDragStart ?: return@detectDragGestures
                                            val left = min(start.x, p.x)
                                            val top = min(start.y, p.y)
                                            val w = abs(p.x - start.x)
                                            val h = abs(p.y - start.y)
                                            if (w >= 0.02 && h >= 0.02) {
                                                cropRect = PadNormalizedRect(left, top, w, h).clamped()
                                            }
                                        }
                                    },
                                    onDragEnd = {
                                        if (drawMode && currentStroke.size >= 2) {
                                            if (annotations.size < PadScreenCaptureLimits.MAX_ANNOTATIONS) {
                                                annotations.add(PadCaptureAnnotation(currentStroke.toList(), strokeColor, 0.006))
                                            } else {
                                                client.showToast("最多支持 ${PadScreenCaptureLimits.MAX_ANNOTATIONS} 条标注")
                                            }
                                        }
                                        currentStroke.clear()
                                        cropDragStart = null
                                    },
                                    onDragCancel = {
                                        currentStroke.clear()
                                        cropDragStart = null
                                    }
                                )
                            }
                    ) {
                        Image(
                            bitmap = bmp,
                            contentDescription = "Mac 截图",
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.fillMaxSize()
                        )
                        Canvas(Modifier.fillMaxSize()) {
                            val cw = size.width
                            val ch = size.height
                            val scale = min(cw / cs.frame.bitmap.width, ch / cs.frame.bitmap.height)
                            val dw = cs.frame.bitmap.width * scale
                            val dh = cs.frame.bitmap.height * scale
                            val left = (cw - dw) / 2f
                            val top = (ch - dh) / 2f

                            // Crop overlay
                            val cx = left + (cropRect.x * dw).toFloat()
                            val cy = top + (cropRect.y * dh).toFloat()
                            val crw = (cropRect.width * dw).toFloat()
                            val crh = (cropRect.height * dh).toFloat()
                            drawRect(
                                color = Color(0xFF0A84FF),
                                topLeft = Offset(cx, cy),
                                size = Size(crw, crh),
                                style = Stroke(width = 3f)
                            )

                            // Annotations
                            val drawList = if (currentStroke.size >= 2) {
                                annotations + PadCaptureAnnotation(currentStroke.toList(), strokeColor, 0.006)
                            } else annotations
                            drawList.forEach { ann ->
                                if (ann.points.size < 2) return@forEach
                                val path = Path()
                                ann.points.forEachIndexed { i, pt ->
                                    val px = left + (pt.x * dw).toFloat()
                                    val py = top + (pt.y * dh).toFloat()
                                    if (i == 0) path.moveTo(px, py) else path.lineTo(px, py)
                                }
                                drawPath(
                                    path = path,
                                    color = ann.color.toComposeColor(),
                                    style = Stroke(
                                        width = maxOf(4f, (ann.lineWidthFraction * dw).toFloat()),
                                        cap = StrokeCap.Round,
                                        join = StrokeJoin.Round
                                    )
                                )
                            }
                        }
                    }
                }
            }
        }

        // Bottom Controls
        if (frame != null) {
            val isWindows = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .background(Color(0xCC141418))
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                state.captureNotice?.takeIf { it.isNotBlank() }?.let { notice ->
                    Text(
                        notice,
                        style = MaterialTheme.typography.labelSmall,
                        color = Color(0xFFFFD6A5),
                        modifier = Modifier.padding(horizontal = 4.dp)
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        FilterChip(
                            selected = !drawMode,
                            onClick = { drawMode = false },
                            label = { Text("框选") },
                            leadingIcon = { Icon(Icons.Rounded.Crop, null, Modifier.size(16.dp)) }
                        )
                        FilterChip(
                            selected = drawMode,
                            onClick = { drawMode = true },
                            label = { Text("标注") },
                            leadingIcon = { Icon(Icons.Rounded.Brush, null, Modifier.size(16.dp)) }
                        )
                    }
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        if (drawMode) {
                            PadCaptureStrokeColor.entries.forEach { c ->
                                Box(
                                    modifier = Modifier
                                        .size(22.dp)
                                        .clip(CircleShape)
                                        .background(c.toComposeColor())
                                        .clickable { strokeColor = c }
                                )
                            }
                        }
                        IconButton(onClick = { if (annotations.isNotEmpty()) annotations.removeAt(annotations.lastIndex) }) {
                            Icon(Icons.AutoMirrored.Rounded.Undo, contentDescription = "撤销", tint = Color.White)
                        }
                    }
                }

                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CaptureActionButton(if (isWindows) "粘贴" else "粘贴到 Mac", Icons.Rounded.ContentPaste, !state.captureCommitBusy, Modifier.weight(1.2f)) {
                        client.commitScreenCapture(frame.captureID, cropRect, annotations, PadCaptureAction.PASTE_TO_FRONTMOST_APP) {
                            if (it.ok) onClose()
                        }
                    }
                    CaptureActionButton("复制", Icons.Rounded.ContentCopy, !state.captureCommitBusy, Modifier.weight(0.8f)) {
                        client.commitScreenCapture(frame.captureID, cropRect, annotations, PadCaptureAction.COPY_TO_CLIPBOARD) {
                            if (it.ok) onClose()
                        }
                    }
                    CaptureActionButton("OCR", Icons.Rounded.TextFields, !state.captureCommitBusy && !isWindows, Modifier.weight(0.8f)) {
                        client.commitScreenCapture(frame.captureID, cropRect, annotations, PadCaptureAction.OCR_COPY) { res ->
                            if (res.ok && !res.extractedText.isNullOrBlank()) {
                                ocrPreview = res.extractedText
                            }
                        }
                    }
                    CaptureActionButton("分享", Icons.Rounded.Share, !state.captureCommitBusy, Modifier.weight(0.8f)) {
                        client.commitScreenCapture(frame.captureID, cropRect, annotations, PadCaptureAction.EXPORT_TO_CLIENT) { res ->
                            res.exportedImage?.let(onShareExportedImage)
                        }
                    }
                }
            }
        }
    }

    if (ocrPreview != null) {
        AlertDialog(
            onDismissRequest = { ocrPreview = null },
            title = { Text("已识别文字（已复制到 Mac）") },
            text = { Text(ocrPreview.orEmpty()) },
            confirmButton = { TextButton(onClick = { ocrPreview = null }) { Text("完成") } }
        )
    }
}

@Composable
private fun CaptureActionButton(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.primary.copy(alpha = if (enabled) 1f else 0.4f),
        modifier = modifier.height(42.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxSize(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center
        ) {
            Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
            Text(label, color = Color.White, style = MaterialTheme.typography.labelMedium, maxLines = 1)
        }
    }
}
