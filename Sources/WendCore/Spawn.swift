import Foundation

/// `posix_spawn` for a running Chromium (SPEC §5.2, §5.4): an argument array, never a shell; default signal
/// handling, an empty mask and `/dev/null` for stdio in the child; success is exit status 0 within `timeout`.
/// A child still alive then may be the browser itself, now showing the link: that is `uncertain`, not a failure.
public enum Spawn {
    private static let poll = Duration.milliseconds(10)

    public static func run(_ executable: String, _ arguments: [String], timeout: Duration) async -> LaunchResult {
        let pid: pid_t
        switch start(executable, arguments) {
        case .started(let started): pid = started
        case .failed(let reason): return .failure(reason)
        }
        let deadline = ContinuousClock.now + timeout
        while true {
            var status: Int32 = 0
            let waited = waitpid(pid, &status, WNOHANG)
            if waited == pid { return result(status) }
            if waited == -1, errno != EINTR { return .failure("wait failed: \(String(cString: strerror(errno)))") }
            if ContinuousClock.now >= deadline {
                reapLater(pid)
                return .uncertain("no exit within \(seconds(timeout)) s")
            }
            try? await Task.sleep(for: poll)
        }
    }

    private enum Start { case started(pid_t), failed(String) }

    private static func start(_ executable: String, _ arguments: [String]) -> Start {
        var actions = posix_spawn_file_actions_t(nil as OpaquePointer?)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        var attributes = posix_spawnattr_t(nil as OpaquePointer?)
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var all = sigset_t()
        sigfillset(&all)
        posix_spawnattr_setsigdefault(&attributes, &all)
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)

        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, executable, &actions, &attributes, argv, environ)
        guard code == 0 else { return .failed("spawn failed: \(String(cString: strerror(code)))") }
        return .started(pid)
    }

    private static func result(_ status: Int32) -> LaunchResult {
        let signal = status & 0x7f
        if signal == 0 {
            let code = (status >> 8) & 0xff
            return code == 0 ? .success : .failure("exit status \(code)")
        }
        return .failure("signal \(signal)")
    }

    /// The child is always reaped, also after the timeout: it may live as long as the browser.
    private static func reapLater(_ pid: pid_t) {
        Task.detached {
            while true {
                var status: Int32 = 0
                let waited = waitpid(pid, &status, WNOHANG)
                if waited == pid || (waited == -1 && errno != EINTR) { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func seconds(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return value == value.rounded() ? String(Int(value)) : String(value)
    }
}
