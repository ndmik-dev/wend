import Foundation

public enum Setup {
    public static func shouldPresent(completed: Bool, hasConfig: Bool, previous: String?, isDefault: Bool) -> Bool {
        !completed && !hasConfig && previous == nil && !isDefault
    }

    /// Saved IDs are rule references. A missing browser may be temporarily unavailable.
    public static func profiles(saved: [UIProfile], manual: Config?, browsers: [InstalledBrowser]) -> [UIProfile] {
        func argb(_ profile: BrowserProfile?) -> Int? {
            profile?.color.map { Int(UInt32(truncatingIfNeeded: $0)) }
        }
        var result = saved
        var reserved = Set((manual?.targets ?? []).map(\.id) + saved.map(\.id))
        for target in manual?.targets ?? [] {
            guard case .browser(let bundleID, let directory) = target.kind,
                  !result.contains(where: { $0.id == target.id }) else { continue }
            let browser = browsers.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
            let profile = browser?.profiles?.first { $0.directory == directory }
            result.append(UIProfile(id: target.id, name: Target.displayName(target.id), bundleID: bundleID,
                                    directory: directory, color: argb(profile)))
        }
        func add(_ browser: InstalledBrowser, _ profile: BrowserProfile?) {
            guard !Wend.isWend(browser.bundleID), !result.contains(where: {
                $0.bundleID.caseInsensitiveCompare(browser.bundleID) == .orderedSame && $0.directory == profile?.directory
            }) else { return }
            var id = "ui-" + browser.bundleID
            if let profile { id += "-" + StarterConfig.slug(profile.directory, or: "profile") }
            let base = id
            var suffix = 1
            while !reserved.insert(id).inserted {
                suffix += 1
                id = "\(base)-\(suffix)"
            }
            result.append(UIProfile(id: id, name: profile?.name ?? browser.name, bundleID: browser.bundleID,
                                    directory: profile?.directory, color: argb(profile)))
        }
        for browser in browsers {
            add(browser, nil)
            for profile in browser.profiles ?? [] { add(browser, profile) }
        }
        if result.isEmpty {
            add(InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", profiles: nil), nil)
        }
        return result
    }

    /// What a save writes for `value`, an edit of the `shown` settings. Discovered profiles and the fallback Settings
    /// worked out for display are not the owner's choices: they are written only once edited, already `saved`, or
    /// needed by a rule or the fallback. A reorder is a choice about the whole list.
    public static func persisted(_ value: UISettings, shown: UISettings, saved: UISettings, manual: Config?) -> UISettings {
        var result = value
        if saved.fallback == nil, value.fallback == shown.fallback { result.fallback = nil }
        let shownByID = Dictionary(shown.profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard value.profiles.map(\.id).filter({ shownByID[$0] != nil }) == shown.profiles.map(\.id) else { return result }
        var needed = Set(saved.profiles.map(\.id))
        for id in result.rules.map(\.target) + [result.fallback].compactMap({ $0 }) where manual?.target(id) == nil {
            needed.insert(id)
        }
        result.profiles = value.profiles.filter { shownByID[$0.id] != $0 || needed.contains($0.id) }
        return result
    }
}
