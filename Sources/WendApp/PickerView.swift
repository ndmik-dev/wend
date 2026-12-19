import AppKit
import SwiftUI
import WendCore

/// Direction A · List from `mockups/wend.html` (SPEC §7.1). Draws a `PickerState`; keys live in `PickerController`.
struct PickerView: View {
    /// What the pointer can do. `rule`, `scope` and `back` stay nil when rules cannot be saved.
    struct Actions {
        var choose: (PickerRow) -> Void = { _ in }
        var hover: (Int) -> Void = { _ in }
        var rule: ((PickerRow) -> Void)?
        var scope: ((Int) -> Void)?
        var back: (() -> Void)?
    }

    let state: PickerState
    let waiting: Int
    let icons: IconCache
    let actions: Actions

    static let width: CGFloat = 330

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let alert = state.alert {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(alertColor).frame(width: 7, height: 7).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(alert).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14).padding(.top, 12)
            }
            header
            Divider().padding(.horizontal, 10)
            if let draft = state.ruleDraft {
                ruleBody(draft).padding(6)
            } else {
                rowList.padding(6)
            }
            Divider().padding(.horizontal, 10)
            footer
                .font(.system(size: 11)).lineLimit(1).padding(.horizontal, 14).padding(.vertical, 8)
        }
        .frame(width: Self.width, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    private var rowList: some View {
            VStack(spacing: 2) {
                if !state.filter.isEmpty {
                    HStack(spacing: 6) {
                        Text("Filter").foregroundStyle(.secondary)
                        Text(state.filter)
                    }
                    .font(.system(size: 13)).padding(.horizontal, 10).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                let rows = state.visible
                if rows.isEmpty {
                    Text("No target matches").font(.system(size: 13)).foregroundStyle(.secondary)
                        .padding(.vertical, 10).frame(maxWidth: .infinity)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    line(row, key: key(for: row, in: rows), selected: index == state.selection)
                        .contentShape(Rectangle())
                        .onTapGesture { actions.choose(row) }
                        .onHover { inside in if inside { actions.hover(index) } }
                    if row.endsGroup, state.filter.isEmpty, index < rows.count - 1 {
                        Divider().padding(.horizontal, 10).padding(.vertical, 3)
                    }
                }
            }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            if let draft = state.ruleDraft {
                if draft.confirming != nil {
                    hint("↩", "save and open"); Spacer(minLength: 6)
                } else if !draft.scopes.isEmpty {
                    hint("1–\(draft.scopes.count)", "save"); Spacer(minLength: 6)
                    hint("↑↓ ↩", "choose"); Spacer(minLength: 6)
                }
                hint("esc", "back")
            } else if state.rows.allSatisfy({ $0.action == .copy }) {
                hint("⌘C", "copy"); Spacer(minLength: 6)
                hint("esc", "cancel")
            } else {
                hint("1–9", "open"); Spacer(minLength: 6)
                hint("↑↓ ↩", "choose"); Spacer(minLength: 6)
                hint("⌘C", "copy"); Spacer(minLength: 6)
                hint("⌘R", actions.rule == nil ? "rule" : "save rule"); Spacer(minLength: 6)
                hint("esc", "cancel")
            }
        }
    }

    // MARK: Saving a rule

    private func ruleBody(_ draft: RuleDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                well(draft.row)
                VStack(alignment: .leading, spacing: 1) {
                    Text(draft.row.name).font(.system(size: 15)).lineLimit(1)
                    if let detail = draft.row.detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 8).padding(.top, 4)
            if let folder = draft.confirming {
                confirmation(folder)
            } else if !draft.scopes.isEmpty {
                Text("Open now and remember for…").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 8).padding(.top, 4)
                VStack(spacing: 2) {
                    ForEach(Array(draft.scopes.enumerated()), id: \.offset) { index, scope in
                        scopeLine(title(scope), key: String(index + 1), selected: index == draft.selection)
                            .contentShape(Rectangle())
                            .onTapGesture { actions.scope?(index) }
                    }
                }
            }
            if let error = draft.error {
                Text(error).font(.system(size: 12)).foregroundStyle(Color(nsColor: .systemRed))
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
            }
            if let back = actions.back {
                Text("Back").font(.system(size: 12)).foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .contentShape(Rectangle()).onTapGesture { back() }
            }
        }
    }

    /// The folder is written to disk, so the owner sees exactly what will be stored before it is.
    private func confirmation(_ folder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Remember the folder \(state.host)\(folder)?").font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text("Wend saves \(folder) and the host in rules.ui.json5. The rest of this link is not saved.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Text("Save and open").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor))
                    .contentShape(Rectangle())
                    .onTapGesture { actions.scope?(state.ruleDraft?.selection ?? 0) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.1)))
    }

    private func title(_ scope: RuleScope) -> String {
        switch scope {
        case .folder(let folder): "Only \(state.host)\(folder)/…"
        case .host: "All of \(state.host)"
        case .source(let bundleID): "\(state.host) links from \(icons.name(bundleID) ?? bundleID)"
        }
    }

    private func scopeLine(_ title: String, key: String, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(key).font(.system(size: 13).monospacedDigit())
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor.opacity(0.14) : .clear))
    }

    private var alertColor: Color {
        if case .invalid = state.pending.reason { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemRed)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(state.host).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    if let source = state.sourceBundleID {
                        if let icon = icons.icon(source) { Image(nsImage: icon).resizable().frame(width: 14, height: 14) }
                        Text(icons.name(source) ?? source)
                    }
                    if let path = state.path {
                        if state.sourceBundleID != nil { Text("·") }
                        Text(path).lineLimit(1).truncationMode(.middle)
                    }
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if waiting > 0 { Text("+\(waiting) more").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
    }

    private func key(for row: PickerRow, in rows: [PickerRow]) -> String {
        if row.action == .copy { return "⌘C" }
        let numbered = rows.filter { $0.action != .copy }
        return numbered.firstIndex(of: row).map { String($0 + 1) } ?? ""
    }

    private func line(_ row: PickerRow, key: String, selected: Bool) -> some View {
        HStack(spacing: 10) {
            well(row)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(.system(size: 15)).lineLimit(1)
                if let detail = row.detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if selected, let rule = actions.rule, !state.ruleScopes(for: row).isEmpty {
                Text("Always…").font(.system(size: 12)).foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .onTapGesture { rule(row) }
            }
            Text(key).font(.system(size: 13).monospacedDigit())
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor.opacity(0.14) : .clear))
    }

    private func well(_ row: PickerRow) -> some View {
        let tint = row.color.map(Self.color) ?? Color.secondary
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(row.color == nil ? 0.12 : 0.22))
            if row.action == .copy {
                Image(systemName: "doc.on.doc").font(.system(size: 14)).foregroundStyle(.secondary)
            } else if let bundleID = row.bundleID, let icon = icons.icon(bundleID) {
                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
            }
        }
        .frame(width: 32, height: 32)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(key).fontWeight(.medium)
            Text(label)
        }
        .fixedSize()
        .foregroundStyle(.secondary)
    }

    private static func color(_ argb: Int) -> Color {
        Color(red: Double((argb >> 16) & 0xFF) / 255, green: Double((argb >> 8) & 0xFF) / 255, blue: Double(argb & 0xFF) / 255)
    }
}

/// App icons and names by bundle id, looked up once.
@MainActor
final class IconCache {
    private var icons: [String: NSImage?] = [:]
    private var names: [String: String?] = [:]

    func icon(_ bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[bundleID] = icon
        return icon
    }

    func name(_ bundleID: String) -> String? {
        if let cached = names[bundleID] { return cached }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).flatMap { url in
            Bundle(url: url).flatMap {
                $0.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? $0.object(forInfoDictionaryKey: "CFBundleName") as? String
            } ?? url.deletingPathExtension().lastPathComponent
        }
        names[bundleID] = name
        return name
    }
}
