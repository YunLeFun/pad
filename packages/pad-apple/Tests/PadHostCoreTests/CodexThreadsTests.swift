#if os(macOS)
import Foundation
import Testing
@testable import PadHostCore

@Test func codexCatalogLimitsLinksToListedIDs() throws {
    let a = UUID(), b = UUID(), c = UUID()
    var catalog = CodexThreads.Catalog()
    #expect(catalog.link(for: a) == nil)
    let first = CodexThreads.Page.Entry(id: a, cwd: "/private/team/pad", name: "Title", updatedAt: 123)
    let rows = catalog.consume(.init(data: [
        first, first,
        .init(id: b, cwd: "/private/team/pad", name: nil, updatedAt: 121),
        .init(id: c, cwd: "/other/pad", name: "Other", updatedAt: 120)
    ], nextCursor: "more"), more: false)
    #expect(rows.count == 3)
    #expect(rows[0].projectID == rows[1].projectID)
    #expect(rows[0].projectID != rows[2].projectID)
    #expect(catalog.link(for: a)?.absoluteString == "codex://threads/\(a.uuidString.lowercased())")
    #expect(catalog.link(for: UUID()) == nil)
    #expect(catalog.cursor == "more")
    let project = rows[0].projectID
    #expect(catalog.directory(for: project) == "/private/team/pad")
    #expect(catalog.directory(for: UUID()) == nil)
    let mixed = CodexThreads.Page(data: [first, .init(id: c, cwd: "/other/pad", name: "Other", updatedAt: 120)],
                                  nextCursor: "project-more")
    let scoped = catalog.consumeProject(mixed, project: project, more: false)
    #expect(scoped.map(\.id) == [a])
    #expect(catalog.nextCursor(for: project) == "project-more")
    #expect(catalog.cursor == "more")
    catalog.markArchived(a)
    catalog.indexSelection(.init(data: [first], nextCursor: nil))
    #expect(catalog.resolve(.id(a)) == nil)
    #expect(catalog.link(for: a) == nil)
    #expect(catalog.link(for: b) != nil)
    #expect(!String(decoding: try JSONEncoder().encode(rows), as: UTF8.self).contains("/private"))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["YUNPAD_VERIFY_CODEX"] == "1"))
func localCodexListSmokeTest() throws {
    let page = try CodexThreads.list(cursor: nil)
    var catalog = CodexThreads.Catalog()
    let rows = catalog.consume(page, more: false)
    #expect(!rows.isEmpty)
    if let directory = page.data.first?.cwd {
        let scoped = try CodexThreads.list(cursor: nil, directory: directory)
        #expect(!scoped.data.isEmpty)
        #expect(scoped.data.allSatisfy { $0.cwd == directory })
        print("Scoped list: \(scoped.data.count) rows")
    }
    if let id = rows.first?.id {
        let single = try CodexThreads.list(cursor: nil, threadID: id)
        #expect(single.data.first?.id == id)
    }
    if let cursor = page.nextCursor {
        let next = try CodexThreads.list(cursor: cursor)
        #expect(next.nextCursor != cursor)
    }
    print("Local Codex: \(rows.count) unique threads in \(Set(rows.map(\.projectID)).count) projects")
}
@Test func codexWindowMetadataUsesExplicitIDsAndRejectsAmbiguity() throws {
    let a = UUID(), b = UUID()
    let link = try #require(URL(string: "codex://threads/\(a.uuidString)"))
    let local = try #require(URL(string: "app://-/local/\(b.uuidString)"))
    #expect(CodexSelection.parse(documents: [link], title: "Other") == .id(a))
    #expect(CodexSelection.parse(documents: [local], title: nil) == .id(b))
    #expect(CodexSelection.parse(documents: [local,link], title: "Other") == nil)
    #expect(CodexSelection.parse(documents: [], title: "Codex") == nil)
    #expect(CodexSelection.parse(documents: [], title: "Work — Codex") == .title("Work"))
    var catalog = CodexThreads.Catalog()
    _ = catalog.consume(.init(data: [.init(id: a, cwd: "/one", name: "Work", updatedAt: 0)],
                              nextCursor: "next"), more: false)
    #expect(catalog.resolve(.title("Work"))?.id == a)
    catalog.indexSelection(.init(data: [.init(id: b, cwd: "/two", name: "Work", updatedAt: 1)], nextCursor: nil))
    #expect(catalog.cursor == "next")
    #expect(catalog.resolve(.title("Work")) == nil)
    #expect(catalog.resolve(.id(b))?.id == b)
}
#endif
