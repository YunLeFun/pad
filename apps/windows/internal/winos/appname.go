package winos

import (
	"strings"
	"unicode/utf8"
)

func trimExeSuffix(name string) string {
	if len(name) > 4 && strings.EqualFold(name[len(name)-4:], ".exe") {
		return name[:len(name)-4]
	}
	return name
}

func truncateRunes(s string, maxRunes int) string {
	s = strings.TrimSpace(s)
	if maxRunes <= 0 || utf8.RuneCountInString(s) <= maxRunes {
		return s
	}
	r := []rune(s)
	return string(r[:maxRunes]) + "…"
}

func hasNonASCII(s string) bool {
	for _, r := range s {
		if r > 0x7F {
			return true
		}
	}
	return false
}

func sanitizeVersionString(name string) string {
	s := strings.Trim(strings.TrimSpace(name), "\x00 \t\r\n")
	if isGenericVersionName(s) {
		return ""
	}
	return s
}

func isGenericVersionName(name string) bool {
	s := strings.ToLower(strings.Trim(strings.TrimSpace(name), "\x00 \t\r\n"))
	if s == "" || strings.HasPrefix(s, "todo:") {
		return true
	}
	switch s {
	case "microsoft® windows® operating system",
		"microsoft windows operating system",
		"windows® operating system",
		"windows operating system",
		"application frame host":
		return true
	}
	return false
}

func isUWPFrameHost(procName string) bool {
	lower := strings.ToLower(strings.TrimSpace(procName))
	return lower == "applicationframehost.exe" || lower == "wwahost.exe"
}

var chineseFallbackAppNames = map[string]string{
	"wechat":             "微信",
	"weixin":             "微信",
	"wework":             "企业微信",
	"wxwork":             "企业微信",
	"feishu":             "飞书",
	"lark":               "飞书",
	"dingtalk":           "钉钉",
	"cloudmusic":         "网易云音乐",
	"qqmusic":            "QQ音乐",
	"kugou":              "酷狗音乐",
	"kwmusic":            "酷我音乐",
	"douyin":             "抖音",
	"doubao":             "豆包",
	"bilibili":           "哔哩哔哩",
	"baidunetdisk":       "百度网盘",
	"quarkclouddrive":    "夸克网盘",
	"aliyundrive":        "阿里云盘",
	"adrive":             "阿里云盘",
	"wps":                "WPS Office",
	"et":                 "WPS 表格",
	"wpp":                "WPS 演示",
	"yuque":              "语雀",
	"yuanbao":            "腾讯元宝",
	"thunder":            "迅雷",
	"sunloginclient":     "向日葵远程控制",
	"explorer":           "文件资源管理器",
	"taskmgr":            "任务管理器",
	"notepad":            "记事本",
	"mspaint":            "画图",
	"calc":               "计算器",
	"calculatorapp":      "计算器",
	"snippingtool":       "截图工具",
	"mstsc":              "远程桌面",
	"cmd":                "命令提示符",
	"windowsterminal":    "终端",
	"wt":                 "终端",
	"regedit":            "注册表编辑器",
	"control":            "控制面板",
	"mmc":                "管理控制台",
	"screenclippinghost": "截图工具",
	"systemsettings":     "设置",
}

func localizedFallbackAppName(procName string) string {
	base := strings.ToLower(strings.TrimSpace(trimExeSuffix(procName)))
	return chineseFallbackAppNames[base]
}

func selectAppDisplayName(procName, peDesc, peProduct, windowTitle string) string {
	if isUWPFrameHost(procName) {
		return truncateRunes(windowTitle, 48)
	}
	peDesc = sanitizeVersionString(peDesc)
	peProduct = sanitizeVersionString(peProduct)
	if peDesc != "" && hasNonASCII(peDesc) {
		return peDesc
	}
	if peProduct != "" && hasNonASCII(peProduct) {
		return peProduct
	}
	if fb := localizedFallbackAppName(procName); fb != "" {
		return fb
	}
	if peDesc != "" {
		return peDesc
	}
	if peProduct != "" {
		return peProduct
	}
	if base := strings.TrimSpace(trimExeSuffix(procName)); base != "" {
		return base
	}
	return truncateRunes(windowTitle, 48)
}

func formatRunningAppName(appName, windowTitle string) string {
	appName = strings.TrimSpace(appName)
	windowTitle = strings.TrimSpace(windowTitle)
	if appName == "" {
		return truncateRunes(windowTitle, 48)
	}
	if windowTitle == "" || strings.EqualFold(appName, windowTitle) {
		return appName
	}
	return appName + " · " + truncateRunes(windowTitle, 48)
}

const (
	wsExToolWindow = 0x00000080
	wsExAppWindow  = 0x00040000
	wsExNoActivate = 0x08000000
)

func shouldIncludeSwitcherWindow(className, title, procName string, exStyle uintptr, hasOwner bool, cloaked uint32) bool {
	trimmedTitle := strings.TrimSpace(title)
	if trimmedTitle == "" {
		return false
	}
	if cloaked != 0 {
		return false
	}
	switch strings.ToLower(strings.TrimSpace(className)) {
	case "progman", "workerw", "shell_traywnd", "shell_secondarytraywnd":
		return false
	}
	switch trimmedTitle {
	case "Program Manager", "StatusBarWnd":
		return false
	}
	switch strings.ToLower(strings.TrimSpace(procName)) {
	case "nvidia overlay.exe", "textinputhost.exe", "logioptionsplus_overlay.exe":
		return false
	}
	if exStyle&wsExAppWindow == 0 {
		if exStyle&wsExToolWindow != 0 {
			return false
		}
		if exStyle&wsExNoActivate != 0 {
			return false
		}
		if hasOwner {
			return false
		}
	}
	return true
}
