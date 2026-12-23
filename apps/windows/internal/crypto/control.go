package crypto

import (
	"bytes"
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"math"
	"sync"

	"fun.yunle.pad/winhost/internal/protocol"
	"golang.org/x/crypto/chacha20poly1305"
)

const ControlOverheadBytes = 28 // 12-byte nonce + 16-byte Poly1305 tag

var (
	ErrInvalidKeyLength       = errors.New("invalid key length")
	ErrInvalidChallengeLength = errors.New("invalid challenge length")
	ErrCounterExhausted       = errors.New("nonce counter exhausted")
	ErrAuthFailed             = errors.New("authentication failed")
)

// ControlHandshake performs X25519 ECDH and derives directional ChaCha20-Poly1305 keys.
type ControlHandshake struct {
	priv *ecdh.PrivateKey
}

func NewControlHandshake() (*ControlHandshake, error) {
	priv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	return &ControlHandshake{priv: priv}, nil
}

func (h *ControlHandshake) PublicKey() []byte {
	return h.priv.PublicKey().Bytes()
}

func RandomChallenge() ([]byte, error) {
	c := make([]byte, 32)
	if _, err := rand.Read(c); err != nil {
		return nil, err
	}
	return c, nil
}

// AuthTranscript matches Swift ControlHandshake.authTranscript byte-for-byte.
func AuthTranscript(clientID string, clientEph, serverEph, challenge []byte) []byte {
	idBytes := []byte(clientID)
	buf := bytes.NewBuffer(make([]byte, 0, 21+4+len(idBytes)+len(clientEph)+len(serverEph)+len(challenge)))
	buf.WriteString("fun.yunle.pad.auth.v1")
	var lenBE [4]byte
	binary.BigEndian.PutUint32(lenBE[:], uint32(len(idBytes)))
	buf.Write(lenBE[:])
	buf.Write(idBytes)
	buf.Write(clientEph)
	buf.Write(serverEph)
	buf.Write(challenge)
	return buf.Bytes()
}

func VerifyIdentitySignature(pubKey, transcript, sig []byte) bool {
	if len(pubKey) != ed25519.PublicKeySize || len(sig) != ed25519.SignatureSize {
		return false
	}
	return ed25519.Verify(ed25519.PublicKey(pubKey), transcript, sig)
}

func (h *ControlHandshake) DeriveChannel(peerEph, challenge []byte, isServer bool) (*ControlChannel, error) {
	if len(peerEph) != 32 {
		return nil, ErrInvalidKeyLength
	}
	if len(challenge) != 32 {
		return nil, ErrInvalidChallengeLength
	}
	peer, err := ecdh.X25519().NewPublicKey(peerEph)
	if err != nil {
		return nil, err
	}
	shared, err := h.priv.ECDH(peer)
	if err != nil {
		return nil, err
	}
	c2s, err := hkdf.Key(sha256.New, shared, challenge, "fun.yunle.pad.control.v2.c2s", 32)
	if err != nil {
		return nil, err
	}
	s2c, err := hkdf.Key(sha256.New, shared, challenge, "fun.yunle.pad.control.v2.s2c", 32)
	if err != nil {
		return nil, err
	}
	sendKey, recvKey := c2s, s2c
	if isServer {
		sendKey, recvKey = s2c, c2s
	}
	sendAEAD, err := chacha20poly1305.New(sendKey)
	if err != nil {
		return nil, err
	}
	recvAEAD, err := chacha20poly1305.New(recvKey)
	if err != nil {
		return nil, err
	}
	return &ControlChannel{
		sendAEAD: sendAEAD,
		recvAEAD: recvAEAD,
	}, nil
}

// ControlChannel encrypts and authenticates framed JSON payloads with strict monotonic nonces.
type ControlChannel struct {
	mu          sync.Mutex
	sendAEAD    cipherAEAD
	recvAEAD    cipherAEAD
	sendCounter uint64
	recvCounter uint64
}

type cipherAEAD interface {
	Seal(dst, nonce, plaintext, additionalData []byte) []byte
	Open(dst, nonce, ciphertext, additionalData []byte) ([]byte, error)
}

func nonceAndAAD(counter uint64) (nonce [12]byte, aad [8]byte) {
	binary.BigEndian.PutUint64(aad[:], counter)
	copy(nonce[4:], aad[:])
	return nonce, aad
}

func (c *ControlChannel) SealFrame(plaintext []byte) ([]byte, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.sendCounter == math.MaxUint64 {
		return nil, ErrCounterExhausted
	}
	if len(plaintext) > protocol.MaxFrameSize {
		return nil, fmt.Errorf("%w: %d", protocol.ErrFrameTooLarge, len(plaintext))
	}
	nonce, aad := nonceAndAAD(c.sendCounter)
	sealed := c.sendAEAD.Seal(nonce[:], nonce[:], plaintext, aad[:])
	c.sendCounter++
	return protocol.WrapFrame(sealed), nil
}

func (c *ControlChannel) OpenPayload(sealedBody []byte) ([]byte, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.recvCounter == math.MaxUint64 {
		return nil, ErrCounterExhausted
	}
	maxSealed := protocol.MaxFrameSize + ControlOverheadBytes
	if len(sealedBody) < ControlOverheadBytes || len(sealedBody) > maxSealed {
		return nil, ErrAuthFailed
	}
	nonce, aad := nonceAndAAD(c.recvCounter)
	if !bytes.Equal(sealedBody[:12], nonce[:]) {
		return nil, ErrAuthFailed
	}
	pt, err := c.recvAEAD.Open(nil, nonce[:], sealedBody[12:], aad[:])
	if err != nil {
		return nil, ErrAuthFailed
	}
	c.recvCounter++
	return pt, nil
}
