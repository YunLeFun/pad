package winos

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestSelectAppDisplayName(t *testing.T) {
	tests := []struct {
		name        string
		proc        string
		peDesc      string
		peProduct   string
		windowTitle string
		want        string
	}{
		{
			name:        "localized Chinese peDesc wins over fallback",
			proc:        "WeChat.exe",
			peDesc:      "微信桌面版",
			peProduct:   "WeChat",
			windowTitle: "微信",
			want:        "微信桌面版",
		},
		{
			name:        "localized Chinese peProduct wins over fallback",
			proc:        "Feishu.exe",
			peDesc:      "Feishu",
			peProduct:   "飞书",
			windowTitle: "飞书",
			want:        "飞书",
		},
		{
			name:        "English WeChat upgrades to Chinese fallback",
			proc:        "WeChat.exe",
			peDesc:      "WeChat",
			peProduct:   "WeChat",
			windowTitle: "WeChat",
			want:        "微信",
		},
		{
			name:        "English Explorer upgrades to Chinese fallback",
			proc:        "Explorer.EXE",
			peDesc:      "Windows Explorer",
			peProduct:   "Microsoft® Windows® Operating System",
			windowTitle: "Downloads",
			want:        "文件资源管理器",
		},
		{
			name:        "English Taskmgr upgrades to Chinese fallback",
			proc:        "Taskmgr.exe",
			peDesc:      "Task Manager",
			peProduct:   "Microsoft® Windows® Operating System",
			windowTitle: "Task Manager",
			want:        "任务管理器",
		},
		{
			name:        "generic OS product name is ignored",
			proc:        "SomeTool.exe",
			peDesc:      "",
			peProduct:   "Microsoft® Windows® Operating System",
			windowTitle: "Tool",
			want:        "SomeTool",
		},
		{
			name:        "UWP ApplicationFrameHost uses window title",
			proc:        "ApplicationFrameHost.exe",
			peDesc:      "Application Frame Host",
			peProduct:   "Microsoft® Windows® Operating System",
			windowTitle: "设置",
			want:        "设置",
		},
		{
			name:        "UWP calculator uses window title",
			proc:        "ApplicationFrameHost.exe",
			peDesc:      "Application Frame Host",
			peProduct:   "Microsoft® Windows® Operating System",
			windowTitle: "计算器",
			want:        "计算器",
		},
		{
			name:        "developer app keeps readable peDesc",
			proc:        "Code.exe",
			peDesc:      "Visual Studio Code",
			peProduct:   "Visual Studio Code",
			windowTitle: "main.go",
			want:        "Visual Studio Code",
		},
		{
			name:        "todo placeholder description is ignored",
			proc:        "MyApp.exe",
			peDesc:      "TODO: <File description>",
			peProduct:   "TODO: <Product name>",
			windowTitle: "Window",
			want:        "MyApp",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			if got := selectAppDisplayName(tc.proc, tc.peDesc, tc.peProduct, tc.windowTitle); got != tc.want {
				t.Fatalf("selectAppDisplayName(%q, %q, %q, %q) = %q, want %q",
					tc.proc, tc.peDesc, tc.peProduct, tc.windowTitle, got, tc.want)
			}
		})
	}
}

func TestFormatRunningAppName(t *testing.T) {
	if got := formatRunningAppName("微信", "微信"); got != "微信" {
		t.Fatalf("expected deduped title, got %q", got)
	}
	if got := formatRunningAppName("微信", "朋友圈"); got != "微信 · 朋友圈" {
		t.Fatalf("expected joined title, got %q", got)
	}
	if got := formatRunningAppName("Notepad", "notepad"); got != "Notepad" {
		t.Fatalf("expected case-insensitive dedupe, got %q", got)
	}
	if got := formatRunningAppName("", "设置"); got != "设置" {
		t.Fatalf("expected window title fallback, got %q", got)
	}
}

func TestTruncateRunesUTF8Safe(t *testing.T) {
	long := strings.Repeat("中文标题", 20)
	got := truncateRunes(long, 48)
	if !utf8.ValidString(got) {
		t.Fatalf("truncated string is not valid UTF-8: %q", got)
	}
	if gotRunes := utf8.RuneCountInString(got); gotRunes != 49 {
		t.Fatalf("expected 48 runes plus ellipsis (49), got %d", gotRunes)
	}
	if !strings.HasSuffix(got, "…") {
		t.Fatalf("expected ellipsis suffix, got %q", got)
	}
	if gotShort := truncateRunes("短标题", 48); gotShort != "短标题" {
		t.Fatalf("short string should be unchanged, got %q", gotShort)
	}
}

func TestShouldIncludeSwitcherWindow(t *testing.T) {
	tests := []struct {
		name      string
		className string
		title     string
		procName  string
		exStyle   uintptr
		hasOwner  bool
		cloaked   uint32
		want      bool
	}{
		{"Explorer folder", "CabinetWClass", "Downloads", "explorer.exe", 0, false, 0, true},
		{"Antigravity", "Chrome_WidgetWin_1", "bot - Antigravity", "Antigravity.exe", 0, false, 0, true},
		{"Chrome", "Chrome_WidgetWin_1", "GitHub", "chrome.exe", 0, false, 0, true},
		{"NVIDIA App main window", "Chrome_WidgetWin_1", "NVIDIA App", "NVIDIA App.exe", 0, false, 0, true},
		{"Clash Verge", "Tauri Window", "Clash Verge", "clash-verge.exe", 0, false, 0, true},
		{"Battle.net", "Qt5QWindowIcon", "战网", "Battle.net.exe", 0, false, 0, true},
		{"Cloaked TextInputHost", "Windows.UI.Core.CoreWindow", "Windows 输入体验", "TextInputHost.exe", 0, false, 1, false},
		{"Cloaked PowerToys", "WinUIDesktopWin32WindowClass", "PowerToys Quick Access (Preview)", "PowerToys.QuickAccess.exe", 0, false, 2, false},
		{"Cloaked WebView2", "Chrome_WidgetWin_1", "wv_1001", "msedgewebview2.exe", 0, false, 1, false},
		{"Tool window", "MyTool", "Floating", "app.exe", wsExToolWindow, false, 0, false},
		{"NoActivate overlay", "Overlay", "Logi Overlay", "logi.exe", wsExNoActivate, false, 0, false},
		{"Owned popup", "#32770", "Dialog", "app.exe", 0, true, 0, false},
		{"Explicit WS_EX_APPWINDOW overrides tool/owner", "MyApp", "Main", "app.exe", wsExAppWindow | wsExToolWindow, true, 0, true},
		{"Progman desktop", "Progman", "Program Manager", "explorer.exe", 0, false, 0, false},
		{"Program Manager title", "CustomClass", "Program Manager", "explorer.exe", 0, false, 0, false},
		{"IME StatusBarWnd", "WeTypeStatus", "StatusBarWnd", "WeType.exe", 0, false, 0, false},
		{"NVIDIA Overlay process", "CEF-OSC-WIDGET", "NVIDIA GeForce Overlay", "NVIDIA Overlay.exe", 0, false, 0, false},
		{"TextInputHost process uncloaked", "Windows.UI.Core.CoreWindow", "Windows 输入体验", "TextInputHost.exe", 0, false, 0, false},
		{"Logi Overlay process", "Window", "MainWindow", "logioptionsplus_overlay.exe", 0, false, 0, false},
		{"Empty title", "CabinetWClass", "   ", "explorer.exe", 0, false, 0, false},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got := shouldIncludeSwitcherWindow(tc.className, tc.title, tc.procName, tc.exStyle, tc.hasOwner, tc.cloaked)
			if got != tc.want {
				t.Fatalf("shouldIncludeSwitcherWindow(%q, %q, %q, %#x, %v, %d) = %v, want %v",
					tc.className, tc.title, tc.procName, tc.exStyle, tc.hasOwner, tc.cloaked, got, tc.want)
			}
		})
	}
}
