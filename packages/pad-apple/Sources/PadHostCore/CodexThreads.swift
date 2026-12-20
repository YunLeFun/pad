#if os(macOS)
import AppKit
import Foundation
import PadProtocol

enum CodexThreads {
    struct Page: Decodable, Sendable {
        struct Entry: Decodable, Sendable {
            let id: UUID
            let cwd: String
            let name: String?
            let updatedAt: Int64
        }
        let data: [Entry]
        let nextCursor: String?
    }

    enum Failure: Error, LocalizedError {
        case missing, unavailable, invalid
        var errorDescription: String? {
            switch self {
            case .missing: "在 Mac 上未找到 Codex CLI，请先安装。"
            case .unavailable: "无法读取本机会话，请检查 Mac 上的 Codex CLI 后重试。"
            case .invalid: "会话列表已失效，请刷新。"
            }
        }
    }

    /// Run one local stdio request off the main actor. Do not use a shell or expose a listener.
    static func list(cursor: String?, threadID: UUID? = nil, directory: String? = nil) throws -> Page {
        if let threadID {
            struct Metadata: Decodable { let thread: Page.Entry }
            let result: Metadata = try request("thread/read", params: [
                "threadId": threadID.uuidString.lowercased(), "includeTurns": false
            ])
            guard result.thread.id == threadID else { throw Failure.invalid }
            return Page(data: [result.thread], nextCursor: nil)
        }
        var params: [String: Any] = ["limit": 100, "archived": false, "sortKey": "updated_at"]
        params["cursor"] = cursor
        params["cwd"] = directory
        return try request("thread/list", params: params)
    }

    private struct Archived: Decodable {}
    static func archive(_ id: UUID) throws {
        let _: Archived = try request("thread/archive", params: ["threadId": id.uuidString.lowercased()])
    }

    private struct Reply: Decodable { let id: Int?; let error: RPCError? }
    private struct RPCError: Decodable {}
    private struct Response<Result: Decodable>: Decodable { let result: Result }

    private static func request<Result: Decodable>(_ method: String, params: [String: Any]) throws -> Result {
        let paths = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                     "/Applications/ChatGPT.app/Contents/Resources/codex",
                     "/Applications/Codex.app/Contents/Resources/codex"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else { throw Failure.missing }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        defer {
            timeout.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
        func write(_ message: [String: Any]) throws {
            var bytes = try JSONSerialization.data(withJSONObject: message)
            bytes.append(10)
            try input.fileHandleForWriting.write(contentsOf: bytes)
        }
        try write(["method": "initialize", "id": 1, "params": [
            "clientInfo": ["name": "yunpad", "title": "YunPad", "version": "1.0"]
        ]])
        let decoder = JSONDecoder()
        var buffer = Data()
        while process.isRunning {
            let bytes = output.fileHandleForReading.availableData
            guard !bytes.isEmpty, buffer.count + bytes.count <= 16 * 1024 * 1024 else { break }
            buffer.append(bytes)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let reply = try? decoder.decode(Reply.self, from: line), let id = reply.id else { continue }
                guard reply.error == nil else { throw Failure.unavailable }
                if id == 1 {
                    try write(["method": "initialized", "params": [String: String]()])
                    try write(["method": method, "id": 2, "params": params])
                } else if id == 2 {
                    return try decoder.decode(Response<Result>.self, from: line).result
                }
            }
        }
        throw Failure.unavailable
    }

    struct Catalog {
        private var projects: [String: UUID] = [:]
        private var archived: Set<UUID> = []

        mutating func markArchived(_ id: UUID) {
            archived.insert(id)
            indexed[id] = nil
        }

        private var indexed: [UUID: PadCodexThread] = [:]
        private var labels: [String: String] = [:]
        private var usedLabels: Set<String> = []

        private mutating func projectName(_ directory: URL) -> String {
            if let label = labels[directory.path] { return label }
            let folder = directory.lastPathComponent
            var name = folder.isEmpty || folder == "/" ? "其他项目" : String(folder.prefix(100))
            if usedLabels.contains(name) {
                let parent = directory.deletingLastPathComponent().lastPathComponent
                let base = name + " · " + parent.prefix(60)
                name = base
                var index = 2
                while usedLabels.contains(name) {
                    name = "\(base) \(index)"
                    index += 1
                }
            }
            labels[directory.path] = name
            usedLabels.insert(name)
            return name
        }
        private(set) var cursor: String?
        private var projectCursors: [UUID: String] = [:]

        func directory(for project: UUID) -> String? {
            projects.first { $0.value == project }?.key
        }

        func nextCursor(for project: UUID?) -> String? {
            if let project { return projectCursors[project] }
            return cursor
        }

        mutating func consumeProject(_ page: Page, project: UUID, more: Bool) -> [PadCodexThread] {
            guard let path = directory(for: project) else { return [] }
            let saved = cursor
            let scoped = page.data.filter { URL(fileURLWithPath: $0.cwd).standardizedFileURL.path == path }
            let rows = consume(Page(data: scoped, nextCursor: nil), more: false)
            cursor = saved
            let prior = more ? projectCursors[project] : nil
            projectCursors[project] = prior == page.nextCursor ? nil : page.nextCursor
            return rows
        }

        mutating func consume(_ page: Page, more: Bool) -> [PadCodexThread] {
            if !more { cursor = nil }
            cursor = page.nextCursor == cursor ? nil : page.nextCursor
            var seen = Set<UUID>()
            return page.data.compactMap { entry in
                guard !archived.contains(entry.id), seen.insert(entry.id).inserted else { return nil }
                let directory = URL(fileURLWithPath: entry.cwd).standardizedFileURL
                let projectID = projects[directory.path] ?? UUID()
                projects[directory.path] = projectID
                let title = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let project = projectName(directory)
                let row = PadCodexThread(id: entry.id, projectID: projectID,
                                      project: project,
                                      title: title.isEmpty ? "未命名会话" : String(title.prefix(200)),
                                      updatedAt: Date(timeIntervalSince1970: TimeInterval(entry.updatedAt)))
                indexed[entry.id] = row
                return row
            }
        }

        mutating func indexSelection(_ page: Page) {
            let saved = cursor
            _ = consume(page, more: false)
            cursor = saved
        }

        func resolve(_ signal: CodexSelection) -> PadCodexThread? {
            switch signal {
            case .id(let id): return indexed[id]
            case .title(let title):
                let matches = indexed.values.filter { $0.title == title && $0.title != "未命名会话" }
                return matches.count == 1 ? matches.first : nil
            }
        }

        func link(for id: UUID) -> URL? {
            guard indexed[id] != nil else { return nil }
            return URL(string: "codex://threads/\(id.uuidString.lowercased())")
        }
    }

    @MainActor static func open(_ url: URL) async throws {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: PadAppProfile.codexBundleID)
        else { throw Failure.missing }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await workspace.open([url], withApplicationAt: app, configuration: config)
    }
}
#endif
