package `fun`.yunle.pad.transport

import `fun`.yunle.pad.protocol.PadCommand
import `fun`.yunle.pad.protocol.PadKeyCode
import `fun`.yunle.pad.protocol.PadModifierFlags
import `fun`.yunle.pad.protocol.PadMotionSnapshot
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

class TransportWireTest {
    @Test
    fun controlIdentityAndHandshakeEncryptBidirectionally() {
        val identity = ControlIdentity.generate()
        val restored = ControlIdentity.fromRawRepresentation(identity.rawRepresentation)
        assertArrayEquals(identity.publicKey, restored.publicKey)

        val clientHs = ControlHandshake()
        val serverHs = ControlHandshake()
        val challenge = ControlHandshake.randomChallenge()
        val clientID = UUID.randomUUID().toString().uppercase()

        val transcript = ControlHandshake.authTranscript(clientID, clientHs.publicKey, serverHs.publicKey, challenge)
        val sig = identity.sign(transcript)
        assertTrue(ControlIdentity.verify(sig, transcript, identity.publicKey))
        assertFalse(ControlIdentity.verify(sig, transcript + byteArrayOf(1), identity.publicKey))

        val clientChannel = clientHs.deriveChannel(serverHs.publicKey, challenge, isServer = false)
        val serverChannel = serverHs.deriveChannel(clientHs.publicKey, challenge, isServer = true)

        val cmd = PadCommand.KeyTap(PadKeyCode.F6, PadModifierFlags.NONE, false)
        val frame = clientChannel.sealFrame(cmd)
        val body = frame.copyOfRange(4, frame.size)
        assertEquals(cmd, serverChannel.openPayload(body))

        val reply = PadCommand.PasteResult("req-1", true, null)
        val sFrame = serverChannel.sealFrame(reply)
        assertEquals(reply, clientChannel.openPayload(sFrame.copyOfRange(4, sFrame.size)))
    }

    @Test(expected = ControlWireException::class)
    fun controlChannelRejectsReplayedFrame() {
        val clientHs = ControlHandshake()
        val serverHs = ControlHandshake()
        val challenge = ControlHandshake.randomChallenge()
        val c = clientHs.deriveChannel(serverHs.publicKey, challenge, isServer = false)
        val s = serverHs.deriveChannel(clientHs.publicKey, challenge, isServer = true)

        val frame = c.sealFrame(PadCommand.SleepDisplay)
        val body = frame.copyOfRange(4, frame.size)
        s.openPayload(body)
        s.openPayload(body) // Must reject reused nonce!
    }

    @Test
    fun motionWireRoundTripAndTamperRejection() {
        val wire = MotionWire(MotionWire.newKey())
        val sample = PadMotionSnapshot(epoch = 3L, sequence = 42L, x = 123.5, y = -45.25, scrollX = 0.0, scrollY = 18.0)
        val packet = wire.encode(sample)
        assertEquals(MotionWire.PACKET_LENGTH, packet.size)
        assertEquals(sample, wire.decode(packet))

        val tampered = packet.copyOf()
        tampered[20] = (tampered[20].toInt() xor 0xFF).toByte()
        assertNull(wire.decode(tampered))
    }

    @Test
    fun liveViewWireHandshakeEncryptionAndAnnexB() {
        val key = ByteArray(32) { (it + 1).toByte() }
        val wire = LiveViewWire(key)
        val hs = wire.makeAuthHandshake("stream-1")
        assertEquals(LiveViewWire.HANDSHAKE_LENGTH, hs.size)
        assertTrue(wire.verifyAuthHandshake(hs, "stream-1"))
        assertFalse(wire.verifyAuthHandshake(hs, "stream-2"))

        val params = LiveViewH264ParameterSets(
            sps = listOf(byteArrayOf(0x67, 0x42, 0x00, 0x1F)),
            pps = listOf(byteArrayOf(0x68, 0xCE.toByte(), 0x3C, 0x80.toByte()))
        )
        val decodedParams = LiveViewH264ParameterSets.decode(params.encode())
        assertNotNull(decodedParams)
        assertEquals(params, decodedParams)
        assertEquals(params.hashCode(), decodedParams!!.hashCode())
        assertArrayEquals(params.sps[0], decodedParams.sps[0])
        assertArrayEquals(params.pps[0], decodedParams.pps[0])

        val avcc = byteArrayOf(0, 0, 0, 3, 0x65, 0x88.toByte(), 0x80.toByte())
        val annexB = LiveViewH264ParameterSets.avccToAnnexB(avcc, prefixParameterSets = params)
        assertArrayEquals(
            byteArrayOf(
                0, 0, 0, 1, 0x67, 0x42, 0x00, 0x1F,
                0, 0, 0, 1, 0x68, 0xCE.toByte(), 0x3C, 0x80.toByte(),
                0, 0, 0, 1, 0x65, 0x88.toByte(), 0x80.toByte()
            ),
            annexB
        )

        val pkt = LiveViewPacket(LiveViewPacketKind.H264_VIDEO_FRAME, true, 1280, 720, 7L, 123456L, avcc)
        val frame = wire.encodeFrame(pkt)
        val buffer = LiveViewStreamBuffer(wire)
        val out = mutableListOf<LiveViewPacket>()
        for (b in frame) {
            out.addAll(buffer.append(byteArrayOf(b)))
        }
        assertEquals(listOf(pkt), out)
    }

    @Test
    fun microphoneWireRoundTrip() {
        val a = MicrophoneWire()
        val b = MicrophoneWire()
        val id = UUID.randomUUID().toString().uppercase()
        val ca = a.channel(b.publicKey, id)
        val cb = b.channel(a.publicKey, id)
        val pcm = ByteArray(1920) { (it % 127).toByte() }
        val sealed = ca.seal(pcm)
        assertArrayEquals(pcm, cb.open(sealed))
    }
}
