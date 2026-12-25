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

    @Test func aliveAfterTheTimeoutIsUncertain() async {
        let start = ContinuousClock.now
        let result = await Spawn.run("/bin/sleep", ["3"], timeout: .milliseconds(200))
        #expect(result == .uncertain("no exit within 0.2 s"))
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func childIsReapedAfterAnUncertainResult() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wend-spawn-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let result = await Spawn.run("/bin/sh", ["-c", "echo $$ > \"$0\"; exec sleep 1", file.path], timeout: .milliseconds(500))
        #expect(result == .uncertain("no exit within 0.5 s"))
        let text = try String(contentsOf: file, encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) == 0)
        // Signalling an unreaped child still succeeds; only a reaped one is unknown.
        let deadline = ContinuousClock.now + .seconds(10)
        while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect(kill(pid, 0) == -1 && errno == ESRCH)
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
