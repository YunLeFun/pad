package `fun`.yunle.pad.transport

import `fun`.yunle.pad.protocol.PadMotionSnapshot
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * 80-byte authenticated UDP motion packet matching Swift `MotionWire`.
 * Layout: 6 big-endian 64-bit words (48B) + 32B HMAC-SHA256 tag.
 */
class MotionWire(key: ByteArray) {
    private val keySpec = SecretKeySpec(key, "HmacSHA256")

    fun encode(sample: PadMotionSnapshot): ByteArray {
        val out = ByteArray(PACKET_LENGTH)
        val buf = ByteBuffer.wrap(out).order(ByteOrder.BIG_ENDIAN)
        buf.putLong(sample.epoch)
        buf.putLong(sample.sequence)
        buf.putLong(sample.x.toRawBits())
        buf.putLong(sample.y.toRawBits())
        buf.putLong(sample.scrollX.toRawBits())
        buf.putLong(sample.scrollY.toRawBits())
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(keySpec)
        mac.update(out, 0, 48)
        val tag = mac.doFinal()
        System.arraycopy(tag, 0, out, 48, 32)
        return out
    }

    fun decode(data: ByteArray, length: Int = data.size): PadMotionSnapshot? {
        if (length != PACKET_LENGTH) return null
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(keySpec)
        mac.update(data, 0, 48)
        val expectedTag = mac.doFinal()
        val actualTag = data.copyOfRange(48, 80)
        if (!MessageDigest.isEqual(expectedTag, actualTag)) return null
        val buf = ByteBuffer.wrap(data, 0, 48).order(ByteOrder.BIG_ENDIAN)
        val snapshot = PadMotionSnapshot(
            epoch = buf.long,
            sequence = buf.long,
            x = Double.fromBits(buf.long),
            y = Double.fromBits(buf.long),
            scrollX = Double.fromBits(buf.long),
            scrollY = Double.fromBits(buf.long)
        )
        return if (snapshot.valid) snapshot else null
    }

    companion object {
        const val PACKET_LENGTH = 80
        private val random = SecureRandom()
        fun newKey(): ByteArray = ByteArray(32).also { random.nextBytes(it) }
    }
}
