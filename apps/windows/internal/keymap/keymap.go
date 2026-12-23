package keymap

import (
	"strings"

	"fun.yunle.pad/winhost/internal/protocol"
)

// Windows Virtual-Key Codes (WinUser.h).
const (
	VKBack       uint16 = 0x08
	VKTab        uint16 = 0x09
	VKReturn     uint16 = 0x0D
	VKShift      uint16 = 0x10
	VKControl    uint16 = 0x11
	VKMenu       uint16 = 0x12 // Alt
	VKEscape     uint16 = 0x1B
	VKSpace      uint16 = 0x20
	VKLeft       uint16 = 0x25
	VKUp         uint16 = 0x26
	VKRight      uint16 = 0x27
	VKDown       uint16 = 0x28
	VKDelete     uint16 = 0x2E
	VKLWin       uint16 = 0x5B
	VKF4         uint16 = 0x73
	VKF5         uint16 = 0x74
	VKF6         uint16 = 0x75
	VKLShift     uint16 = 0xA0
	VKLControl   uint16 = 0xA2
	VKLMenu      uint16 = 0xA4
	VKVolumeMute uint16 = 0xAD
	VKVolumeDown uint16 = 0xAE
	VKVolumeUp   uint16 = 0xAF
	VKOEMPlus    uint16 = 0xBB
	VKOEMMinus   uint16 = 0xBD
	VKOEM4       uint16 = 0xDB // [
	VKOEM6       uint16 = 0xDD // ]
)

type ActionKind uint8

const (
	ActionKeyChord ActionKind = iota
	ActionLockScreen
)

type MappedKey struct {
	Kind      ActionKind
	VK        uint16
	Modifiers []uint16 // Windows VK modifier codes to press before VK and release after
}

var macKeyToVK = map[uint16]uint16{
	protocol.KeyReturn:        VKReturn,
	protocol.KeyTab:           VKTab,
	protocol.KeySpace:         VKSpace,
	protocol.KeyDelete:        VKBack,
	protocol.KeyEscape:        VKEscape,
	protocol.KeyCommand:       VKLControl,
	protocol.KeyLeftShift:     VKLShift,
	protocol.KeyOption:        VKLMenu,
	protocol.KeyControl:       VKLControl,
	protocol.KeyF5:            VKF5,
	protocol.KeyF6:            VKF6,
	protocol.KeyForwardDelete: VKDelete,
	protocol.KeyLeftArrow:     VKLeft,
	protocol.KeyRightArrow:    VKRight,
	protocol.KeyDownArrow:     VKDown,
	protocol.KeyUpArrow:       VKUp,
	protocol.KeyA:             'A',
	protocol.KeyB:             'B',
	protocol.KeyC:             'C',
	protocol.KeyD:             'D',
	protocol.KeyE:             'E',
	protocol.KeyF:             'F',
	protocol.KeyG:             'G',
	protocol.KeyH:             'H',
	protocol.KeyI:             'I',
	protocol.KeyJ:             'J',
	protocol.KeyK:             'K',
	protocol.KeyL:             'L',
	protocol.KeyM:             'M',
	protocol.KeyN:             'N',
	protocol.KeyO:             'O',
	protocol.KeyP:             'P',
	protocol.KeyQ:             'Q',
	protocol.KeyR:             'R',
	protocol.KeyS:             'S',
	protocol.KeyT:             'T',
	protocol.KeyU:             'U',
	protocol.KeyV:             'V',
	protocol.KeyW:             'W',
	protocol.KeyX:             'X',
	protocol.KeyY:             'Y',
	protocol.KeyZ:             'Z',
	protocol.KeyZero:          '0',
	protocol.KeyOne:           '1',
	protocol.KeyTwo:           '2',
	protocol.KeyThree:         '3',
	protocol.KeyFour:          '4',
	protocol.KeyFive:          '5',
	protocol.KeySix:           '6',
	protocol.KeySeven:         '7',
	protocol.KeyEight:         '8',
	protocol.KeyNine:          '9',
	protocol.KeyEqual:         VKOEMPlus,
	protocol.KeyMinus:         VKOEMMinus,
	protocol.KeyLeftBracket:   VKOEM4,
	protocol.KeyRightBracket:  VKOEM6,
}

func IsTerminalProcess(name string) bool {
	n := strings.ToLower(name)
	for _, tok := range []string{
		"windowsterminal", "wt.exe", "powershell", "pwsh", "cmd.exe",
		"conhost", "alacritty", "wezterm", "kitty", "tabby", "mintty", "bash",
	} {
		if strings.Contains(n, tok) {
			return true
		}
	}
	return false
}

// MapKeyTap converts macOS virtual keycodes and modifier flags to idiomatic Windows shortcuts.
func MapKeyTap(macKey uint16, mods uint8, _ string) (MappedKey, bool) {
	hasCmd := (mods & protocol.ModCommand) != 0
	hasCtrl := (mods & protocol.ModControl) != 0
	hasAlt := (mods & protocol.ModOption) != 0
	hasShift := (mods & protocol.ModShift) != 0

	// macOS Lock Screen (Ctrl+Cmd+Q) -> Windows LockWorkStation.
	if macKey == protocol.KeyQ && hasCtrl && hasCmd && !hasAlt && !hasShift {
		return MappedKey{Kind: ActionLockScreen}, true
	}
	// macOS App Switcher (Cmd+Tab) -> Windows Alt+Tab.
	if macKey == protocol.KeyTab && hasCmd && !hasCtrl && !hasAlt {
		var m []uint16
		m = append(m, VKLMenu)
		if hasShift {
			m = append(m, VKLShift)
		}
		return MappedKey{Kind: ActionKeyChord, VK: VKTab, Modifiers: m}, true
	}
	// macOS Quit (Cmd+Q) -> Windows Alt+F4.
	if macKey == protocol.KeyQ && hasCmd && !hasCtrl && !hasAlt && !hasShift {
		return MappedKey{Kind: ActionKeyChord, VK: VKF4, Modifiers: []uint16{VKLMenu}}, true
	}
	// macOS Spotlight (Cmd+Space) -> Windows key (Start search).
	if macKey == protocol.KeySpace && hasCmd && !hasCtrl && !hasAlt && !hasShift {
		return MappedKey{Kind: ActionKeyChord, VK: VKLWin}, true
	}

	// macOS word-wise caret movement (Option+Left/Right, optional Shift) -> Windows Ctrl+Left/Right.
	if (macKey == protocol.KeyLeftArrow || macKey == protocol.KeyRightArrow) && hasAlt && !hasCmd && !hasCtrl {
		m := []uint16{VKLControl}
		if hasShift {
			m = append(m, VKLShift)
		}
		vk := VKLeft
		if macKey == protocol.KeyRightArrow {
			vk = VKRight
		}
		return MappedKey{Kind: ActionKeyChord, VK: vk, Modifiers: m}, true
	}

	vk, ok := macKeyToVK[macKey]
	if !ok {
		return MappedKey{}, false
	}

	// Default mapping: Cmd and Ctrl both map to Windows Ctrl (so Cmd+C/V/X/Z/A/F/T/W work natively,
	// and terminal Ctrl+C / Ctrl+U also stay intact).
	var winMods []uint16
	if hasCmd || hasCtrl {
		winMods = append(winMods, VKLControl)
	}
	if hasAlt {
		winMods = append(winMods, VKLMenu)
	}
	if hasShift {
		winMods = append(winMods, VKLShift)
	}
	return MappedKey{Kind: ActionKeyChord, VK: vk, Modifiers: winMods}, true
}

func MapModifierTap(macKey uint16) (uint16, bool) {
	switch macKey {
	case protocol.KeyLeftShift:
		return VKLShift, true
	case protocol.KeyControl, protocol.KeyCommand:
		return VKLControl, true
	case protocol.KeyOption:
		return VKLMenu, true
	default:
		return 0, false
	}
}

func MapMediaKey(key string) (uint16, bool) {
	switch key {
	case "volumeUp":
		return VKVolumeUp, true
	case "volumeDown":
		return VKVolumeDown, true
	case "mute":
		return VKVolumeMute, true
	default:
		return 0, false
	}
}
