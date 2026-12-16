import Foundation
import Testing
@testable import WendCore

/// Spawns only small system tools, never a browser or app.
@Suite struct SpawnTests {
    @Test func exitZeroIsSuccess() async {
        #expect(await Spawn.run("/usr/bin/true", [], timeout: .seconds(5)) == .success)
    }

    @Test func nonZeroExitIsFailure() async {
        #expect(await Spawn.run("/usr/bin/false", [], timeout: .seconds(5)) == .failure("exit status 1"))
    }

    @Test func argumentsArePassedAsGiven() async {
        #expect(await Spawn.run("/bin/test", ["x", "=", "y"], timeout: .seconds(5)) == .failure("exit status 1"))
        #expect(await Spawn.run("/bin/test", ["a b", "=", "a b"], timeout: .seconds(5)) == .success)
    }

    @Test func noExitInTimeIsFailure() async {
        let start = ContinuousClock.now
        let result = await Spawn.run("/bin/sleep", ["3"], timeout: .milliseconds(200))
        #expect(result == .failure("no exit within 0.2 s"))
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func missingExecutableIsFailure() async {
        guard case .failure(let reason) = await Spawn.run("/nonexistent/wend-test", [], timeout: .seconds(5))
        else { Issue.record("no failure"); return }
        #expect(reason.hasPrefix("spawn failed"))
    }

    @Test func childGetsDefaultSignals() async {
        // A parent that ignores SIGTERM must not pass that on: `kill -TERM $$` then ends the shell.
        signal(SIGTERM, SIG_IGN)
        defer { signal(SIGTERM, SIG_DFL) }
        let result = await Spawn.run("/bin/sh", ["-c", "kill -TERM $$; exit 0"], timeout: .seconds(5))
        #expect(result == .failure("signal 15"))
    }
}
