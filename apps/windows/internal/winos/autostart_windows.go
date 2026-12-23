//go:build windows

package winos

import (
	"os"
	"syscall"
	"unsafe"
)

var (
	advapi32            = syscall.NewLazyDLL("advapi32.dll")
	procRegOpenKeyExW   = advapi32.NewProc("RegOpenKeyExW")
	procRegQueryValueExW = advapi32.NewProc("RegQueryValueExW")
	procRegSetValueExW  = advapi32.NewProc("RegSetValueExW")
	procRegDeleteValueW = advapi32.NewProc("RegDeleteValueW")
	procRegCloseKey     = advapi32.NewProc("RegCloseKey")
)

const (
	hkeyCurrentUser = uintptr(0x80000001)
	keyQueryValue   = 0x0001
	keySetValue     = 0x0002
	regSZ           = 1

	runKeyPath   = `Software\Microsoft\Windows\CurrentVersion\Run`
	runValueName = "YunPadWin"
)

// IsAutoStartEnabled checks whether HKCU Run contains the YunPadWin auto-start entry.
func IsAutoStartEnabled() bool {
	keyPtr, _ := syscall.UTF16PtrFromString(runKeyPath)
	var hKey uintptr
	r, _, _ := procRegOpenKeyExW.Call(hkeyCurrentUser, uintptr(unsafe.Pointer(keyPtr)), 0, keyQueryValue, uintptr(unsafe.Pointer(&hKey)))
	if r != 0 {
		return false
	}
	defer procRegCloseKey.Call(hKey)
	valPtr, _ := syscall.UTF16PtrFromString(runValueName)
	var dataType uint32
	var size uint32
	r, _, _ = procRegQueryValueExW.Call(hKey, uintptr(unsafe.Pointer(valPtr)), 0, uintptr(unsafe.Pointer(&dataType)), 0, uintptr(unsafe.Pointer(&size)))
	return r == 0 && size > 0
}

// SetAutoStartEnabled adds or removes the current executable from HKCU\...\Run.
func SetAutoStartEnabled(enabled bool) error {
	keyPtr, err := syscall.UTF16PtrFromString(runKeyPath)
	if err != nil {
		return err
	}
	var hKey uintptr
	r, _, _ := procRegOpenKeyExW.Call(hkeyCurrentUser, uintptr(unsafe.Pointer(keyPtr)), 0, keySetValue, uintptr(unsafe.Pointer(&hKey)))
	if r != 0 {
		return syscall.Errno(r)
	}
	defer procRegCloseKey.Call(hKey)

	valPtr, err := syscall.UTF16PtrFromString(runValueName)
	if err != nil {
		return err
	}
	if !enabled {
		r, _, _ = procRegDeleteValueW.Call(hKey, uintptr(unsafe.Pointer(valPtr)))
		if r != 0 && r != 2 { // ERROR_FILE_NOT_FOUND is fine
			return syscall.Errno(r)
		}
		return nil
	}

	exe, err := os.Executable()
	if err != nil {
		return err
	}
	quoted := `"` + exe + `"`
	u16, err := syscall.UTF16FromString(quoted)
	if err != nil {
		return err
	}
	byteLen := uint32(len(u16) * 2)
	r, _, _ = procRegSetValueExW.Call(
		hKey,
		uintptr(unsafe.Pointer(valPtr)),
		0,
		regSZ,
		uintptr(unsafe.Pointer(&u16[0])),
		uintptr(byteLen),
	)
	if r != 0 {
		return syscall.Errno(r)
	}
	return nil
}
