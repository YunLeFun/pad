package crypto

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"math"

	"fun.yunle.pad/winhost/internal/protocol"
)

const MotionPacketLength = 80

// MotionWire encodes and verifies 80-byte HMAC-SHA256 authenticated UDP motion datagrams.
type MotionWire struct {
	key []byte
}

func NewMotionKey() ([]byte, error) {
	k := make([]byte, 32)
	if _, err := rand.Read(k); err != nil {
		return nil, err
	}
	return k, nil
}

func NewMotionWire(key []byte) *MotionWire {
	cp := make([]byte, len(key))
	copy(cp, key)
	return &MotionWire{key: cp}
}

func (w *MotionWire) Encode(s protocol.MotionSnapshot) []byte {
	out := make([]byte, MotionPacketLength)
	binary.BigEndian.PutUint64(out[0:8], s.Epoch)
	binary.BigEndian.PutUint64(out[8:16], s.Sequence)
	binary.BigEndian.PutUint64(out[16:24], math.Float64bits(s.X))
	binary.BigEndian.PutUint64(out[24:32], math.Float64bits(s.Y))
	binary.BigEndian.PutUint64(out[32:40], math.Float64bits(s.ScrollX))
	binary.BigEndian.PutUint64(out[40:48], math.Float64bits(s.ScrollY))
	mac := hmac.New(sha256.New, w.key)
	mac.Write(out[:48])
	copy(out[48:], mac.Sum(nil))
	return out
}

func (w *MotionWire) Decode(data []byte) (protocol.MotionSnapshot, bool) {
	if len(data) != MotionPacketLength {
		return protocol.MotionSnapshot{}, false
	}
	mac := hmac.New(sha256.New, w.key)
	mac.Write(data[:48])
	if !hmac.Equal(mac.Sum(nil), data[48:80]) {
		return protocol.MotionSnapshot{}, false
	}
	s := protocol.MotionSnapshot{
		Epoch:    binary.BigEndian.Uint64(data[0:8]),
		Sequence: binary.BigEndian.Uint64(data[8:16]),
		X:        math.Float64frombits(binary.BigEndian.Uint64(data[16:24])),
		Y:        math.Float64frombits(binary.BigEndian.Uint64(data[24:32])),
		ScrollX:  math.Float64frombits(binary.BigEndian.Uint64(data[32:40])),
		ScrollY:  math.Float64frombits(binary.BigEndian.Uint64(data[40:48])),
	}
	if !s.Valid() {
		return protocol.MotionSnapshot{}, false
	}
	return s, true
}
