//go:build windows

package winos

import (
	"testing"
	"unsafe"
)

func TestWinInputStructSize(t *testing.T) {
	if got := unsafe.Sizeof(winInput{}); got != 40 {
		t.Fatalf("expected 64-bit INPUT size 40, got %d", got)
	}
	if got := unsafe.Sizeof(bitmapInfoHeader{}); got != 40 {
		t.Fatalf("expected BITMAPINFOHEADER size 40, got %d", got)
	}
}
