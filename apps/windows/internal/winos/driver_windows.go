//go:build windows

package winos

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"image"
	_ "image/jpeg"
	"math"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"fun.yunle.pad/winhost/internal/host"
	"fun.yunle.pad/winhost/internal/keymap"
	"fun.yunle.pad/winhost/internal/protocol"
)

var (
	user32     = syscall.NewLazyDLL("user32.dll")
	kernel32   = syscall.NewLazyDLL("kernel32.dll")
	gdi32      = syscall.NewLazyDLL("gdi32.dll")
	psapi      = syscall.NewLazyDLL("psapi.dll")
	powrprof   = syscall.NewLazyDLL("powrprof.dll")
	versionDLL = syscall.NewLazyDLL("version.dll")
	ole32      = syscall.NewLazyDLL("ole32.dll")
	dwmapi     = syscall.NewLazyDLL("dwmapi.dll")

	procSendInput                  = user32.NewProc("SendInput")
	procOpenClipboard              = user32.NewProc("OpenClipboard")
	procCloseClipboard             = user32.NewProc("CloseClipboard")
	procEmptyClipboard             = user32.NewProc("EmptyClipboard")
	procGetClipboardData           = user32.NewProc("GetClipboardData")
	procSetClipboardData           = user32.NewProc("SetClipboardData")
	procEnumClipboardFormats       = user32.NewProc("EnumClipboardFormats")
	procCountClipboardFormats      = user32.NewProc("CountClipboardFormats")
	procGetClipboardSequenceNumber = user32.NewProc("GetClipboardSequenceNumber")
	procGetForegroundWindow        = user32.NewProc("GetForegroundWindow")
	procGetWindowTextW             = user32.NewProc("GetWindowTextW")
	procGetWindowTextLengthW       = user32.NewProc("GetWindowTextLengthW")
	procGetWindowThreadProcessId   = user32.NewProc("GetWindowThreadProcessId")
	procGetWindowLongPtrW          = user32.NewProc("GetWindowLongPtrW")
	procGetWindow                  = user32.NewProc("GetWindow")
	procGetClassNameW              = user32.NewProc("GetClassNameW")
	procIsWindowVisible            = user32.NewProc("IsWindowVisible")
	procEnumWindows                = user32.NewProc("EnumWindows")
	procShowWindow                 = user32.NewProc("ShowWindow")
	procSetForegroundWindow        = user32.NewProc("SetForegroundWindow")
	procGetWindowRect              = user32.NewProc("GetWindowRect")
	procDestroyWindow              = user32.NewProc("DestroyWindow")
	procSendMessageTimeoutW        = user32.NewProc("SendMessageTimeoutW")
	procGetClassLongPtrW           = user32.NewProc("GetClassLongPtrW")
	procGetAncestor                = user32.NewProc("GetAncestor")
	procPrivateExtractIconsW       = user32.NewProc("PrivateExtractIconsW")
	procLoadImageW                 = user32.NewProc("LoadImageW")
	procDrawIconEx                 = user32.NewProc("DrawIconEx")
	procDestroyIcon                = user32.NewProc("DestroyIcon")
	procLockWorkStation            = user32.NewProc("LockWorkStation")
	procSendMessageW               = user32.NewProc("SendMessageW")
	procMessageBoxW                = user32.NewProc("MessageBoxW")
	procGetDC                      = user32.NewProc("GetDC")
	procReleaseDC                  = user32.NewProc("ReleaseDC")
	procGetSystemMetrics           = user32.NewProc("GetSystemMetrics")

	procGlobalAlloc  = kernel32.NewProc("GlobalAlloc")
	procGlobalLock   = kernel32.NewProc("GlobalLock")
	procGlobalUnlock = kernel32.NewProc("GlobalUnlock")
	procGlobalFree   = kernel32.NewProc("GlobalFree")
	procGlobalSize   = kernel32.NewProc("GlobalSize")
	procOpenProcess                = kernel32.NewProc("OpenProcess")
	procCloseHandle                = kernel32.NewProc("CloseHandle")
	procQueryFullProcessImageNameW = kernel32.NewProc("QueryFullProcessImageNameW")
	procGetUserDefaultUILanguage   = kernel32.NewProc("GetUserDefaultUILanguage")

	procCreateCompatibleDC     = gdi32.NewProc("CreateCompatibleDC")
	procCreateCompatibleBitmap = gdi32.NewProc("CreateCompatibleBitmap")
	procCreateDIBSection       = gdi32.NewProc("CreateDIBSection")
	procSelectObject           = gdi32.NewProc("SelectObject")
	procBitBlt                 = gdi32.NewProc("BitBlt")
	procGetDIBits              = gdi32.NewProc("GetDIBits")
	procDeleteObject           = gdi32.NewProc("DeleteObject")
	procDeleteDC               = gdi32.NewProc("DeleteDC")

	procGetModuleBaseNameW       = psapi.NewProc("GetModuleBaseNameW")
	procSetSuspendState          = powrprof.NewProc("SetSuspendState")
	procExtractIconExW           = shell32.NewProc("ExtractIconExW")
	procSHGetFileInfoW           = shell32.NewProc("SHGetFileInfoW")
	procGetFileVersionInfoSizeExW = versionDLL.NewProc("GetFileVersionInfoSizeExW")
	procGetFileVersionInfoExW     = versionDLL.NewProc("GetFileVersionInfoExW")
	procGetFileVersionInfoSizeW   = versionDLL.NewProc("GetFileVersionInfoSizeW")
	procGetFileVersionInfoW       = versionDLL.NewProc("GetFileVersionInfoW")
	procVerQueryValueW            = versionDLL.NewProc("VerQueryValueW")
	procCoInitializeEx            = ole32.NewProc("CoInitializeEx")
	procCoUninitialize            = ole32.NewProc("CoUninitialize")
	procDwmGetWindowAttribute     = dwmapi.NewProc("DwmGetWindowAttribute")
)

const (
	inputMouse    = 0
	inputKeyboard = 1

	mouseEventMove       = 0x0001
	mouseEventLeftDown   = 0x0002
	mouseEventLeftUp     = 0x0004
	mouseEventRightDown  = 0x0008
	mouseEventRightUp    = 0x0010
	mouseEventMiddleDown = 0x0020
	mouseEventMiddleUp   = 0x0040
	mouseEventWheel      = 0x0800
	mouseEventHWheel     = 0x01000

	keyEventExtended = 0x0001
	keyEventKeyUp    = 0x0002

	cfUnicodeText = 13
	cfDIB         = 8
	cfHDrop       = 15
	gmemMoveable  = 0x0002

	smCXScreen = 0
	smCYScreen = 1
	srcCopy    = 0x00CC0020

	swRestore = 9

	processQueryLimited = 0x1000
	processVMRead       = 0x0010

	hwndBroadcast  = 0xFFFF
	hwndMessage    = ^uintptr(2) // HWND_MESSAGE = (HWND)-3
	wmSysCommand   = 0x0112
	scMonitorPower = 0xF170

	mbYesNo        = 0x0004
	mbIconQuestion = 0x0020
	mbTopMost      = 0x00040000
	idYes          = 6

	wmGetIcon       = 0x007F
	iconSmall       = 0
	iconBig         = 1
	iconSmall2      = 2
	smtoAbortIfHung = 0x0002
	gclpHIcon       = ^uintptr(13) // -14
	gclpHIconSM     = ^uintptr(33) // -34
	diMask          = 0x0001
	diNormal        = 0x0003
	dibRGBColors    = 0
	shgfiIcon       = 0x000000100
	shgfiLargeIcon  = 0x000000000
	fileVerGetLocalised     = 0x01
	fileVerGetNeutral       = 0x02
	gaRootOwner             = 3
	coinitApartmentThreaded = 0x2
	imageIcon               = 1
	lrLoadFromFile          = 0x00000010
	lrDefaultSize           = 0x00000040
	dwmwaCloaked            = 14
	gwlExStyle              = ^uintptr(19) // -20
	gwOwner                 = 4
	maxIconBytes            = 16_384
	maxTotalIcons   = 384 * 1024
)

// On 64-bit Windows (amd64/arm64), INPUT is exactly 40 bytes (4-byte type + 4-byte pad + 32-byte union).
type winMouseInput struct {
	dx          int32
	dy          int32
	mouseData   uint32
	dwFlags     uint32
	time        uint32
	dwExtraInfo uintptr
}

type winKeyboardInput struct {
	wVk         uint16
	wScan       uint16
	dwFlags     uint32
	time        uint32
	dwExtraInfo uintptr
	_pad        [8]byte
}

type winInput struct {
	inputType uint32
	_pad      uint32
	union     [32]byte
}

func mouseInput(mi winMouseInput) winInput {
	var in winInput
	in.inputType = inputMouse
	*(*winMouseInput)(unsafe.Pointer(&in.union[0])) = mi
	return in
}

func keyInput(ki winKeyboardInput) winInput {
	var in winInput
	in.inputType = inputKeyboard
	*(*winKeyboardInput)(unsafe.Pointer(&in.union[0])) = ki
	return in
}

func sendInputs(inputs []winInput) bool {
	if len(inputs) == 0 {
		return true
	}
	r, _, _ := procSendInput.Call(
		uintptr(len(inputs)),
		uintptr(unsafe.Pointer(&inputs[0])),
		unsafe.Sizeof(inputs[0]),
	)
	return int(r) == len(inputs)
}

func isExtendedVK(vk uint16) bool {
	switch vk {
	case keymap.VKLeft, keymap.VKUp, keymap.VKRight, keymap.VKDown, keymap.VKDelete, keymap.VKLWin:
		return true
	}
	return false
}

type winRect struct {
	left, top, right, bottom int32
}

type bitmapInfoHeader struct {
	biSize          uint32
	biWidth         int32
	biHeight        int32
	biPlanes        uint16
	biBitCount      uint16
	biCompression   uint32
	biSizeImage     uint32
	biXPelsPerMeter int32
	biYPelsPerMeter int32
	biClrUsed       uint32
	biClrImportant  uint32
}

type bitmapInfo struct {
	bmiHeader bitmapInfoHeader
	bmiColors [1]uint32
}

type shFileInfoW struct {
	hIcon         uintptr
	iIcon         int32
	dwAttributes  uint32
	szDisplayName [260]uint16
	szTypeName    [80]uint16
}

type dropFiles struct {
	pFiles uint32
	ptX    int32
	ptY    int32
	fNC    uint32
	fWide  uint32
}

type Driver struct {
	mu        sync.Mutex
	remX      float64
	remY      float64
	scrollX   float64
	scrollY   float64
	clipMu    sync.Mutex
	iconMu    sync.Mutex
	iconCache map[string][]byte
	nameMu    sync.Mutex
	nameCache map[string][2]string
}

func NewDriver() *Driver {
	return &Driver{
		iconCache: make(map[string][]byte),
		nameCache: make(map[string][2]string),
	}
}

func (d *Driver) MoveMouse(dx, dy float64) {
	d.mu.Lock()
	d.remX += dx
	d.remY += dy
	ix := math.Trunc(d.remX)
	iy := math.Trunc(d.remY)
	d.remX -= ix
	d.remY -= iy
	d.mu.Unlock()
	if ix == 0 && iy == 0 {
		return
	}
	sendInputs([]winInput{mouseInput(winMouseInput{
		dx:      int32(ix),
		dy:      int32(iy),
		dwFlags: mouseEventMove,
	})})
}

func (d *Driver) Scroll(dx, dy float64) {
	d.mu.Lock()
	d.scrollX += dx * 8.0 // Smooth pixel-to-WHEEL_DELTA scaling
	d.scrollY += dy * 8.0
	ix := math.Trunc(d.scrollX)
	iy := math.Trunc(d.scrollY)
	d.scrollX -= ix
	d.scrollY -= iy
	d.mu.Unlock()
	var inputs []winInput
	if iy != 0 {
		inputs = append(inputs, mouseInput(winMouseInput{
			mouseData: uint32(int32(iy)),
			dwFlags:   mouseEventWheel,
		}))
	}
	if ix != 0 {
		inputs = append(inputs, mouseInput(winMouseInput{
			mouseData: uint32(int32(-ix)),
			dwFlags:   mouseEventHWheel,
		}))
	}
	sendInputs(inputs)
}

func (d *Driver) MouseClick(button string) {
	var down, up uint32
	switch button {
	case "right":
		down, up = mouseEventRightDown, mouseEventRightUp
	case "middle":
		down, up = mouseEventMiddleDown, mouseEventMiddleUp
	default:
		down, up = mouseEventLeftDown, mouseEventLeftUp
	}
	sendInputs([]winInput{
		mouseInput(winMouseInput{dwFlags: down}),
		mouseInput(winMouseInput{dwFlags: up}),
	})
}

func (d *Driver) MouseButton(button string, isDown bool) {
	var flag uint32
	switch button {
	case "right":
		if isDown {
			flag = mouseEventRightDown
		} else {
			flag = mouseEventRightUp
		}
	case "middle":
		if isDown {
			flag = mouseEventMiddleDown
		} else {
			flag = mouseEventMiddleUp
		}
	default:
		if isDown {
			flag = mouseEventLeftDown
		} else {
			flag = mouseEventLeftUp
		}
	}
	sendInputs([]winInput{mouseInput(winMouseInput{dwFlags: flag})})
}

func (d *Driver) KeyTap(macKey uint16, mods uint8, processName string) {
	mapped, ok := keymap.MapKeyTap(macKey, mods, processName)
	if !ok {
		return
	}
	if mapped.Kind == keymap.ActionLockScreen {
		d.LockScreen()
		return
	}
	var inputs []winInput
	for _, m := range mapped.Modifiers {
		var f uint32
		if isExtendedVK(m) {
			f = keyEventExtended
		}
		inputs = append(inputs, keyInput(winKeyboardInput{wVk: m, dwFlags: f}))
	}
	var vf uint32
	if isExtendedVK(mapped.VK) {
		vf = keyEventExtended
	}
	inputs = append(inputs,
		keyInput(winKeyboardInput{wVk: mapped.VK, dwFlags: vf}),
		keyInput(winKeyboardInput{wVk: mapped.VK, dwFlags: vf | keyEventKeyUp}),
	)
	for i := len(mapped.Modifiers) - 1; i >= 0; i-- {
		m := mapped.Modifiers[i]
		var f uint32 = keyEventKeyUp
		if isExtendedVK(m) {
			f |= keyEventExtended
		}
		inputs = append(inputs, keyInput(winKeyboardInput{wVk: m, dwFlags: f}))
	}
	sendInputs(inputs)
}

func (d *Driver) KeyState(macKey uint16, mods uint8, isDown bool, processName string) {
	mapped, ok := keymap.MapKeyTap(macKey, mods, processName)
	if !ok || mapped.Kind != keymap.ActionKeyChord {
		return
	}
	var f uint32
	if isExtendedVK(mapped.VK) {
		f |= keyEventExtended
	}
	if !isDown {
		f |= keyEventKeyUp
	}
	sendInputs([]winInput{keyInput(winKeyboardInput{wVk: mapped.VK, dwFlags: f})})
}

func (d *Driver) ModifierTap(macKey uint16) {
	vk, ok := keymap.MapModifierTap(macKey)
	if !ok {
		return
	}
	sendInputs([]winInput{
		keyInput(winKeyboardInput{wVk: vk}),
		keyInput(winKeyboardInput{wVk: vk, dwFlags: keyEventKeyUp}),
	})
}

func (d *Driver) MediaKey(key string) {
	vk, ok := keymap.MapMediaKey(key)
	if !ok {
		return
	}
	sendInputs([]winInput{
		keyInput(winKeyboardInput{wVk: vk, dwFlags: keyEventExtended}),
		keyInput(winKeyboardInput{wVk: vk, dwFlags: keyEventExtended | keyEventKeyUp}),
	})
}

func (d *Driver) LockScreen() {
	_, _, _ = procLockWorkStation.Call()
}

func (d *Driver) SleepDisplay() {
	_, _, _ = procSendMessageW.Call(hwndBroadcast, wmSysCommand, scMonitorPower, 2)
}

func (d *Driver) WakeDisplay() {
	d.MoveMouse(1, 0)
	d.MoveMouse(-1, 0)
}

func (d *Driver) SleepMachine() {
	_, _, _ = procSetSuspendState.Call(0, 0, 0)
}

func (d *Driver) sendCtrlV(pressReturn bool) bool {
	inputs := []winInput{
		keyInput(winKeyboardInput{wVk: keymap.VKLControl}),
		keyInput(winKeyboardInput{wVk: 'V'}),
		keyInput(winKeyboardInput{wVk: 'V', dwFlags: keyEventKeyUp}),
		keyInput(winKeyboardInput{wVk: keymap.VKLControl, dwFlags: keyEventKeyUp}),
	}
	if pressReturn {
		inputs = append(inputs,
			keyInput(winKeyboardInput{wVk: keymap.VKReturn}),
			keyInput(winKeyboardInput{wVk: keymap.VKReturn, dwFlags: keyEventKeyUp}),
		)
	}
	return sendInputs(inputs)
}

func createClipboardOwnerWindow() uintptr {
	cls, _ := syscall.UTF16PtrFromString("STATIC")
	hwnd, _, _ := procCreateWindowExW.Call(0, uintptr(unsafe.Pointer(cls)), 0, 0, 0, 0, 0, 0, hwndMessage, 0, 0, 0)
	return hwnd
}

func destroyClipboardOwnerWindow(hwnd uintptr) {
	if hwnd != 0 {
		_, _, _ = procDestroyWindow.Call(hwnd)
	}
}

func openClipboardRetry(owner uintptr) bool {
	for i := 0; i < 8; i++ {
		r, _, _ := procOpenClipboard.Call(owner)
		if r != 0 {
			return true
		}
		time.Sleep(15 * time.Millisecond)
	}
	return false
}

func setGlobalBytes(format uintptr, data []byte) bool {
	h, _, _ := procGlobalAlloc.Call(gmemMoveable, uintptr(len(data)))
	if h == 0 {
		return false
	}
	ptr, _, _ := procGlobalLock.Call(h)
	if ptr == 0 {
		_, _, _ = procGlobalFree.Call(h)
		return false
	}
	dst := unsafe.Slice((*byte)(unsafe.Pointer(ptr)), len(data))
	copy(dst, data)
	_, _, _ = procGlobalUnlock.Call(h)
	r, _, _ := procSetClipboardData.Call(format, h)
	if r == 0 {
		_, _, _ = procGlobalFree.Call(h)
		return false
	}
	return true
}

func utf16Bytes(s string) []byte {
	u, _ := syscall.UTF16FromString(s)
	out := make([]byte, len(u)*2)
	for i, v := range u {
		binary.LittleEndian.PutUint16(out[i*2:], v)
	}
	return out
}

type clipEntry struct {
	format uintptr
	data   []byte
}

func isBackupableClipboardFormat(format uintptr) bool {
	switch format {
	case 1, 7, cfDIB, cfUnicodeText, cfHDrop, 17: // CF_TEXT, CF_OEMTEXT, CF_DIB, CF_UNICODETEXT, CF_HDROP, CF_DIBV5
		return true
	}
	// Registered formats (e.g., HTML Format, RTF, custom app formats) are global-memory handles.
	return format >= 0xC000
}

func snapshotClipboard() ([]clipEntry, error) {
	count, _, _ := procCountClipboardFormats.Call()
	if count == 0 {
		return nil, nil
	}
	var items []clipEntry
	var format uintptr
	for {
		next, _, _ := procEnumClipboardFormats.Call(format)
		if next == 0 {
			break
		}
		format = next
		if !isBackupableClipboardFormat(format) {
			continue
		}
		h, _, _ := procGetClipboardData.Call(format)
		if h == 0 {
			continue
		}
		sz, _, _ := procGlobalSize.Call(h)
		if sz == 0 || sz > 16<<20 {
			return nil, errors.New("当前剪贴板内容过大，已取消粘贴以保护原内容")
		}
		ptr, _, _ := procGlobalLock.Call(h)
		if ptr == 0 {
			continue
		}
		cp := make([]byte, sz)
		copy(cp, unsafe.Slice((*byte)(unsafe.Pointer(ptr)), sz))
		_, _, _ = procGlobalUnlock.Call(h)
		items = append(items, clipEntry{format: format, data: cp})
	}
	if len(items) == 0 {
		return nil, errors.New("当前剪贴板包含暂不支持安全还原的内容，已取消粘贴")
	}
	return items, nil
}

func restoreClipboard(items []clipEntry) bool {
	if r, _, _ := procEmptyClipboard.Call(); r == 0 {
		return false
	}
	ok := true
	for _, item := range items {
		if !setGlobalBytes(item.format, item.data) {
			ok = false
		}
	}
	return ok
}

func (d *Driver) PasteText(text string, pressReturn bool) (bool, string) {
	d.clipMu.Lock()
	defer d.clipMu.Unlock()
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	owner := createClipboardOwnerWindow()
	defer destroyClipboardOwnerWindow(owner)
	if !openClipboardRetry(owner) {
		return false, "无法打开 Windows 剪贴板"
	}
	backup, err := snapshotClipboard()
	if err != nil {
		_, _, _ = procCloseClipboard.Call()
		return false, err.Error()
	}
	if r, _, _ := procEmptyClipboard.Call(); r == 0 {
		_, _, _ = procCloseClipboard.Call()
		return false, "清空剪贴板失败"
	}
	ok := setGlobalBytes(cfUnicodeText, utf16Bytes(text))
	if !ok {
		// Restore immediately while the original clipboard open transaction is still held.
		_ = restoreClipboard(backup)
		_, _, _ = procCloseClipboard.Call()
		return false, "写入剪贴板失败"
	}
	expectedSeq, _, _ := procGetClipboardSequenceNumber.Call()
	_, _, _ = procCloseClipboard.Call()

	time.Sleep(15 * time.Millisecond)
	curSeq, _, _ := procGetClipboardSequenceNumber.Call()
	if curSeq != expectedSeq {
		return false, "剪贴板已被其他程序修改，已取消粘贴"
	}

	sent := d.sendCtrlV(pressReturn)
	if sent {
		time.Sleep(180 * time.Millisecond)
	}

	if !openClipboardRetry(owner) {
		return false, "无法重新打开剪贴板以确认并还原原内容"
	}
	restored := true
	stillOwned := false
	// Revalidate ownership while the clipboard is open before rollback.
	curSeq, _, _ = procGetClipboardSequenceNumber.Call()
	if curSeq == expectedSeq {
		stillOwned = true
		restored = restoreClipboard(backup)
	}
	_, _, _ = procCloseClipboard.Call()

	if !sent {
		return false, "系统拒绝输入注入（目标窗口可能以管理员权限运行）"
	}
	if stillOwned && !restored {
		return false, "已粘贴但剪贴板还原失败"
	}
	return true, ""
}

func encodeImageDIB(data []byte) ([]byte, error) {
	img, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, errors.New("图片解码失败")
	}
	b := img.Bounds()
	w, h := b.Dx(), b.Dy()
	// Build bottom-up 32bpp CF_DIB for maximum Windows app compatibility.
	hdrSize := 40
	pixelBytes := w * h * 4
	dib := make([]byte, hdrSize+pixelBytes)
	binary.LittleEndian.PutUint32(dib[0:4], 40)
	binary.LittleEndian.PutUint32(dib[4:8], uint32(w))
	binary.LittleEndian.PutUint32(dib[8:12], uint32(h))
	binary.LittleEndian.PutUint16(dib[12:14], 1)
	binary.LittleEndian.PutUint16(dib[14:16], 32)
	for y := 0; y < h; y++ {
		dstRow := hdrSize + (h-1-y)*w*4
		for x := 0; x < w; x++ {
			r, g, bl, a := img.At(b.Min.X+x, b.Min.Y+y).RGBA()
			off := dstRow + x*4
			dib[off+0] = byte(bl >> 8)
			dib[off+1] = byte(g >> 8)
			dib[off+2] = byte(r >> 8)
			dib[off+3] = byte(a >> 8)
		}
	}
	return dib, nil
}

func (d *Driver) CopyImage(data []byte) (bool, string) {
	dib, err := encodeImageDIB(data)
	if err != nil {
		return false, err.Error()
	}
	d.clipMu.Lock()
	defer d.clipMu.Unlock()
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	owner := createClipboardOwnerWindow()
	defer destroyClipboardOwnerWindow(owner)
	if !openClipboardRetry(owner) {
		return false, "无法打开 Windows 剪贴板"
	}
	_, _, _ = procEmptyClipboard.Call()
	ok := setGlobalBytes(cfDIB, dib)
	_, _, _ = procCloseClipboard.Call()
	if !ok {
		return false, "写入图片剪贴板失败"
	}
	return true, ""
}

func (d *Driver) PasteImage(data []byte) (bool, string) {
	dib, err := encodeImageDIB(data)
	if err != nil {
		return false, err.Error()
	}
	d.clipMu.Lock()
	defer d.clipMu.Unlock()
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	owner := createClipboardOwnerWindow()
	defer destroyClipboardOwnerWindow(owner)
	if !openClipboardRetry(owner) {
		return false, "无法打开 Windows 剪贴板"
	}
	_, _, _ = procEmptyClipboard.Call()
	ok := setGlobalBytes(cfDIB, dib)
	expectedSeq, _, _ := procGetClipboardSequenceNumber.Call()
	_, _, _ = procCloseClipboard.Call()
	if !ok {
		return false, "写入图片剪贴板失败"
	}
	time.Sleep(20 * time.Millisecond)
	if curSeq, _, _ := procGetClipboardSequenceNumber.Call(); curSeq != expectedSeq {
		return false, "剪贴板已被其他程序修改，已取消粘贴"
	}
	if !d.sendCtrlV(false) {
		return false, "系统拒绝输入注入（目标窗口可能以管理员权限运行）"
	}
	return true, ""
}

func (d *Driver) PasteFile(path string) (bool, string) {
	abs, err := filepath.Abs(path)
	if err != nil {
		return false, err.Error()
	}
	u, err := syscall.UTF16FromString(abs)
	if err != nil {
		return false, err.Error()
	}
	// Double null-terminated UTF-16 path list.
	hdr := dropFiles{
		pFiles: uint32(unsafe.Sizeof(dropFiles{})),
		fWide:  1,
	}
	buf := make([]byte, int(hdr.pFiles)+(len(u)+1)*2)
	*(*dropFiles)(unsafe.Pointer(&buf[0])) = hdr
	for i, v := range u {
		binary.LittleEndian.PutUint16(buf[int(hdr.pFiles)+i*2:], v)
	}
	d.clipMu.Lock()
	defer d.clipMu.Unlock()
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	owner := createClipboardOwnerWindow()
	defer destroyClipboardOwnerWindow(owner)
	if !openClipboardRetry(owner) {
		return false, "无法打开 Windows 剪贴板"
	}
	_, _, _ = procEmptyClipboard.Call()
	ok := setGlobalBytes(cfHDrop, buf)
	expectedSeq, _, _ := procGetClipboardSequenceNumber.Call()
	_, _, _ = procCloseClipboard.Call()
	if !ok {
		return false, "写入文件剪贴板失败"
	}
	time.Sleep(20 * time.Millisecond)
	if curSeq, _, _ := procGetClipboardSequenceNumber.Call(); curSeq != expectedSeq {
		return false, "剪贴板已被其他程序修改，已取消粘贴"
	}
	if !d.sendCtrlV(false) {
		return false, "系统拒绝输入注入（目标窗口可能以管理员权限运行）"
	}
	return true, ""
}

func windowClassName(hwnd uintptr) string {
	var buf [256]uint16
	r, _, _ := procGetClassNameW.Call(hwnd, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	if r == 0 {
		return ""
	}
	return syscall.UTF16ToString(buf[:r])
}

func windowCloaked(hwnd uintptr) uint32 {
	var cloaked uint32
	r, _, _ := procDwmGetWindowAttribute.Call(hwnd, dwmwaCloaked, uintptr(unsafe.Pointer(&cloaked)), unsafe.Sizeof(cloaked))
	if uint32(r) != 0 {
		return 0
	}
	return cloaked
}

func windowTitle(hwnd uintptr) string {
	n, _, _ := procGetWindowTextLengthW.Call(hwnd)
	if n == 0 {
		return ""
	}
	buf := make([]uint16, n+1)
	_, _, _ = procGetWindowTextW.Call(hwnd, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	return syscall.UTF16ToString(buf)
}

func windowProcessName(hwnd uintptr) string {
	var pid uint32
	_, _, _ = procGetWindowThreadProcessId.Call(hwnd, uintptr(unsafe.Pointer(&pid)))
	if pid == 0 {
		return ""
	}
	h, _, _ := procOpenProcess.Call(processQueryLimited|processVMRead, 0, uintptr(pid))
	if h == 0 {
		return ""
	}
	defer procCloseHandle.Call(h)
	var buf [260]uint16
	r, _, _ := procGetModuleBaseNameW.Call(h, 0, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	if r == 0 {
		return ""
	}
	return syscall.UTF16ToString(buf[:r])
}

func windowProcessPath(hwnd uintptr) (string, string) {
	var pid uint32
	_, _, _ = procGetWindowThreadProcessId.Call(hwnd, uintptr(unsafe.Pointer(&pid)))
	if pid == 0 {
		return "", ""
	}
	h, _, _ := procOpenProcess.Call(processQueryLimited, 0, uintptr(pid))
	if h != 0 {
		defer procCloseHandle.Call(h)
		var buf [1024]uint16
		size := uint32(len(buf))
		r, _, _ := procQueryFullProcessImageNameW.Call(h, 0, uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&size)))
		if r != 0 && size > 0 {
			full := syscall.UTF16ToString(buf[:size])
			return full, filepath.Base(full)
		}
	}
	return "", windowProcessName(hwnd)
}

func queryWindowIcon(hwnd uintptr, iconType uintptr) uintptr {
	var res uintptr
	r, _, _ := procSendMessageTimeoutW.Call(hwnd, wmGetIcon, iconType, 0, smtoAbortIfHung, 50, uintptr(unsafe.Pointer(&res)))
	if r != 0 {
		return res
	}
	return 0
}

func queryVersionString(buf []byte, subBlock string) string {
	p, err := syscall.UTF16PtrFromString(subBlock)
	if err != nil {
		return ""
	}
	var ptr uintptr
	var length uint32
	r, _, _ := procVerQueryValueW.Call(
		uintptr(unsafe.Pointer(&buf[0])),
		uintptr(unsafe.Pointer(p)),
		uintptr(unsafe.Pointer(&ptr)),
		uintptr(unsafe.Pointer(&length)),
	)
	if r == 0 || ptr == 0 || length == 0 {
		return ""
	}
	units := unsafe.Slice((*uint16)(unsafe.Pointer(ptr)), int(length))
	return strings.Trim(syscall.UTF16ToString(units), "\x00 \t\r\n")
}

type langCodePage struct {
	lang uint16
	cp   uint16
}

func readExecutableVersionNames(exePath string) (fileDesc, productName string) {
	if exePath == "" {
		return "", ""
	}
	pathPtr, err := syscall.UTF16PtrFromString(exePath)
	if err != nil {
		return "", ""
	}
	var dummy uint32
	flags := uintptr(fileVerGetLocalised | fileVerGetNeutral)
	useEx := true
	size, _, _ := procGetFileVersionInfoSizeExW.Call(flags, uintptr(unsafe.Pointer(pathPtr)), uintptr(unsafe.Pointer(&dummy)))
	if size == 0 {
		useEx = false
		size, _, _ = procGetFileVersionInfoSizeW.Call(uintptr(unsafe.Pointer(pathPtr)), uintptr(unsafe.Pointer(&dummy)))
	}
	if size == 0 || size > 8<<20 {
		return "", ""
	}
	buf := make([]byte, size)
	var ok uintptr
	if useEx {
		ok, _, _ = procGetFileVersionInfoExW.Call(flags, uintptr(unsafe.Pointer(pathPtr)), 0, size, uintptr(unsafe.Pointer(&buf[0])))
	}
	if ok == 0 {
		ok, _, _ = procGetFileVersionInfoW.Call(uintptr(unsafe.Pointer(pathPtr)), 0, size, uintptr(unsafe.Pointer(&buf[0])))
	}
	if ok == 0 {
		return "", ""
	}
	defer runtime.KeepAlive(buf)

	var rawPairs []langCodePage
	if transPtr, err := syscall.UTF16PtrFromString(`\VarFileInfo\Translation`); err == nil {
		var ptr uintptr
		var byteLen uint32
		r, _, _ := procVerQueryValueW.Call(
			uintptr(unsafe.Pointer(&buf[0])),
			uintptr(unsafe.Pointer(transPtr)),
			uintptr(unsafe.Pointer(&ptr)),
			uintptr(unsafe.Pointer(&byteLen)),
		)
		if r != 0 && ptr != 0 && byteLen >= 4 {
			data := unsafe.Slice((*byte)(unsafe.Pointer(ptr)), int(byteLen))
			for i := 0; i+4 <= len(data); i += 4 {
				rawPairs = append(rawPairs, langCodePage{
					lang: binary.LittleEndian.Uint16(data[i : i+2]),
					cp:   binary.LittleEndian.Uint16(data[i+2 : i+4]),
				})
			}
		}
	}

	uiLangRaw, _, _ := procGetUserDefaultUILanguage.Call()
	uiLang := uint16(uiLangRaw)

	seen := make(map[langCodePage]struct{}, len(rawPairs)+2)
	ordered := make([]langCodePage, 0, len(rawPairs)+2)
	appendPair := func(pair langCodePage) {
		if _, exists := seen[pair]; exists {
			return
		}
		seen[pair] = struct{}{}
		ordered = append(ordered, pair)
	}
	for _, p := range rawPairs {
		if p.lang == uiLang {
			appendPair(p)
		}
	}
	for _, p := range rawPairs {
		if (p.lang & 0x03FF) == (uiLang & 0x03FF) {
			appendPair(p)
		}
	}
	for _, p := range rawPairs {
		if p.lang == 0x0804 {
			appendPair(p)
		}
	}
	for _, p := range rawPairs {
		appendPair(p)
	}
	appendPair(langCodePage{lang: 0x0804, cp: 0x04B0})
	appendPair(langCodePage{lang: 0x0409, cp: 0x04B0})

	for _, pair := range ordered {
		prefix := fmt.Sprintf(`\StringFileInfo\%04x%04x\`, pair.lang, pair.cp)
		if d := sanitizeVersionString(queryVersionString(buf, prefix+"FileDescription")); d != "" {
			if fileDesc == "" || (!hasNonASCII(fileDesc) && hasNonASCII(d)) {
				fileDesc = d
			}
		}
		if p := sanitizeVersionString(queryVersionString(buf, prefix+"ProductName")); p != "" {
			if productName == "" || (!hasNonASCII(productName) && hasNonASCII(p)) {
				productName = p
			}
		}
		if fileDesc != "" && hasNonASCII(fileDesc) && productName != "" && hasNonASCII(productName) {
			break
		}
	}
	return fileDesc, productName
}

func (d *Driver) resolveAppDisplayName(exePath, proc, title string) string {
	if isUWPFrameHost(proc) {
		return selectAppDisplayName(proc, "", "", title)
	}
	var desc, prod string
	key := strings.ToLower(strings.TrimSpace(exePath))
	if key != "" {
		d.nameMu.Lock()
		cached, ok := d.nameCache[key]
		d.nameMu.Unlock()
		if ok {
			desc, prod = cached[0], cached[1]
		} else {
			desc, prod = readExecutableVersionNames(exePath)
			d.nameMu.Lock()
			if len(d.nameCache) >= 128 {
				for k := range d.nameCache {
					delete(d.nameCache, k)
					break
				}
			}
			d.nameCache[key] = [2]string{desc, prod}
			d.nameMu.Unlock()
		}
	}
	return selectAppDisplayName(proc, desc, prod, title)
}

func renderIconSurface(hIcon uintptr, size int, flags uintptr, fillByte byte) ([]byte, bool) {
	screenDC, _, _ := procGetDC.Call(0)
	if screenDC == 0 {
		return nil, false
	}
	defer procReleaseDC.Call(0, screenDC)
	memDC, _, _ := procCreateCompatibleDC.Call(screenDC)
	if memDC == 0 {
		return nil, false
	}
	defer procDeleteDC.Call(memDC)

	bmi := bitmapInfo{
		bmiHeader: bitmapInfoHeader{
			biSize:     uint32(unsafe.Sizeof(bitmapInfoHeader{})),
			biWidth:    int32(size),
			biHeight:   int32(-size), // Top-down DIB
			biPlanes:   1,
			biBitCount: 32,
		},
	}
	var bitsPtr unsafe.Pointer
	bmp, _, _ := procCreateDIBSection.Call(memDC, uintptr(unsafe.Pointer(&bmi)), dibRGBColors, uintptr(unsafe.Pointer(&bitsPtr)), 0, 0)
	if bmp == 0 || bitsPtr == nil {
		return nil, false
	}
	defer procDeleteObject.Call(bmp)

	byteLen := size * size * 4
	raw := unsafe.Slice((*byte)(bitsPtr), byteLen)
	for i := range raw {
		raw[i] = fillByte
	}

	oldObj, _, _ := procSelectObject.Call(memDC, bmp)
	r, _, _ := procDrawIconEx.Call(memDC, 0, 0, hIcon, uintptr(size), uintptr(size), 0, 0, flags)
	_, _, _ = procSelectObject.Call(memDC, oldObj)
	if r == 0 {
		return nil, false
	}
	out := make([]byte, byteLen)
	copy(out, raw)
	return out, true
}

func renderHIconToPNG(hIcon uintptr, size int) []byte {
	pix, ok := renderIconSurface(hIcon, size, diNormal, 0x00)
	if !ok {
		return nil
	}
	hasAlpha := false
	for i := 0; i < len(pix); i += 4 {
		if pix[i+3] != 0 {
			hasAlpha = true
			break
		}
	}
	var mask []byte
	if !hasAlpha {
		if m, mok := renderIconSurface(hIcon, size, diMask, 0xFF); mok {
			mask = m
		}
	}
	return encodeBGRAToPNG(pix, mask, size)
}

func renderHIconBounded(hIcon uintptr) []byte {
	if hIcon == 0 {
		return nil
	}
	for _, size := range []int{48, 32, 24} {
		pngBytes := renderHIconToPNG(hIcon, size)
		if len(pngBytes) == 0 {
			return nil
		}
		if len(pngBytes) <= maxIconBytes {
			return pngBytes
		}
	}
	return nil
}

func extractIconFromFile(exePath string) []byte {
	if exePath == "" {
		return nil
	}
	if p, err := syscall.UTF16PtrFromString(exePath); err == nil {
		// Candidate A: PrivateExtractIconsW (handles high-DPI & multi-resolution PE icons cleanly).
		var hPriv uintptr
		var iconID uint32
		r, _, _ := procPrivateExtractIconsW.Call(
			uintptr(unsafe.Pointer(p)),
			0,
			48,
			48,
			uintptr(unsafe.Pointer(&hPriv)),
			uintptr(unsafe.Pointer(&iconID)),
			1,
			0,
		)
		if r != 0 && uint32(r) != 0xFFFFFFFF && hPriv != 0 {
			pngBytes := renderHIconBounded(hPriv)
			_, _, _ = procDestroyIcon.Call(hPriv)
			if len(pngBytes) > 0 {
				return pngBytes
			}
		}

		// Candidate B: ExtractIconExW (try both large and small icons).
		var hLarge, hSmall uintptr
		count, _, _ := procExtractIconExW.Call(
			uintptr(unsafe.Pointer(p)),
			0,
			uintptr(unsafe.Pointer(&hLarge)),
			uintptr(unsafe.Pointer(&hSmall)),
			1,
		)
		if count > 0 {
			var pngBytes []byte
			if hLarge != 0 {
				pngBytes = renderHIconBounded(hLarge)
				_, _, _ = procDestroyIcon.Call(hLarge)
			}
			if hSmall != 0 {
				if len(pngBytes) == 0 {
					pngBytes = renderHIconBounded(hSmall)
				}
				_, _, _ = procDestroyIcon.Call(hSmall)
			}
			if len(pngBytes) > 0 {
				return pngBytes
			}
		}

		// Candidate C: sibling/parent .ico files BEFORE SHGetFileInfoW so a generic
		// Windows blank-window shell icon does not short-circuit real .ico assets.
		if pngBytes := extractSiblingIco(exePath); len(pngBytes) > 0 {
			return pngBytes
		}

		// Candidate D: SHGetFileInfoW with COM apartment initialization (last resort).
		if pngBytes := extractIconViaSHGetFileInfo(p); len(pngBytes) > 0 {
			return pngBytes
		}
		return nil
	}

	return extractSiblingIco(exePath)
}

func extractIconViaSHGetFileInfo(pathPtr *uint16) []byte {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	hrRaw, _, _ := procCoInitializeEx.Call(0, coinitApartmentThreaded)
	hr := uint32(hrRaw)
	if hr == 0 || hr == 1 {
		defer procCoUninitialize.Call()
	}
	var info shFileInfoW
	r, _, _ := procSHGetFileInfoW.Call(
		uintptr(unsafe.Pointer(pathPtr)),
		0,
		uintptr(unsafe.Pointer(&info)),
		unsafe.Sizeof(info),
		shgfiIcon|shgfiLargeIcon,
	)
	if r == 0 || info.hIcon == 0 {
		return nil
	}
	pngBytes := renderHIconBounded(info.hIcon)
	_, _, _ = procDestroyIcon.Call(info.hIcon)
	return pngBytes
}

func extractSiblingIco(exePath string) []byte {
	base := trimExeSuffix(filepath.Base(exePath))
	dir := filepath.Dir(exePath)
	parent := filepath.Dir(dir)
	preferred := []string{base + ".ico", "app.ico", "icon.ico"}
	dirs := []string{dir}
	if parent != "" && parent != dir {
		dirs = append(dirs, parent)
	}
	seen := make(map[string]struct{}, 8)
	var candidates []string
	addCandidate := func(path string) {
		if len(candidates) >= 8 {
			return
		}
		key := strings.ToLower(path)
		if _, ok := seen[key]; ok {
			return
		}
		seen[key] = struct{}{}
		candidates = append(candidates, path)
	}
	for _, d := range dirs {
		for _, name := range preferred {
			icoPath := filepath.Join(d, name)
			if st, err := os.Stat(icoPath); err == nil && !st.IsDir() {
				addCandidate(icoPath)
			}
		}
	}
	for _, d := range dirs {
		if len(candidates) >= 8 {
			break
		}
		entries, err := os.ReadDir(d)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if entry.IsDir() {
				continue
			}
			if strings.EqualFold(filepath.Ext(entry.Name()), ".ico") {
				addCandidate(filepath.Join(d, entry.Name()))
			}
		}
	}
	for _, icoPath := range candidates {
		p, err := syscall.UTF16PtrFromString(icoPath)
		if err != nil {
			continue
		}
		hIcon, _, _ := procLoadImageW.Call(0, uintptr(unsafe.Pointer(p)), imageIcon, 48, 48, lrLoadFromFile)
		if hIcon == 0 {
			continue
		}
		pngBytes := renderHIconBounded(hIcon)
		_, _, _ = procDestroyIcon.Call(hIcon)
		if len(pngBytes) > 0 {
			return pngBytes
		}
	}
	return nil
}

func tryWindowIconPNG(hwnd uintptr) []byte {
	for _, iconType := range []uintptr{iconBig, iconSmall2, iconSmall} {
		if h := queryWindowIcon(hwnd, iconType); h != 0 {
			if pngBytes := renderHIconBounded(h); len(pngBytes) > 0 {
				return pngBytes
			}
		}
	}
	for _, idx := range []uintptr{gclpHIcon, gclpHIconSM} {
		if h, _, _ := procGetClassLongPtrW.Call(hwnd, idx); h != 0 {
			if pngBytes := renderHIconBounded(h); len(pngBytes) > 0 {
				return pngBytes
			}
		}
	}
	return nil
}

func (d *Driver) extractIconPNG(hwnd uintptr, exePath string) []byte {
	key := strings.ToLower(strings.TrimSpace(exePath))
	if key == "" || isUWPFrameHost(filepath.Base(exePath)) {
		key = "hwnd:" + strconv.FormatUint(uint64(hwnd), 10)
	}
	d.iconMu.Lock()
	if cached, ok := d.iconCache[key]; ok {
		d.iconMu.Unlock()
		return cached
	}
	d.iconMu.Unlock()

	pngBytes := tryWindowIconPNG(hwnd)
	if len(pngBytes) == 0 {
		if owner, _, _ := procGetAncestor.Call(hwnd, gaRootOwner); owner != 0 && owner != hwnd {
			pngBytes = tryWindowIconPNG(owner)
		}
	}
	if len(pngBytes) == 0 {
		pngBytes = extractIconFromFile(exePath)
	}
	if len(pngBytes) == 0 {
		return nil
	}

	d.iconMu.Lock()
	if len(d.iconCache) >= 64 {
		for k := range d.iconCache {
			delete(d.iconCache, k)
			break
		}
	}
	d.iconCache[key] = pngBytes
	d.iconMu.Unlock()
	return pngBytes
}

func (d *Driver) ForegroundApp() host.AppInfo {
	hwnd, _, _ := procGetForegroundWindow.Call()
	if hwnd == 0 {
		return host.AppInfo{Name: "桌面", BundleID: "windows.desktop"}
	}
	exePath, proc := windowProcessPath(hwnd)
	title := windowTitle(hwnd)
	name := d.resolveAppDisplayName(exePath, proc, title)
	if name == "" {
		name = "Windows"
	}
	return host.AppInfo{
		Name:        name,
		BundleID:    "win:" + strings.ToLower(proc),
		ProcessName: proc,
		IconPNG:     d.extractIconPNG(hwnd, exePath),
	}
}

type enumAppEntry struct {
	hwnd        uintptr
	exePath     string
	proc        string
	title       string
	isFrontmost bool
}

type enumAppsCtx struct {
	fg      uintptr
	entries []enumAppEntry
}

type enumCaptureCtx struct {
	width  int
	height int
	wins   []protocol.CaptureWindow
}

// Package-level callbacks registered once to avoid leaking syscall callback slots.
var (
	enumAppsCallback = syscall.NewCallback(func(hwnd uintptr, lParam uintptr) uintptr {
		ctx := (*enumAppsCtx)(unsafe.Pointer(lParam))
		if len(ctx.entries) >= 40 {
			return 0
		}
		vis, _, _ := procIsWindowVisible.Call(hwnd)
		if vis == 0 {
			return 1
		}
		cloaked := windowCloaked(hwnd)
		if cloaked != 0 {
			return 1
		}
		title := windowTitle(hwnd)
		if title == "" {
			return 1
		}
		exStyle, _, _ := procGetWindowLongPtrW.Call(hwnd, gwlExStyle)
		owner, _, _ := procGetWindow.Call(hwnd, gwOwner)
		className := windowClassName(hwnd)
		exePath, proc := windowProcessPath(hwnd)
		if !shouldIncludeSwitcherWindow(className, title, proc, exStyle, owner != 0, cloaked) {
			return 1
		}
		ctx.entries = append(ctx.entries, enumAppEntry{
			hwnd:        hwnd,
			exePath:     exePath,
			proc:        proc,
			title:       title,
			isFrontmost: hwnd == ctx.fg,
		})
		return 1
	})

	enumCaptureWindowsCallback = syscall.NewCallback(func(hwnd uintptr, lParam uintptr) uintptr {
		ctx := (*enumCaptureCtx)(unsafe.Pointer(lParam))
		if len(ctx.wins) >= protocol.MaxCaptureWins {
			return 0
		}
		vis, _, _ := procIsWindowVisible.Call(hwnd)
		if vis == 0 {
			return 1
		}
		title := windowTitle(hwnd)
		if title == "" {
			return 1
		}
		var rc winRect
		r, _, _ := procGetWindowRect.Call(hwnd, uintptr(unsafe.Pointer(&rc)))
		if r == 0 {
			return 1
		}
		fw := float64(rc.right-rc.left) / float64(ctx.width)
		fh := float64(rc.bottom-rc.top) / float64(ctx.height)
		if fw < 0.05 || fh < 0.05 {
			return 1
		}
		fr := protocol.NormalizedRect{
			X:      float64(rc.left) / float64(ctx.width),
			Y:      float64(rc.top) / float64(ctx.height),
			Width:  fw,
			Height: fh,
		}.Clamped()
		ctx.wins = append(ctx.wins, protocol.CaptureWindow{Title: title, Frame: fr})
		return 1
	})
)

func (d *Driver) RunningApps() []protocol.RunningApp {
	ctx := enumAppsCtx{fg: 0}
	ctx.fg, _, _ = procGetForegroundWindow.Call()
	_, _, _ = procEnumWindows.Call(enumAppsCallback, uintptr(unsafe.Pointer(&ctx)))
	runtime.KeepAlive(&ctx)
	apps := make([]protocol.RunningApp, 0, len(ctx.entries))
	totalIconBytes := 0
	for _, entry := range ctx.entries {
		appName := d.resolveAppDisplayName(entry.exePath, entry.proc, entry.title)
		app := protocol.RunningApp{
			BundleIdentifier: "hwnd:" + strconv.FormatUint(uint64(entry.hwnd), 10),
			Name:             formatRunningAppName(appName, entry.title),
			IsFrontmost:      entry.isFrontmost,
		}
		if totalIconBytes < maxTotalIcons {
			if pngBytes := d.extractIconPNG(entry.hwnd, entry.exePath); len(pngBytes) > 0 && totalIconBytes+len(pngBytes) <= maxTotalIcons {
				app.IconPNG = pngBytes
				totalIconBytes += len(pngBytes)
			}
		}
		apps = append(apps, app)
	}
	return apps
}

func (d *Driver) ActivateApp(id string) {
	if !strings.HasPrefix(id, "hwnd:") {
		return
	}
	val, err := strconv.ParseUint(strings.TrimPrefix(id, "hwnd:"), 10, 64)
	if err != nil || val == 0 {
		return
	}
	hwnd := uintptr(val)
	_, _, _ = procShowWindow.Call(hwnd, swRestore)
	_, _, _ = procSetForegroundWindow.Call(hwnd)
}

func (d *Driver) CaptureScreen(_ uint32) (image.Image, []protocol.CaptureDisplay, []protocol.CaptureWindow, error) {
	w, _, _ := procGetSystemMetrics.Call(smCXScreen)
	h, _, _ := procGetSystemMetrics.Call(smCYScreen)
	width, height := int(w), int(h)
	if width <= 0 || height <= 0 {
		return nil, nil, nil, errors.New("无法获取主显示器分辨率")
	}
	screenDC, _, _ := procGetDC.Call(0)
	if screenDC == 0 {
		return nil, nil, nil, errors.New("无法获取屏幕 DC")
	}
	defer procReleaseDC.Call(0, screenDC)
	memDC, _, _ := procCreateCompatibleDC.Call(screenDC)
	defer procDeleteDC.Call(memDC)
	bmp, _, _ := procCreateCompatibleBitmap.Call(screenDC, uintptr(width), uintptr(height))
	defer procDeleteObject.Call(bmp)
	oldObj, _, _ := procSelectObject.Call(memDC, bmp)

	ok, _, _ := procBitBlt.Call(memDC, 0, 0, uintptr(width), uintptr(height), screenDC, 0, 0, srcCopy)
	// Win32 requires bmp to be deselected from memDC before calling GetDIBits.
	_, _, _ = procSelectObject.Call(memDC, oldObj)
	if ok == 0 {
		return nil, nil, nil, errors.New("BitBlt 截图失败")
	}
	// Negative biHeight produces top-down BGRA scanlines matching Go image.RGBA.
	bmi := bitmapInfoHeader{
		biSize:     uint32(unsafe.Sizeof(bitmapInfoHeader{})),
		biWidth:    int32(width),
		biHeight:   int32(-height),
		biPlanes:   1,
		biBitCount: 32,
	}
	pix := make([]byte, width*height*4)
	rows, _, _ := procGetDIBits.Call(memDC, bmp, 0, uintptr(height), uintptr(unsafe.Pointer(&pix[0])), uintptr(unsafe.Pointer(&bmi)), 0)
	if rows == 0 {
		return nil, nil, nil, errors.New("GetDIBits 读取像素失败")
	}
	img := image.NewRGBA(image.Rect(0, 0, width, height))
	for i := 0; i < len(pix); i += 4 {
		img.Pix[i+0] = pix[i+2] // R
		img.Pix[i+1] = pix[i+1] // G
		img.Pix[i+2] = pix[i+0] // B
		img.Pix[i+3] = 255      // A
	}

	displays := []protocol.CaptureDisplay{{
		ID:          0,
		Name:        "主显示器",
		PixelWidth:  width,
		PixelHeight: height,
		IsPrimary:   true,
	}}
	ctx := enumCaptureCtx{width: width, height: height}
	_, _, _ = procEnumWindows.Call(enumCaptureWindowsCallback, uintptr(unsafe.Pointer(&ctx)))
	runtime.KeepAlive(&ctx)
	return img, displays, ctx.wins, nil
}

func (d *Driver) ConfirmPairing(clientName, deviceCode string) bool {
	title, _ := syscall.UTF16PtrFromString("云板（YunPad）配对请求")
	msg, _ := syscall.UTF16PtrFromString(
		"设备「" + clientName + "」请求控制此 Windows 电脑。\n\n配对码：" + deviceCode + "\n\n核对手机屏幕上的 6 位配对码一致后，点击「是」允许并记住。",
	)
	res, _, _ := procMessageBoxW.Call(0, uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), mbYesNo|mbIconQuestion|mbTopMost)
	return res == idYes
}
