package `fun`.yunle.pad.transport

import `fun`.yunle.pad.protocol.PadLiveViewLimits
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

enum class LiveViewPacketKind(val rawValue: Byte) {
    H264_CONFIG(1),
    H264_VIDEO_FRAME(2);

    companion object {
        fun fromRaw(raw: Byte): LiveViewPacketKind? = entries.firstOrNull { it.rawValue == raw }
    }
}

data class LiveViewPacket(
    val kind: LiveViewPacketKind,
    val isKeyframe: Boolean,
    val width: Int,
    val height: Int,
    val sequence: Long,
    val timestampUs: Long,
    val payload: ByteArray
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is LiveViewPacket) return false
        return kind == other.kind &&
            isKeyframe == other.isKeyframe &&
            width == other.width &&
            height == other.height &&
            sequence == other.sequence &&
            timestampUs == other.timestampUs &&
            payload.contentEquals(other.payload)
    }

    override fun hashCode(): Int {
        var r = kind.hashCode()
        r = 31 * r + isKeyframe.hashCode()
        r = 31 * r + sequence.hashCode()
        r = 31 * r + payload.contentHashCode()
        return r
    }
}

class LiveViewWireException(message: String, cause: Throwable? = null) : RuntimeException(message, cause)

/**
 * Container for H.264 SPS and PPS parameter sets with Annex-B conversion helpers for Android MediaCodec.
 */
data class LiveViewH264ParameterSets(
    val sps: List<ByteArray>,
    val pps: List<ByteArray>
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is LiveViewH264ParameterSets) return false
        if (sps.size != other.sps.size || pps.size != other.pps.size) return false
        for (i in sps.indices) {
            if (!sps[i].contentEquals(other.sps[i])) return false
        }
        for (i in pps.indices) {
            if (!pps[i].contentEquals(other.pps[i])) return false
        }
        return true
    }

    override fun hashCode(): Int {
        var result = 1
        for (nal in sps) result = 31 * result + nal.contentHashCode()
        for (nal in pps) result = 31 * result + nal.contentHashCode()
        return result
    }

    fun encode(): ByteArray {
        val out = ByteArrayOutputStream()
        fun writeList(items: List<ByteArray>) {
            val count = minOf(items.size, 0xFFFF)
            out.write((count ushr 8) and 0xFF)
            out.write(count and 0xFF)
            for (item in items.take(count)) {
                val len = minOf(item.size, 0xFFFF)
                out.write((len ushr 8) and 0xFF)
                out.write(len and 0xFF)
                out.write(item, 0, len)
            }
        }
        writeList(sps)
        writeList(pps)
        return out.toByteArray()
    }

    fun toAnnexB(includeSps: Boolean = true, includePps: Boolean = true): ByteArray {
        val out = ByteArrayOutputStream()
        if (includeSps) {
            for (nal in sps) {
                out.write(ANNEX_B_START_CODE)
                out.write(nal)
            }
        }
        if (includePps) {
            for (nal in pps) {
                out.write(ANNEX_B_START_CODE)
                out.write(nal)
            }
        }
        return out.toByteArray()
    }

    companion object {
        val ANNEX_B_START_CODE = byteArrayOf(0, 0, 0, 1)

        fun decode(data: ByteArray): LiveViewH264ParameterSets? {
            var offset = 0
            fun readU16(): Int? {
                if (offset + 2 > data.size) return null
                val v = ((data[offset].toInt() and 0xFF) shl 8) or (data[offset + 1].toInt() and 0xFF)
                offset += 2
                return v
            }
            fun readList(): List<ByteArray>? {
                val count = readU16() ?: return null
                val items = ArrayList<ByteArray>(count)
                repeat(count) {
                    val len = readU16() ?: return null
                    if (len <= 0 || offset + len > data.size) return null
                    items.add(data.copyOfRange(offset, offset + len))
                    offset += len
                }
                return items
            }
            val sps = readList() ?: return null
            val pps = readList() ?: return null
            if (offset != data.size || sps.isEmpty() || pps.isEmpty()) return null
            return LiveViewH264ParameterSets(sps, pps)
        }

        /**
         * Converts AVCC length-prefixed NAL units (`[4B BE len][nal]...`) into Annex-B start-code stream.
         */
        fun avccToAnnexB(avcc: ByteArray, prefixParameterSets: LiveViewH264ParameterSets? = null): ByteArray {
            val out = ByteArrayOutputStream(avcc.size + 64)
            if (prefixParameterSets != null) {
                out.write(prefixParameterSets.toAnnexB())
            }
            var offset = 0
            while (offset + 4 <= avcc.size) {
                val nalLen = ((avcc[offset].toInt() and 0xFF) shl 24) or
                    ((avcc[offset + 1].toInt() and 0xFF) shl 16) or
                    ((avcc[offset + 2].toInt() and 0xFF) shl 8) or
                    (avcc[offset + 3].toInt() and 0xFF)
                offset += 4
                if (nalLen <= 0 || offset + nalLen > avcc.size) break
                out.write(ANNEX_B_START_CODE)
                out.write(avcc, offset, nalLen)
                offset += nalLen
            }
            return out.toByteArray()
        }
    }
}

/**
 * AES-256-GCM framing and HMAC-SHA256 handshake helper for the encrypted live-view TCP stream.
 * Wire-compatible with Swift `LiveViewWire`.
 */
class LiveViewWire(key: ByteArray) {
    private val aesKey = SecretKeySpec(key, "AES")
    private val macKey = SecretKeySpec(key, "HmacSHA256")

    fun makeAuthHandshake(streamID: String): ByteArray {
        val message = "YPLV-AUTH-v1:$streamID".toByteArray(Charsets.UTF_8)
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(macKey)
        val tag = mac.doFinal(message)
        val out = ByteArray(HANDSHAKE_LENGTH)
        System.arraycopy(HANDSHAKE_MAGIC, 0, out, 0, 4)
        System.arraycopy(tag, 0, out, 4, 32)
        return out
    }

    fun verifyAuthHandshake(data: ByteArray, streamID: String): Boolean {
        if (data.size != HANDSHAKE_LENGTH) return false
        for (i in 0 until 4) {
            if (data[i] != HANDSHAKE_MAGIC[i]) return false
        }
        val expected = makeAuthHandshake(streamID)
        return MessageDigest.isEqual(expected, data)
    }

    fun encodeFrame(packet: LiveViewPacket): ByteArray {
        val plaintext = ByteArray(PLAINTEXT_HEADER_LENGTH + packet.payload.size)
        val buf = ByteBuffer.wrap(plaintext).order(ByteOrder.BIG_ENDIAN)
        buf.put(packet.kind.rawValue)
        buf.put(if (packet.isKeyframe) KEYFRAME_FLAG else 0)
        buf.putShort(packet.width.toShort())
        buf.putShort(packet.height.toShort())
        buf.putLong(packet.sequence)
        buf.putLong(packet.timestampUs)
        System.arraycopy(packet.payload, 0, plaintext, PLAINTEXT_HEADER_LENGTH, packet.payload.size)

        val nonce = ByteArray(12).also { random.nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, aesKey, GCMParameterSpec(128, nonce))
        val sealedBody = cipher.doFinal(plaintext)
        val combinedLen = 12 + sealedBody.size
        if (combinedLen <= 0 || combinedLen > PadLiveViewLimits.MAX_PACKET_BYTES) {
            throw LiveViewWireException("Invalid packet length: $combinedLen")
        }
        val frame = ByteArray(4 + combinedLen)
        frame[0] = ((combinedLen ushr 24) and 0xFF).toByte()
        frame[1] = ((combinedLen ushr 16) and 0xFF).toByte()
        frame[2] = ((combinedLen ushr 8) and 0xFF).toByte()
        frame[3] = (combinedLen and 0xFF).toByte()
        System.arraycopy(nonce, 0, frame, 4, 12)
        System.arraycopy(sealedBody, 0, frame, 16, sealedBody.size)
        return frame
    }

    fun decodeSealedBody(sealed: ByteArray): LiveViewPacket {
        if (sealed.size <= 28 || sealed.size > PadLiveViewLimits.MAX_PACKET_BYTES) {
            throw LiveViewWireException("Invalid sealed packet length: ${sealed.size}")
        }
        val nonce = sealed.copyOfRange(0, 12)
        val plaintext = try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, aesKey, GCMParameterSpec(128, nonce))
            cipher.doFinal(sealed, 12, sealed.size - 12)
        } catch (e: Throwable) {
            throw LiveViewWireException("AES-GCM authentication failed", e)
        }
        if (plaintext.size < PLAINTEXT_HEADER_LENGTH) {
            throw LiveViewWireException("Plaintext header too short")
        }
        val buf = ByteBuffer.wrap(plaintext).order(ByteOrder.BIG_ENDIAN)
        val kindByte = buf.get()
        val kind = LiveViewPacketKind.fromRaw(kindByte)
            ?: throw LiveViewWireException("Unknown packet kind: $kindByte")
        val flags = buf.get()
        val isKeyframe = (flags.toInt() and KEYFRAME_FLAG.toInt()) != 0
        val width = buf.short.toInt() and 0xFFFF
        val height = buf.short.toInt() and 0xFFFF
        val sequence = buf.long
        val timestampUs = buf.long
        val payload = plaintext.copyOfRange(PLAINTEXT_HEADER_LENGTH, plaintext.size)
        return LiveViewPacket(kind, isKeyframe, width, height, sequence, timestampUs, payload)
    }

    companion object {
        val HANDSHAKE_MAGIC = "YPLV".toByteArray(Charsets.UTF_8)
        const val HANDSHAKE_LENGTH = 36
        const val PLAINTEXT_HEADER_LENGTH = 22
        private const val KEYFRAME_FLAG: Byte = 1
        private val random = SecureRandom()
    }
}

/**
 * Incremental TCP stream deframer that authenticates and decrypts length-prefixed live-view packets.
 */
class LiveViewStreamBuffer(private val wire: LiveViewWire) {
    private var storage = ByteArray(0)

    fun append(chunk: ByteArray, offset: Int = 0, length: Int = chunk.size): List<LiveViewPacket> {
        if (length > 0) {
            val combined = ByteArray(storage.size + length)
            System.arraycopy(storage, 0, combined, 0, storage.size)
            System.arraycopy(chunk, offset, combined, storage.size, length)
            storage = combined
        }
        val packets = mutableListOf<LiveViewPacket>()
        while (storage.size >= 4) {
            val frameLen = ((storage[0].toInt() and 0xFF) shl 24) or
                ((storage[1].toInt() and 0xFF) shl 16) or
                ((storage[2].toInt() and 0xFF) shl 8) or
                (storage[3].toInt() and 0xFF)
            if (frameLen <= 0 || frameLen > PadLiveViewLimits.MAX_PACKET_BYTES) {
                storage = ByteArray(0)
                throw LiveViewWireException("Invalid packet length: $frameLen")
            }
            val needed = 4 + frameLen
            if (storage.size < needed) break
            val body = storage.copyOfRange(4, needed)
            storage = if (storage.size == needed) ByteArray(0) else storage.copyOfRange(needed, storage.size)
            packets.add(wire.decodeSealedBody(body))
        }
        return packets
    }

    fun reset() {
        storage = ByteArray(0)
    }
}
