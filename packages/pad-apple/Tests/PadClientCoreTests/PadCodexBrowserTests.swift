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

@Test @MainActor func projectStepsIgnoreOtherFoldersAndKeepTheSameOrderAcrossOpens() throws {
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
        if target == c { #expect(browser.neighbor(.down) == nil) }
    }
    #expect(browser.previous == c)
    let failed = try #require(browser.begin(target: a))
    browser.opened(failed, error: "failed")
    #expect(browser.position == b)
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
