import Foundation

/// Loads the config file and keeps the last good version when an edit breaks it (SPEC §4.1).
public final class ConfigStore: @unchecked Sendable {
    public static let maxSize = 1 << 20

    public enum State: Sendable, Equatable {
        case missing
        case loaded(Config)
        case invalid(ConfigError, lastGood: Config?)
    }

    public let url: URL
    private let lock = NSLock()
    private var current: State = .missing
    private var lastGood: Config?
    /// What the file looked like at the last reload; `nil` when it did not exist.
    private var seen: Fingerprint?

    public init(url: URL) {
        self.url = url
    }

    public var state: State { lock.withLock { current } }

    public var error: ConfigError? {
        if case .invalid(let error, _) = state { return error }
        return nil
    }

    /// The config to route by: the file, the last good one while the file is broken, or the no-file behaviour.
    public func active(previousBrowser: String?) -> Config {
        switch state {
        case .loaded(let config), .invalid(_, let config?): config
        case .missing, .invalid(_, nil): Config.withoutFile(previousBrowser: previousBrowser)
        }
    }

    /// Reloads when the file was replaced, edited, deleted or created since the last reload. Cheap enough to
    /// poll: one `stat`. Editors that save by replacing the file change the inode, so this needs no re-arming.
    public func reloadIfChanged() -> State? {
        let now = Fingerprint(url)
        guard lock.withLock({ now != seen }) else { return nil }
        return reload()
    }

    @discardableResult
    public func reload() -> State {
        let fingerprint = Fingerprint(url)
        let next = read()
        return lock.withLock {
            seen = fingerprint
            switch next {
            case .missing:
                current = .missing
            case .loaded(let config):
                lastGood = config
                current = .loaded(config)
            case .invalid(let error, _):
                current = .invalid(error, lastGood: lastGood)
            }
            return current
        }
    }

    private struct Fingerprint: Equatable {
        var device: Int32, inode: UInt64, size: Int64
        var modified: timespec, changed: timespec

        init?(_ url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec
            changed = info.st_ctimespec
        }

        static func == (a: Self, b: Self) -> Bool {
            a.device == b.device && a.inode == b.inode && a.size == b.size
                && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
                && a.changed.tv_sec == b.changed.tv_sec && a.changed.tv_nsec == b.changed.tv_nsec
        }
    }

    private func read() -> State {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let data: Data
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if size > Self.maxSize {
                return .invalid(ConfigError(["config is larger than \(Self.maxSize >> 20) MB"]), lastGood: nil)
            }
            data = try Data(contentsOf: url)
        } catch {
            return .invalid(ConfigError(["cannot read \(url.path): \(error.localizedDescription)"]), lastGood: nil)
        }
        do {
            return .loaded(try Config.parse(data))
        } catch {
            return .invalid(error, lastGood: nil)
        }
    }
}
