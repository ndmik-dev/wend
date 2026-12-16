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

    @discardableResult
    public func reload() -> State {
        let next = read()
        return lock.withLock {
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
