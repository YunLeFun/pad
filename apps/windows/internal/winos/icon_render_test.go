package winos

import (
	"bytes"
	"image/png"
	"testing"
)

func TestEncodeBGRAToPNGPremultiplied(t *testing.T) {
	const size = 2
	pix := []byte{
		0, 128, 64, 255, // opaque BGRA -> R=64,G=128,B=0,A=255
		0, 0, 0, 0, // transparent
		10, 20, 30, 100, // premultiplied (all <= A)
		255, 255, 255, 255,
	}
	data := encodeBGRAToPNG(pix, nil, size)
	if len(data) == 0 {
		t.Fatal("expected valid PNG for premultiplied icon")
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		t.Fatalf("failed to decode PNG: %v", err)
	}
	r, g, b, a := img.At(0, 0).RGBA()
	if r>>8 != 64 || g>>8 != 128 || b>>8 != 0 || a>>8 != 255 {
		t.Fatalf("unexpected pixel (0,0): r=%d g=%d b=%d a=%d", r>>8, g>>8, b>>8, a>>8)
	}
}

func TestEncodeBGRAToPNGStraightAlpha(t *testing.T) {
	const size = 1
	// NVIDIA-green semi-transparent pixel where R/G > A (straight alpha).
	pix := []byte{0, 185, 118, 128}
	data := encodeBGRAToPNG(pix, nil, size)
	if len(data) == 0 {
		t.Fatal("expected valid PNG for straight-alpha icon")
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		t.Fatalf("failed to decode PNG: %v", err)
	}
	if b := img.Bounds(); b.Dx() != 1 || b.Dy() != 1 {
		t.Fatalf("unexpected bounds: %v", b)
	}
	// Verify encoded NRGBA channels were preserved without premultiplied overflow.
	r, g, b, a := img.At(0, 0).RGBA()
	if a>>8 != 128 || r == 0 || g == 0 || b != 0 {
		t.Fatalf("unexpected straight-alpha pixel: r=%d g=%d b=%d a=%d", r>>8, g>>8, b>>8, a>>8)
	}
}

func TestEncodeBGRAToPNGPureBlackMaskedIcon(t *testing.T) {
	const size = 2
	// All black pixels with zero alpha, visibility defined only by 1-bit DI_MASK.
	pix := make([]byte, size*size*4)
	mask := []byte{
		0x00, 0x00, 0x00, 0x00, // opaque black at (0,0)
		0xFF, 0xFF, 0xFF, 0xFF, // transparent at (1,0)
		0xFF, 0xFF, 0xFF, 0xFF, // transparent at (0,1)
		0x00, 0x00, 0x00, 0x00, // opaque black at (1,1)
	}
	data := encodeBGRAToPNG(pix, mask, size)
	if len(data) == 0 {
		t.Fatal("expected valid PNG for pure-black 1-bit masked icon")
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		t.Fatalf("failed to decode PNG: %v", err)
	}
	_, _, _, a00 := img.At(0, 0).RGBA()
	_, _, _, a10 := img.At(1, 0).RGBA()
	if a00>>8 != 255 || a10>>8 != 0 {
		t.Fatalf("unexpected mask alpha: a00=%d a10=%d", a00>>8, a10>>8)
	}
}

func TestEncodeBGRAToPNGBlankReturnsNil(t *testing.T) {
	const size = 2
	pix := make([]byte, size*size*4)
	mask := make([]byte, size*size*4)
	for i := range mask {
		mask[i] = 0xFF
	}
	if got := encodeBGRAToPNG(pix, mask, size); got != nil {
		t.Fatalf("expected nil for completely blank icon, got %d bytes", len(got))
	}
	if got := encodeBGRAToPNG(pix, nil, size); got != nil {
		t.Fatalf("expected nil for completely zero icon without mask, got %d bytes", len(got))
	}
}

func TestEncodeBGRAToPNGZeroAlphaColoredWithoutMask(t *testing.T) {
	const size = 2
	pix := []byte{
		0, 185, 118, 0, // colored pixel with alpha=0
		0, 0, 0, 0, // background
		0, 0, 0, 0,
		0, 0, 0, 0,
	}
	data := encodeBGRAToPNG(pix, nil, size)
	if len(data) == 0 {
		t.Fatal("expected valid PNG for 0-alpha colored icon")
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		t.Fatalf("failed to decode PNG: %v", err)
	}
	_, _, _, a00 := img.At(0, 0).RGBA()
	_, _, _, a10 := img.At(1, 0).RGBA()
	if a00>>8 != 255 || a10>>8 != 0 {
		t.Fatalf("unexpected recovered alpha: a00=%d a10=%d", a00>>8, a10>>8)
	}
}
