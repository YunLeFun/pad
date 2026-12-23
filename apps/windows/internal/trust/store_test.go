package trust

import (
	"path/filepath"
	"testing"
)

func TestStoreListRemoveAndClear(t *testing.T) {
	path := filepath.Join(t.TempDir(), "trusted.json")
	s, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	_ = s.Trust("id-b", "Beta", []byte{1, 2, 3})
	_ = s.Trust("id-a", "Alpha", []byte{4, 5, 6})

	list := s.List()
	if len(list) != 2 || list[0].Name != "Alpha" || list[1].Name != "Beta" {
		t.Fatalf("unexpected sorted list: %+v", list)
	}

	if err := s.Remove("id-a"); err != nil {
		t.Fatal(err)
	}
	if s.Count() != 1 {
		t.Fatalf("expected 1 device after remove, got %d", s.Count())
	}
	if _, ok := s.Get("id-a"); ok {
		t.Fatal("expected id-a to be removed")
	}

	// Reload from disk to verify persistence.
	s2, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if s2.Count() != 1 || s2.List()[0].ClientID != "id-b" {
		t.Fatalf("unexpected reloaded store: %+v", s2.List())
	}
	if err := s2.Clear(); err != nil {
		t.Fatal(err)
	}
	if s2.Count() != 0 {
		t.Fatalf("expected 0 devices after clear")
	}
}
