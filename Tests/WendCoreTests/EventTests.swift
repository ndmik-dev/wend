import Foundation
import Testing
@testable import WendCore

private struct FakeTable: ProcessTable {
    var entries: [Int32: ProcessEntry]
    func process(_ pid: Int32) -> ProcessEntry? { entries[pid] }
}

private let telegram = "ru.keepcoder.Telegram"
private let calendar = "com.apple.iCal"

private let processes = FakeTable(entries: [
    700: ProcessEntry(pid: 700, parent: 1, name: "Telegram", bundleID: telegram),
    300: ProcessEntry(pid: 300, parent: 1, name: "lsboxd", bundleID: nil),
])

private let config = Config(
    fallback: "helium",
    targets: [
        Target(id: "helium", kind: .browser(bundleID: "net.imput.helium", profile: nil)),
        Target(id: "kate", kind: .browser(bundleID: "com.google.Chrome", profile: nil)),
        Target(id: "acme", kind: .browser(bundleID: "com.google.Chrome", profile: "Profile 2")),
    ],
    rules: [
        Rule(name: "From Telegram", from: [telegram], open: .target("kate")),
        Rule(name: "Shift to Acme", modifiers: [.shift], open: .target("acme")),
    ])

private let environment = RoutingEnvironment(slackTeams: [:], profiles: [:])

private func decide(_ event: ReceivedEvent, _ processes: any ProcessTable, lastActiveApp: String?,
                    _ config: Config, _ environment: RoutingEnvironment) -> Route {
    WendCore.decide(event.text, event.context(processes, lastActiveApp: lastActiveApp), config, environment)
}

private func auditToken(pid: UInt32) -> Data {
    var words: [UInt32] = [501, 501, 20, 501, 20, pid, 100_123, 7]
    return Data(bytes: &words, count: words.count * 4)
}

@Suite struct EventFlagTests {
    @Test func noModifiers() {
        let context = LinkContext(flags: 0, source: nil)
        #expect(context.modifiers.isEmpty)
        #expect(!context.option)
    }

    @Test func optionIsSeparate() {
        let context = LinkContext(flags: EventFlags.option, source: nil)
        #expect(context.option)
        #expect(context.modifiers.isEmpty)
    }

    @Test func shiftCommandControl() {
        let context = LinkContext(flags: EventFlags.shift | EventFlags.command | EventFlags.control, source: nil)
        #expect(context.modifiers == [.shift, .command, .control])
        #expect(!context.option)
    }

    @Test func capsLockFunctionAndDeviceBitsAreIgnored() {
        let capsLock: UInt64 = 0x1_0000, numericPad: UInt64 = 0x20_0000, function: UInt64 = 0x80_0000, device: UInt64 = 0x102
        let context = LinkContext(flags: capsLock | numericPad | function | device, source: nil)
        #expect(context.modifiers.isEmpty)
        #expect(!context.option)
    }
}

@Suite struct SenderPIDTests {
    @Test func attributeWins() {
        #expect(senderPID(attribute: 700, auditToken: auditToken(pid: 701)) == 700)
    }

    @Test func auditTokenWhenNoAttribute() {
        #expect(senderPID(attribute: nil, auditToken: auditToken(pid: 701)) == 701)
        #expect(senderPID(attribute: 0, auditToken: auditToken(pid: 701)) == 701)
    }

    @Test func shortTokenOrNothing() {
        #expect(senderPID(attribute: nil, auditToken: Data([1, 2, 3])) == nil)
        #expect(senderPID(attribute: nil, auditToken: nil) == nil)
        #expect(senderPID(attribute: -1, auditToken: auditToken(pid: 0)) == nil)
    }
}

@Suite struct EventDecideTests {
    @Test func sourceRuleMatchesTheSender() {
        let event = ReceivedEvent(text: "https://northwind.io/a", senderPID: 700, flags: 0)
        guard case .handoff(_, let target, _) = decide(event, processes, lastActiveApp: calendar, config, environment)
        else { Issue.record("no handoff"); return }
        #expect(target == "kate")
    }

    @Test func modifierRuleMatches() {
        let event = ReceivedEvent(text: "https://northwind.io/a", senderPID: nil, flags: EventFlags.shift)
        guard case .handoff(_, let target, _) = decide(event, processes, lastActiveApp: nil, config, environment)
        else { Issue.record("no handoff"); return }
        #expect(target == "acme")
    }

    @Test func optionOpensThePicker() {
        let event = ReceivedEvent(text: "https://northwind.io/a", senderPID: 700, flags: EventFlags.option)
        guard case .ask(let pending) = decide(event, processes, lastActiveApp: nil, config, environment)
        else { Issue.record("no picker"); return }
        #expect(pending.reason == .option)
        #expect(pending.context.source == Source(bundleID: telegram, confidence: .high))
    }

    @Test func relayGivesALowConfidenceSourceThatHighRulesSkip() {
        let event = ReceivedEvent(text: "https://northwind.io/a", senderPID: 300, flags: 0)
        guard case .ask(let pending) = decide(event, processes, lastActiveApp: telegram, config, environment)
        else { Issue.record("no picker"); return }
        #expect(pending.reason == .unmatched)
        #expect(pending.context.source == Source(bundleID: telegram, confidence: .low))
    }

    @Test func otherSchemeIsDropped() {
        let event = ReceivedEvent(text: "file:///etc/hosts", senderPID: 700, flags: 0)
        guard case .drop = decide(event, processes, lastActiveApp: nil, config, environment)
        else { Issue.record("not dropped"); return }
    }
}
