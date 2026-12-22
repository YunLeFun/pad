import Foundation
import Observation
import PadProtocol

@MainActor @Observable
public final class PadCodexBrowser {
    public private(set) var threads: [PadCodexThread] = []
    public private(set) var current: PadCodexThread?
    // Preserve the last confirmed navigation position when the window exposes no title.
    public var position: PadCodexThread? { current ?? recent.first }
    public private(set) var loadingProject = false
    private var snapshots: [UUID: [PadCodexThread]] = [:]
    private var receivedList = false
    private var projectRequest: UUID?
    private var projectID: UUID?
    private var projectRows: [PadCodexThread] = []
    private var failedProject: UUID?
    @ObservationIgnored private var projectTimeout: Task<Void, Never>?
    public private(set) var recent: [PadCodexThread] = []
    public private(set) var hasMore = false
    public private(set) var loading = false
    public private(set) var opening: UUID?
    public private(set) var error: String?
    public private(set) var lastOpenRequest: UUID?
    public var previous: PadCodexThread? { recent.count == 2 ? recent[1] : nil }
    private var selectionRequest: UUID?
    private var selectionDeadline = ContinuousClock.now
    private var suppressOldSelectionUntil = ContinuousClock.now
    private var request: UUID?
    private var archiveTarget: UUID?
    public private(set) var lastArchiveRequest: UUID?
    private var target: PadCodexThread?
    private var appending = false
    @ObservationIgnored private var timeout: Task<Void, Never>?

    func beginSelection() -> UUID? {
        guard opening == nil, ContinuousClock.now >= suppressOldSelectionUntil else { return nil }
        if selectionRequest != nil {
            guard ContinuousClock.now >= selectionDeadline else { return nil }
            clearSelection()
        }
        selectionDeadline = .now + .seconds(4)
        let token = UUID()
        selectionRequest = token
        return token
    }

    func clearSelection() {
        selectionRequest = nil
        current = nil
    }

    func selected(_ token: UUID, thread: PadCodexThread?) {
        guard token == selectionRequest, opening == nil else { return }
        selectionRequest = nil
        guard thread != current else { return }
        current = thread
        if let thread { remember(thread) }
    }

    private func remember(_ thread: PadCodexThread) {
        recent = [thread] + recent.filter { $0.id != thread.id }.prefix(1)
    }

    public var displayedThreads: [PadCodexThread] {
        var rows = threads.filter { snapshots[$0.projectID] == nil }
        for snapshot in snapshots.values { rows.append(contentsOf: snapshot) }
        if let position, !rows.contains(where: { $0.id == position.id }) { rows.append(position) }
        return rows
    }

    public var projectThreads: [PadCodexThread] {
        guard let position else { return [] }
        if let snapshot = snapshots[position.projectID], snapshot.contains(where: { $0.id == position.id }) {
            return snapshot
        }
        return displayedThreads.filter { $0.projectID == position.projectID }.sorted(by: PadCodexProject.precedes)
    }

    public func neighbor(_ direction: Direction) -> PadCodexThread? {
        guard let position, !loadingProject else { return nil }
        let rows = projectThreads
        guard let index = rows.firstIndex(where: { $0.id == position.id }) else { return nil }
        let destination = index + direction.rawValue
        if rows.indices.contains(destination) { return rows[destination] }

        guard let project = adjacentProject(direction) else { return nil }
        if direction == .down { return project.threads.first }
        // A global page may contain only the newest rows of the preceding project.
        guard !hasMore || snapshots[project.id] != nil else { return nil }
        return project.threads.last
    }

    private func adjacentProject(_ direction: Direction) -> PadCodexProject? {
        guard let position else { return nil }
        // Scoped snapshots can be older than the global cursor. Don't skip unseen projects.
        let rows = hasMore ? threads : displayedThreads
        let projects = PadCodexProject.groups(rows, matching: "")
        guard let index = projects.firstIndex(where: { $0.id == position.projectID }) else { return nil }
        let adjacent = index + direction.rawValue
        guard projects.indices.contains(adjacent) else { return nil }
        let project = projects[adjacent]
        if let snapshot = snapshots[project.id] {
            return PadCodexProject(id: project.id, name: project.name, threads: snapshot)
        }
        return project
    }

    var needsNavigationPage: Bool {
        guard let position, request == nil, error == nil else { return false }
        if !receivedList { return true }
        guard hasMore, !loadingProject else { return false }
        let rows = projectThreads
        if rows.first?.id == position.id && !threads.contains(where: { $0.projectID == position.projectID }) {
            return true
        }
        return rows.last?.id == position.id && adjacentProject(.down) == nil
    }

    var previousProjectToLoad: UUID? {
        guard hasMore, request == nil, !loadingProject, error == nil,
              let position, projectThreads.first?.id == position.id,
              let previous = adjacentProject(.up), snapshots[previous.id] == nil,
              failedProject != previous.id else { return nil }
        return previous.id
    }

    func beginPreviousProject() -> PadCommand? {
        guard let project = previousProjectToLoad else { return nil }
        return startProject(project)
    }

    public enum Direction: Int { case up = -1, down = 1 }

    func beginProject(refresh: Bool = false) -> PadCommand? {
        guard let anchor = position, !loadingProject else { return nil }
        let project = anchor.projectID
        if !refresh {
            guard failedProject != project, snapshots[project]?.contains(where: { $0.id == anchor.id }) != true else { return nil }
        }
        failedProject = nil
        return startProject(project)
    }

    private func startProject(_ project: UUID) -> PadCommand {
        projectID = project
        projectRows = []
        loadingProject = true
        return projectPage(project, more: false)
    }

    private func projectPage(_ project: UUID, more: Bool) -> PadCommand {
        let token = UUID()
        projectRequest = token
        projectTimeout?.cancel()
        projectTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, self?.projectRequest == token else { return }
            self?.endProject("项目会话加载超时，请刷新。")
        }
        return .codexList(request: token, more: more, project: project)
    }

    func isProjectRequest(_ id: UUID) -> Bool { projectRequest == id }

    func receiveProject(_ id: UUID, page: [PadCodexThread], more: Bool, error: String?) -> PadCommand? {
        guard projectRequest == id, let project = projectID else { return nil }
        guard error == nil else { endProject(error); return nil }
        var seen = Set(projectRows.map(\.id))
        projectRows.append(contentsOf: page.filter { $0.projectID == project && seen.insert($0.id).inserted })
        if more && (position?.projectID == project || adjacentProject(.up)?.id == project) {
            return projectPage(project, more: true)
        }
        if !more {
            snapshots[project] = projectRows.sorted(by: PadCodexProject.precedes)
            if let position, position.projectID == project, !seen.contains(position.id) {
                failedProject = project
            }
        }
        endProject(nil)
        return beginProject()
    }

    func endProject(_ message: String?) {
        if let message { failedProject = projectID; error = message }
        projectTimeout?.cancel()
        projectTimeout = nil
        loadingProject = false
        projectID = nil
        projectRequest = nil
        projectRows = []
    }

    func begin(more: Bool = false, target: PadCodexThread? = nil, token: UUID = UUID()) -> UUID? {
        guard request == nil, !more || hasMore else { return nil }
        let id = token
        request = id
        if target != nil { selectionRequest = nil }
        self.target = target
        opening = target?.id
        loading = target == nil
        appending = more
        error = nil
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, self?.request == id else { return }
            self?.finish("Mac 响应超时，请刷新重试。")
        }
        return id
    }

    func receive(_ id: UUID, threads page: [PadCodexThread], more: Bool, error: String?) {
        guard id == request, loading else { return }
        if error == nil {
            if receivedList && !appending {
                // The current project has its own refresh request. Other snapshots
                // must not mask new timestamps or resurrect removed projects.
                snapshots = snapshots.filter { $0.key == position?.projectID }
            }
            receivedList = true
            var combined = appending ? threads : []
            var seen = Set(combined.map(\.id))
            combined.append(contentsOf: page.filter { seen.insert($0.id).inserted })
            threads = combined
            hasMore = more
            let byID = Dictionary(uniqueKeysWithValues: combined.map { ($0.id, $0) })
            recent = recent.map { byID[$0.id] ?? $0 }
        }
        finish(error)
    }

    func beginArchive(_ token: UUID, thread: UUID) -> Bool {
        guard let row = displayedThreads.first(where: { $0.id == thread }),
              begin(target: row, token: token) != nil else {
            error = "会话列表正在更新或已过期，请稍后重试。"
            return false
        }
        archiveTarget = thread
        return true
    }

    func archived(_ id: UUID, error: String?) {
        guard id == request, let thread = archiveTarget else { return }
        if error == nil {
            if current?.id == thread { clearSelection() }
            threads.removeAll { $0.id == thread }
            recent.removeAll { $0.id == thread }
            projectRows.removeAll { $0.id == thread }
            if let project = target?.projectID {
                snapshots[project]?.removeAll { $0.id == thread }
            }
            lastArchiveRequest = id
        }
        finish(error)
    }

    func opened(_ id: UUID, error: String?) {
        guard id == request, archiveTarget == nil, let target else { return }
        if error == nil {
            // Launch Services acknowledges dispatch before the desktop finishes navigating.
            current = nil
            suppressOldSelectionUntil = .now + .milliseconds(950)
            remember(target)
            lastOpenRequest = id
        }
        finish(error)
    }

    func finish(_ message: String?) {
        timeout?.cancel()
        timeout = nil
        request = nil
        archiveTarget = nil
        target = nil
        opening = nil
        loading = false
        error = message
    }

    func reset() {
        finish(nil)
        endProject(nil)
        snapshots = [:]
        failedProject = nil
        clearSelection()
        suppressOldSelectionUntil = .now
        threads = []
        recent = []
        hasMore = false
        receivedList = false
        lastArchiveRequest = nil
        lastOpenRequest = nil
    }
}

public struct PadCodexProject: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let threads: [PadCodexThread]

    static func precedes(_ lhs: PadCodexThread, _ rhs: PadCodexThread) -> Bool {
        if lhs.updatedAt == rhs.updatedAt { return lhs.id.uuidString < rhs.id.uuidString }
        return lhs.updatedAt > rhs.updatedAt
    }

    public static func groups(_ threads: [PadCodexThread], matching text: String, currentID: UUID? = nil) -> [Self] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = threads.filter {
            query.isEmpty || $0.project.localizedCaseInsensitiveContains(query)
                || $0.title.localizedCaseInsensitiveContains(query)
        }
        return Dictionary(grouping: rows, by: \.projectID).compactMap { id, group -> Self? in
            let sorted = group.sorted(by: precedes)
            guard let first = sorted.first else { return nil }
            return Self(id: id, name: first.project, threads: sorted)
        }.sorted {
            let lhsCurrent = $0.threads.contains { $0.id == currentID }
            let rhsCurrent = $1.threads.contains { $0.id == currentID }
            if lhsCurrent != rhsCurrent { return lhsCurrent }
            return precedes($0.threads[0], $1.threads[0])
        }
    }
}
