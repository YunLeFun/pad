package `fun`.yunle.pad

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.provider.OpenableColumns
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.lifecycle.lifecycleScope
import `fun`.yunle.pad.client.PadLanClient
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadDeckButton
import `fun`.yunle.pad.protocol.PadDeckButtonStyle
import `fun`.yunle.pad.protocol.PadFileChunk
import `fun`.yunle.pad.protocol.PadHostPlatform
import `fun`.yunle.pad.ui.capture.ScreenCaptureScreen
import `fun`.yunle.pad.ui.liveview.LiveViewScreen
import `fun`.yunle.pad.ui.main.MainScreen
import `fun`.yunle.pad.ui.settings.SettingsScreen
import `fun`.yunle.pad.ui.sheets.AppSwitcherSheet
import `fun`.yunle.pad.ui.sheets.HostPickerSheet
import `fun`.yunle.pad.ui.sheets.MoreActionsSheet
import `fun`.yunle.pad.ui.theme.YunPadTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File

private enum class FullScreenRoute { NONE, LIVE_VIEW, CAPTURE, SETTINGS }

class MainActivity : ComponentActivity() {
    private lateinit var client: PadLanClient
    private var pendingCameraUri: Uri? = null
    private var pendingAuthAction: (() -> Unit)? = null
    private var pendingAuthSessionID: String? = null
    private var pendingAuthBundleID: String? = null

    private val pickImageLauncher = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        uri ?: return@registerForActivityResult
        lifecycleScope.launch {
            val bytes = withContext(Dispatchers.IO) { readUriBytesBounded(uri, PadFileChunk.MAX_BYTES) }
            if (bytes == null) client.showToast("图片超过 20 MiB 上限或读取失败")
            else client.pasteImageBytes(bytes)
        }
    }

    private val pickFileLauncher = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri ?: return@registerForActivityResult
        lifecycleScope.launch {
            val result = withContext(Dispatchers.IO) {
                val bytes = readUriBytesBounded(uri, PadFileChunk.MAX_BYTES)
                val name = queryFileName(uri) ?: "file.bin"
                bytes?.let { name to it }
            }
            if (result == null) client.showToast("文件超过 20 MiB 上限或读取失败")
            else client.pasteFileBytes(result.first, result.second)
        }
    }

    private val takePhotoLauncher = registerForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        val uri = pendingCameraUri
        pendingCameraUri = null
        if (ok && uri != null) {
            lifecycleScope.launch {
                val bytes = withContext(Dispatchers.IO) { readUriBytesBounded(uri, PadFileChunk.MAX_BYTES) }
                if (bytes == null) client.showToast("照片超过 20 MiB 上限或读取失败")
                else client.pasteImageBytes(bytes)
            }
        }
    }

    private val requestMicPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) client.togglePhoneMicrophone()
        else client.showToast("需要麦克风权限才能使用手机收音")
    }

    private val requestCameraPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) launchCamera()
        else client.showToast("需要相机权限才能拍照发送")
    }

    @Suppress("DEPRECATION")
    private val confirmCredentialLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val action = pendingAuthAction
        val expectedSession = pendingAuthSessionID
        val expectedBundle = pendingAuthBundleID
        pendingAuthAction = null
        pendingAuthSessionID = null
        pendingAuthBundleID = null
        if (result.resultCode == Activity.RESULT_OK) {
            val cur = client.state.value
            if (!cur.isConnected || cur.activeSessionID != expectedSession || cur.hostFrontmostBundleID != expectedBundle) {
                client.showToast("电脑连接或前台应用已变化，已取消操作")
                return@registerForActivityResult
            }
            action?.invoke()
        } else {
            client.showToast("已取消身份验证")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT)
        )
        client = PadLanClient(this)

        setContent {
            YunPadTheme {
                val state by client.state.collectAsState()
                var route by remember { mutableStateOf(FullScreenRoute.NONE) }
                var showHosts by remember { mutableStateOf(false) }
                var showAppSwitcher by remember { mutableStateOf(false) }
                var showMore by remember { mutableStateOf(false) }

                LaunchedEffect(state.isConnected, state.settings.keepAwake) {
                    if (state.isConnected && state.settings.keepAwake) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }

                when (route) {
                    FullScreenRoute.NONE -> MainScreen(
                        client = client,
                        state = state,
                        onOpenHosts = { showHosts = true },
                        onOpenAppSwitcher = {
                            client.requestRunningApps()
                            showAppSwitcher = true
                        },
                        onOpenMore = { showMore = true },
                        onOpenLiveView = { route = FullScreenRoute.LIVE_VIEW },
                        onOpenCapture = { route = FullScreenRoute.CAPTURE },
                        onOpenSettings = { route = FullScreenRoute.SETTINGS },
                        onPickImage = { pickImageLauncher.launch("image/*") },
                        onTakePhoto = { ensureCameraAndLaunch() },
                        onPickFile = { pickFileLauncher.launch(arrayOf("*/*")) },
                        onRequestPhoneMicPermissionAndToggle = { ensureMicAndToggle() },
                        onPerformSensitiveAction = { label, action -> runWithDeviceAuth(label, action) },
                        onRespondApproval = { reqID, approved, requireBio ->
                            if (approved && requireBio) {
                                runWithBiometricOnlyAuth(
                                    title = "确认 Mac 操作请求",
                                    onSuccess = { client.respondToApproval(reqID, true, true) },
                                    onUnavailableOrFailed = { msg ->
                                        client.showToast(msg)
                                        client.respondToApproval(reqID, false, false)
                                    }
                                )
                            } else {
                                client.respondToApproval(reqID, approved, false)
                            }
                        }
                    )
                    FullScreenRoute.LIVE_VIEW -> LiveViewScreen(
                        client = client,
                        state = state,
                        onOpenCapture = { route = FullScreenRoute.CAPTURE },
                        onClose = { route = FullScreenRoute.NONE }
                    )
                    FullScreenRoute.CAPTURE -> ScreenCaptureScreen(
                        client = client,
                        state = state,
                        onShareExportedImage = { shareExportedImage(it) },
                        onClose = { route = FullScreenRoute.NONE }
                    )
                    FullScreenRoute.SETTINGS -> SettingsScreen(
                        client = client,
                        state = state,
                        onClose = { route = FullScreenRoute.NONE }
                    )
                }

                if (showHosts) {
                    HostPickerSheet(
                        state = state,
                        onDismiss = { showHosts = false },
                        onRetryDiscovery = client::retryDiscovery,
                        onConnectDiscovered = client::connect,
                        onConnectSaved = client::connectSaved,
                        onForgetSaved = client::forgetHost,
                        onConnectDirect = client::connectDirect,
                        onDisconnect = client::disconnect
                    )
                }
                if (showAppSwitcher) {
                    AppSwitcherSheet(
                        apps = state.runningApps,
                        frontmostBundleID = state.hostFrontmostBundleID,
                        pins = state.appPins,
                        sort = state.appSort,
                        isLoading = state.isLoadingRunningApps,
                        isWindows = PadHostPlatform.isWindowsBundleID(state.hostFrontmostBundleID),
                        onRefresh = client::requestRunningApps,
                        onActivate = client::activateApp,
                        onTogglePin = client::toggleAppPin,
                        onMovePin = client::movePinnedApp,
                        onSortChange = client::updateAppSort,
                        onDismiss = { showAppSwitcher = false }
                    )
                }
                if (showMore) {
                    MoreActionsSheet(
                        state = state,
                        shortcuts = state.shortcuts,
                        onDeckCommand = { btn ->
                            if (state.settings.requireBiometricForSensitiveKeys && isSensitiveDeckButton(btn)) {
                                runWithDeviceAuth(btn.title) { client.send(btn.command) }
                            } else {
                                client.send(btn.command)
                            }
                        },
                        onRawCommand = { cmd ->
                            if (state.settings.requireBiometricForSensitiveKeys && isSensitiveCommand(cmd)) {
                                runWithDeviceAuth(sensitiveCommandLabel(cmd)) { client.send(cmd) }
                            } else {
                                client.send(cmd)
                            }
                        },
                        onOpenLiveView = { route = FullScreenRoute.LIVE_VIEW },
                        onOpenCapture = { route = FullScreenRoute.CAPTURE },
                        onDismiss = { showMore = false }
                    )
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        client.onForeground()
    }

    override fun onStop() {
        super.onStop()
        client.onBackground()
    }

    override fun onDestroy() {
        client.destroy()
        super.onDestroy()
    }

    private fun ensureMicAndToggle() {
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (granted) client.togglePhoneMicrophone()
        else requestMicPermission.launch(Manifest.permission.RECORD_AUDIO)
    }

    private fun ensureCameraAndLaunch() {
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        if (granted) launchCamera()
        else requestCameraPermission.launch(Manifest.permission.CAMERA)
    }

    private fun launchCamera() {
        val dir = File(cacheDir, "camera").apply { mkdirs() }
        val file = File(dir, "capture_${System.currentTimeMillis()}.jpg")
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        pendingCameraUri = uri
        takePhotoLauncher.launch(uri)
    }

    private fun isSensitiveDeckButton(btn: PadDeckButton): Boolean =
        btn.style == PadDeckButtonStyle.DESTRUCTIVE ||
            btn.id in setOf("interrupt", "clear-line", "cut", "close-tab", "undo-voice", "lock-screen")

    private fun isSensitiveCommand(cmd: PadCommand): Boolean =
        cmd is PadCommand.SleepMac || cmd is PadCommand.SleepDisplay

    private fun sensitiveCommandLabel(cmd: PadCommand): String = when (cmd) {
        is PadCommand.SleepMac -> "让电脑睡眠"
        is PadCommand.SleepDisplay -> "熄屏"
        else -> "敏感操作"
    }

    private fun runWithBiometricOnlyAuth(
        title: String,
        onSuccess: () -> Unit,
        onUnavailableOrFailed: (String) -> Unit
    ) {
        val available = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bm = getSystemService(BiometricManager::class.java)
            bm?.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
        } else {
            packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT) ||
                packageManager.hasSystemFeature("android.hardware.biometrics.face")
        }
        if (!available) {
            onUnavailableOrFailed("设备未启用强生物识别，已拒绝该请求")
            return
        }
        try {
            val builder = BiometricPrompt.Builder(this)
                .setTitle("云板生物识别验证")
                .setSubtitle(title)
                .setNegativeButton("取消", mainExecutor) { _, _ ->
                    onUnavailableOrFailed("已取消生物识别验证")
                }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            }
            builder.build().authenticate(
                CancellationSignal(),
                mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) {
                        onSuccess()
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                        onUnavailableOrFailed(errString?.toString() ?: "生物识别验证失败")
                    }
                }
            )
        } catch (e: SecurityException) {
            onUnavailableOrFailed("缺少生物识别权限：${e.message ?: "已拒绝"}")
        } catch (e: Throwable) {
            onUnavailableOrFailed("生物识别初始化失败：${e.message ?: "已拒绝"}")
        }
    }

    @Suppress("DEPRECATION")
    private fun runWithDeviceAuth(title: String, action: () -> Unit) {
        val km = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        val intent = km.createConfirmDeviceCredentialIntent("云板安全验证", title)
        if (intent == null) {
            client.showToast("请先在系统设置中启用锁屏密码后再执行敏感操作")
            return
        }
        val cur = client.state.value
        pendingAuthAction = action
        pendingAuthSessionID = cur.activeSessionID
        pendingAuthBundleID = cur.hostFrontmostBundleID
        confirmCredentialLauncher.launch(intent)
    }

    private fun shareExportedImage(bytes: ByteArray) {
        val isPng = bytes.size >= 8 &&
            bytes[0] == 0x89.toByte() &&
            bytes[1] == 0x50.toByte() &&
            bytes[2] == 0x4E.toByte() &&
            bytes[3] == 0x47.toByte()
        val ext = if (isPng) "png" else "jpg"
        val mime = if (isPng) "image/png" else "image/jpeg"
        val dir = File(cacheDir, "captures").apply { mkdirs() }
        val file = File(dir, "yunpad_${System.currentTimeMillis()}.$ext")
        file.writeBytes(bytes)
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, "分享截图"))
    }

    private fun readUriBytesBounded(uri: Uri, maxBytes: Int): ByteArray? = try {
        contentResolver.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buf)
                if (read <= 0) break
                total += read
                if (total > maxBytes) return null
                out.write(buf, 0, read)
            }
            out.toByteArray()
        }
    } catch (_: Throwable) {
        null
    }

    private fun queryFileName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    } catch (_: Throwable) {
        null
    }
}
