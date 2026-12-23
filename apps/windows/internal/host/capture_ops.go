package host

import (
	"bytes"
	"errors"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
	"image/png"
	"math"

	"fun.yunle.pad/winhost/internal/protocol"
)

func encodeJPEGMaxBytes(img image.Image, maxBytes int) ([]byte, error) {
	var buf bytes.Buffer
	cur := img
	for scaleStep := 0; scaleStep <= 4; scaleStep++ {
		for _, q := range []int{82, 72, 60, 48, 36} {
			buf.Reset()
			if err := jpeg.Encode(&buf, cur, &jpeg.Options{Quality: q}); err != nil {
				return nil, err
			}
			if buf.Len() <= maxBytes {
				return append([]byte(nil), buf.Bytes()...), nil
			}
		}
		b := cur.Bounds()
		w, h := b.Dx(), b.Dy()
		nextMax := int(math.Round(float64(max(w, h)) * 0.75))
		if nextMax < 240 {
			break
		}
		cur = downscaleIfNeeded(cur, nextMax)
	}
	return nil, errors.New("截图体积超出协议限制")
}

func downscaleIfNeeded(src image.Image, maxSide int) image.Image {
	b := src.Bounds()
	w, h := b.Dx(), b.Dy()
	largest := w
	if h > largest {
		largest = h
	}
	if largest <= maxSide || w <= 0 || h <= 0 {
		return src
	}
	ratio := float64(maxSide) / float64(largest)
	nw := int(math.Max(1, math.Round(float64(w)*ratio)))
	nh := int(math.Max(1, math.Round(float64(h)*ratio)))
	dst := image.NewRGBA(image.Rect(0, 0, nw, nh))
	for y := 0; y < nh; y++ {
		sy := b.Min.Y + y*h/nh
		for x := 0; x < nw; x++ {
			sx := b.Min.X + x*w/nw
			dst.Set(x, y, src.At(sx, sy))
		}
	}
	return dst
}

func renderCroppedAndAnnotated(src image.Image, crop protocol.NormalizedRect, anns []protocol.CaptureAnnotation) image.Image {
	b := src.Bounds()
	w, h := b.Dx(), b.Dy()
	canvas := image.NewRGBA(image.Rect(0, 0, w, h))
	draw.Draw(canvas, canvas.Bounds(), src, b.Min, draw.Src)

	for _, ann := range anns {
		if len(ann.Points) < 2 {
			continue
		}
		col := strokeColor(ann.Color)
		radius := int(math.Max(2, math.Round(ann.LineWidthFraction*float64(w)/2)))
		for i := 1; i < len(ann.Points); i++ {
			p0 := ann.Points[i-1]
			p1 := ann.Points[i]
			x0, y0 := int(p0.X*float64(w)), int(p0.Y*float64(h))
			x1, y1 := int(p1.X*float64(w)), int(p1.Y*float64(h))
			drawLine(canvas, x0, y0, x1, y1, radius, col)
		}
	}

	r := crop.Clamped()
	rx0 := int(math.Round(r.X * float64(w)))
	ry0 := int(math.Round(r.Y * float64(h)))
	rx1 := int(math.Round((r.X + r.Width) * float64(w)))
	ry1 := int(math.Round((r.Y + r.Height) * float64(h)))
	if rx1 <= rx0 {
		rx1 = rx0 + 1
	}
	if ry1 <= ry0 {
		ry1 = ry0 + 1
	}
	if rx1 > w {
		rx1 = w
	}
	if ry1 > h {
		ry1 = h
	}
	dst := image.NewRGBA(image.Rect(0, 0, rx1-rx0, ry1-ry0))
	draw.Draw(dst, dst.Bounds(), canvas, image.Pt(rx0, ry0), draw.Src)
	return dst
}

func cropAndAnnotatePNG(src image.Image, crop protocol.NormalizedRect, anns []protocol.CaptureAnnotation) (image.Image, []byte, error) {
	processed := renderCroppedAndAnnotated(src, crop, anns)
	var out bytes.Buffer
	if err := png.Encode(&out, processed); err != nil {
		return nil, nil, err
	}
	return processed, out.Bytes(), nil
}

func strokeColor(name string) color.RGBA {
	switch name {
	case "yellow":
		return color.RGBA{255, 214, 10, 255}
	case "blue":
		return color.RGBA{10, 132, 255, 255}
	case "white":
		return color.RGBA{255, 255, 255, 255}
	default:
		return color.RGBA{255, 69, 58, 255}
	}
}

func drawLine(img *image.RGBA, x0, y0, x1, y1, radius int, col color.RGBA) {
	dx := math.Abs(float64(x1 - x0))
	dy := math.Abs(float64(y1 - y0))
	steps := int(math.Max(dx, dy))
	if steps == 0 {
		drawDisc(img, x0, y0, radius, col)
		return
	}
	for i := 0; i <= steps; i++ {
		t := float64(i) / float64(steps)
		x := int(math.Round(float64(x0) + t*float64(x1-x0)))
		y := int(math.Round(float64(y0) + t*float64(y1-y0)))
		drawDisc(img, x, y, radius, col)
	}
}

func drawDisc(img *image.RGBA, cx, cy, r int, col color.RGBA) {
	b := img.Bounds()
	r2 := r * r
	for dy := -r; dy <= r; dy++ {
		py := cy + dy
		if py < b.Min.Y || py >= b.Max.Y {
			continue
		}
		for dx := -r; dx <= r; dx++ {
			if dx*dx+dy*dy > r2 {
				continue
			}
			px := cx + dx
			if px >= b.Min.X && px < b.Max.X {
				img.SetRGBA(px, py, col)
			}
		}
	}
}
