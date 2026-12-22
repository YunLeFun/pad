import Foundation
import Testing
import PadProtocol
@testable import PadClientCore

@Test @MainActor func codexGroupsSearchPageAndToggle() throws {
    let browser = PadCodexBrowser()
    let project = UUID()
    let a = PadCodexThread(id: UUID(), projectID: project, project: "Pad", title: "First", updatedAt: .distantPast)
    let b = PadCodexThread(id: UUID(), projectID: project, project: "Pad", title: "Second", updatedAt: .now)
    let c = PadCodexThread(id: UUID(), projectID: UUID(), project: "Other", title: "Third", updatedAt: .distantFuture)
    let request = try #require(browser.begin())
    browser.receive(UUID(), threads: [c], more: false, error: nil)
    #expect(browser.threads.isEmpty)
    browser.receive(request, threads: [a,b], more: true, error: nil)
    let next = try #require(browser.begin(more: true))
    browser.receive(next, threads: [b,c], more: false, error: nil)
    let groups = PadCodexProject.groups(browser.threads, matching: "")
    #expect(groups.map(\.name) == ["Other", "Pad"])
    #expect(groups.last?.threads == [b,a])
    #expect(PadCodexProject.groups(browser.threads, matching: "PAD").first?.threads == [b,a])
    #expect(PadCodexProject.groups(browser.threads, matching: "second").first?.threads == [b])
    for row in [a,b,b] {
        let id = try #require(browser.begin(target: row))
        browser.opened(id, error: nil)
    }
    let failed = try #require(browser.begin(target: c))
    browser.opened(failed, error: "failed")
    for expected in [a,b,a,b] {
        let row = try #require(browser.previous)
        #expect(row == expected)
        let id = try #require(browser.begin(target: row))
        browser.opened(UUID(), error: nil)
        #expect(browser.previous == expected)
        browser.opened(id, error: nil)
    }
    browser.reset()
    #expect(browser.recent.isEmpty && browser.threads.isEmpty && browser.previous == nil)
}

@Test @MainActor func desktopSelectionTracksTwoDistinctThreadsAndRejectsLateSamples() throws {
    let browser = PadCodexBrowser()
    let a = PadCodexThread(id: UUID(), projectID: UUID(), project: "First", title: "A", updatedAt: .distantPast)
    let b = PadCodexThread(id: UUID(), projectID: UUID(), project: "Second", title: "B", updatedAt: .now)
    let c = PadCodexThread(id: UUID(), projectID: a.projectID, project: "First", title: "C", updatedAt: .distantFuture)
    let page = try #require(browser.begin())
    browser.receive(page, threads: [b,c], more: false, error: nil)
    func sample(_ thread: PadCodexThread?) throws {
        let id = try #require(browser.beginSelection())
        browser.selected(id, thread: thread)
    }
    try sample(a)
    let groups = PadCodexProject.groups(browser.displayedThreads, matching: "", currentID: a.id)
    #expect(groups.first?.threads == [c,a])
    #expect(browser.current == a && browser.previous == nil)
    try sample(b)
    try sample(b)
    #expect(browser.previous == a)
    try sample(nil)
    #expect(browser.current == nil && browser.previous == a)
    try sample(a)
    #expect(browser.previous == b)
    let stale = try #require(browser.beginSelection())
    let open = try #require(browser.begin(target: b))
    browser.opened(open, error: nil)
    browser.selected(stale, thread: a)
    #expect(browser.current == nil && browser.previous == a)
    browser.reset()
    #expect(browser.current == nil && browser.previous == nil)
}

@Test @MainActor func projectStepsCrossFoldersOnlyAtBoundaries() throws {
    let browser = PadCodexBrowser()
    let project = UUID()
    func row(_ title: String, _ time: Double, folder: UUID) -> PadCodexThread {
        PadCodexThread(id: UUID(), projectID: folder, project: "Pad", title: title,
                       updatedAt: Date(timeIntervalSince1970: time))
    }
    let a = row("A", 50, folder: project), b = row("B", 30, folder: project)
    let c = row("C", 20, folder: project), other = row("Other", 40, folder: UUID())
    let list = try #require(browser.begin())
    browser.receive(list, threads: [a, other, b], more: true, error: nil)
    #expect(browser.neighbor(.up) == nil && browser.neighbor(.down) == nil)
    let sample = try #require(browser.beginSelection())
    browser.selected(sample, thread: b)
    guard case let .codexList(first, false, folder) = browser.beginProject() else {
        Issue.record("Missing project request")
        return
    }
    #expect(folder == project)
    guard case let .codexList(next, true, _) = browser.receiveProject(first, page: [a, other, b], more: true, error: nil) else {
        Issue.record("Missing next page")
        return
    }
    #expect(browser.neighbor(.down) == nil)
    _ = browser.receiveProject(next, page: [b, c], more: false, error: nil)
    #expect(browser.neighbor(.up) == a && browser.neighbor(.down) == c)
    for target in [a, b, c, b] {
        let open = try #require(browser.begin(target: target))
        browser.opened(open, error: nil)
        #expect(browser.position == target)
        #expect(browser.beginProject() == nil)
        #expect(browser.projectThreads == [a,b,c])
        let groups = PadCodexProject.groups(browser.displayedThreads, matching: "", currentID: target.id)
        #expect(groups.first?.threads == [a,b,c])
        if target == a { #expect(browser.neighbor(.up) == nil) }
        if target == c { #expect(browser.neighbor(.down) == other) }
    }
    #expect(browser.previous == c)
    let failed = try #require(browser.begin(target: a))
    browser.opened(failed, error: "failed")
    #expect(browser.position == b)
    let cross = try #require(browser.begin(target: other))
    browser.opened(cross, error: nil)
    #expect(browser.neighbor(.up) == c)
    #expect(browser.neighbor(.down) == nil)
    #expect(browser.needsNavigationPage)
    browser.reset()
    #expect(browser.projectThreads.isEmpty)
}

@Test @MainActor func archiveWaitsForMatchingSuccessAndClearsNavigation() throws {
    let browser = PadCodexBrowser()
    let row = PadCodexThread(id: UUID(), projectID: UUID(), project: "Pad", title: "Test", updatedAt: .now)
    let page = try #require(browser.begin())
    browser.receive(page, threads: [row], more: false, error: nil)
    let selection = try #require(browser.beginSelection())
    browser.selected(selection, thread: row)
    let failed = UUID()
    #expect(browser.beginArchive(failed, thread: row.id))
    browser.archived(UUID(), error: nil)
    browser.opened(failed, error: nil)
    #expect(browser.opening == row.id)
    browser.archived(failed, error: "failed")
    #expect(browser.current == row)
    #expect(browser.error == "failed")
    let success = UUID()
    #expect(browser.beginArchive(success, thread: row.id))
    browser.archived(success, error: nil)
    #expect(browser.lastArchiveRequest == success)
    #expect(browser.position == nil)
    #expect(browser.displayedThreads.isEmpty)
    #expect(!browser.beginArchive(UUID(), thread: row.id))
}

@Test @MainActor func codexNavigationLoadsProjectsWithoutOpeningPicker() throws {
    let browser = PadCodexBrowser()
    let first = PadCodexThread(id: UUID(), projectID: UUID(), project: "A", title: "One", updatedAt: .now)
    let second = PadCodexThread(id: UUID(), projectID: UUID(), project: "B", title: "Two", updatedAt: .distantPast)
    let sample = try #require(browser.beginSelection())
    browser.selected(sample, thread: first)
    #expect(browser.needsNavigationPage)
    let list = try #require(browser.begin())
    #expect(!browser.needsNavigationPage)
    browser.receive(list, threads: [first], more: true, error: nil)
    #expect(browser.needsNavigationPage)
    let next = try #require(browser.begin(more: true))
    browser.receive(next, threads: [second], more: false, error: nil)
    #expect(!browser.needsNavigationPage)
    #expect(browser.neighbor(.down) == second)
}

@Test @MainActor func reverseNavigationReadsPreviousProjectThroughItsLastPage() throws {
    let browser = PadCodexBrowser()
    let a = UUID(), b = UUID()
    func row(_ project: UUID, _ time: Double) -> PadCodexThread {
        PadCodexThread(id: UUID(), projectID: project, project: "Same name", title: "\(time)",
                       updatedAt: Date(timeIntervalSince1970: time))
    }
    let a1 = row(a, 50), b1 = row(b, 40), b2 = row(b, 30), a2 = row(a, 10)
    let list = try #require(browser.begin())
    browser.receive(list, threads: [a1, b1, b2], more: true, error: nil)
    let sample = try #require(browser.beginSelection())
    browser.selected(sample, thread: b1)
    guard case let .codexList(current, false, _) = browser.beginProject() else {
        Issue.record("Expected current project"); return
    }
    _ = browser.receiveProject(current, page: [b1, b2], more: false, error: nil)
    #expect(browser.neighbor(.up) == nil)
    #expect(browser.neighbor(.down) == b2)
    #expect(!browser.needsNavigationPage)
    guard case let .codexList(first, false, project) = browser.beginPreviousProject(),
          case let .codexList(next, true, _) = browser.receiveProject(first, page: [a1], more: true, error: nil) else {
        Issue.record("Expected both pages of previous project"); return
    }
    #expect(project == a)
    _ = browser.receiveProject(next, page: [a2], more: false, error: nil)
    #expect(browser.neighbor(.up) == a2)
    let open = try #require(browser.begin(target: a2))
    browser.opened(open, error: nil)
    #expect(browser.neighbor(.down) == b1)
    let refresh = try #require(browser.begin())
    let newest = row(b, 100)
    browser.receive(refresh, threads: [newest, a1, b1, b2, a2], more: false, error: nil)
    #expect(browser.displayedThreads.contains(newest))
    #expect(browser.neighbor(.down) == nil)
}

@Test @MainActor func navigationWaitsForGlobalCursorToReachOlderSelection() throws {
    let browser = PadCodexBrowser()
    func row(_ time: Double) -> PadCodexThread {
        PadCodexThread(id: UUID(), projectID: UUID(), project: "P", title: "T",
                       updatedAt: Date(timeIntervalSince1970: time))
    }
    let newer = row(50), middle = row(40), current = row(30), older = row(20)
    let sample = try #require(browser.beginSelection())
    browser.selected(sample, thread: current)
    let first = try #require(browser.begin())
    browser.receive(first, threads: [newer], more: true, error: nil)
    #expect(browser.neighbor(.up) == nil)
    #expect(browser.needsNavigationPage)
    let next = try #require(browser.begin(more: true))
    browser.receive(next, threads: [middle, current, older], more: false, error: nil)
    #expect(browser.neighbor(.up) == middle)
    #expect(browser.neighbor(.down) == older)
}
