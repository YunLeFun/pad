import Foundation
import Testing
@testable import PadClientCore

@Suite("Direct Host Compatibility")
struct DirectHostTests {
    @Test("Legacy PadSavedHost JSON decodes cleanly with nil direct endpoint")
    func legacySavedHostDecodes() throws {
        let legacyJSON = Data(#"[{"id":"11111111-2222-3333-4444-555555555555","name":"MyMac"}]"#.utf8)
        let hosts = try JSONDecoder().decode([PadSavedHost].self, from: legacyJSON)
        #expect(hosts.count == 1)
        #expect(hosts[0].name == "MyMac")
        #expect(hosts[0].directHost == nil)
        #expect(hosts[0].directPort == nil)
        #expect(!hosts[0].isDirect)
    }

    @Test("PadSavedHost.authorized persists and preserves direct endpoint across reconnects")
    func authorizedPreservesDirectEndpoint() {
        let first = PadSavedHost.authorized(
            "Office PC",
            installationID: UUID(),
            in: [],
            directHost: "192.168.1.25",
            directPort: 58956
        )
        #expect(first.count == 1)
        #expect(first[0].isDirect)
        #expect(first[0].directHost == "192.168.1.25")
        #expect(first[0].directPort == 58956)

        let updated = PadSavedHost.authorized(
            "Office PC",
            installationID: first[0].installationID,
            in: first
        )
        #expect(updated.count == 1)
        #expect(updated[0].id == first[0].id)
        #expect(updated[0].directHost == "192.168.1.25")
        #expect(updated[0].directPort == 58956)
    }
}
