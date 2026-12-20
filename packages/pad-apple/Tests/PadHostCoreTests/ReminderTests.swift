import Foundation
import PadProtocol
import PadReminderTransport
import Testing

@Test func reminderLinkRoundTripsActionsAndUpdates() throws {
    let phone = ReminderPairing()
    let host = ReminderPairing()
    let service = UUID()
    let a = try phone.link(service: service, peer: host.publicKey)
    let b = try host.link(service: service, peer: phone.publicKey)
    #expect(a.code == b.code)
    #expect(a.code.count == 6)
    let restored = try JSONDecoder().decode(ReminderLink.self, from: JSONEncoder().encode(a))
    let id = UUID()
    let nonce = UUID()
    for request: ReminderLink.Request in [
        .subscribe(nonce), .reply(subscription: nonce, id: id, action: .confirm),
        .reply(subscription: nonce, id: id, action: .cancel), .disable(subscription: nonce)
    ] {
        let packet = try restored.encode(request)
        #expect(packet.count <= 182)
        #expect(try b.request(packet) == request)
    }
    let prompt = PadDialogPrompt(id: id, bundleID: "example.app", summary: "Example", confirm: "允许", cancel: "取消")
    let update = ReminderLink.Update(subscription: UUID(), revision: 1, prompt: prompt, appName: "App")
    let frame = try b.encode(update)
    #expect(try restored.update(frame) == update)
    let clear = ReminderLink.Update(subscription: update.subscription, revision: 2, prompt: nil, appName: "")
    #expect(try restored.update(b.encode(clear)) == clear)
    let other = try phone.link(service: UUID(), peer: host.publicKey)
    #expect(throws: (any Error).self) { try other.update(frame) }
    #expect(throws: (any Error).self) { try a.request(frame) }
}

@Test func oversizedReminderPreservesLabelsWithinATTLimit() throws {
    let link = try ReminderPairing().link(service: UUID(), peer: ReminderPairing().publicKey)
    let prompt = PadDialogPrompt(id: UUID(), bundleID: "example", summary: String(repeating: "云", count: 500),
                                 confirm: "下一步", cancel: "关闭")
    let frame = try link.encode(.init(subscription: UUID(), revision: 2, prompt: prompt, appName: "Example"))
    #expect(frame.count <= 512)
    let restored = try #require(link.update(frame).prompt)
    #expect(restored.summary == nil)
    #expect(restored.id == prompt.id)
    #expect(restored.confirm == prompt.confirm)
    #expect(restored.cancel == prompt.cancel)
}

@Test func reminderInboxRejectsOldSubscriptionsAndWithdrawnButtons() {
    var inbox = ReminderLink.Inbox()
    let prompt = PadDialogPrompt(id: UUID(), bundleID: "app", summary: nil, confirm: "下一步", cancel: nil)
    let update = ReminderLink.Update(subscription: inbox.subscription, revision: 1, prompt: prompt, appName: "Mac")
    #expect(inbox.accept(update) == true)
    #expect(inbox.accept(update) == false)
    #expect(inbox.reply(id: prompt.id, action: .cancel) == nil)
    #expect(inbox.reply(id: UUID(), action: .confirm) == nil)
    #expect(inbox.reply(id: prompt.id, action: .confirm) ==
            .reply(subscription: inbox.subscription, id: prompt.id, action: .confirm))
    let clear = ReminderLink.Update(subscription: inbox.subscription, revision: 2, prompt: nil, appName: "")
    #expect(inbox.accept(clear) == true)
    #expect(inbox.reply(id: prompt.id, action: .confirm) == nil)
    #expect(inbox.accept(update) == false)
    inbox = .init()
    #expect(inbox.accept(update) == false)
    #expect(inbox.accept(clear) == false)
}
