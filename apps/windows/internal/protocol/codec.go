package protocol

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
)

var ErrFrameTooLarge = errors.New("frame exceeds maxFrameSize")

// RawCommand wraps a single Swift Codable enum JSON object: `{"caseName": {...}}`.
type RawCommand struct {
	Name string
	Body json.RawMessage
}

func EncodePayload(name string, body any) ([]byte, error) {
	var m map[string]any
	if body == nil {
		m = map[string]any{name: map[string]any{}}
	} else {
		m = map[string]any{name: body}
	}
	payload, err := json.Marshal(m)
	if err != nil {
		return nil, err
	}
	if len(payload) > MaxFrameSize {
		return nil, fmt.Errorf("%w: %d > %d", ErrFrameTooLarge, len(payload), MaxFrameSize)
	}
	return payload, nil
}

func EncodeSingleArgPayload(name string, value any) ([]byte, error) {
	return EncodePayload(name, map[string]any{"_0": value})
}

func WrapFrame(payload []byte) []byte {
	frame := make([]byte, 4+len(payload))
	binary.BigEndian.PutUint32(frame[:4], uint32(len(payload)))
	copy(frame[4:], payload)
	return frame
}

func EncodeFrame(name string, body any) ([]byte, error) {
	p, err := EncodePayload(name, body)
	if err != nil {
		return nil, err
	}
	return WrapFrame(p), nil
}

func DecodePayload(payload []byte) (RawCommand, error) {
	var m map[string]json.RawMessage
	if err := json.Unmarshal(payload, &m); err != nil {
		return RawCommand{}, err
	}
	if len(m) != 1 {
		return RawCommand{}, fmt.Errorf("expected 1 enum case key, got %d", len(m))
	}
	for k, v := range m {
		return RawCommand{Name: k, Body: v}, nil
	}
	return RawCommand{}, errors.New("empty command object")
}

// DecodeSingleArg decodes Swift's unlabeled enum wrapper `{"_0": ...}`.
func DecodeSingleArg(raw json.RawMessage, out any) error {
	var wrap struct {
		Zero json.RawMessage `json:"_0"`
	}
	if err := json.Unmarshal(raw, &wrap); err != nil {
		return err
	}
	if len(wrap.Zero) == 0 {
		return errors.New("missing _0 field")
	}
	return json.Unmarshal(wrap.Zero, out)
}

// ReadFrame reads one length-prefixed raw payload from r.
func ReadFrame(r io.Reader, maxLen int) ([]byte, error) {
	var hdr [4]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return nil, err
	}
	length := int(binary.BigEndian.Uint32(hdr[:]))
	if length < 0 || length > maxLen {
		return nil, fmt.Errorf("%w: %d > %d", ErrFrameTooLarge, length, maxLen)
	}
	buf := make([]byte, length)
	if _, err := io.ReadFull(r, buf); err != nil {
		return nil, err
	}
	return buf, nil
}
