//go:build !windows

package winos

import (
	"errors"
	"image"

	"fun.yunle.pad/winhost/internal/host"
	"fun.yunle.pad/winhost/internal/protocol"
	"fun.yunle.pad/winhost/internal/trust"
)

type TrayCallbacks struct {
	ListTrusted      func() []trust.Device
	ConnectedDevices func() []string
	RevokeDevice     func(clientID string) error
	ClearAllTrust    func() error
}

type Driver struct{}

func NewDriver() *Driver { return &Driver{} }

func (d *Driver) MoveMouse(_, _ float64)                       {}
func (d *Driver) Scroll(_, _ float64)                          {}
func (d *Driver) MouseClick(_ string)                          {}
func (d *Driver) MouseButton(_ string, _ bool)                 {}
func (d *Driver) KeyTap(_ uint16, _ uint8, _ string)           {}
func (d *Driver) KeyState(_ uint16, _ uint8, _ bool, _ string) {}
func (d *Driver) ModifierTap(_ uint16)                         {}
func (d *Driver) MediaKey(_ string)                            {}
func (d *Driver) LockScreen()                                  {}
func (d *Driver) SleepDisplay()                                {}
func (d *Driver) WakeDisplay()                                 {}
func (d *Driver) SleepMachine()                                {}
func (d *Driver) PasteText(_ string, _ bool) (bool, string)    { return true, "" }
func (d *Driver) CopyImage(_ []byte) (bool, string)            { return true, "" }
func (d *Driver) PasteImage(_ []byte) (bool, string)           { return true, "" }
func (d *Driver) PasteFile(_ string) (bool, string)            { return true, "" }
func (d *Driver) ForegroundApp() host.AppInfo                  { return host.AppInfo{Name: "Desktop", BundleID: "desktop"} }
func (d *Driver) RunningApps() []protocol.RunningApp           { return nil }
func (d *Driver) ActivateApp(_ string)                         {}
func (d *Driver) CaptureScreen(_ uint32) (image.Image, []protocol.CaptureDisplay, []protocol.CaptureWindow, error) {
	return nil, nil, nil, errors.New("screen capture only supported on Windows")
}
func (d *Driver) ConfirmPairing(_, _ string) bool { return false }

func IsAutoStartEnabled() bool          { return false }
func SetAutoStartEnabled(_ bool) error  { return nil }
func RunTray(_ string, _ uint16, _ TrayCallbacks) {}
