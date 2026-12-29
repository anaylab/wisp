//
//  Inbox engine suite: "Forget stored mail" holds against a sync or a reply still in progress, and
//  a reply goes to the message's Reply-To. Mail and the model are fakes; files are temporary.
//

import Foundation

var failureCount = 0
var checkCount = 0
@MainActor func check(_ condition: Bool, _ description: String) {
    checkCount += 1
    if !condition { failureCount += 1; print("FAIL: \(description)") }
}
@MainActor func wait(for condition: () -> Bool, _ description: String) async {
    for _ in 0..<400 { if condition() { return }; try? await Task.sleep(for: .milliseconds(5)) }
    check(false, "timed out: \(description)")
}
/// Long enough for anything wrongly still running to do its damage.
func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

func message(_ id: String, from address: String = "sam@example.com", name: String = "Sam", subject: String = "Hello") -> MailInboxMessage {
    MailInboxMessage(
        messageID: id, accountName: "Work", senderName: name, senderAddress: address, toAddresses: ["me@example.com"],
        ccAddresses: [], subject: subject, receivedAt: Date(), bodyExcerpt: "", isRead: false, wasRepliedTo: false,
        hasListUnsubscribeHeader: false, hasBulkPrecedenceHeader: false, isBodyRead: false
    )
}
func body(_ text: String, replyTo: String = "") -> MailInboxScriptOutputParser.BodyRecord {
    .init(body: text, hasListUnsubscribeHeader: false, replyTo: replyTo)
}

let engine = MailInboxEngine.shared
let preferences = MailInboxPreferences.shared
preferences.isEnabled = true
preferences.draftsAhead = true
let stateFile = MailInboxEngine.stateFileURL
@MainActor func fileExists() -> Bool { FileManager.default.fileExists(atPath: stateFile.path) }
@MainActor func isForgotten() -> Bool { engine.threads.isEmpty && engine.drafts.isEmpty && engine.lastSyncAt == nil && !fileExists() }

MailInboxReader.messages = [message("one")]
MailInboxReader.bodies = ["one": body("Can you come on Friday?")]

// MARK: - Forgetting

for (gate, step) in [(MailInboxReader.inboxGate, "reading the inbox"), (MailInboxReader.bodyGate, "reading bodies"),
                     (ModelProviderStub.gate, "writing a reply")] {
    gate.isClosed = true
    engine.syncNow()
    await wait(for: { gate.waitingCount == 1 }, "the sync reaches \(step)")
    engine.clearStoredMail()
    check(isForgotten(), "forgotten while \(step)")
    check(engine.syncPhase == .idle, "…and no sync is shown")
    gate.open()
    await settle()
    check(isForgotten(), "still forgotten once \(step) has finished")
    check(engine.syncPhase == .idle, "…with no error shown")
}

// A sync that was let go must not end the one that took its place.
MailInboxReader.inboxGate.isClosed = true
engine.syncNow()
await wait(for: { MailInboxReader.inboxGate.waitingCount == 1 }, "the first sync starts")
engine.clearStoredMail()
engine.syncNow()
await wait(for: { MailInboxReader.inboxGate.waitingCount == 2 }, "a new sync can start at once")
MailInboxReader.inboxGate.open()
await wait(for: { engine.syncPhase == .idle && engine.lastSyncAt != nil }, "the new sync finishes")
check(engine.threads.count == 1 && engine.drafts.count == 1, "the new sync reads mail and writes its reply")

// Saves just queued, then forgotten.
for _ in 0..<50 { engine.move(engine.threads[0], to: .important) }
engine.clearStoredMail()
await settle()
check(isForgotten(), "a save already waiting doesn't bring the file back")

// The user pressed Reply, then forgot the mail while it was being written.
preferences.draftsAhead = false
engine.syncNow()
await wait(for: { engine.syncPhase == .idle && engine.lastSyncAt != nil }, "sync before a reply")
ModelProviderStub.gate.isClosed = true
engine.reply(to: engine.threads[0])
await wait(for: { ModelProviderStub.gate.waitingCount == 1 }, "the reply is being written")
engine.clearStoredMail()
ModelProviderStub.gate.open()
await wait(for: { EmailComposerWindowController.shared.model?.phase == .ready }, "the open composer still gets its reply")
await settle()
check(isForgotten(), "the reply isn't stored after forgetting")

// MARK: - Reply-To

preferences.draftsAhead = true
MailInboxReader.messages = [message("form", from: "sam@example.com", name: "Website Form", subject: "Form")]
MailInboxReader.bodies = ["form": body("Can you call me?", replyTo: "Robin <robin@example.com>")]
engine.syncNow()
await wait(for: { engine.syncPhase == .idle && engine.lastSyncAt != nil }, "sync with a Reply-To")
check(engine.drafts.values.first?.toField == "robin@example.com", "a reply written ahead goes to Reply-To")
engine.reply(to: engine.threads[0])
check(EmailComposerWindowController.shared.model?.draftFields.toField == "robin@example.com", "Reply fills in Reply-To")
check(EmailComposerWindowController.shared.model?.phase == .ready, "…at once")

MailInboxReader.bodyReadIDs = []
engine.syncNow()
await wait(for: { engine.syncPhase == .idle }, "a second sync")
check(MailInboxReader.bodyReadIDs.isEmpty, "a message whose Reply-To is known isn't read again")

// Not read yet: Mail is asked when Reply is pressed.
engine.reply(to: MailInboxThread.threads(from: [message("form")])[0])
check(EmailComposerWindowController.shared.model?.draftFields.toField == "", "To waits until Mail has answered")
await wait(for: { EmailComposerWindowController.shared.model?.phase == .ready }, "the reply is written")
check(EmailComposerWindowController.shared.model?.draftFields.toField == "robin@example.com", "…then is the Reply-To")
check(EmailComposerWindowController.shared.model?.noticeText == nil, "…with nothing to warn about")

MailInboxReader.isMailRunning = false
engine.reply(to: MailInboxThread.threads(from: [message("form")])[0])
await wait(for: { EmailComposerWindowController.shared.model?.phase == .ready }, "a reply with Mail closed")
check(EmailComposerWindowController.shared.model?.draftFields.toField == "Sam <sam@example.com>", "with Mail closed To is the sender")
check(EmailComposerWindowController.shared.model?.noticeText != nil, "…and the composer says so")

try? FileManager.default.removeItem(at: WispDemoMode.applicationSupportDirectory)
UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
