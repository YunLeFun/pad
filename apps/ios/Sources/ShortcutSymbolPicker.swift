import SwiftUI
import UIKit

enum ShortcutSymbolCatalog {
    private static let aliases = [
        "箭头": "arrow", "方向": "arrow", "左": "left", "右": "right", "上": "up", "下": "down",
        "键盘": "keyboard", "命令": "command", "麦克风": "mic", "终端": "terminal",
        "时钟": "clock", "日历": "calendar", "时间": "clock", "计时": "timer",
        "播放": "play", "暂停": "pause", "音乐": "music", "音量": "speaker", "视频": "video",
        "图片": "photo", "照片": "photo", "相机": "camera", "截屏": "camera viewfinder",
        "星星": "star", "星标": "star", "闪电": "bolt", "爱心": "heart", "书签": "bookmark",
        "旗帜": "flag", "代码": "chevron left forwardslash chevron right", "会话": "bubble",
        "消息": "bubble", "编辑": "pencil", "复制": "doc on doc", "文件夹": "folder",
        "文件": "doc", "网络": "globe", "搜索": "magnifyingglass", "发送": "paperplane",
        "刷新": "arrow clockwise", "设置": "gear", "月亮": "moon", "太阳": "sun",
        "电脑": "desktopcomputer", "手机": "iphone", "窗口": "window", "屏幕": "display",
        "锁": "lock", "铃铛": "bell", "邮件": "envelope", "人物": "person", "房子": "house",
        "实心": "fill", "圆形": "circle", "方形": "square", "加号": "plus", "减号": "minus"
    ]

    static let names: [String] = {
        guard let url = Bundle.main.url(forResource: "SymbolNames", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let groups = try? JSONDecoder().decode([String: [String]].self, from: data)
        else { return [] }
        let system = ProcessInfo.processInfo
        let available = groups.flatMap { release, names -> [String] in
            let parts = release.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 2 else { return [] }
            let minimum = OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: 0)
            return system.isOperatingSystemAtLeast(minimum) ? names : []
        }.sorted()
        // Start with distinct pictograms instead of localized variants of digits.
        let featured = [
            "airplane", "car", "tram", "bicycle", "figure.walk", "map",
            "house", "building.2", "location", "mountain.2", "sun.max", "cloud",
            "flame", "leaf", "pawprint", "fish", "bird", "tortoise",
            "person", "person.2", "hand.tap", "face.smiling", "eye", "ear",
            "bell", "clock", "calendar", "timer", "envelope", "phone",
            "display", "laptopcomputer", "iphone", "headphones", "gamecontroller", "printer"
        ]
        let featuredSet = Set(featured)
        let availableSet = Set(available)
        return featured.filter(availableSet.contains) + available.filter { !featuredSet.contains($0) }
    }()

    static func matches(_ input: String) -> [String] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return names }
        let terms = query.split(whereSeparator: { $0.isWhitespace || $0 == "." })
            .flatMap { (aliases[String($0)] ?? String($0)).split(separator: " ").map(String.init) }
        guard !terms.isEmpty else { return [] }
        let exact = terms.joined(separator: ".")
        var prefix = [String]()
        var others = [String]()
        for name in names where terms.allSatisfy({ name.contains($0) }) {
            if name == exact { prefix.insert(name, at: 0) }
            else if name.hasPrefix(exact) { prefix.append(name) }
            else { others.append(name) }
        }
        // Accept an exact name added by a newer system before the next index refresh.
        if prefix.first != exact, UIImage(systemName: exact) != nil {
            prefix.insert(exact, at: 0)
        }
        return prefix + others
    }
}

struct ShortcutSymbolPicker: View {
    @Binding var selection: String?
    let color: Color
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let results = ShortcutSymbolCatalog.matches(query)
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
                ForEach(results, id: \.self) { name in
                    let selected = name == (selection ?? "command")
                    Button {
                        selection = name
                        dismiss()
                    } label: {
                        Image(systemName: name)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(selected ? color : Color.primary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(selected ? color.opacity(0.12) : Color(.secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 12).stroke(color, lineWidth: 1.5)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(16)
            .id(query)
        }
        .background(Color(.systemGroupedBackground))
        .overlay {
            if results.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("全部图标（\(results.count)）")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索名称或关键词，如 arrow、相机")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }
}
