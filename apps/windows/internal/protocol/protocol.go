package protocol

import (
	"math"
	"strings"
)

const (
	BonjourTCPType   = "_yunpad._tcp"
	ProtocolVersion  = 2
	MaxFrameSize     = 1_048_576
	MaxImageBytes    = 700 * 1024
	MaxFileBytes     = 20 * 1024 * 1024
	MaxPreviewBytes  = 640 * 1024
	MaxExportBytes   = 650 * 1024
	MaxCaptureWins   = 32
	MaxAnnotations   = 64
	MaxStrokePoints  = 512
	MinCropFraction  = 0.005
)

// ANSI macOS virtual key codes shared across YunPad clients.
const (
	KeyReturn        = 36
	KeyTab           = 48
	KeySpace         = 49
	KeyDelete        = 51
	KeyEscape        = 53
	KeyCommand       = 55
	KeyLeftShift     = 56
	KeyOption        = 58
	KeyControl       = 59
	KeySecondaryFn   = 63
	KeyF5            = 96
	KeyF6            = 97
	KeyForwardDelete = 117
	KeyLeftArrow     = 123
	KeyRightArrow    = 124
	KeyDownArrow     = 125
	KeyUpArrow       = 126
	KeyA             = 0
	KeyS             = 1
	KeyD             = 2
	KeyF             = 3
	KeyH             = 4
	KeyG             = 5
	KeyZ             = 6
	KeyX             = 7
	KeyC             = 8
	KeyV             = 9
	KeyB             = 11
	KeyQ             = 12
	KeyW             = 13
	KeyE             = 14
	KeyR             = 15
	KeyY             = 16
	KeyT             = 17
	KeyOne           = 18
	KeyTwo           = 19
	KeyThree         = 20
	KeyFour          = 21
	KeySix           = 22
	KeyFive          = 23
	KeyEqual         = 24
	KeyNine          = 25
	KeySeven         = 26
	KeyMinus         = 27
	KeyEight         = 28
	KeyZero          = 29
	KeyRightBracket  = 30
	KeyO             = 31
	KeyU             = 32
	KeyLeftBracket   = 33
	KeyI             = 34
	KeyP             = 35
	KeyL             = 37
	KeyJ             = 38
	KeyK             = 40
	KeyN             = 45
	KeyM             = 46
)

// Modifier bitmask matching Swift PadModifierFlags.
const (
	ModCommand     uint8 = 1 << 0
	ModShift       uint8 = 1 << 1
	ModControl     uint8 = 1 << 2
	ModOption      uint8 = 1 << 3
	ModSecondaryFn uint8 = 1 << 4
)

// ShortDeviceCode derives the deterministic 6-character pairing code from a clientID.
func ShortDeviceCode(clientID string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(clientID) {
		if (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			if b.Len() == 6 {
				return b.String()
			}
		}
	}
	if b.Len() == 0 {
		return "000000"
	}
	return b.String() + strings.Repeat("0", 6-b.Len())
}

// ValidFileName checks attachment names against path traversal and control characters.
func ValidFileName(name string) bool {
	if name == "" || strings.HasPrefix(name, ".") || len(name) > 255 {
		return false
	}
	for _, r := range name {
		if r < 0x20 || r == 0x7F || r == '/' || r == ':' || r == '\\' {
			return false
		}
	}
	return true
}

// MotionSnapshot holds cumulative pointer and scroll deltas within one epoch.
type MotionSnapshot struct {
	Epoch    uint64  `json:"epoch"`
	Sequence uint64  `json:"sequence"`
	X        float64 `json:"x"`
	Y        float64 `json:"y"`
	ScrollX  float64 `json:"scrollX"`
	ScrollY  float64 `json:"scrollY"`
}

func (s MotionSnapshot) Valid() bool {
	return isFiniteBound(s.X) && isFiniteBound(s.Y) &&
		isFiniteBound(s.ScrollX) && isFiniteBound(s.ScrollY)
}

func isFiniteBound(v float64) bool {
	return !math.IsNaN(v) && !math.IsInf(v, 0) && math.Abs(v) <= 1e8
}

// Consume computes incremental deltas from a newer snapshot in the same epoch.
func (s *MotionSnapshot) Consume(next MotionSnapshot) (dx, dy, sx, sy float64, ok bool) {
	if !next.Valid() || next.Epoch != s.Epoch || next.Sequence <= s.Sequence {
		return 0, 0, 0, 0, false
	}
	dx = next.X - s.X
	dy = next.Y - s.Y
	sx = next.ScrollX - s.ScrollX
	sy = next.ScrollY - s.ScrollY
	*s = next
	return dx, dy, sx, sy, true
}

type FileChunk struct {
	TransferID string `json:"transferID"`
	Name       string `json:"name"`
	Target     string `json:"target"`
	Total      int    `json:"total"`
	Offset     int    `json:"offset"`
	Data       []byte `json:"data"`
}

type RunningApp struct {
	BundleIdentifier string `json:"bundleIdentifier"`
	Name             string `json:"name"`
	IsFrontmost      bool   `json:"isFrontmost"`
	IsHidden         bool   `json:"isHidden"`
	IconPNG          []byte `json:"iconPNG,omitempty"`
}

type NormalizedPoint struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
}

type NormalizedRect struct {
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	Width  float64 `json:"width"`
	Height float64 `json:"height"`
}

func (r NormalizedRect) Clamped() NormalizedRect {
	if math.IsNaN(r.X) || math.IsNaN(r.Y) || math.IsNaN(r.Width) || math.IsNaN(r.Height) ||
		math.IsInf(r.X, 0) || math.IsInf(r.Y, 0) || math.IsInf(r.Width, 0) || math.IsInf(r.Height, 0) {
		return NormalizedRect{0, 0, 1, 1}
	}
	left := clamp(r.X, 0, 1)
	top := clamp(r.Y, 0, 1)
	w := r.Width
	if w < 0 {
		w = 0
	}
	h := r.Height
	if h < 0 {
		h = 0
	}
	right := clamp(r.X+w, left, 1)
	bottom := clamp(r.Y+h, top, 1)
	return NormalizedRect{X: left, Y: top, Width: right - left, Height: bottom - top}
}

func (r NormalizedRect) IsValid() bool {
	return !math.IsNaN(r.X) && !math.IsNaN(r.Y) && !math.IsNaN(r.Width) && !math.IsNaN(r.Height) &&
		r.X >= -0.0001 && r.Y >= -0.0001 &&
		r.Width >= MinCropFraction && r.Height >= MinCropFraction &&
		r.X+r.Width <= 1.0001 && r.Y+r.Height <= 1.0001
}

func clamp(v, lo, hi float64) float64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

type CaptureDisplay struct {
	ID          uint32 `json:"id"`
	Name        string `json:"name"`
	PixelWidth  int    `json:"pixelWidth"`
	PixelHeight int    `json:"pixelHeight"`
	IsPrimary   bool   `json:"isPrimary"`
}

type CaptureWindow struct {
	Title string         `json:"title"`
	Frame NormalizedRect `json:"frame"`
}

type CaptureAnnotation struct {
	Points            []NormalizedPoint `json:"points"`
	Color             string            `json:"color"`
	LineWidthFraction float64           `json:"lineWidthFraction"`
}

// Command payload structs matching Swift Codable synthesized JSON.

type HelloPayload struct {
	ClientID           string `json:"clientID"`
	ClientName         string `json:"clientName"`
	ProtocolVersion    int    `json:"protocolVersion"`
	MotionV1           *bool  `json:"motionV1,omitempty"`
	IdentityPublicKey  []byte `json:"identityPublicKey,omitempty"`
	EphemeralPublicKey []byte `json:"ephemeralPublicKey,omitempty"`
}

type HelloAckPayload struct {
	Accepted           bool   `json:"accepted"`
	Status             string `json:"status"`
	HostName           string `json:"hostName"`
	ProtocolVersion    int    `json:"protocolVersion"`
	Reason             string `json:"reason,omitempty"`
	EphemeralPublicKey []byte `json:"ephemeralPublicKey,omitempty"`
	Challenge          []byte `json:"challenge,omitempty"`
	HostID             string `json:"hostID,omitempty"`
}

type AuthProofPayload struct {
	Signature []byte `json:"signature"`
}

type MotionOfferPayload struct {
	Port uint16 `json:"port"`
	Key  []byte `json:"key"`
}

type MotionStartPayload struct {
	Epoch uint64 `json:"epoch"`
}

type PingPongPayload struct {
	ID string `json:"id"`
}

type HostStatePayload struct {
	HostName         string `json:"hostName"`
	AppName          string `json:"appName"`
	BundleIdentifier string `json:"bundleIdentifier,omitempty"`
	IconPNG          []byte `json:"iconPNG,omitempty"`
	ExtendedKeys     *bool  `json:"extendedKeys,omitempty"`
	MediaKeys        *bool  `json:"mediaKeys,omitempty"`
	ImagePaste       *bool  `json:"imagePaste,omitempty"`
	ScreenCapture    *bool  `json:"screenCapture,omitempty"`
	LiveView         *bool  `json:"liveView,omitempty"`
	BracketKeys      *bool  `json:"bracketKeys,omitempty"`
	AppSwitcher      *bool  `json:"appSwitcher,omitempty"`
	FilePaste        *bool  `json:"filePaste,omitempty"`
	WakeDisplay      *bool  `json:"wakeDisplay,omitempty"`
	SleepControl     *bool  `json:"sleepControl,omitempty"`
}

type KeyTapPayload struct {
	KeyCode                  uint16 `json:"keyCode"`
	Modifiers                uint8  `json:"modifiers"`
	EmitModifierFlagsChanged bool   `json:"emitModifierFlagsChanged"`
}

type KeyStatePayload struct {
	KeyCode   uint16 `json:"keyCode"`
	Modifiers uint8  `json:"modifiers"`
	IsDown    bool   `json:"isDown"`
}

type ModifierTapPayload struct {
	KeyCode uint16 `json:"keyCode"`
}

type PointerDeltaPayload struct {
	DX float64 `json:"dx"`
	DY float64 `json:"dy"`
}

type ScrollDeltaPayload struct {
	DX    float64 `json:"dx"`
	DY    float64 `json:"dy"`
	Phase string  `json:"phase"`
}

type MouseClickPayload struct {
	Button string `json:"button"`
}

type MouseButtonPayload struct {
	Button string `json:"button"`
	IsDown bool   `json:"isDown"`
}

type PasteTextPayload struct {
	RequestID        string `json:"requestID"`
	Text             string `json:"text"`
	PressReturnAfter bool   `json:"pressReturnAfter"`
}

type PasteResultPayload struct {
	RequestID string `json:"requestID"`
	OK        bool   `json:"ok"`
	Message   string `json:"message,omitempty"`
}

type PasteImagePayload struct {
	RequestID      string `json:"requestID"`
	Data           []byte `json:"data"`
	TargetBundleID string `json:"targetBundleID"`
}

type PasteFilePayload struct {
	RequestID string    `json:"requestID"`
	Chunk     FileChunk `json:"chunk"`
}

type RunningAppsRequestPayload struct {
	RequestID string `json:"requestID"`
}

type RunningAppsResponsePayload struct {
	RequestID string       `json:"requestID"`
	Apps      []RunningApp `json:"apps"`
}

type ActivateAppPayload struct {
	BundleIdentifier string `json:"bundleIdentifier"`
}

type ScreenCaptureRequestPayload struct {
	RequestID               string  `json:"requestID"`
	DisplayID               *uint32 `json:"displayID,omitempty"`
	RequestPermissionPrompt bool    `json:"requestPermissionPrompt"`
}

type ScreenCaptureFramePayload struct {
	RequestID   string           `json:"requestID"`
	CaptureID   string           `json:"captureID"`
	DisplayID   uint32           `json:"displayID"`
	Displays    []CaptureDisplay `json:"displays"`
	PixelWidth  int              `json:"pixelWidth"`
	PixelHeight int              `json:"pixelHeight"`
	Windows     []CaptureWindow  `json:"windows"`
	PreviewJPEG []byte           `json:"previewJPEG"`
}

type ScreenCaptureErrorPayload struct {
	RequestID string `json:"requestID"`
	Reason    string `json:"reason"`
	Message   string `json:"message"`
}

type ScreenCaptureCommitPayload struct {
	RequestID      string              `json:"requestID"`
	CaptureID      string              `json:"captureID"`
	CropRect       NormalizedRect      `json:"cropRect"`
	Annotations    []CaptureAnnotation `json:"annotations"`
	Action         string              `json:"action"`
	TargetBundleID string              `json:"targetBundleID,omitempty"`
}

type ScreenCaptureCommitResultPayload struct {
	RequestID     string `json:"requestID"`
	OK            bool   `json:"ok"`
	Message       string `json:"message,omitempty"`
	ExtractedText string `json:"extractedText,omitempty"`
	ExportedImage []byte `json:"exportedImage,omitempty"`
}

type ScreenCaptureCancelPayload struct {
	CaptureID string `json:"captureID"`
}

// BoolPtr returns a pointer to b.
func BoolPtr(b bool) *bool { return &b }
