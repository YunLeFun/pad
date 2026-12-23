package `fun`.yunle.pad.transport

import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import java.security.SecureRandom

/**
 * Ephemeral X25519 + HKDF-SHA256 + ChaCha20-Poly1305 channel for 48 kHz mono PCM16 phone mic audio.
 * Wire-compatible with Swift `MicrophoneWire`.
 */
class MicrophoneWire {
    private val secret = X25519PrivateKeyParameters(random)

    val publicKey: ByteArray
        get() = secret.generatePublicKey().encoded

    fun channel(peerPublicKey: ByteArray, id: String): Channel {
        if (peerPublicKey.size != 32) {
            throw ControlWireException("Invalid microphone peer key length: ${peerPublicKey.size}")
        }
        val remote = X25519PublicKeyParameters(peerPublicKey, 0)
        val shared = ByteArray(32)
        secret.generateSecret(remote, shared, 0)
        val key = ControlHandshake.hkdfSha256(
            ikm = shared,
            salt = id.uppercase().toByteArray(Charsets.UTF_8),
            info = "yunpad.mic.v1".toByteArray(Charsets.UTF_8),
            length = 32
        )
        return Channel(key)
    }

    class Channel internal constructor(private val key: ByteArray) {
        private var sequence: Long = 0L

        private fun aad(): ByteArray {
            val out = ByteArray(8)
            for (i in 0 until 8) {
                out[i] = ((sequence ushr (56 - i * 8)) and 0xFFL).toByte()
            }
            return out
        }

        @Synchronized
        fun seal(pcm: ByteArray): ByteArray {
            val nonce = ByteArray(12).also { random.nextBytes(it) }
            val cipher = ChaCha20Poly1305()
            cipher.init(true, AEADParameters(KeyParameter(key), 128, nonce, aad()))
            val body = ByteArray(cipher.getOutputSize(pcm.size))
            var len = cipher.processBytes(pcm, 0, pcm.size, body, 0)
            len += cipher.doFinal(body, len)
            val combined = ByteArray(12 + len)
            System.arraycopy(nonce, 0, combined, 0, 12)
            System.arraycopy(body, 0, combined, 12, len)
            sequence += 1L
            return combined
        }

        @Synchronized
        fun open(packet: ByteArray): ByteArray {
            if (packet.size !in 30..32796 || packet.size % 2 != 0) {
                throw ControlWireException("Invalid microphone packet size: ${packet.size}")
            }
            val nonce = packet.copyOfRange(0, 12)
            val cipher = ChaCha20Poly1305()
            cipher.init(false, AEADParameters(KeyParameter(key), 128, nonce, aad()))
            val bodyLen = packet.size - 12
            val pcm = ByteArray(cipher.getOutputSize(bodyLen))
            var len = cipher.processBytes(packet, 12, bodyLen, pcm, 0)
            len += cipher.doFinal(pcm, len)
            sequence += 1L
            return if (len == pcm.size) pcm else pcm.copyOf(len)
        }
    }

    companion object {
        private val random = SecureRandom()
    }
}
