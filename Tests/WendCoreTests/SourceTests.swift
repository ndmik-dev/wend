import Testing
@testable import WendCore

private struct FakeTable: ProcessTable {
    var entries: [Int32: ProcessEntry]
    func process(_ pid: Int32) -> ProcessEntry? { entries[pid] }
}

private func entry(_ pid: Int32, _ name: String, parent: Int32?, bundle: String? = nil) -> (Int32, ProcessEntry) {
    (pid, ProcessEntry(pid: pid, parent: parent, name: name, bundleID: bundle))
}

private func table(_ items: (Int32, ProcessEntry)...) -> FakeTable {
    FakeTable(entries: Dictionary(uniqueKeysWithValues: items))
}

@Suite struct SourceResolutionTests {
    @Test func appSendsDirectly() {
        let processes = table(entry(500, "Slack", parent: 1, bundle: "com.tinyspeck.slackmacgap"))
        #expect(resolveSource(senderPID: 500, processes, lastActiveApp: "com.apple.iCal")
                == Source(bundleID: "com.tinyspeck.slackmacgap", confidence: .high))
    }

    @Test func helperWithoutBundleWalksToItsApp() {
        let processes = table(
            entry(900, "open", parent: 800),
            entry(800, "zsh", parent: 700),
            entry(700, "login", parent: 600),
            entry(600, "Terminal", parent: 1, bundle: "com.apple.Terminal"))
        #expect(resolveSource(senderPID: 900, processes, lastActiveApp: nil) == Source(bundleID: "com.apple.Terminal", confidence: .high))
    }

    @Test(arguments: ["lsboxd", "lsd", "launchd", "NotificationCenter", "usernoted"])
    func systemRelayUsesLastActiveApp(relay: String) {
        let processes = table(entry(300, relay, parent: 1, bundle: "com.apple.\(relay)"))
        #expect(resolveSource(senderPID: 300, processes, lastActiveApp: "com.apple.iCal") == Source(bundleID: "com.apple.iCal", confidence: .low))
    }

    @Test func relayFoundWhileWalking() {
        let processes = table(entry(301, "helper", parent: 300), entry(300, "usernoted", parent: 1))
        #expect(resolveSource(senderPID: 301, processes, lastActiveApp: "com.apple.iCal") == Source(bundleID: "com.apple.iCal", confidence: .low))
    }

    @Test func exitedSender() {
        #expect(resolveSource(senderPID: 900, table(), lastActiveApp: "com.apple.Terminal")
                == Source(bundleID: "com.apple.Terminal", confidence: .low))
        #expect(resolveSource(senderPID: 900, table(), lastActiveApp: nil) == nil)
    }

    @Test func parentExitedMidWalk() {
        let processes = table(entry(900, "open", parent: 800))
        #expect(resolveSource(senderPID: 900, processes, lastActiveApp: nil) == nil)
    }

    @Test func noSender() {
        #expect(resolveSource(senderPID: nil, table(), lastActiveApp: "com.apple.Notes") == Source(bundleID: "com.apple.Notes", confidence: .low))
        #expect(resolveSource(senderPID: 0, table(), lastActiveApp: nil) == nil)
        #expect(resolveSource(senderPID: -3, table(), lastActiveApp: nil) == nil)
    }

    @Test func parentLoopEnds() {
        let processes = table(entry(10, "a", parent: 11), entry(11, "b", parent: 10))
        #expect(resolveSource(senderPID: 10, processes, lastActiveApp: nil) == nil)
        let selfParent = table(entry(12, "c", parent: 12))
        #expect(resolveSource(senderPID: 12, selfParent, lastActiveApp: nil) == nil)
    }

    @Test func depthLimitOfEight() {
        var items: [(Int32, ProcessEntry)] = (100..<108).map { entry($0, "p\($0)", parent: $0 + 1) }
        items.append(entry(108, "App", parent: 1, bundle: "com.acme.app"))
        let eightUp = FakeTable(entries: Dictionary(uniqueKeysWithValues: items))
        // 100 … 107 are eight levels without a bundle; the app is the ninth.
        #expect(resolveSource(senderPID: 100, eightUp, lastActiveApp: nil) == nil)
        #expect(resolveSource(senderPID: 101, eightUp, lastActiveApp: nil) == Source(bundleID: "com.acme.app", confidence: .high))
    }

    @Test func walkStopsAtLaunchd() {
        let processes = table(entry(50, "xpcservice", parent: 1), entry(1, "launchd", parent: 0, bundle: "com.apple.launchd"))
        #expect(resolveSource(senderPID: 50, processes, lastActiveApp: nil) == nil)
    }

    @Test func wendIsNeverTheSource() {
        let processes = table(entry(40, "Wend", parent: 1, bundle: "dev.ndmik.wend"))
        #expect(resolveSource(senderPID: 40, processes, lastActiveApp: "dev.ndmik.wend") == nil)
        #expect(resolveSource(senderPID: 40, processes, lastActiveApp: "com.apple.Notes") == Source(bundleID: "com.apple.Notes", confidence: .low))
    }
}

@Suite struct ActiveAppTrackerTests {
    @Test func remembersTheLastAppOtherThanWend() {
        var tracker = ActiveAppTracker()
        #expect(tracker.lastActive == nil)
        tracker.activated("com.tinyspeck.slackmacgap")
        tracker.activated("dev.ndmik.wend")
        #expect(tracker.lastActive == "com.tinyspeck.slackmacgap")
        tracker.activated("com.apple.iCal")
        #expect(tracker.lastActive == "com.apple.iCal")
        tracker.activated(nil)
        #expect(tracker.lastActive == "com.apple.iCal")
    }
}
