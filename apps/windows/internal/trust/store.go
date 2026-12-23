package trust

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
)

type Device struct {
	ClientID  string `json:"clientID"`
	Name      string `json:"name"`
	PublicKey []byte `json:"publicKey,omitempty"`
}

type fileData struct {
	HostID  string            `json:"hostID"`
	Port    uint16            `json:"port,omitempty"`
	Devices map[string]Device `json:"devices"`
}

// Store persists the Windows host installation UUID and paired client identities.
type Store struct {
	mu   sync.Mutex
	path string
	data fileData
}

func DefaultPath() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "YunPadWin", "trusted.json"), nil
}

func Open(path string) (*Store, error) {
	s := &Store{
		path: path,
		data: fileData{Devices: make(map[string]Device)},
	}
	raw, err := os.ReadFile(path)
	if err == nil {
		_ = json.Unmarshal(raw, &s.data)
		if s.data.Devices == nil {
			s.data.Devices = make(map[string]Device)
		}
	}
	if s.data.HostID == "" {
		s.data.HostID = newUUID()
		if err := s.saveLocked(); err != nil {
			return nil, err
		}
	}
	return s, nil
}

func (s *Store) HostID() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.data.HostID
}

func (s *Store) SavedPort() uint16 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.data.Port
}

func (s *Store) SavePort(port uint16) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.data.Port == port {
		return nil
	}
	prev := s.data.Port
	s.data.Port = port
	if err := s.saveLocked(); err != nil {
		s.data.Port = prev
		return err
	}
	return nil
}

func (s *Store) Get(clientID string) (Device, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d, ok := s.data.Devices[clientID]
	return d, ok
}

// VerifyOrTrust checks an existing device's pinned public key or stores it on approval.
func (s *Store) IsTrustedMatch(clientID string, pubKey []byte) (trusted bool, mismatch bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d, ok := s.data.Devices[clientID]
	if !ok {
		return false, false
	}
	if len(d.PublicKey) > 0 {
		if !bytes.Equal(d.PublicKey, pubKey) {
			return false, true
		}
	}
	return true, false
}

func (s *Store) Trust(clientID, name string, pubKey []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, hadPrev := s.data.Devices[clientID]
	cp := make([]byte, len(pubKey))
	copy(cp, pubKey)
	s.data.Devices[clientID] = Device{
		ClientID:  clientID,
		Name:      name,
		PublicKey: cp,
	}
	if err := s.saveLocked(); err != nil {
		if hadPrev {
			s.data.Devices[clientID] = prev
		} else {
			delete(s.data.Devices, clientID)
		}
		return err
	}
	return nil
}

func (s *Store) Clear() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev := s.data.Devices
	s.data.Devices = make(map[string]Device)
	if err := s.saveLocked(); err != nil {
		s.data.Devices = prev
		return err
	}
	return nil
}

func (s *Store) Count() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.data.Devices)
}

func (s *Store) List() []Device {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]Device, 0, len(s.data.Devices))
	for _, d := range s.data.Devices {
		out = append(out, d)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Name != out[j].Name {
			return out[i].Name < out[j].Name
		}
		return out[i].ClientID < out[j].ClientID
	})
	return out
}

func (s *Store) Remove(clientID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, ok := s.data.Devices[clientID]
	if !ok {
		return nil
	}
	delete(s.data.Devices, clientID)
	if err := s.saveLocked(); err != nil {
		s.data.Devices[clientID] = prev
		return err
	}
	return nil
}

func (s *Store) saveLocked() error {
	if s.path == "" {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(s.path), 0o700); err != nil {
		return err
	}
	b, err := json.MarshalIndent(s.data, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(s.path, b, 0o600)
}

func newUUID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%08X-%04X-%04X-%04X-%012X",
		b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}
