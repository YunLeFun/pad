package `fun`.yunle.pad.client

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.view.Surface
import `fun`.yunle.pad.transport.LiveViewH264ParameterSets
import `fun`.yunle.pad.transport.LiveViewPacket
import `fun`.yunle.pad.transport.LiveViewPacketKind
import `fun`.yunle.pad.transport.LiveViewStreamBuffer
import `fun`.yunle.pad.transport.LiveViewWire
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.InputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer

data class LiveViewStats(
    val fps: Double = 0.0,
    val bitrateKbps: Double = 0.0,
    val pixelWidth: Int = 0,
    val pixelHeight: Int = 0
)

/**
 * Dedicated encrypted TCP receiver that decodes H.264 AVCC packets directly into a SurfaceView
 * using Android hardware `MediaCodec` with low-latency output.
 */
class LiveViewReceiver(
    val streamID: String,
    private val host: String,
    private val port: Int,
    key: ByteArray,
    private val surface: Surface,
    private val scope: CoroutineScope,
    private val onFirstFrameReady: () -> Unit,
    private val onRequestKeyframe: () -> Unit,
    private val onStats: (LiveViewStats) -> Unit,
    private val onDisconnect: (String?) -> Unit
) {
    private val wire = LiveViewWire(key)
    private val streamBuffer = LiveViewStreamBuffer(wire)
    private var socket: Socket? = null
    private var codec: MediaCodec? = null
    private var parameterSets: LiveViewH264ParameterSets? = null
    private var configuredWidth = 0
    private var configuredHeight = 0
    private var awaitingKeyframe = true
    private var firstFrameDelivered = false
    private var lastKeyframeRequestMs = 0L

    private var windowStartMs = System.currentTimeMillis()
    private var windowFrames = 0
    private var windowBytes = 0

    @Volatile private var stopped = false
    private var job: Job? = null
    private var outputDrainJob: Job? = null

    fun start() {
        job = scope.launch(Dispatchers.IO) {
            try {
                val sock = Socket()
                sock.tcpNoDelay = true
                sock.trafficClass = 0x80 // Interactive video hint
                sock.connect(InetSocketAddress(host, port), 8_000)
                socket = sock

                val out = sock.getOutputStream()
                out.write(wire.makeAuthHandshake(streamID))
                out.flush()

                val input: InputStream = sock.getInputStream()
                val readBuf = ByteArray(128 * 1024)
                while (isActive && !stopped) {
                    val count = input.read(readBuf)
                    if (count < 0) {
                        handleDisconnect(null)
                        break
                    }
                    if (count == 0) continue
                    val packets = streamBuffer.append(readBuf, 0, count)
                    for (packet in packets) {
                        if (stopped) break
                        handlePacket(packet)
                    }
                }
            } catch (e: Throwable) {
                if (!stopped) {
                    handleDisconnect("画面连接中断：${e.message ?: "网络异常"}")
                }
            } finally {
                releaseResources()
            }
        }
    }

    fun stop() {
        if (stopped) return
        stopped = true
        job?.cancel()
        releaseResources()
    }

    private fun handleDisconnect(message: String?) {
        if (stopped) return
        stopped = true
        onDisconnect(message)
    }

    private fun handlePacket(packet: LiveViewPacket) {
        when (packet.kind) {
            LiveViewPacketKind.H264_CONFIG -> {
                val decoded = LiveViewH264ParameterSets.decode(packet.payload) ?: return
                val changed = parameterSets != decoded ||
                    configuredWidth != packet.width || configuredHeight != packet.height
                parameterSets = decoded
                if (changed || codec == null) {
                    configureDecoder(decoded, packet.width, packet.height)
                    awaitingKeyframe = true
                }
            }
            LiveViewPacketKind.H264_VIDEO_FRAME -> {
                val params = parameterSets
                if (params == null || codec == null) {
                    awaitingKeyframe = true
                    requestKeyframeDebounced()
                    return
                }
                if (awaitingKeyframe && !packet.isKeyframe) {
                    requestKeyframeDebounced()
                    return
                }
                if (packet.isKeyframe) {
                    awaitingKeyframe = false
                }
                val annexB = LiveViewH264ParameterSets.avccToAnnexB(
                    avcc = packet.payload,
                    prefixParameterSets = if (packet.isKeyframe) params else null
                )
                decodeFrame(annexB, packet.timestampUs, packet.isKeyframe, packet.width, packet.height)
                recordStats(packet.payload.size, packet.width, packet.height)
            }
        }
    }

    private fun configureDecoder(params: LiveViewH264ParameterSets, width: Int, height: Int) {
        releaseCodec()
        if (!surface.isValid) return
        try {
            val w = maxOf(width, 2)
            val h = maxOf(height, 2)
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                setByteBuffer("csd-0", ByteBuffer.wrap(params.toAnnexB(includeSps = true, includePps = false)))
                setByteBuffer("csd-1", ByteBuffer.wrap(params.toAnnexB(includeSps = false, includePps = true)))
                setInteger(MediaFormat.KEY_PRIORITY, 0) // Realtime
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                }
            }
            val decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            decoder.configure(format, surface, null, 0)
            decoder.start()
            codec = decoder
            configuredWidth = w
            configuredHeight = h
            startOutputDrain(decoder)
        } catch (e: Throwable) {
            releaseCodec()
            handleDisconnect("硬件视频解码初始化失败：${e.message}")
        }
    }

    private fun startOutputDrain(decoder: MediaCodec) {
        outputDrainJob?.cancel()
        outputDrainJob = scope.launch(Dispatchers.IO) {
            val outInfo = MediaCodec.BufferInfo()
            while (isActive && !stopped && codec === decoder) {
                try {
                    val outIdx = decoder.dequeueOutputBuffer(outInfo, 20_000L)
                    when {
                        outIdx >= 0 -> {
                            decoder.releaseOutputBuffer(outIdx, true)
                            if (!firstFrameDelivered) {
                                firstFrameDelivered = true
                                onFirstFrameReady()
                            }
                        }
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED ||
                            outIdx == MediaCodec.INFO_TRY_AGAIN_LATER -> Unit
                        else -> Unit
                    }
                } catch (_: IllegalStateException) {
                    break
                } catch (_: Throwable) {
                    if (!stopped) {
                        awaitingKeyframe = true
                        requestKeyframeDebounced()
                    }
                    break
                }
            }
        }
    }

    private fun decodeFrame(
        annexB: ByteArray,
        timestampUs: Long,
        isKeyframe: Boolean,
        width: Int,
        height: Int
    ) {
        val decoder = codec ?: return
        try {
            val inIdx = decoder.dequeueInputBuffer(10_000L)
            if (inIdx >= 0) {
                val inputBuf = decoder.getInputBuffer(inIdx)
                if (inputBuf != null && inputBuf.capacity() >= annexB.size) {
                    inputBuf.clear()
                    inputBuf.put(annexB)
                    val flags = if (isKeyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                    decoder.queueInputBuffer(inIdx, 0, annexB.size, timestampUs, flags)
                } else {
                    decoder.queueInputBuffer(inIdx, 0, 0, 0L, 0)
                    awaitingKeyframe = true
                    requestKeyframeDebounced()
                }
            } else {
                awaitingKeyframe = true
                requestKeyframeDebounced()
            }

            configuredWidth = width
            configuredHeight = height
        } catch (_: Throwable) {
            awaitingKeyframe = true
            requestKeyframeDebounced()
        }
    }

    private fun requestKeyframeDebounced() {
        val now = System.currentTimeMillis()
        if (now - lastKeyframeRequestMs < 500L) return
        lastKeyframeRequestMs = now
        onRequestKeyframe()
    }

    private fun recordStats(byteCount: Int, width: Int, height: Int) {
        windowFrames += 1
        windowBytes += byteCount
        val now = System.currentTimeMillis()
        val elapsedMs = now - windowStartMs
        if (elapsedMs < 1_000L) return
        val elapsedSec = elapsedMs / 1000.0
        onStats(
            LiveViewStats(
                fps = windowFrames / elapsedSec,
                bitrateKbps = (windowBytes * 8.0 / 1000.0) / elapsedSec,
                pixelWidth = width,
                pixelHeight = height
            )
        )
        windowStartMs = now
        windowFrames = 0
        windowBytes = 0
    }

    private fun releaseCodec() {
        outputDrainJob?.cancel()
        outputDrainJob = null
        codec?.let {
            try {
                it.stop()
            } catch (_: Throwable) {
            }
            try {
                it.release()
            } catch (_: Throwable) {
            }
        }
        codec = null
    }

    private fun releaseResources() {
        releaseCodec()
        try {
            socket?.close()
        } catch (_: Throwable) {
        }
        socket = null
    }
}
