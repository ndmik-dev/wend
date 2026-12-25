import Foundation

extension PickerState {
    public func profileDirectory(for row: PickerRow) -> String? {
        guard case .target(let id) = row.action,
              case .browser(_, let directory) = config.target(id)?.kind else { return nil }
        return directory
    }

    public func displayTitle(_ row: PickerRow) -> String {
        guard profileDirectory(for: row) != nil else { return row.name }
        return ProfileIdentity.title(row.name, bundleID: row.bundleID)
    }

    public func monogram(_ row: PickerRow) -> String {
        ProfileIdentity.initials(displayTitle(row))
    }

    public func avatarColor(_ row: PickerRow) -> Int {
        if let color = row.color { return color }
        guard case .target(let id) = row.action else { return 0xff2563cc }
        return config.profileTint(id)
    }

    public func subtitle(for row: PickerRow) -> String? {
        if rows.contains(where: { $0.action != row.action && displayTitle($0).caseInsensitiveCompare(displayTitle(row)) == .orderedSame }) {
            if case .target(let id) = row.action {
                return row.detail == "fallback" ? "Fallback · \(id)" : row.detail ?? id
            }
            return row.bundleID
        }
        if row.detail == "fallback" { return "Fallback" }
        guard profileDirectory(for: row) == nil, let detail = row.detail,
              detail.caseInsensitiveCompare(row.name) != .orderedSame,
              detail.caseInsensitiveCompare("Google " + row.name) != .orderedSame else { return nil }
        return detail
    }
}

extension UIProfile {
    public var pickerTitle: String {
        directory == nil ? name : ProfileIdentity.title(name, bundleID: bundleID)
    }
}

public enum ProfileIdentity {
    static func title(_ name: String, bundleID: String?) -> String {
        let prefixes: [String]
        switch bundleID?.lowercased() {
        case "com.google.chrome": prefixes = ["Google Chrome ", "Chrome "]
        case "net.imput.helium": prefixes = ["Helium "]
        default: return name
        }
        for prefix in prefixes where name.lowercased().hasPrefix(prefix.lowercased()) {
            let title = name.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { return title }
        }
        return name
    }

    public static func initials(_ title: String) -> String {
        let words = title.split(whereSeparator: \.isWhitespace)
        return words.prefix(2).compactMap { $0.first }.map { $0.uppercased() }.joined()
    }

}

extension Config {
    public func profileTint(_ id: String, available: [UIProfile] = []) -> Int {
        let palette = [0xff2563cc, 0xff087f73, 0xff8645ba, 0xffbb3964, 0xff42628e, 0xff557622]
        // Suggestions reorder the picker on every link. Use the configuration order instead.
        let profiles = targets.filter { target in
            if case .browser(_, .some) = target.kind { return true }
            return false
        }
        if let index = profiles.firstIndex(where: { $0.id == id }) { return palette[index % palette.count] }
        let configured = Set(profiles.map(\.id))
        let extras = available.filter { $0.directory != nil && !configured.contains($0.id) }
        let index = extras.firstIndex { $0.id == id } ?? 0
        return palette[(profiles.count + index) % palette.count]
    }
}
