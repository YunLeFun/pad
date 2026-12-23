package winos

import (
	"bytes"
	"image"
	"image/png"
)

func encodeBGRAToPNG(pix, mask []byte, size int) []byte {
	if size <= 0 || len(pix) != size*size*4 {
		return nil
	}

	hasAlpha := false
	hasColor := false
	hasStraightAlpha := false
	for i := 0; i < len(pix); i += 4 {
		b, g, r, a := pix[i+0], pix[i+1], pix[i+2], pix[i+3]
		if a != 0 {
			hasAlpha = true
			if r > a || g > a || b > a {
				hasStraightAlpha = true
			}
		} else if b != 0 || g != 0 || r != 0 {
			hasColor = true
		}
	}

	src := pix
	if !hasAlpha {
		work := make([]byte, len(pix))
		copy(work, pix)
		if len(mask) == len(work) {
			visible := 0
			for i := 0; i < len(work); i += 4 {
				if mask[i+0] == 0 {
					work[i+3] = 255
					visible++
				} else {
					work[i+0], work[i+1], work[i+2], work[i+3] = 0, 0, 0, 0
				}
			}
			if visible > 0 {
				src = work
				hasAlpha = true
				hasStraightAlpha = true
			} else if hasColor {
				copy(work, pix)
				for i := 0; i < len(work); i += 4 {
					if work[i+0] != 0 || work[i+1] != 0 || work[i+2] != 0 {
						work[i+3] = 255
					}
				}
				src = work
				hasAlpha = true
				hasStraightAlpha = true
			} else {
				return nil
			}
		} else if hasColor {
			for i := 0; i < len(work); i += 4 {
				if work[i+0] != 0 || work[i+1] != 0 || work[i+2] != 0 {
					work[i+3] = 255
				}
			}
			src = work
			hasAlpha = true
			hasStraightAlpha = true
		} else {
			return nil
		}
	}

	var img image.Image
	if hasStraightAlpha {
		nrgba := image.NewNRGBA(image.Rect(0, 0, size, size))
		for i := 0; i < len(src); i += 4 {
			nrgba.Pix[i+0] = src[i+2] // R
			nrgba.Pix[i+1] = src[i+1] // G
			nrgba.Pix[i+2] = src[i+0] // B
			nrgba.Pix[i+3] = src[i+3] // A
		}
		img = nrgba
	} else {
		rgba := image.NewRGBA(image.Rect(0, 0, size, size))
		for i := 0; i < len(src); i += 4 {
			rgba.Pix[i+0] = src[i+2] // R
			rgba.Pix[i+1] = src[i+1] // G
			rgba.Pix[i+2] = src[i+0] // B
			rgba.Pix[i+3] = src[i+3] // A
		}
		img = rgba
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		return nil
	}
	return buf.Bytes()
}
