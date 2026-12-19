import Foundation

/// Loads the manual config and the app-managed `rules.ui.json5` next to it, and keeps the last good version
/// of each when an edit breaks it (SPEC §4.1, hard rule 6).
public final class ConfigStore: @unchecked Sendable {
    public static let maxSize = 1 << 20

    public enum State: Sendable, Equatable {
        case missing
        /// The merged config; with no manual file its fallback is a placeholder, so route by `active(previousBrowser:)`.
        case loaded(Config)
        case invalid(ConfigError, lastGood: Config?)
    }

    /// `rules.ui.json5` changed after the caller read it; nothing was written.
    public struct StaleSettings: Error, Sendable, Equatable, CustomStringConvertible {
        public var description: String { "\(UISettings.fileName) changed since Settings read it; nothing was saved" }
    }

    public let url: URL
    /// `nil` for a store that reads only an explicit config file.
    public let uiURL: URL?
    private let lock = NSLock()
    private let writeLock = NSLock()
    private var current: State = .missing
    private var manualGood: Config?
    private var uiGood = UISettings()
    /// The last pair of files that merged without errors; routing uses it.
    private var good: (manual: Config?, ui: UISettings)?
    /// What the files looked like at the last reload; `nil` when one did not exist.
    private var seen: (manual: Fingerprint?, ui: Fingerprint?) = (nil, nil)

    /// The normal store: the config file plus `rules.ui.json5` in the same directory.
    public convenience init(url: URL) {
        let ui = Self.uiURL(next: url)
        self.init(url: url, uiURL: ui.standardizedFileURL == url.standardizedFileURL ? nil : ui)
    }

    public init(url: URL, uiURL: URL?) {
        self.url = url
        self.uiURL = uiURL
    }

    public static func uiURL(next config: URL) -> URL {
        config.deletingLastPathComponent().appendingPathComponent(UISettings.fileName)
    }

    public var state: State { lock.withLock { current } }

    public var error: ConfigError? {
        if case .invalid(let error, _) = state { return error }
        return nil
    }

    /// The app-managed settings as last read from disk; empty when there is no file.
    public var uiSettings: UISettings { lock.withLock { uiGood } }

    /// The manual file's config as last read, without the app-managed settings; `nil` with no manual file.
    public var manualConfig: Config? { lock.withLock { manualGood } }

    /// The config to route by: the last good merge of both files, or the no-file behaviour.
    public func active(previousBrowser: String?) -> Config {
        let pair = lock.withLock { good } ?? (manual: nil, ui: UISettings())
        let base = pair.manual ?? Config.withoutFile(previousBrowser: previousBrowser)
        return (try? base.merging(pair.ui)) ?? base
    }

    /// Reloads when either file was replaced, edited, deleted or created since the last reload. Cheap enough to
    /// poll: two `stat`s. Editors that save by replacing the file change the inode, so this needs no re-arming.
    public func reloadIfChanged() -> State? {
        let now = (Fingerprint(url), uiURL.flatMap(Fingerprint.init))
        guard lock.withLock({ now.0 != seen.manual || now.1 != seen.ui }) else { return nil }
        return reload()
    }

    @discardableResult
    public func reload() -> State {
        reload(remember: true)
    }

    private func reload(remember: Bool) -> State {
        let fingerprints = (Fingerprint(url), uiURL.flatMap(Fingerprint.init))
        let manual = read(url, label: nil, Config.parse)
        let ui = uiURL.map { read($0, label: UISettings.fileName, UISettings.parse) } ?? .missing
        return lock.withLock {
            if remember { seen = fingerprints }
            var errors: [String] = []
            switch manual {
            case .missing: manualGood = nil
            case .loaded(let config): manualGood = config
            case .invalid(let error): errors += error.messages
            }
            switch ui {
            case .missing: uiGood = UISettings()
            case .loaded(let settings): uiGood = settings
            case .invalid(let error): errors += error.messages
            }
            let base = manualGood ?? Config.withoutFile(previousBrowser: nil)
            do throws(ConfigError) {
                _ = try base.merging(uiGood)
                good = (manualGood, uiGood)
            } catch {
                errors += error.messages
                // A manual edit still applies with the settings that last merged.
                if let previous = good?.ui, (try? base.merging(previous)) != nil { good = (manualGood, previous) }
                // Nothing merged yet: the manual file routes on its own rather than not at all.
                if good == nil { good = (manualGood, UISettings()) }
            }
            let pair = good ?? (manual: nil, ui: UISettings())
            let config = (try? (pair.manual ?? Config.withoutFile(previousBrowser: nil)).merging(pair.ui))
            if !errors.isEmpty {
                let hasGood = pair.manual != nil || pair.ui != UISettings()
                current = .invalid(ConfigError(errors), lastGood: hasGood ? config : nil)
            } else if case .missing = manual, case .missing = ui {
                current = .missing
            } else {
                current = .loaded(config ?? base)
            }
            return current
        }
    }

    /// Replaces `rules.ui.json5` atomically when it still holds `expected` and `settings` merge with the
    /// manual config. Never writes the manual file. The next `reloadIfChanged()` reports the change.
    public func saveUI(_ settings: UISettings, replacing expected: UISettings) throws {
        guard let uiURL else { throw ConfigError(["an explicit config has no \(UISettings.fileName)"]) }
        try writeLock.withLock {
            let destination = uiURL
            guard destination.standardizedFileURL != url.standardizedFileURL,
                  (try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path)) == nil else {
                throw ConfigError(["Cannot replace the manual config or write through a settings symlink."])
            }
            let data = settings.encoded()
            guard data.count <= Self.maxSize else { throw ConfigError(["Settings exceed the 1 MB limit."]) }
            let before = Fingerprint(destination)
            let onDisk: UISettings
            switch read(destination, label: UISettings.fileName, UISettings.parse) {
            case .missing: onDisk = UISettings()
            case .loaded(let settings): onDisk = settings
            case .invalid(let error): throw error
            }
            guard onDisk == expected else { throw StaleSettings() }
            let base = manualConfig ?? Config.withoutFile(previousBrowser: nil)
            _ = try base.merging(settings)

            let directory = destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let temporary = directory.appendingPathComponent(".\(UISettings.fileName).\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try data.write(to: temporary, options: .withoutOverwriting)
            let handle = try FileHandle(forUpdating: temporary)
            try handle.synchronize()
            try handle.close()
            guard Fingerprint(destination) == before else { throw StaleSettings() }
            guard rename(temporary.path, destination.path) == 0 else {
                throw ConfigError(["cannot write \(destination.path): \(String(cString: strerror(errno)))"])
            }
        }
        _ = reload(remember: false)
    }

    private enum Read<Value> {
        case missing
        case loaded(Value)
        case invalid(ConfigError)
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

    /// `label` prefixes read errors for the settings file; the manual file keeps its plan 1 messages.
    private func read<Value>(_ url: URL, label: String?, _ parse: (Data) throws(ConfigError) -> Value) -> Read<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let prefix = label.map { "\($0): " } ?? ""
        let data: Data
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if size > Self.maxSize {
                return .invalid(ConfigError(["\(prefix)\(label == nil ? "config is " : "")larger than \(Self.maxSize >> 20) MB"]))
            }
            data = try Data(contentsOf: url)
        } catch {
            return .invalid(ConfigError(["\(prefix)cannot read \(url.path): \(error.localizedDescription)"]))
        }
        do {
            return .loaded(try parse(data))
        } catch {
            return .invalid(error)
        }
    }
}
