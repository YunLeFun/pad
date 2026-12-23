package keymap

import (
	"testing"

	"fun.yunle.pad/winhost/internal/protocol"
)

func TestMapKeyTapWindowsIdioms(t *testing.T) {
	// Cmd+C -> Ctrl+C
	m, ok := MapKeyTap(protocol.KeyC, protocol.ModCommand, "notepad.exe")
	if !ok || m.VK != 'C' || len(m.Modifiers) != 1 || m.Modifiers[0] != VKLControl {
		t.Fatalf("expected Ctrl+C, got %+v", m)
	}
	// Cmd+Tab -> Alt+Tab
	m, ok = MapKeyTap(protocol.KeyTab, protocol.ModCommand, "explorer.exe")
	if !ok || m.VK != VKTab || len(m.Modifiers) != 1 || m.Modifiers[0] != VKLMenu {
		t.Fatalf("expected Alt+Tab, got %+v", m)
	}
	// Ctrl+Cmd+Q -> LockScreen
	m, ok = MapKeyTap(protocol.KeyQ, protocol.ModControl|protocol.ModCommand, "")
	if !ok || m.Kind != ActionLockScreen {
		t.Fatalf("expected LockScreen, got %+v", m)
	}
	// Terminal Ctrl+C preserved
	m, ok = MapKeyTap(protocol.KeyC, protocol.ModControl, "WindowsTerminal.exe")
	if !ok || m.VK != 'C' || len(m.Modifiers) != 1 || m.Modifiers[0] != VKLControl {
		t.Fatalf("expected terminal Ctrl+C, got %+v", m)
	}
	// Bare Shift tap
	vk, ok := MapModifierTap(protocol.KeyLeftShift)
	if !ok || vk != VKLShift {
		t.Fatalf("expected VK_LSHIFT, got %v %v", vk, ok)
	}
	// Option+Left/Right (word-wise caret) -> Ctrl+Left/Right (preserving Shift)
	m, ok = MapKeyTap(protocol.KeyLeftArrow, protocol.ModOption, "chrome.exe")
	if !ok || m.VK != VKLeft || len(m.Modifiers) != 1 || m.Modifiers[0] != VKLControl {
		t.Fatalf("expected Ctrl+Left, got %+v", m)
	}
	m, ok = MapKeyTap(protocol.KeyRightArrow, protocol.ModOption|protocol.ModShift, "chrome.exe")
	if !ok || m.VK != VKRight || len(m.Modifiers) != 2 || m.Modifiers[0] != VKLControl || m.Modifiers[1] != VKLShift {
		t.Fatalf("expected Ctrl+Shift+Right, got %+v", m)
	}
}
