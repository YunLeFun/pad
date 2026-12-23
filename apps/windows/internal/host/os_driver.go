package host

import (
	"image"

	"fun.yunle.pad/winhost/internal/protocol"
)

type AppInfo struct {
	Name        string
	BundleID    string
	ProcessName string
	IconPNG     []byte
}

// OSDriver abstracts OS-specific input, clipboard, window, power, and screen capture calls.
type OSDriver interface {
	MoveMouse(dx, dy float64)
	Scroll(dx, dy float64)
	MouseClick(button string)
	MouseButton(button string, isDown bool)
	KeyTap(macKey uint16, mods uint8, processName string)
	KeyState(macKey uint16, mods uint8, isDown bool, processName string)
	ModifierTap(macKey uint16)
	MediaKey(key string)
	LockScreen()
	SleepDisplay()
	WakeDisplay()
	SleepMachine()
	PasteText(text string, pressReturn bool) (bool, string)
	CopyImage(data []byte) (bool, string)
	PasteImage(data []byte) (bool, string)
	PasteFile(path string) (bool, string)
	ForegroundApp() AppInfo
	RunningApps() []protocol.RunningApp
	ActivateApp(id string)
	CaptureScreen(displayID uint32) (image.Image, []protocol.CaptureDisplay, []protocol.CaptureWindow, error)
	ConfirmPairing(clientName, deviceCode string) bool
}
