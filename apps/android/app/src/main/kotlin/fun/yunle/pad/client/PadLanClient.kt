package `fun`.yunle.pad.client

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Log
import android.view.Surface
import `fun`.yunle.pad.input.MotionTimingReport
import `fun`.yunle.pad.input.PadDraftSubmissionController
import `fun`.yunle.pad.input.PadSavedHost
import `fun`.yunle.pad.protocol.PadAppPins
import `fun`.yunle.pad.protocol.PadAppSort
import `fun`.yunle.pad.protocol.PadCaptureAction
import `fun`.yunle.pad.protocol.PadCaptureAnnotation
import `fun`.yunle.pad.protocol.PadCaptureDisplay
import `fun`.yunle.pad.protocol.PadCaptureFailureReason
import `fun`.yunle.pad.protocol.PadCaptureWindow
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadDeviceIdentity
import `fun`.yunle.pad.protocol.PadDialogAction
import `fun`.yunle.pad.protocol.PadDialogPrompt
import `fun`.yunle.pad.protocol.PadFileChunk
import `fun`.yunle.pad.protocol.PadFocusDirection
import `fun`.yunle.pad.protocol.PadFocusNavState
import `fun`.yunle.pad.protocol.PadFrameBuffer
import `fun`.yunle.pad.protocol.PadFrameCodec
import `fun`.yunle.pad.protocol.PadHandshakeStatus
import `fun`.yunle.pad.protocol.PadHostPlatform
import `fun`.yunle.pad.protocol.PadLiveViewConfig
import `fun`.yunle.pad.protocol.PadLiveViewMetadata
import `fun`.yunle.pad.protocol.PadLiveViewPointerAction
import `fun`.yunle.pad.protocol.PadLiveViewStatus
import `fun`.yunle.pad.protocol.PadLiveViewTargetItem
import `fun`.yunle.pad.protocol.PadNormalizedPoint
import `fun`.yunle.pad.protocol.PadNormalizedRect
import `fun`.yunle.pad.protocol.PadRunningApp
import `fun`.yunle.pad.protocol.PadScrollPhase
import `fun`.yunle.pad.protocol.PadServiceConstants
import `fun`.yunle.pad.protocol.PadShortcut
import `fun`.yunle.pad.protocol.PadVoiceInput
import `fun`.yunle.pad.transport.ControlChannel
import `fun`.yunle.pad.transport.ControlHandshake
import `fun`.yunle.pad.transport.MicrophoneWire
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min

sealed class ConnectionState {
    data object Disconnected : ConnectionState()
    data class Connecting(val hostName: String) : ConnectionState()
    data class AwaitingApproval(val hostName: String, val deviceCode: String) : ConnectionState()
    data class Connected(val hostName: String) : ConnectionState()
    data class Failed(val message: String) : ConnectionState()
}

data class PendingApprovalRequest(
    val id: String,
    val sessionID: String,
    val hostName: String,
    val title: String,
    val detail: String,
    val requireBiometric: Boolean
)

data class CaptureFrameData(
    val captureID: String,
    val displayID: Long,
    val displays: List<PadCaptureDisplay>,
    val pixelWidth: Int,
    val pixelHeight: Int,
    val windows: List<PadCaptureWindow>,
    val bitmap: Bitmap
)

sealed class CaptureUiState {
    data object Idle : CaptureUiState()
    data object Loading : CaptureUiState()
    data class Ready(val frame: CaptureFrameData) : CaptureUiState()
    data class Error(val message: String, val permissionDenied: Boolean = false) : CaptureUiState()
}

sealed class LiveViewUiState {
    data object Idle : LiveViewUiState()
    data object Connecting : LiveViewUiState()
    data class Streaming(val metadata: PadLiveViewMetadata, val firstFrameReady: Boolean) : LiveViewUiState()
    data class Error(val message: String, val permissionDenied: Boolean = false) : LiveViewUiState()
}

data class ConnectionDiagnostics(
    val encrypted: Boolean = false,
    val usingUdpMotion: Boolean = false,
    val timing: MotionTimingReport? = null
)

data class PadClientUiState(
    val connectionState: ConnectionState = ConnectionState.Disconnected,
    val isEncrypted: Boolean = false,
    val discoveredHosts: List<DiscoveredHost> = emptyList(),
    val discoveryError: String? = null,
    val savedHosts: List<PadSavedHost> = emptyList(),
    val lastHostName: String? = null,
    val activeSessionID: String? = null,
    val deviceShortCode: String = "",

    val hostFrontmostApp: String? = null,
    val hostFrontmostBundleID: String? = null,
    val hostAppIcon: ByteArray? = null,
    val voiceInputActive: Boolean = false,
    val voiceInput: PadVoiceInput? = null,
    val supportsExtendedKeys: Boolean = false,
    val supportsMediaKeys: Boolean = false,
    val supportsImagePaste: Boolean = false,
    val supportsFilePaste: Boolean = false,
    val supportsScreenCapture: Boolean = false,
    val supportsLiveView: Boolean = false,
    val supportsFocusNavigation: Boolean = false,
    val supportsAppSwitcher: Boolean = false,
    val supportsPhoneMicrophone: Boolean = false,
    val supportsDialogPrompts: Boolean = false,
    val supportsSmartAction: Boolean = false,
    val supportsWakeDisplay: Boolean = false,
    val supportsSleepControl: Boolean = false,

    val focusNavState: PadFocusNavState = PadFocusNavState.INACTIVE,
    val focusBoundaryTick: Long = 0L,
    val dialogPrompt: PadDialogPrompt? = null,
    val runningApps: List<PadRunningApp> = emptyList(),
    val isLoadingRunningApps: Boolean = false,
    val appPins: PadAppPins = PadAppPins(),
    val appSort: PadAppSort = PadAppSort.RECENT,
    val pendingApproval: PendingApprovalRequest? = null,

    val draftText: String = "",
    val isSendingDraft: Boolean = false,
    val draftError: String? = null,
    val draftNotice: String? = null,

    val phoneMicActive: Boolean = false,
    val phoneMicRecording: Boolean = false,
    val phoneMicError: String? = null,

    val liveViewState: LiveViewUiState = LiveViewUiState.Idle,
    val liveViewTargets: List<PadLiveViewTargetItem> = emptyList(),
    val liveViewStats: LiveViewStats = LiveViewStats(),
    val activeLiveViewStreamID: String? = null,

    val captureState: CaptureUiState = CaptureUiState.Idle,
    val captureCommitBusy: Boolean = false,
    val captureNotice: String? = null,

    val statusToast: String? = null,
    val settings: PadSettingsSnapshot = PadSettingsSnapshot(),
    val shortcuts: List<PadShortcut> = emptyList()
) {
    val isConnected: Boolean get() = connectionState is ConnectionState.Connected
}

/**
 * Full-featured LAN / Direct-IP / USB-C (`adb forward`) client talking to `YunPadMac`.
 */
class PadLanClient(context: Context) {
    private val appContext = context.applicationContext
    val prefs = PadPreferencesStore(appContext)
    val haptics = HapticEngine(appContext)
    private val wifiManager = appContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val discovery = NsdHostDiscovery(appContext)
    private val draftController = PadDraftSubmissionController()

    private val clientID = prefs.clientID
    private val identity = prefs.controlIdentity
    private val deviceName: String = "${Build.MANUFACTURER} ${Build.MODEL}".trim().ifBlank { "Android" }

    private val _state = MutableStateFlow(
        PadClientUiState(
            savedHosts = prefs.loadSavedHosts(),
            lastHostName = prefs.loadLastHostName(),
            deviceShortCode = PadDeviceIdentity.shortCode(clientID),
            settings = prefs.loadSettings(),
            shortcuts = prefs.loadShortcuts(),
            appPins = prefs.loadAppPins(),
            appSort = prefs.loadAppSort()
        )
    )
    val state: StateFlow<PadClientUiState> = _state.asStateFlow()

    val airMouse = AirMouseController(appContext) { dx, dy ->
        send(PadCommand.PointerDelta(dx, dy))
    }.also {
        it.speedMultiplier = _state.value.settings.airMouseSpeed
    }

    private var wifiLock: WifiManager.WifiLock? = null
    private var socket: Socket? = null
    private var outputStream: OutputStream? = null
    private var remoteAddress: InetAddress? = null
    private var readerJob: Job? = null
    private var sendExecutorJob: Job? = null
    private val sendLock = Any()

    private var activeSessionID: String? = null
    private var connectingHostName: String? = null
    private var intendedHost: DiscoveredHost? = null
    private var userDisconnected = false
    private var suppressAutoReconnect = false
    private var sceneActive = true
    private var reconnectJob: Job? = null
    private var lastReconnectAttemptMs = 0L

    private var pendingHandshake: ControlHandshake? = null
    @Volatile private var controlChannel: ControlChannel? = null
    @Volatile private var motionClient: MotionUdpClient? = null
    private var probeID: String? = null
    private var probeTimeoutJob: Job? = null
    private var dialogPollJob: Job? = null
    private var pendingDialogRequestID: String? = null
    private var ignoredDialogID: String? = null

    private var pendingPasteCallback = ConcurrentHashMap<String, (Boolean, String?) -> Unit>()
    private var pendingFileWaiters = ConcurrentHashMap<String, CompletableDeferred<Pair<Boolean, String?>>>()
    private var pendingCaptureCommit = ConcurrentHashMap<String, (PadCommand.ScreenCaptureCommitResult) -> Unit>()

    private var liveViewReceiver: LiveViewReceiver? = null
    private var pendingLiveViewOffer: PadCommand.LiveViewOffer? = null
    private var pendingLiveViewStartRequestID: String? = null
    private var liveViewScreenActive = false
    private var resumeLiveViewConfig: PadLiveViewConfig? = null
    private var liveViewSurface: Surface? = null
    private var activeLiveViewConfig: PadLiveViewConfig? = null
    private var focusNavActive = false
    private var resumeFocusNavOnForeground = false
    private var captureGeneration = 0L
    private var pendingCaptureRequestGen: Long? = null

    private var micID: String? = null
    private var micWire: MicrophoneWire? = null
    private var micChannel: MicrophoneWire.Channel? = null
    private var micCapture: PhoneMicCapture? = null
    private var toastClearJob: Job? = null

    private val writeQueue = java.util.concurrent.LinkedBlockingQueue<ByteArray>(512)
    private var writerThread: Thread? = null

    init {
        scope.launch {
            discovery.hosts.collect { hosts ->
                _state.update { it.copy(discoveredHosts = hosts) }
                attemptAutoReconnectIfNeeded()
            }
        }
        scope.launch {
            discovery.error.collect { err ->
                _state.update { it.copy(discoveryError = err) }
            }
        }
        startBrowsing()
    }

    fun startBrowsing() {
        discovery.start()
    }

    fun retryDiscovery() {
        discovery.stop()
        discovery.start()
        attemptAutoReconnectIfNeeded()
    }

    fun onForeground() {
        sceneActive = true
        discovery.start()
        attemptAutoReconnectIfNeeded()
        val sess = activeSessionID
        if (_state.value.isConnected && sess != null && probeID == null) {
            val id = UUID.randomUUID().toString().uppercase()
            probeID = id
            sendRaw(PadCommand.Ping(id), sess)
            probeTimeoutJob?.cancel()
            probeTimeoutJob = scope.launch {
                delay(1_200L)
                if (probeID == id && activeSessionID == sess) {
                    terminateConnection("Mac 响应超时", userInitiated = false, expectedSessionID = sess)
                }
            }
        }
        startDialogPollingIfNeeded()
        if (resumeFocusNavOnForeground && _state.value.isConnected && _state.value.supportsFocusNavigation) {
            resumeFocusNavOnForeground = false
            startFocusNav()
        }
        val resumeConfig = resumeLiveViewConfig
        if (liveViewScreenActive && resumeConfig != null && _state.value.isConnected &&
            _state.value.supportsLiveView && _state.value.activeLiveViewStreamID == null &&
            pendingLiveViewStartRequestID == null
        ) {
            resumeLiveViewConfig = null
            startLiveView(resumeConfig)
        }
    }

    fun onBackground() {
        sceneActive = false
        probeTimeoutJob?.cancel()
        probeID = null
        dialogPollJob?.cancel()
        dialogPollJob = null
        airMouse.stop()
        discovery.stop()
        if (micID != null || _state.value.phoneMicActive) {
            stopPhoneMicrophone(notifyHost = true)
        }
        if (focusNavActive) {
            resumeFocusNavOnForeground = true
            stopFocusNav()
        }
        if (_state.value.activeLiveViewStreamID != null || pendingLiveViewStartRequestID != null) {
            if (liveViewScreenActive && activeLiveViewConfig != null) {
                resumeLiveViewConfig = activeLiveViewConfig
            }
            stopLiveView(preserveResumeConfig = liveViewScreenActive)
        }
    }

    fun destroy() {
        terminateConnection(null, userInitiated = true)
        discovery.stop()
        airMouse.stop()
        stopPhoneMicrophone(notifyHost = false)
        releaseWifiLock()
    }

    // MARK: - Settings & Shortcuts

    fun updateSettings(transform: (PadSettingsSnapshot) -> PadSettingsSnapshot) {
        val updated = transform(_state.value.settings)
        prefs.saveSettings(updated)
        airMouse.speedMultiplier = updated.airMouseSpeed
        _state.update { it.copy(settings = updated) }
        if (updated.showDialogPrompts) startDialogPollingIfNeeded() else stopDialogPolling()
    }

    fun saveShortcut(shortcut: PadShortcut) {
        val current = _state.value.shortcuts.toMutableList()
        val idx = current.indexOfFirst { it.id == shortcut.id }
        if (idx >= 0) current[idx] = shortcut else current.add(shortcut)
        prefs.saveShortcuts(current)
        _state.update { it.copy(shortcuts = current) }
    }

    fun deleteShortcut(id: String) {
        val updated = _state.value.shortcuts.filterNot { it.id == id }
        prefs.saveShortcuts(updated)
        _state.update { it.copy(shortcuts = updated) }
    }

    fun toggleAppPin(app: PadRunningApp) {
        val updated = _state.value.appPins.toggle(app)
        prefs.saveAppPins(updated)
        _state.update { it.copy(appPins = updated) }
        haptics.play(HapticEngine.Style.CLICK)
    }

    fun movePinnedApp(visiblePinnedApps: List<PadRunningApp>, app: PadRunningApp, delta: Int) {
        val current = _state.value.appPins
        val updated = current.moveVisiblePin(visiblePinnedApps, app, delta)
        if (updated == current) return
        prefs.saveAppPins(updated)
        _state.update { it.copy(appPins = updated) }
        haptics.play(HapticEngine.Style.CARET_TICK)
    }

    fun updateAppSort(sort: PadAppSort) {
        prefs.saveAppSort(sort)
        _state.update { it.copy(appSort = sort) }
    }

    // MARK: - Connection Management

    fun connect(host: DiscoveredHost) {
        userDisconnected = false
        suppressAutoReconnect = false
        intendedHost = host
        beginConnection(host)
    }

    fun connectDirect(host: String, port: Int, label: String? = null) {
        val trimmed = host.trim()
        if (trimmed.isEmpty() || port !in 1..65535) {
            showToast("请输入有效的地址和端口")
            return
        }
        val name = label?.trim()?.takeIf { it.isNotEmpty() } ?: "$trimmed:$port"
        connect(DiscoveredHost(name = name, hostAddress = trimmed, port = port, isManual = true))
    }

    fun connectSaved(saved: PadSavedHost) {
        if (saved.isDirect) {
            connectDirect(saved.directHost!!, saved.directPort!!, saved.name)
            return
        }
        val match = _state.value.discoveredHosts.firstOrNull { it.name == saved.name }
        if (match != null) {
            connect(match)
        } else {
            showToast("暂未在局域网发现 ${saved.name}")
        }
    }

    fun forgetHost(saved: PadSavedHost) {
        val activeName = (_state.value.connectionState as? ConnectionState.Connected)?.hostName
        val shouldDisconnect = intendedHost?.name == saved.name ||
            connectingHostName == saved.name ||
            activeName == saved.name
        val remaining = _state.value.savedHosts.filterNot { it.id == saved.id }
        prefs.saveHosts(remaining)
        var last = _state.value.lastHostName
        if (last == saved.name) {
            last = null
            prefs.saveLastHostName(null)
        }
        _state.update { it.copy(savedHosts = remaining, lastHostName = last) }
        if (shouldDisconnect) disconnect()
    }

    fun disconnect() {
        terminateConnection(null, userInitiated = true)
    }

    fun diagnostics(): ConnectionDiagnostics {
        val mc = motionClient
        return ConnectionDiagnostics(
            encrypted = _state.value.isEncrypted,
            usingUdpMotion = mc?.active == true,
            timing = mc?.timingReport()
        )
    }

    private fun beginConnection(host: DiscoveredHost) {
        terminateConnection(null, userInitiated = false, switchingHost = true)
        val sessionID = UUID.randomUUID().toString().uppercase()
        activeSessionID = sessionID
        connectingHostName = host.name
        _state.update {
            it.copy(
                connectionState = ConnectionState.Connecting(host.name),
                activeSessionID = sessionID,
                isEncrypted = false
            )
        }

        readerJob = scope.launch(Dispatchers.IO) {
            var sock: Socket? = null
            try {
                val resolvedAddr = InetAddress.getByName(host.hostAddress)
                sock = Socket()
                sock.tcpNoDelay = true
                sock.trafficClass = 0x10 // IPTOS_LOWDELAY
                sock.connect(InetSocketAddress(resolvedAddr, host.port), 5_000)
                val handshake = ControlHandshake()
                val streamOut = sock.getOutputStream()
                val activeOk = synchronized(sendLock) {
                    if (activeSessionID != sessionID) {
                        false
                    } else {
                        socket = sock
                        remoteAddress = resolvedAddr
                        outputStream = streamOut
                        pendingHandshake = handshake
                        startWriterThread(streamOut, sessionID)
                        true
                    }
                }
                if (!activeOk) {
                    sock.close()
                    return@launch
                }
                acquireWifiLock()
                val hello = PadCommand.Hello(
                    clientID = clientID,
                    clientName = deviceName,
                    protocolVersion = PadServiceConstants.PROTOCOL_VERSION,
                    motionV1 = true,
                    identityPublicKey = identity.publicKey,
                    ephemeralPublicKey = handshake.publicKey
                )
                sendRaw(hello, sessionID)

                val frameBuffer = PadFrameBuffer()
                val input = sock.getInputStream()
                val chunk = ByteArray(64 * 1024)
                while (isActive && activeSessionID == sessionID) {
                    val read = input.read(chunk)
                    if (read < 0) break
                    if (read == 0) continue
                    frameBuffer.appendBytes(chunk, 0, read)
                    while (activeSessionID == sessionID) {
                        val channel = controlChannel
                        val maxLen = if (channel != null) {
                            PadServiceConstants.MAX_FRAME_SIZE + ControlChannel.OVERHEAD_BYTES
                        } else {
                            PadServiceConstants.MAX_FRAME_SIZE
                        }
                        val raw = frameBuffer.nextRawPayload(maxLen) ?: break
                        val command = if (channel != null) {
                            channel.openPayload(raw)
                        } else {
                            PadFrameCodec.decodePayload(raw)
                        }
                        handleIncoming(command, sessionID)
                    }
                }
                if (activeSessionID == sessionID) {
                    scope.launch { terminateConnection(null, userInitiated = false, expectedSessionID = sessionID) }
                }
            } catch (e: Throwable) {
                Log.e("YunPad", "TCP connection error for ${host.name}", e)
                try {
                    sock?.close()
                } catch (_: Throwable) {
                }
                if (activeSessionID == sessionID) {
                    val msg = e.message ?: "无法连接到 ${host.name}"
                    scope.launch { terminateConnection(msg, userInitiated = false, expectedSessionID = sessionID) }
                }
            }
        }
    }

    private fun startWriterThread(stream: OutputStream, sessionID: String) {
        writeQueue.clear()
        val t = Thread({
            try {
                while (activeSessionID == sessionID && !Thread.currentThread().isInterrupted) {
                    val bytes = writeQueue.take()
                    stream.write(bytes)
                    stream.flush()
                }
            } catch (e: Throwable) {
                if (activeSessionID == sessionID && e !is InterruptedException) {
                    scope.launch {
                        terminateConnection("网络写入失败", userInitiated = false, expectedSessionID = sessionID)
                    }
                }
            }
        }, "yunpad-tcp-writer")
        t.isDaemon = true
        writerThread = t
        t.start()
    }

    private fun terminateConnection(
        errorMessage: String?,
        userInitiated: Boolean,
        switchingHost: Boolean = false,
        expectedSessionID: String? = null
    ) {
        if (expectedSessionID != null && activeSessionID != expectedSessionID) return
        probeTimeoutJob?.cancel()
        probeTimeoutJob = null
        probeID = null
        stopDialogPolling()
        stopPhoneMicrophone(notifyHost = false)
        focusNavActive = false
        pendingLiveViewStartRequestID = null
        airMouse.stop()
        motionClient?.stop()
        motionClient = null
        teardownLiveViewLocal()

        val prevSession = activeSessionID
        activeSessionID = null
        connectingHostName = null
        pendingHandshake = null
        controlChannel = null
        remoteAddress = null
        outputStream = null

        val prevSock = socket
        socket = null
        writerThread?.interrupt()
        writerThread = null
        writeQueue.clear()
        readerJob?.cancel()
        readerJob = null
        if (prevSock != null) {
            scope.launch(Dispatchers.IO) {
                try {
                    prevSock.close()
                } catch (_: Throwable) {
                }
            }
        }
        releaseWifiLock()

        if (userInitiated) {
            userDisconnected = true
            suppressAutoReconnect = false
            intendedHost = null
            reconnectJob?.cancel()
            reconnectJob = null
        } else if (switchingHost) {
            reconnectJob?.cancel()
            reconnectJob = null
        }

        if (prevSession != null) {
            draftController.cancelIfSessionChanged(null)
            pendingPasteCallback.values.forEach { it(false, "连接已断开，草稿已保留") }
            pendingPasteCallback.clear()
            pendingFileWaiters.values.forEach { it.complete(false to "连接已断开") }
            pendingFileWaiters.clear()
            pendingCaptureCommit.values.forEach {
                it(PadCommand.ScreenCaptureCommitResult("", false, "连接已断开"))
            }
            pendingCaptureCommit.clear()
        }

        val newState = when {
            userInitiated || switchingHost || errorMessage == null -> ConnectionState.Disconnected
            else -> ConnectionState.Failed(errorMessage)
        }
        if (errorMessage != null && !userInitiated && !switchingHost) {
            Log.w("YunPad", "Connection terminated with error: $errorMessage")
            showToast(errorMessage)
        }
        _state.update {
            it.copy(
                connectionState = newState,
                isEncrypted = false,
                activeSessionID = null,
                hostFrontmostApp = null,
                hostFrontmostBundleID = null,
                hostAppIcon = null,
                voiceInputActive = false,
                voiceInput = null,
                supportsExtendedKeys = false,
                supportsMediaKeys = false,
                supportsImagePaste = false,
                supportsFilePaste = false,
                supportsScreenCapture = false,
                supportsLiveView = false,
                supportsFocusNavigation = false,
                supportsAppSwitcher = false,
                supportsPhoneMicrophone = false,
                supportsDialogPrompts = false,
                supportsSmartAction = false,
                supportsWakeDisplay = false,
                supportsSleepControl = false,
                focusNavState = PadFocusNavState.INACTIVE,
                dialogPrompt = null,
                runningApps = emptyList(),
                isLoadingRunningApps = false,
                pendingApproval = null,
                draftText = draftController.draftText,
                isSendingDraft = draftController.isSending,
                draftError = draftController.errorMessage,
                draftNotice = draftController.warningMessage,
                captureState = CaptureUiState.Idle,
                captureCommitBusy = false
            )
        }
        if (!userInitiated && !switchingHost) {
            attemptAutoReconnectIfNeeded()
        }
    }

    private fun attemptAutoReconnectIfNeeded() {
        if (userDisconnected || suppressAutoReconnect || activeSessionID != null || !sceneActive) return
        val targetName = intendedHost?.name ?: _state.value.lastHostName ?: return
        val match = intendedHost?.takeIf { it.isManual }
            ?: _state.value.discoveredHosts.firstOrNull { it.name == targetName }
            ?: _state.value.savedHosts.firstOrNull { it.name == targetName && it.isDirect }?.let { saved ->
                DiscoveredHost(
                    name = saved.name,
                    hostAddress = saved.directHost!!,
                    port = saved.directPort!!,
                    isManual = true,
                    platform = saved.platform
                )
            }
            ?: return
        val now = System.currentTimeMillis()
        val elapsed = now - lastReconnectAttemptMs
        if (elapsed < 2_500L) {
            if (reconnectJob?.isActive != true) {
                reconnectJob = scope.launch {
                    delay(2_500L - elapsed)
                    reconnectJob = null
                    attemptAutoReconnectIfNeeded()
                }
            }
            return
        }
        lastReconnectAttemptMs = now
        beginConnection(match)
    }

    // MARK: - Command Sending

    fun send(command: PadCommand): Boolean {
        val sess = activeSessionID ?: return false
        if (!_state.value.isConnected) return false
        // Fast path: UDP motion channel for high-frequency pointer & scroll deltas.
        val mc = motionClient
        if (mc != null && mc.send(command)) {
            return true
        }
        return sendRaw(command, sess)
    }

    private fun encodeFrame(command: PadCommand): ByteArray {
        val channel = controlChannel
        return if (channel != null) channel.sealFrame(command) else PadFrameCodec.encode(command)
    }

    private fun sendRaw(command: PadCommand, sessionID: String): Boolean {
        return try {
            val enqueued = synchronized(sendLock) {
                if (activeSessionID != sessionID) return false
                val mc = motionClient
                val payload = when (command) {
                    is PadCommand.MotionSync, is PadCommand.MotionStart -> encodeFrame(command)
                    else -> mc?.orderedFrame(command, ::encodeFrame) ?: encodeFrame(command)
                }
                writeQueue.offer(payload)
            }
            if (!enqueued) {
                scope.launch {
                    terminateConnection("发送队列已满，连接已重置", userInitiated = false, expectedSessionID = sessionID)
                }
                return false
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    // MARK: - Incoming Dispatch

    private fun handleIncoming(command: PadCommand, sessionID: String) {
        when (command) {
            is PadCommand.HelloAck -> {
                if (command.status == PadHandshakeStatus.CHALLENGE_REQUIRED) {
                    handleChallengeRequiredSync(command, sessionID)
                } else {
                    scope.launch { handleHelloAck(command, sessionID) }
                }
            }
            is PadCommand.Pong -> scope.launch {
                if (probeID == command.id) {
                    probeTimeoutJob?.cancel()
                    probeID = null
                }
            }
            is PadCommand.MotionOffer -> {
                val addr = remoteAddress ?: return
                if (command.key.size == 32 && command.port in 1..65535 && motionClient == null) {
                    try {
                        val mc = MotionUdpClient(addr, command.port, command.key, scope) { ctrl ->
                            sendRaw(ctrl, sessionID)
                        }
                        motionClient = mc
                        mc.start()
                    } catch (e: Throwable) {
                        Log.e("YunPad", "MotionUDP init failed, staying on TCP", e)
                    }
                }
            }
            is PadCommand.HostState -> scope.launch {
                val prevBundle = _state.value.hostFrontmostBundleID
                val icon = command.iconPNG?.takeIf { it.size <= 16_384 }
                _state.update {
                    it.copy(
                        hostFrontmostApp = command.appName,
                        hostFrontmostBundleID = command.bundleIdentifier,
                        hostAppIcon = icon,
                        voiceInputActive = command.voiceInputActive == true,
                        voiceInput = command.voiceInput?.let { input ->
                            input.copy(iconPNG = input.iconPNG?.takeIf { it.size <= 16_384 })
                        },
                        supportsExtendedKeys = command.extendedKeys == true,
                        supportsMediaKeys = command.mediaKeys == true,
                        supportsImagePaste = command.imagePaste == true,
                        supportsFilePaste = command.filePaste == true,
                        supportsScreenCapture = command.screenCapture == true,
                        supportsLiveView = command.liveView == true,
                        supportsFocusNavigation = command.focusNavigation == true,
                        supportsAppSwitcher = command.appSwitcher == true,
                        supportsPhoneMicrophone = command.phoneMicrophone == true,
                        supportsDialogPrompts = command.dialogPrompts == true,
                        supportsSmartAction = command.smartAction == true,
                        supportsWakeDisplay = command.wakeDisplay == true,
                        supportsSleepControl = command.sleepControl == true,
                        focusNavState = if (command.focusNavigation == true) it.focusNavState else PadFocusNavState.INACTIVE,
                        dialogPrompt = if (command.dialogPrompts == true && prevBundle == command.bundleIdentifier) it.dialogPrompt else null
                    )
                }
                if (PadHostPlatform.isWindowsBundleID(command.bundleIdentifier)) {
                    val hostName = (_state.value.connectionState as? ConnectionState.Connected)?.hostName
                    if (hostName != null) {
                        val idx = _state.value.savedHosts.indexOfFirst { it.name == hostName }
                        if (idx >= 0 && !_state.value.savedHosts[idx].isWindows) {
                            val updated = _state.value.savedHosts.toMutableList()
                            updated[idx] = updated[idx].copy(platform = "windows")
                            prefs.saveHosts(updated)
                            _state.update { it.copy(savedHosts = updated) }
                        }
                    }
                }
                startDialogPollingIfNeeded()
            }
            is PadCommand.FocusNavState -> scope.launch {
                _state.update {
                    val hit = command.state.boundaryHit == true
                    if (hit) haptics.play(HapticEngine.Style.BOUNDARY)
                    it.copy(
                        focusNavState = command.state,
                        focusBoundaryTick = if (hit) it.focusBoundaryTick + 1L else it.focusBoundaryTick
                    )
                }
            }
            is PadCommand.DialogState -> scope.launch {
                if (command.request != pendingDialogRequestID) return@launch
                pendingDialogRequestID = null
                val prompt = command.prompt
                val valid = prompt != null &&
                    prompt.bundleID == _state.value.hostFrontmostBundleID &&
                    prompt.id != ignoredDialogID &&
                    _state.value.pendingApproval == null
                _state.update { it.copy(dialogPrompt = if (valid) prompt else null) }
            }
            is PadCommand.SmartActionFailed -> scope.launch { showToast(command.message) }
            is PadCommand.RunningAppsResponse -> scope.launch {
                _state.update { it.copy(runningApps = command.apps, isLoadingRunningApps = false) }
            }
            is PadCommand.PasteResult -> scope.launch {
                pendingFileWaiters.remove(command.requestID)?.complete(command.ok to command.message)
                pendingPasteCallback.remove(command.requestID)?.invoke(command.ok, command.message)
                if (draftController.completeSubmission(command.requestID, sessionID, command.ok, command.message)) {
                    syncDraftState()
                    haptics.play(if (command.ok) HapticEngine.Style.SUCCESS else HapticEngine.Style.ERROR)
                }
            }
            is PadCommand.ApprovalRequest -> scope.launch {
                if (!_state.value.isConnected) return@launch
                val hostName = (_state.value.connectionState as? ConnectionState.Connected)?.hostName ?: "Mac"
                _state.update {
                    it.copy(
                        pendingApproval = PendingApprovalRequest(
                            id = command.requestID,
                            sessionID = sessionID,
                            hostName = hostName,
                            title = command.title,
                            detail = command.detail,
                            requireBiometric = command.requireBiometric
                        )
                    )
                }
            }
            is PadCommand.ApprovalCancelled -> scope.launch {
                _state.update {
                    if (it.pendingApproval?.id == command.requestID) it.copy(pendingApproval = null) else it
                }
            }
            is PadCommand.MicrophoneReady -> scope.launch { handleMicrophoneReady(command.id, command.publicKey, sessionID) }
            is PadCommand.MicrophoneStop -> scope.launch {
                if (command.id == micID) {
                    stopPhoneMicrophone(notifyHost = false)
                    if (!command.error.isNullOrBlank()) {
                        _state.update { it.copy(phoneMicError = command.error) }
                        showToast(command.error!!)
                    }
                }
            }
            is PadCommand.LiveViewTargetsResponse -> scope.launch {
                _state.update { it.copy(liveViewTargets = command.targets) }
            }
            is PadCommand.LiveViewOffer -> scope.launch {
                val pendingReq = pendingLiveViewStartRequestID
                if (!sceneActive || !liveViewScreenActive || activeSessionID != sessionID ||
                    (pendingReq != null && command.requestID != pendingReq)
                ) {
                    sendRaw(PadCommand.LiveViewStop(command.streamID), sessionID)
                    return@launch
                }
                pendingLiveViewStartRequestID = null
                pendingLiveViewOffer = command
                _state.update {
                    it.copy(
                        activeLiveViewStreamID = command.streamID,
                        liveViewState = LiveViewUiState.Streaming(command.metadata, firstFrameReady = false)
                    )
                }
                maybeStartLiveViewReceiver(sessionID)
            }
            is PadCommand.LiveViewState -> scope.launch {
                if (command.metadata.streamID != _state.value.activeLiveViewStreamID) return@launch
                if (command.metadata.status == PadLiveViewStatus.STOPPED) {
                    resumeLiveViewConfig = null
                    pendingLiveViewStartRequestID = null
                    teardownLiveViewLocal()
                    _state.update {
                        it.copy(
                            liveViewState = LiveViewUiState.Error(
                                command.metadata.statusMessage ?: "电脑端已停止随身看屏"
                            )
                        )
                    }
                    return@launch
                }
                _state.update { st ->
                    val ready = (st.liveViewState as? LiveViewUiState.Streaming)?.firstFrameReady == true
                    st.copy(liveViewState = LiveViewUiState.Streaming(command.metadata, ready))
                }
            }
            is PadCommand.LiveViewError -> scope.launch {
                val matchesActive = command.streamID != null && command.streamID == _state.value.activeLiveViewStreamID
                val matchesPending = pendingLiveViewStartRequestID != null && command.requestID == pendingLiveViewStartRequestID
                if (matchesActive || matchesPending || (command.streamID == null && _state.value.liveViewState is LiveViewUiState.Connecting)) {
                    pendingLiveViewStartRequestID = null
                    teardownLiveViewLocal()
                    _state.update {
                        it.copy(
                            liveViewState = LiveViewUiState.Error(
                                command.message,
                                permissionDenied = command.reason == `fun`.yunle.pad.protocol.PadLiveViewFailureReason.PERMISSION_DENIED
                            )
                        )
                    }
                }
            }
            is PadCommand.ScreenCaptureFrame -> scope.launch {
                val expectedGen = pendingCaptureRequestGen
                if (expectedGen == null || expectedGen != captureGeneration) {
                    send(PadCommand.ScreenCaptureCancel(command.captureID))
                    return@launch
                }
                pendingCaptureRequestGen = null
                val bmp = BitmapFactory.decodeByteArray(command.previewJPEG, 0, command.previewJPEG.size)
                if (bmp == null) {
                    _state.update { it.copy(captureState = CaptureUiState.Error("截图解码失败")) }
                } else {
                    _state.update {
                        it.copy(
                            captureState = CaptureUiState.Ready(
                                CaptureFrameData(
                                    captureID = command.captureID,
                                    displayID = command.displayID,
                                    displays = command.displays,
                                    pixelWidth = command.pixelWidth,
                                    pixelHeight = command.pixelHeight,
                                    windows = command.windows,
                                    bitmap = bmp
                                )
                            )
                        )
                    }
                }
            }
            is PadCommand.ScreenCaptureError -> scope.launch {
                _state.update {
                    it.copy(
                        captureState = CaptureUiState.Error(
                            command.message,
                            permissionDenied = command.reason == PadCaptureFailureReason.PERMISSION_DENIED
                        )
                    )
                }
            }
            is PadCommand.ScreenCaptureCommitResult -> scope.launch {
                pendingCaptureCommit.remove(command.requestID)?.invoke(command)
            }
            else -> {}
        }
    }

    private fun handleChallengeRequiredSync(ack: PadCommand.HelloAck, sessionID: String) {
        if (activeSessionID != sessionID) return
        val hs = pendingHandshake
        val peerKey = ack.ephemeralPublicKey
        val challenge = ack.challenge
        if (hs == null || peerKey == null || challenge == null) {
            Log.e("YunPad", "Challenge missing fields: hs=$hs peerKey=${peerKey?.size} challenge=${challenge?.size}")
            suppressAutoReconnect = true
            scope.launch { terminateConnection("安全通道握手失败", userInitiated = false) }
            return
        }
        try {
            val channel = hs.deriveChannel(peerKey, challenge, isServer = false)
            val transcript = ControlHandshake.authTranscript(clientID, hs.publicKey, peerKey, challenge)
            val signature = identity.sign(transcript)
            pendingHandshake = null
            controlChannel = channel
            scope.launch { _state.update { it.copy(isEncrypted = true) } }
            sendRaw(PadCommand.AuthProof(signature), sessionID)
            Log.i("YunPad", "V2 encrypted channel established, authProof sent")
        } catch (e: Throwable) {
            Log.e("YunPad", "V2 channel derive failed", e)
            suppressAutoReconnect = true
            scope.launch { terminateConnection("安全通道加密初始化失败", userInitiated = false) }
        }
    }

    private fun handleHelloAck(ack: PadCommand.HelloAck, sessionID: String) {
        if (activeSessionID != sessionID) return
        val displayHost = connectingHostName ?: ack.hostName
        when (ack.status) {
            PadHandshakeStatus.CHALLENGE_REQUIRED -> {
                handleChallengeRequiredSync(ack, sessionID)
            }
            PadHandshakeStatus.AUTHORIZED -> {
                if (!ack.accepted) {
                    suppressAutoReconnect = true
                    terminateConnection(ack.reason ?: "连接被 Mac 拒绝", userInitiated = false)
                    return
                }
                pendingHandshake = null
                val knownID = _state.value.savedHosts.firstOrNull { it.name == displayHost }?.installationID
                if (knownID != null && knownID != ack.hostID) {
                    suppressAutoReconnect = true
                    terminateConnection("同名电脑的设备标识已变化，请移除旧记录后重新连接。", userInitiated = false)
                    return
                }
                val manual = intendedHost?.takeIf { it.isManual }
                val platform = intendedHost?.platform
                    ?: _state.value.savedHosts.firstOrNull { it.name == displayHost }?.platform
                val updatedHosts = PadSavedHost.authorized(
                    name = displayHost,
                    installationID = ack.hostID,
                    hosts = _state.value.savedHosts,
                    directHost = manual?.hostAddress,
                    directPort = manual?.port,
                    platform = platform
                )
                prefs.saveHosts(updatedHosts)
                prefs.saveLastHostName(displayHost)
                _state.update {
                    it.copy(
                        savedHosts = updatedHosts,
                        lastHostName = displayHost,
                        connectionState = ConnectionState.Connected(displayHost)
                    )
                }
                haptics.play(HapticEngine.Style.SUCCESS)
                startDialogPollingIfNeeded()
            }
            PadHandshakeStatus.PENDING_APPROVAL -> {
                pendingHandshake = null
                _state.update {
                    it.copy(
                        connectionState = ConnectionState.AwaitingApproval(
                            displayHost,
                            PadDeviceIdentity.shortCode(clientID)
                        )
                    )
                }
            }
            PadHandshakeStatus.REJECTED, PadHandshakeStatus.PROTOCOL_MISMATCH -> {
                suppressAutoReconnect = true
                terminateConnection(ack.reason ?: "连接被 Mac 拒绝", userInitiated = false)
            }
        }
    }

    // MARK: - Draft & File / Image Paste

    fun updateDraftText(text: String) {
        draftController.draftText = text
        syncDraftState()
    }

    fun submitDraft(clipboardText: String? = null, pressReturnAfter: Boolean = _state.value.settings.pressReturnAfterPaste) {
        val sess = activeSessionID ?: run {
            showToast("尚未连接 Mac")
            return
        }
        if (!_state.value.isConnected) {
            showToast("尚未连接 Mac")
            return
        }
        val req = draftController.beginSubmission(sess, clipboardText = clipboardText) ?: run {
            syncDraftState()
            return
        }
        syncDraftState()
        val ok = send(PadCommand.PasteText(req.first, req.second, pressReturnAfter))
        if (!ok) {
            draftController.completeSubmission(req.first, sess, false, "发送失败，草稿已保留")
            syncDraftState()
            return
        }
        scope.launch {
            delay(8_000L)
            if (draftController.completeSubmission(req.first, sess, false, "等待 Mac 确认超时，草稿已保留")) {
                syncDraftState()
            }
        }
    }

    fun pasteImageBytes(rawBytes: ByteArray) {
        val sess = activeSessionID ?: return
        val target = _state.value.hostFrontmostBundleID ?: run {
            showToast("未识别到 Mac 前台应用")
            return
        }
        if (!_state.value.supportsImagePaste) {
            showToast("当前 Mac 端不支持图片粘贴")
            return
        }
        scope.launch(Dispatchers.IO) {
            val encoded = compressImageForPaste(rawBytes)
            if (encoded == null) {
                scope.launch { showToast("无法处理该图片") }
                return@launch
            }
            val reqID = UUID.randomUUID().toString().uppercase()
            pendingPasteCallback[reqID] = { ok, msg ->
                showToast(if (ok) "图片已粘贴到 Mac" else (msg ?: "图片粘贴失败"))
                haptics.play(if (ok) HapticEngine.Style.SUCCESS else HapticEngine.Style.ERROR)
            }
            sendRaw(PadCommand.PasteImage(reqID, encoded, target), sess)
        }
    }

    private fun compressImageForPaste(rawBytes: ByteArray): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val maxSide = PadServiceConstants.MAX_IMAGE_SIDE
        var sampleSize = 1
        while (max(bounds.outWidth / sampleSize, bounds.outHeight / sampleSize) > maxSide * 2) {
            sampleSize *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, opts) ?: return null
        val largest = max(decoded.width, decoded.height)
        val scaled = if (largest > maxSide) {
            val ratio = maxSide.toFloat() / largest.toFloat()
            Bitmap.createScaledBitmap(
                decoded,
                max(1, (decoded.width * ratio).toInt()),
                max(1, (decoded.height * ratio).toInt()),
                true
            )
        } else decoded
        return try {
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.PNG, 100, out)
            if (out.size() <= PadServiceConstants.MAX_IMAGE_BYTES) return out.toByteArray()
            for (q in intArrayOf(90, 80, 70, 60, 45, 30)) {
                out.reset()
                scaled.compress(Bitmap.CompressFormat.JPEG, q, out)
                if (out.size() <= PadServiceConstants.MAX_IMAGE_BYTES) return out.toByteArray()
            }
            null
        } finally {
            if (scaled !== decoded) scaled.recycle()
            decoded.recycle()
        }
    }

    fun pasteFileBytes(fileName: String, bytes: ByteArray) {
        val sess = activeSessionID ?: return
        val target = _state.value.hostFrontmostBundleID ?: run {
            showToast("未识别到 Mac 前台应用")
            return
        }
        if (!_state.value.supportsFilePaste) {
            showToast("当前 Mac 端不支持文件粘贴")
            return
        }
        if (!PadFileChunk.validName(fileName) || bytes.isEmpty() || bytes.size > PadFileChunk.MAX_BYTES) {
            showToast("文件无效或超过 20 MiB 上限")
            return
        }
        scope.launch(Dispatchers.IO) {
            val transferID = UUID.randomUUID().toString().uppercase()
            var offset = 0
            while (offset < bytes.size) {
                val end = min(bytes.size, offset + PadFileChunk.CHUNK_BYTES)
                val slice = bytes.copyOfRange(offset, end)
                val reqID = UUID.randomUUID().toString().uppercase()
                val deferred = CompletableDeferred<Pair<Boolean, String?>>()
                pendingFileWaiters[reqID] = deferred
                val chunk = PadFileChunk(transferID, fileName, target, bytes.size, offset, slice)
                if (!sendRaw(PadCommand.PasteFile(reqID, chunk), sess)) {
                    pendingFileWaiters.remove(reqID)
                    scope.launch { showToast("文件发送失败") }
                    return@launch
                }
                val result = withTimeoutOrNull(15_000L) { deferred.await() }
                if (result == null || !result.first) {
                    pendingFileWaiters.remove(reqID)
                    scope.launch { showToast(result?.second ?: "文件传输超时") }
                    return@launch
                }
                offset = end
            }
            scope.launch {
                showToast("已粘贴文件：$fileName")
                haptics.play(HapticEngine.Style.SUCCESS)
            }
        }
    }

    private fun syncDraftState() {
        _state.update {
            it.copy(
                draftText = draftController.draftText,
                isSendingDraft = draftController.isSending,
                draftError = draftController.errorMessage,
                draftNotice = draftController.warningMessage
            )
        }
    }

    // MARK: - App Switcher, Focus Nav, Dialog Prompts & Approvals

    fun requestRunningApps() {
        if (!_state.value.isConnected || !_state.value.supportsAppSwitcher) return
        _state.update { it.copy(isLoadingRunningApps = true) }
        send(PadCommand.RunningAppsRequest(UUID.randomUUID().toString().uppercase()))
    }

    fun activateApp(bundleID: String) {
        send(PadCommand.ActivateApp(bundleID))
    }

    fun startFocusNav() {
        if (_state.value.supportsFocusNavigation) {
            focusNavActive = true
            send(PadCommand.FocusNavStart)
        }
    }

    fun stopFocusNav() {
        focusNavActive = false
        send(PadCommand.FocusNavStop)
        _state.update { it.copy(focusNavState = PadFocusNavState.INACTIVE) }
    }

    fun moveFocus(direction: PadFocusDirection) {
        send(PadCommand.FocusNavMove(direction))
        haptics.play(HapticEngine.Style.CARET_TICK)
    }

    fun jumpFocusToInput() {
        send(PadCommand.FocusNavJumpToInput)
        haptics.play(HapticEngine.Style.CLICK)
    }

    fun activateFocusedElement() {
        send(PadCommand.FocusNavActivate)
        haptics.play(HapticEngine.Style.CLICK)
    }

    fun refreshFocusNav() {
        send(PadCommand.FocusNavRefresh)
    }

    fun replyDialog(prompt: PadDialogPrompt, action: PadDialogAction) {
        send(PadCommand.DialogReply(prompt.id, action))
        _state.update { it.copy(dialogPrompt = null) }
    }

    fun ignoreDialog(id: String) {
        ignoredDialogID = id
        _state.update { if (it.dialogPrompt?.id == id) it.copy(dialogPrompt = null) else it }
    }

    fun respondToApproval(requestID: String, approved: Boolean, biometricAuthenticated: Boolean) {
        send(PadCommand.ApprovalResponse(requestID, approved, biometricAuthenticated, null))
        _state.update { it.copy(pendingApproval = null) }
    }

    private fun startDialogPollingIfNeeded() {
        if (!sceneActive || !_state.value.isConnected || !_state.value.supportsDialogPrompts || !_state.value.settings.showDialogPrompts) {
            stopDialogPolling()
            return
        }
        if (dialogPollJob?.isActive == true) return
        dialogPollJob = scope.launch {
            while (isActive && sceneActive && _state.value.isConnected && _state.value.supportsDialogPrompts) {
                if (_state.value.pendingApproval == null && pendingDialogRequestID == null) {
                    val req = UUID.randomUUID().toString().uppercase()
                    pendingDialogRequestID = req
                    send(PadCommand.DialogProbe(req))
                }
                delay(1_500L)
            }
        }
    }

    private fun stopDialogPolling() {
        dialogPollJob?.cancel()
        dialogPollJob = null
        pendingDialogRequestID = null
    }

    // MARK: - Phone Microphone

    fun togglePhoneMicrophone() {
        if (_state.value.phoneMicActive) {
            stopPhoneMicrophone(notifyHost = true)
            return
        }
        val sess = activeSessionID ?: return
        if (!_state.value.supportsPhoneMicrophone) {
            showToast("Mac 端未启用手机麦克风")
            return
        }
        val id = UUID.randomUUID().toString().uppercase()
        val wire = MicrophoneWire()
        micID = id
        micWire = wire
        micChannel = null
        _state.update { it.copy(phoneMicActive = true, phoneMicRecording = false, phoneMicError = null) }
        sendRaw(PadCommand.MicrophoneStart(id, wire.publicKey), sess)
    }

    private fun handleMicrophoneReady(id: String, peerKey: ByteArray, sessionID: String) {
        if (!sceneActive || id != micID || activeSessionID != sessionID) {
            if (activeSessionID == sessionID) {
                sendRaw(PadCommand.MicrophoneStop(id, null), sessionID)
            }
            return
        }
        val wire = micWire ?: return
        val channel = try {
            wire.channel(peerKey, id)
        } catch (_: Throwable) {
            stopPhoneMicrophone(notifyHost = true)
            showToast("麦克风加密通道初始化失败")
            return
        }
        micChannel = channel
        val capture = PhoneMicCapture(
            scope = scope,
            onPcmFrame = { pcm ->
                val ch = micChannel ?: return@PhoneMicCapture false
                val sealed = ch.seal(pcm)
                sendRaw(PadCommand.MicrophoneAudio(id, sealed), sessionID)
            },
            onError = { msg ->
                scope.launch {
                    stopPhoneMicrophone(notifyHost = true)
                    showToast(msg)
                }
            }
        )
        if (capture.start()) {
            micCapture = capture
            _state.update { it.copy(phoneMicRecording = true) }
            haptics.play(HapticEngine.Style.CLICK)
        } else {
            stopPhoneMicrophone(notifyHost = true)
        }
    }

    fun stopPhoneMicrophone(notifyHost: Boolean = true) {
        val prevID = micID
        micCapture?.stop()
        micCapture = null
        micChannel = null
        micWire = null
        micID = null
        if (notifyHost && prevID != null && activeSessionID != null) {
            sendRaw(PadCommand.MicrophoneStop(prevID, null), activeSessionID!!)
        }
        _state.update { it.copy(phoneMicActive = false, phoneMicRecording = false) }
    }

    // MARK: - Live View

    fun requestLiveViewTargets() {
        if (_state.value.supportsLiveView) {
            send(PadCommand.LiveViewTargetsRequest(UUID.randomUUID().toString().uppercase()))
        }
    }

    fun attachLiveViewSurface(surface: Surface?) {
        liveViewSurface = surface
        val sess = activeSessionID
        if (surface != null && sess != null) {
            maybeStartLiveViewReceiver(sess)
        } else if (surface == null) {
            liveViewReceiver?.stop()
            liveViewReceiver = null
        }
    }

    fun startLiveView(config: PadLiveViewConfig = PadLiveViewConfig()) {
        if (!_state.value.isConnected || !_state.value.supportsLiveView) {
            showToast("当前电脑端未启用随身看屏")
            return
        }
        val clean = config.sanitized()
        val reqID = UUID.randomUUID().toString().uppercase()
        liveViewScreenActive = true
        pendingLiveViewStartRequestID = reqID
        activeLiveViewConfig = clean
        resumeLiveViewConfig = null
        _state.update { it.copy(liveViewState = LiveViewUiState.Connecting) }
        if (!send(PadCommand.LiveViewStart(reqID, clean, requestPermissionPrompt = true))) {
            pendingLiveViewStartRequestID = null
            _state.update { it.copy(liveViewState = LiveViewUiState.Error("发送看屏请求失败")) }
        }
    }

    fun updateLiveView(config: PadLiveViewConfig) {
        val id = _state.value.activeLiveViewStreamID ?: return
        val clean = config.sanitized()
        activeLiveViewConfig = clean
        send(PadCommand.LiveViewUpdate(id, clean))
    }

    fun stopLiveView(preserveResumeConfig: Boolean = false) {
        val id = _state.value.activeLiveViewStreamID
        val hadPending = pendingLiveViewStartRequestID != null
        pendingLiveViewStartRequestID = null
        if (!preserveResumeConfig) {
            liveViewScreenActive = false
            resumeLiveViewConfig = null
        }
        teardownLiveViewLocal()
        if (id != null || hadPending) {
            send(PadCommand.LiveViewStop(id))
        }
        _state.update { it.copy(liveViewState = LiveViewUiState.Idle) }
    }

    fun requestLiveViewKeyframe() {
        val id = _state.value.activeLiveViewStreamID ?: return
        send(PadCommand.LiveViewRequestKeyframe(id))
    }

    fun sendLiveViewPointer(point: PadNormalizedPoint, action: PadLiveViewPointerAction) {
        val id = _state.value.activeLiveViewStreamID ?: return
        send(PadCommand.LiveViewPointer(id, point.clamped(), action))
    }

    fun sendLiveViewScroll(point: PadNormalizedPoint, dx: Double, dy: Double, phase: PadScrollPhase) {
        val id = _state.value.activeLiveViewStreamID ?: return
        send(PadCommand.LiveViewScroll(id, point.clamped(), dx, dy, phase))
    }

    fun activateLiveViewTarget() {
        val id = _state.value.activeLiveViewStreamID ?: return
        send(PadCommand.LiveViewActivateTarget(id))
    }

    private fun maybeStartLiveViewReceiver(sessionID: String) {
        val offer = pendingLiveViewOffer ?: return
        val surface = liveViewSurface ?: return
        val addr = remoteAddress?.hostAddress ?: return
        if (liveViewReceiver?.streamID == offer.streamID) return
        liveViewReceiver?.stop()
        val receiver = LiveViewReceiver(
            streamID = offer.streamID,
            host = addr,
            port = offer.port,
            key = offer.key,
            surface = surface,
            scope = scope,
            onFirstFrameReady = {
                scope.launch {
                    _state.update { st ->
                        val cur = st.liveViewState as? LiveViewUiState.Streaming ?: return@update st
                        st.copy(liveViewState = cur.copy(firstFrameReady = true))
                    }
                }
            },
            onRequestKeyframe = {
                scope.launch { sendRaw(PadCommand.LiveViewRequestKeyframe(offer.streamID), sessionID) }
            },
            onStats = { stats ->
                scope.launch { _state.update { it.copy(liveViewStats = stats) } }
            },
            onDisconnect = { msg ->
                scope.launch {
                    if (_state.value.activeLiveViewStreamID == offer.streamID) {
                        resumeLiveViewConfig = null
                        teardownLiveViewLocal()
                        _state.update {
                            it.copy(
                                liveViewState = if (msg != null) LiveViewUiState.Error(msg) else LiveViewUiState.Idle
                            )
                        }
                    }
                }
            }
        )
        liveViewReceiver = receiver
        receiver.start()
    }

    private fun teardownLiveViewLocal() {
        liveViewReceiver?.stop()
        liveViewReceiver = null
        pendingLiveViewOffer = null
        activeLiveViewConfig = null
        _state.update { it.copy(activeLiveViewStreamID = null, liveViewStats = LiveViewStats()) }
    }

    // MARK: - Remote Screen Capture

    fun requestScreenCapture(displayID: Long? = null) {
        if (!_state.value.isConnected || !_state.value.supportsScreenCapture) {
            showToast("当前电脑端未启用远程截屏")
            return
        }
        captureGeneration += 1L
        pendingCaptureRequestGen = captureGeneration
        pendingCaptureCommit.clear()
        _state.update { it.copy(captureState = CaptureUiState.Loading, captureCommitBusy = false, captureNotice = null) }
        send(
            PadCommand.ScreenCaptureRequest(
                requestID = UUID.randomUUID().toString().uppercase(),
                displayID = displayID,
                requestPermissionPrompt = true
            )
        )
    }

    fun commitScreenCapture(
        captureID: String,
        cropRect: PadNormalizedRect,
        annotations: List<PadCaptureAnnotation>,
        action: PadCaptureAction,
        onResult: (PadCommand.ScreenCaptureCommitResult) -> Unit
    ) {
        val reqID = UUID.randomUUID().toString().uppercase()
        val commitGen = captureGeneration
        _state.update { it.copy(captureCommitBusy = true, captureNotice = null) }
        pendingCaptureCommit[reqID] = { result ->
            if (captureGeneration == commitGen) {
                _state.update {
                    it.copy(
                        captureCommitBusy = false,
                        captureNotice = if (result.ok) (result.message ?: "操作成功") else (result.message ?: "操作失败")
                    )
                }
                haptics.play(if (result.ok) HapticEngine.Style.SUCCESS else HapticEngine.Style.ERROR)
                onResult(result)
            }
        }
        val sent = send(
            PadCommand.ScreenCaptureCommit(
                requestID = reqID,
                captureID = captureID,
                cropRect = cropRect.clamped(),
                annotations = annotations,
                action = action,
                targetBundleID = _state.value.hostFrontmostBundleID
            )
        )
        if (!sent) {
            pendingCaptureCommit.remove(reqID)?.invoke(
                PadCommand.ScreenCaptureCommitResult(reqID, false, "发送截屏提交失败（标注可能过多或连接已断开）")
            )
            return
        }
        scope.launch {
            delay(15_000L)
            pendingCaptureCommit.remove(reqID)?.invoke(
                PadCommand.ScreenCaptureCommitResult(reqID, false, "等待电脑响应超时，请重试")
            )
        }
    }

    fun cancelScreenCapture() {
        captureGeneration += 1L
        pendingCaptureRequestGen = null
        pendingCaptureCommit.clear()
        val frame = (_state.value.captureState as? CaptureUiState.Ready)?.frame
        if (frame != null) {
            send(PadCommand.ScreenCaptureCancel(frame.captureID))
        }
        _state.update { it.copy(captureState = CaptureUiState.Idle, captureCommitBusy = false, captureNotice = null) }
    }

    // MARK: - Helpers

    fun showToast(message: String) {
        toastClearJob?.cancel()
        _state.update { it.copy(statusToast = message) }
        toastClearJob = scope.launch {
            delay(2_400L)
            _state.update { if (it.statusToast == message) it.copy(statusToast = null) else it }
        }
    }

    private fun acquireWifiLock() {
        if (wifiLock?.isHeld == true) return
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            WifiManager.WIFI_MODE_FULL_LOW_LATENCY
        } else {
            @Suppress("DEPRECATION")
            WifiManager.WIFI_MODE_FULL_HIGH_PERF
        }
        try {
            wifiLock = wifiManager.createWifiLock(mode, "yunpad-lowlatency").apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseWifiLock() {
        try {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: Throwable) {
        }
        wifiLock = null
    }
}
