import Foundation

/// What a rule saved from the picker covers. Only these conditions are written, never the link itself (SPEC §7.3).
public enum RuleScope: Sendable, Equatable {
    /// The first path segment, saved only after the owner confirms it.
    case folder(String)
    case host
    /// A source app bundle id, offered only when the source is known with high confidence.
    case source(String)
}

/// The rule being made from the picker.
public struct RuleDraft: Sendable, Equatable {
    public let row: PickerRow
    public let scopes: [RuleScope]
    public internal(set) var selection = 0
    /// The folder waiting for the owner's confirmation.
    public internal(set) var confirming: String?
    public internal(set) var error: String?

    public var selected: RuleScope? { scopes.indices.contains(selection) ? scopes[selection] : nil }
}

public enum RuleStep: Sendable, Equatable {
    /// Show the folder that would be written and wait for a second confirmation.
    case confirm(String)
    /// Persist both, then open the link once.
    case save(UIRule, UIProfile)
}

extension PickerState {
    /// Folder, host, then source; empty for "Copy link" and a link that did not pass validation.
    public func ruleScopes(for row: PickerRow) -> [RuleScope] {
        guard let link = pending.link, row.action != .copy else { return [] }
        var scopes: [RuleScope] = []
        if let folder = Self.folder(link.path) { scopes.append(.folder(folder)) }
        scopes.append(.host)
        if let source = pending.context.source, source.confidence == .high, !Wend.isWend(source.bundleID) {
            scopes.append(.source(source.bundleID))
        }
        return scopes
    }

    /// The rule and the profile it opens with. A target keeps its id; a discovered browser reuses its profile or gets
    /// `ui-<bundle id>`, with a suffix when that id is taken.
    public func savedRule(for row: PickerRow, scope: RuleScope) -> (rule: UIRule, profile: UIProfile)? {
        guard let host = pending.link?.host, ruleScopes(for: row).contains(scope), let profile = profile(for: row) else { return nil }
        let rule = switch scope {
        case .folder(let folder): UIRule(host: host, target: profile.id, folder: folder)
        case .host: UIRule(host: host, target: profile.id)
        case .source(let source): UIRule(host: host, target: profile.id, source: source)
        }
        return (rule, profile)
    }

    // MARK: Steps

    /// Starts a rule for `row`, or the selected row; `false` when no rule can be made for it.
    @discardableResult
    public mutating func beginRule(_ row: PickerRow? = nil) -> Bool {
        guard let row = row ?? selected else { return false }
        let scopes = ruleScopes(for: row)
        guard !scopes.isEmpty, profile(for: row) != nil else { return false }
        if manualRuleMatches {
            // Manual rules run first, so a rule saved here would never apply to this link.
            ruleDraft = RuleDraft(row: row, scopes: [], error: "wend.json5 already has a rule for this link. Change it there.")
        } else {
            ruleDraft = RuleDraft(row: row, scopes: scopes)
        }
        return true
    }

    /// Leaves the folder confirmation, else the draft.
    public mutating func back() {
        if ruleDraft?.confirming != nil {
            ruleDraft?.confirming = nil
            ruleDraft?.error = nil
        } else {
            ruleDraft = nil
        }
    }

    public mutating func moveScope(_ delta: Int) {
        guard let draft = ruleDraft else { return }
        selectScope(draft.selection + delta)
    }

    public mutating func selectScope(_ index: Int) {
        guard var draft = ruleDraft, !draft.scopes.isEmpty else { return }
        let index = max(0, min(draft.scopes.count - 1, index))
        if index != draft.selection { draft.confirming = nil }
        draft.selection = index
        draft.error = nil
        ruleDraft = draft
    }

    /// Chooses the scope at `index` (or the selected one). A folder asks for confirmation first; choosing it again
    /// while it waits confirms it.
    public mutating func chooseScope(_ index: Int? = nil) -> RuleStep? {
        guard let draft = ruleDraft else { return nil }
        if let index {
            guard draft.scopes.indices.contains(index) else { return nil }
            selectScope(index)
        }
        guard let current = ruleDraft, let scope = current.selected else { return nil }
        if case .folder(let folder) = scope, current.confirming != folder {
            ruleDraft?.confirming = folder
            ruleDraft?.error = nil
            return .confirm(folder)
        }
        guard let saved = savedRule(for: current.row, scope: scope) else { return nil }
        return .save(saved.rule, saved.profile)
    }

    public mutating func saveFailed() {
        ruleDraft?.error = "Wend could not save the rule. Nothing was opened."
    }

    // MARK: Helpers

    /// A rule of the manual file matches this link. Evaluated against the config the rows came from, since the
    /// link may have waited through a reload.
    private var manualRuleMatches: Bool {
        guard let link = pending.link else { return false }
        let manualCount = config.rules.count - config.uiSettings.rules.count
        return evaluate(link, pending.context, config).matches.contains { $0 < manualCount }
    }

    private func profile(for row: PickerRow) -> UIProfile? {
        let profiles = config.uiSettings.profiles
        var action = row.action
        if config.hasSyntheticDefault, action == .target("default"), let browser = config.target("default") {
            // A rule must outlive changes to the previous browser and creation of a manual file.
            if let existing = profiles.first(where: { $0.directory == nil && $0.bundleID == browser.bundleID }) {
                return existing
            }
            action = .browser(browser.bundleID)
        }
        switch action {
        case .copy:
            return nil
        case .target(let id):
            if let profile = profiles.first(where: { $0.id == id }) { return profile }
            guard let target = config.target(id) else { return nil }
            var directory: String?
            if case .browser(_, let profile) = target.kind { directory = profile }
            return UIProfile(id: id, name: Target.displayName(id), bundleID: target.bundleID, directory: directory)
        case .browser(let bundleID):
            if let index = config.discoveredProfileIndex(bundleID) { return profiles[index] }
            let base = "ui-" + bundleID
            var id = base
            var suffix = 1
            while config.target(id) != nil || profiles.contains(where: { $0.id == id }) {
                suffix += 1
                id = "\(base)-\(suffix)"
            }
            return UIProfile(id: id, name: row.name, bundleID: bundleID)
        }
    }

    /// The first segment of a percent-encoded path, as `/acme`; none at the root, for an empty or dot segment, or
    /// with a `*` that a path pattern would read as a wildcard.
    static func folder(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let segment = path.dropFirst().prefix { $0 != "/" }
        guard !segment.isEmpty, segment != ".", segment != "..", !segment.contains("*"),
              !segment.contains("?"), !segment.contains("#") else { return nil }
        return "/" + segment
    }
}

extension Config {
    /// The UI profile of a discovered browser that no config target stands for.
    func discoveredProfileIndex(_ bundleID: String) -> Int? {
        uiSettings.profiles.firstIndex {
            $0.directory == nil && $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame && target($0.id) == nil
        }
    }
}
