package `fun`.yunle.pad.transport

import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadFrameCodec
import `fun`.yunle.pad.protocol.PadServiceConstants
import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import java.io.ByteArrayOutputStream
import java.security.SecureRandom

class ControlWireException(message: String, cause: Throwable? = null) : RuntimeException(message, cause)

/**
 * Long-term Ed25519 signing identity proving a paired client owns its `clientID`.
 * Wire-compatible with Apple CryptoKit `Curve25519.Signing`.
 */
class ControlIdentity private constructor(private val privateKey: Ed25519PrivateKeyParameters) {
    val rawRepresentation: ByteArray
        get() = privateKey.encoded

    val publicKey: ByteArray
        get() = privateKey.generatePublicKey().encoded

    fun sign(transcript: ByteArray): ByteArray {
        val signer = Ed25519Signer()
        signer.init(true, privateKey)
        signer.update(transcript, 0, transcript.size)
        return signer.generateSignature()
    }

    companion object {
        private val random = SecureRandom()

        fun generate(): ControlIdentity = ControlIdentity(Ed25519PrivateKeyParameters(random))

        fun fromRawRepresentation(raw: ByteArray): ControlIdentity {
            if (raw.size != 32) throw ControlWireException("Invalid Ed25519 key length: ${raw.size}")
            return ControlIdentity(Ed25519PrivateKeyParameters(raw, 0))
        }

        fun verify(signature: ByteArray, transcript: ByteArray, publicKey: ByteArray): Boolean {
            if (publicKey.size != 32 || signature.size != 64) return false
            return try {
                val verifier = Ed25519Signer()
                verifier.init(false, Ed25519PublicKeyParameters(publicKey, 0))
                verifier.update(transcript, 0, transcript.size)
                verifier.verifySignature(signature)
            } catch (_: Throwable) {
                false
            }
        }
    }
}

/**
 * Ephemeral X25519 handshake deriving directional ChaCha20-Poly1305 control-channel keys.
 * Wire-compatible with Swift `ControlHandshake`.
 */
class ControlHandshake {
    private val ephemeral = X25519PrivateKeyParameters(random)

    val publicKey: ByteArray
        get() = ephemeral.generatePublicKey().encoded

    fun deriveChannel(
        peerEphemeralPublicKey: ByteArray,
        challenge: ByteArray,
        isServer: Boolean = false
    ): ControlChannel {
        if (peerEphemeralPublicKey.size != 32) {
            throw ControlWireException("Invalid X25519 peer key length: ${peerEphemeralPublicKey.size}")
        }
        if (challenge.size != 32) {
            throw ControlWireException("Invalid challenge length: ${challenge.size}")
        }
        val remote = X25519PublicKeyParameters(peerEphemeralPublicKey, 0)
        val shared = ByteArray(32)
        ephemeral.generateSecret(remote, shared, 0)

        val c2s = hkdfSha256(shared, challenge, "fun.yunle.pad.control.v2.c2s".toByteArray(Charsets.UTF_8), 32)
        val s2c = hkdfSha256(shared, challenge, "fun.yunle.pad.control.v2.s2c".toByteArray(Charsets.UTF_8), 32)
        return if (isServer) {
            ControlChannel(sendKey = s2c, receiveKey = c2s)
        } else {
            ControlChannel(sendKey = c2s, receiveKey = s2c)
        }
    }

    companion object {
        private val random = SecureRandom()

        fun randomChallenge(): ByteArray = ByteArray(32).also { random.nextBytes(it) }

        fun authTranscript(
            clientID: String,
            clientEphemeralPublicKey: ByteArray,
            serverEphemeralPublicKey: ByteArray,
            challenge: ByteArray
        ): ByteArray {
            val idBytes = clientID.toByteArray(Charsets.UTF_8)
            val len = idBytes.size
            val out = ByteArrayOutputStream(21 + 4 + idBytes.size + 96)
            out.write("fun.yunle.pad.auth.v1".toByteArray(Charsets.UTF_8))
            out.write((len ushr 24) and 0xFF)
            out.write((len ushr 16) and 0xFF)
            out.write((len ushr 8) and 0xFF)
            out.write(len and 0xFF)
            out.write(idBytes)
            out.write(clientEphemeralPublicKey)
            out.write(serverEphemeralPublicKey)
            out.write(challenge)
            return out.toByteArray()
        }

        internal fun hkdfSha256(ikm: ByteArray, salt: ByteArray, info: ByteArray, length: Int): ByteArray {
            val hkdf = HKDFBytesGenerator(SHA256Digest())
            hkdf.init(HKDFParameters(ikm, salt, info))
            val out = ByteArray(length)
            hkdf.generateBytes(out, 0, length)
            return out
        }
    }
}

/**
 * Ordered AEAD framing channel over TCP using directional keys and strict monotonic nonces.
 * Format: `[4B BE length][12B nonce][ciphertext][16B Poly1305 tag]`.
 */
class ControlChannel internal constructor(
    private val sendKey: ByteArray,
    private val receiveKey: ByteArray
) {
    private var sendCounter: Long = 0L
    private var receiveCounter: Long = 0L

    @Synchronized
    fun sealFrame(command: PadCommand): ByteArray {
        if (sendCounter.toULong() >= ULong.MAX_VALUE) {
            throw ControlWireException("Send nonce counter exhausted")
        }
        val plaintext = PadFrameCodec.encodePayload(command)
        val (nonce, aad) = nonceAndAad(sendCounter)
        val cipher = ChaCha20Poly1305()
        cipher.init(true, AEADParameters(KeyParameter(sendKey), 128, nonce, aad))
        val ciphertextAndTag = ByteArray(cipher.getOutputSize(plaintext.size))
        var len = cipher.processBytes(plaintext, 0, plaintext.size, ciphertextAndTag, 0)
        len += cipher.doFinal(ciphertextAndTag, len)

        val combinedLen = 12 + len
        val frame = ByteArray(4 + combinedLen)
        frame[0] = ((combinedLen ushr 24) and 0xFF).toByte()
        frame[1] = ((combinedLen ushr 16) and 0xFF).toByte()
        frame[2] = ((combinedLen ushr 8) and 0xFF).toByte()
        frame[3] = (combinedLen and 0xFF).toByte()
        System.arraycopy(nonce, 0, frame, 4, 12)
        System.arraycopy(ciphertextAndTag, 0, frame, 16, len)
        sendCounter += 1L
        return frame
    }

    @Synchronized
    fun openPayload(sealedBody: ByteArray): PadCommand {
        if (receiveCounter.toULong() >= ULong.MAX_VALUE) {
            throw ControlWireException("Receive nonce counter exhausted")
        }
        val maxSealedLength = PadServiceConstants.MAX_FRAME_SIZE + OVERHEAD_BYTES
        if (sealedBody.size < OVERHEAD_BYTES || sealedBody.size > maxSealedLength) {
            throw ControlWireException("Invalid sealed body length: ${sealedBody.size}")
        }
        val (expectedNonce, aad) = nonceAndAad(receiveCounter)
        for (i in 0 until 12) {
            if (sealedBody[i] != expectedNonce[i]) {
                throw ControlWireException("Nonce mismatch / replay detected")
            }
        }
        val cipher = ChaCha20Poly1305()
        cipher.init(false, AEADParameters(KeyParameter(receiveKey), 128, expectedNonce, aad))
        val cipherLen = sealedBody.size - 12
        val plaintext = ByteArray(cipher.getOutputSize(cipherLen))
        return try {
            var len = cipher.processBytes(sealedBody, 12, cipherLen, plaintext, 0)
            len += cipher.doFinal(plaintext, len)
            receiveCounter += 1L
            PadFrameCodec.decodePayload(if (len == plaintext.size) plaintext else plaintext.copyOf(len))
        } catch (e: ControlWireException) {
            throw e
        } catch (e: Throwable) {
            throw ControlWireException("AEAD authentication failed", e)
        }
    }

    private fun nonceAndAad(counter: Long): Pair<ByteArray, ByteArray> {
        val aad = ByteArray(8)
        for (i in 0 until 8) {
            aad[i] = ((counter ushr (56 - i * 8)) and 0xFFL).toByte()
        }
        val nonce = ByteArray(12)
        System.arraycopy(aad, 0, nonce, 4, 8)
        return nonce to aad
    }

    companion object {
        const val OVERHEAD_BYTES = 28 // 12B nonce + 16B Poly1305 tag
    }
}
