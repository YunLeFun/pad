package `fun`.yunle.pad.client

import `fun`.yunle.pad.input.MotionTiming
import `fun`.yunle.pad.input.MotionTimingReport
import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadFrameCodec
import `fun`.yunle.pad.protocol.PadMotionSnapshot
import `fun`.yunle.pad.transport.MotionWire
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress

/**
 * Low-latency authenticated UDP motion sender matching Swift `MotionSender`.
 * Sends cumulative 80-byte snapshots and cleanly repairs tails or falls back to TCP on stall.
 */
class MotionUdpClient(
    private val host: InetAddress,
    private val port: Int,
    key: ByteArray,
    private val scope: CoroutineScope,
    private val sendReliable: (PadCommand) -> Unit
) {
    private val wire = MotionWire(key)
    private val socket = DatagramSocket(null).apply {
        reuseAddress = true
        bind(java.net.InetSocketAddress(0))
        try {
            trafficClass = 0x10 // IPTOS_LOWDELAY
        } catch (_: Throwable) {
        }
    }
    private val lock = Any()
    private val timing = MotionTiming()

    private var sample = PadMotionSnapshot(epoch = 0L)
    private var waitingSinceNanos: Long? = null
    private var lastSendNanos: Long = System.nanoTime()
    private var repaired = false
    private var lastEchoEpoch = 0L
    private var lastEchoSeq = 0L

    @Volatile
    var active: Boolean = false
        private set

    @Volatile
    private var stopped: Boolean = false

    private var receiveJob: Job? = null
    private var timerJob: Job? = null

    fun start() {
        receiveJob = scope.launch(Dispatchers.IO) {
            val buffer = ByteArray(128)
            val packet = DatagramPacket(buffer, buffer.size)
            while (isActive && !stopped) {
                try {
                    socket.receive(packet)
                    if (packet.port != port || packet.address != host) continue
                    val echo = wire.decode(packet.data, packet.length) ?: continue
                    acknowledge(echo)
                } catch (_: Throwable) {
                    if (stopped) break
                }
            }
        }
        transmitLockedOrAsync()
    }

    fun stop() {
        if (stopped) return
        stopped = true
        active = false
        receiveJob?.cancel()
        timerJob?.cancel()
        try {
            socket.close()
        } catch (_: Throwable) {
        }
    }

    fun timingReport(): MotionTimingReport? = if (active) timing.report() else null

    fun send(command: PadCommand): Boolean {
        if (!active || stopped) return false
        val payload: ByteArray
        val epoch: Long
        val seq: Long
        val now = System.nanoTime()
        synchronized(lock) {
            if (!active || stopped) return false
            if (!sample.append(command)) return false
            repaired = false
            lastSendNanos = now
            epoch = sample.epoch
            seq = sample.sequence
            timing.sent(epoch, seq, now)
            if (waitingSinceNanos == null) waitingSinceNanos = now
            payload = wire.encode(sample)
        }
        sendDatagramAsync(payload)
        ensureTimer()
        return true
    }

    /**
     * Packs pre-command delta sync, the reliable command itself, and next epoch start
     * into one contiguous TCP frame sequence so clicks/keys never overtake motion.
     */
    fun orderedFrame(command: PadCommand, encode: (PadCommand) -> ByteArray): ByteArray {
        // Validate frame serializability & size BEFORE mutating motion epoch or channel counter.
        PadFrameCodec.encode(command)
        val syncSnapshot: PadMotionSnapshot?
        val nextEpoch: Long
        synchronized(lock) {
            if (!active || stopped) return encode(command)
            syncSnapshot = if (sample.sequence > 0L) sample.copy() else null
            waitingSinceNanos = null
            nextEpoch = sample.epoch + 1L
            sample = PadMotionSnapshot(epoch = nextEpoch)
        }
        val out = ByteArrayOutputStream()
        if (syncSnapshot != null) {
            out.write(encode(PadCommand.MotionSync(syncSnapshot)))
        }
        out.write(encode(command))
        out.write(encode(PadCommand.MotionStart(nextEpoch)))
        return out.toByteArray()
    }

    private fun transmitLockedOrAsync() {
        val payload: ByteArray
        val now = System.nanoTime()
        synchronized(lock) {
            repaired = false
            lastSendNanos = now
            timing.sent(sample.epoch, sample.sequence, now)
            if (waitingSinceNanos == null) waitingSinceNanos = now
            payload = wire.encode(sample)
        }
        sendDatagramAsync(payload)
        ensureTimer()
    }

    private fun sendDatagramAsync(payload: ByteArray) {
        scope.launch(Dispatchers.IO) {
            if (stopped) return@launch
            try {
                socket.send(DatagramPacket(payload, payload.size, host, port))
            } catch (_: Throwable) {
            }
        }
    }

    private fun ensureTimer() {
        synchronized(lock) {
            if (timerJob?.isActive == true || stopped) return
            timerJob = scope.launch(Dispatchers.IO) {
                while (isActive && !stopped) {
                    delay(40L)
                    if (!checkProgress()) break
                }
            }
        }
    }

    private fun checkProgress(): Boolean {
        val now = System.nanoTime()
        var syncToSend: PadMotionSnapshot? = null
        var udpToResend: ByteArray? = null
        var shouldStop = false
        var reprobe = false
        synchronized(lock) {
            val waitStart = waitingSinceNanos ?: run {
                timerJob = null
                return false
            }
            val waitedMs = (now - waitStart) / 1_000_000L
            val idleMs = (now - lastSendNanos) / 1_000_000L
            val expired = waitedMs >= 160L
            if (active && sample.sequence > 0L && (expired || idleMs >= 35L)) {
                timing.discard(sample.epoch, sample.sequence)
                if (!repaired) {
                    syncToSend = sample.copy()
                    repaired = true
                }
                if (!expired) {
                    udpToResend = wire.encode(sample)
                }
                lastSendNanos = now
            }
            if (expired) {
                shouldStop = true
            } else if (!active) {
                reprobe = true
                lastSendNanos = now
                udpToResend = wire.encode(sample)
            }
        }
        syncToSend?.let { sendReliable(PadCommand.MotionSync(it)) }
        udpToResend?.let { sendDatagramAsync(it) }
        if (shouldStop) {
            stop()
            return false
        }
        return true || reprobe
    }

    private fun acknowledge(echo: PadMotionSnapshot) {
        var promoteStart = false
        synchronized(lock) {
            if (!active) {
                if (echo != sample) return
                waitingSinceNanos = null
                sample = PadMotionSnapshot(epoch = 1L)
                active = true
                promoteStart = true
            } else {
                timing.received(echo.epoch, echo.sequence, System.nanoTime())
                if (echo.epoch != sample.epoch) return
                if (echo.epoch < lastEchoEpoch || (echo.epoch == lastEchoEpoch && echo.sequence <= lastEchoSeq)) return
                lastEchoEpoch = echo.epoch
                lastEchoSeq = echo.sequence
                waitingSinceNanos = if (echo == sample || sample.sequence == 0L) null else System.nanoTime()
            }
        }
        if (promoteStart) {
            android.util.Log.i("YunPad", "UDP motion channel active (port=$port)")
            sendReliable(PadCommand.MotionStart(1L))
        }
    }
}
