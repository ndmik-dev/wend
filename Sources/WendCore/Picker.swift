import Foundation

/// One line of the picker (SPEC §7.1).
public struct PickerRow: Sendable, Equatable {
    public enum Action: Sendable, Hashable {
        case target(String)
        /// A discovered browser that no plain browser target covers.
        case browser(String)
        case copy
    }

    public var action: Action
    public var name: String
    /// `Chrome · Profile 2`, `fallback`, the app's name, or nothing.
    public var detail: String?
    public var bundleID: String?
    /// The profile's `profile_highlight_color` (ARGB).
    public var color: Int?
    /// The last of the suggested rows (matches, then the fallback); a separator follows it.
    public var endsGroup = false
}

/// What the picker shows and how keys move through it. The view only draws this.
public struct PickerState: Sendable, Equatable {
    /// Rows that hand off on one page; `1–9` open them.
    public static let pageSize = 9

    public let pending: PendingLink
    /// The config the rows were built from; a choice is handed off by this one, so a reload while the picker
    /// is open cannot send the link somewhere other than the row said.
    public let config: Config
    public let rows: [PickerRow]
    public let alert: String?
    /// The shown page, from 0.
    public private(set) var page = 0
    /// The selected row's index in `visible`, so on the shown page only.
    public private(set) var selection = 0
    /// Set while the owner chooses what a new rule covers (`⌘R` or the row action).
    public internal(set) var ruleDraft: RuleDraft?

    /// `appNames`: bundle id → the app's display name, for target details. After a failed handoff
    /// (`PickerReason.handoffFailed`) the failed targets are left out of the rows and named in the alert; one that
    /// may have the link (`handoffUncertain`) comes first, even when hidden, so the owner can always try it again.
    public init(_ pending: PendingLink, config: Config, discovery: DiscoveryReport, appNames: [String: String]) {
        self.pending = pending
        self.config = config
        var failed: [String] = []
        var uncertain: String?
        switch pending.reason {
        case .handoffFailed(let ids): failed = ids
        case .handoffUncertain(let id, let ids): (uncertain, failed) = (id, ids)
        default: break
        }
        let names = Dictionary(appNames.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        if case .invalid(let reason) = pending.reason {
            rows = [PickerRow(action: .copy, name: "Copy link")]
            alert = "This link \(Self.sentence(reason)), so Wend will not hand it to an app."
            return
        }

        var ids: [String] = []
        func add(_ id: String) {
            if !ids.contains(id), !failed.contains(id), config.target(id) != nil { ids.append(id) }
        }
        if let uncertain { add(uncertain) }
        // The evaluation may come from a config that was reloaded since: a rule counts only if it is still
        // at its index under the same name.
        if let evaluation = pending.evaluation {
            for index in evaluation.matches where config.rules.indices.contains(index)
                && config.rules[index].name == evaluation.reports[index].name {
                if case .target(let id) = config.rules[index].open {
                    add(id)
                }
            }
        }
        add(config.fallback)
        let suggested = ids.count
        for target in config.targets {
            if config.hasSyntheticDefault, target.id == "default", config.fallback != target.id,
               config.targets.contains(where: { $0.id != target.id && $0.kind == target.kind }) { continue }
            add(target.id)
        }

        var built = ids.enumerated().map { index, id in
            let target = config.target(id)!
            var row = Self.row(target, isFallback: id == config.fallback && index < suggested,
                               endsGroup: index == suggested - 1, discovery, names)
            if config.hasSyntheticDefault && id == "default" {
                row.name = names[target.bundleID.lowercased()]
                    ?? discovery.browsers.first { $0.bundleID == target.bundleID }?.name ?? target.bundleID
            }
            return row
        }
        let plain = Set(config.targets.compactMap { target -> String? in
            if case .browser(let bundleID, nil) = target.kind { return bundleID.lowercased() }
            return nil
        })
        var failedNames: [String: String] = [:]
        for browser in discovery.browsers where !plain.contains(browser.bundleID.lowercased()) {
            let id = config.pickedBrowserID(browser.bundleID)
            if failed.contains(id) {
                failedNames[id] = browser.name
                continue
            }
            built.append(PickerRow(action: .browser(browser.bundleID), name: browser.name, bundleID: browser.bundleID))
        }
        built = Self.present(built, suggested: suggested, config, keeping: uncertain)

        if failed.isEmpty, uncertain == nil {
            rows = built
            alert = nil
        } else {
            rows = [PickerRow(action: .copy, name: "Copy link")] + built
            let lost = Self.list(failed.map { failedNames[$0] ?? Target.displayName($0) }) + " did not open it. "
            if let uncertain {
                let name = built.first { $0.action == .target(uncertain) }?.name ?? Target.displayName(uncertain)
                alert = (failed.isEmpty ? "" : lost) + "\(name) may have opened it. Check there before you open it again."
            } else {
                alert = lost + "Pick another or copy it."
            }
        }
    }

    // MARK: Header

    /// The host, or the text as received when it did not pass validation.
    public var host: String { pending.link?.host ?? pending.text }
    public var path: String? { pending.link?.path }
    public var sourceBundleID: String? { pending.context.source?.bundleID }

    // MARK: Rows and keys

    /// "Copy link" (0 or 1 row) comes first in `rows` and stays outside the pages.
    private var copyCount: Int { rows.first?.action == .copy ? 1 : 0 }
    private var targetCount: Int { rows.count - copyCount }

    /// At least 1.
    public var pageCount: Int { max(1, (targetCount + Self.pageSize - 1) / Self.pageSize) }

    /// The rows of the shown page: "Copy link" on every page, then up to nine others.
    public var visible: [PickerRow] {
        Array(rows.prefix(copyCount) + rows.dropFirst(copyCount + page * Self.pageSize).prefix(Self.pageSize))
    }

    public var selected: PickerRow? {
        let rows = visible
        return rows.indices.contains(selection) ? rows[selection] : nil
    }

    /// `1–9` count the rows that hand off; "Copy link" has `⌘C` instead.
    public func row(forKey key: Int) -> PickerRow? {
        let numbered = visible.filter { $0.action != .copy }
        return key >= 1 && key <= numbered.count ? numbered[key - 1] : nil
    }

    /// `←→`: stops at the first and last page. The selection keeps its place, or takes the last row of a shorter
    /// page; a selected "Copy link" stays selected, so Return cannot open a link that only waits to be copied.
    public mutating func movePage(_ delta: Int) {
        guard ruleDraft == nil else { return }
        page = max(0, min(pageCount - 1, page + delta))
        selection = max(0, min(visible.count - 1, selection))
    }

    /// `↑↓`: walks `rows` in order across pages, so "Copy link" is passed only above the first target.
    public mutating func moveSelection(_ delta: Int) {
        guard ruleDraft == nil, !rows.isEmpty else { return }
        let first = page * Self.pageSize
        // Counted from the first target; "Copy link" is one before the page's first target.
        var position = first + selection - copyCount
        // Up from "Copy link" on a later page leads to the previous page's last target, not the one before it.
        if position < first, page > 0, delta < 0 { position = first }
        position = max(-copyCount, min(targetCount - 1, position + delta))
        page = max(0, position) / Self.pageSize
        selection = position - page * Self.pageSize + copyCount
    }

    /// The pointer moved over a visible row.
    public mutating func select(_ index: Int) {
        guard ruleDraft == nil, visible.indices.contains(index) else { return }
        selection = index
    }

    /// `⌘R`: a JSON5 rule for this host and the row, ready to paste into `rules` (and `targets`).
    public func ruleSnippet(for row: PickerRow) -> String? {
        guard let host = pending.link?.host else { return nil }
        let quote = StarterConfig.quote
        switch row.action {
        case .copy:
            return nil
        case .target(let id):
            return "{ name: \(quote(host)), host: \(quote(host)), open: \(quote(id)) },"
        case .browser(let bundleID):
            let id = StarterConfig.slug(row.name, or: "browser")
            return """
                // targets: { id: \(quote(id)), browser: \(quote(bundleID)) },
                { name: \(quote(host)), host: \(quote(host)), open: \(quote(id)) },
                """
        }
    }

    // MARK: Presentation (Settings › Browsers)

    /// Hiding a profile affects only the picker. Keep all rows if hiding would leave no choice, and always the
    /// target `kept`.
    static func present(_ rows: [PickerRow], suggested: Int, _ config: Config, keeping kept: String? = nil) -> [PickerRow] {
        let profiles = config.uiSettings.profiles
        guard !profiles.isEmpty else { return rows }
        func profileIndex(_ action: PickerRow.Action) -> Int? {
            switch action {
            case .target(let id): profiles.firstIndex { $0.id == id }
            case .browser(let bundleID): config.discoveredProfileIndex(bundleID)
            case .copy: nil
            }
        }
        let styled = rows.map { row -> (row: PickerRow, index: Int?) in
            let index = profileIndex(row.action)
            var row = row
            row.endsGroup = false
            if let index {
                let name = profiles[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { row.name = name }
                if let color = profiles[index].color { row.color = color }
            }
            return (row, index)
        }
        func shown(_ item: (row: PickerRow, index: Int?)) -> Bool {
            return item.index.map { profiles[$0].visible || profiles[$0].id == kept } ?? true
        }
        let rest = styled.dropFirst(suggested).enumerated()
            .sorted { ($0.element.index ?? Int.max, $0.offset) < ($1.element.index ?? Int.max, $1.offset) }
            .map(\.element)
        var head = styled.prefix(suggested).filter(shown).map(\.row)
        var tail = rest.filter(shown).map(\.row)
        if head.isEmpty, tail.isEmpty {
            head = styled.prefix(suggested).map(\.row)
            tail = rest.map(\.row)
        }
        if !head.isEmpty { head[head.count - 1].endsGroup = true }
        return head + tail
    }

    // MARK: Text

    private static func row(_ target: Target, isFallback: Bool, endsGroup: Bool,
                            _ discovery: DiscoveryReport, _ names: [String: String]) -> PickerRow {
        let appName = names[target.bundleID.lowercased()]
            ?? discovery.browsers.first { $0.bundleID.caseInsensitiveCompare(target.bundleID) == .orderedSame }?.name
            ?? target.bundleID
        var detail = appName
        var color: Int?
        if case .browser(let bundleID, let profile?) = target.kind {
            detail = "\(appName) · \(profile)"
            color = discovery.browsers
                .first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }?
                .profiles?.first { $0.directory == profile }?.color
        }
        return PickerRow(action: .target(target.id), name: Target.displayName(target.id), detail: isFallback ? "fallback" : detail,
                         bundleID: target.bundleID, color: color, endsGroup: endsGroup)
    }

    private static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    private static func sentence(_ reason: LinkRejection) -> String {
        switch reason {
        case .tooLong: "is longer than 32 KB"
        case .whitespace: "has a space or a control character in it"
        case .backslash: "has a backslash in it"
        case .unparsable: "is not a valid URL"
        case .notHTTP: "is not http or https"
        case .noHost: "has no host"
        case .badHost: "has an invalid host"
        }
    }
}

/// "Reopen last link": the cancelled link, in memory only, until the next link arrives or 10 minutes pass
/// (SPEC §7.1).
public struct ReopenSlot: Sendable {
    public static let lifetime: TimeInterval = 600

    private var kept: (link: PendingLink, at: Date)?

    public init() {}

    public mutating func keep(_ link: PendingLink, at now: Date) {
        kept = (link, now)
    }

    public mutating func linkArrived() {
        kept = nil
    }

    public func link(at now: Date) -> PendingLink? {
        guard let kept, now.timeIntervalSince(kept.at) < Self.lifetime else { return nil }
        return kept.link
    }

    public mutating func take(at now: Date) -> PendingLink? {
        defer { kept = nil }
        return link(at: now)
    }
}
