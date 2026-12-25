import AppKit
import SwiftUI
import WendCore

/// Profile list (SPEC §7.1). Draws a `PickerState`; keys live in `PickerController`.
struct PickerView: View {
    /// What the pointer can do. `rule`, `scope` and `back` stay nil when rules cannot be saved.
    struct Actions {
        var choose: (PickerRow) -> Void = { _ in }
        var hover: (Int) -> Void = { _ in }
        var page: (Int) -> Void = { _ in }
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
                .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: Self.width, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    private var rowList: some View {
        VStack(spacing: 2) {
            let rows = state.visible
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                line(row, key: key(for: row, in: rows), selected: index == state.selection)
                    .onHover { inside in if inside { actions.hover(index) } }
                if row.endsGroup, index < rows.count - 1 {
                    Divider().padding(.horizontal, 10).padding(.vertical, 3)
                }
            }
            if state.pageCount > 1 {
                HStack(spacing: 12) {
                    pageButton(-1, systemImage: "chevron.left", label: "Previous page")
                    Text("\(state.page + 1) / \(state.pageCount)").monospacedDigit()
                    pageButton(1, systemImage: "chevron.right", label: "Next page")
                }
                .font(.system(size: 12))
            }
        }
    }

    private func pageButton(_ delta: Int, systemImage: String, label: String) -> some View {
        Button { actions.page(delta) } label: {
            Image(systemName: systemImage).frame(width: 32, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
        .disabled(!(0..<state.pageCount).contains(state.page + delta))
    }

    private var footer: some View {
        HStack(spacing: 0) {
            if let draft = state.ruleDraft {
                if draft.confirming != nil {
                    hint("↩", "Save and open"); Spacer(minLength: 6)
                } else if !draft.scopes.isEmpty {
                    hint(draft.scopes.count == 1 ? "1" : "1–\(draft.scopes.count)", "Choose"); Spacer(minLength: 6)
                    hint("↑↓ ↩", "Select"); Spacer(minLength: 6)
                }
                hint("esc", "Back")
            } else if state.rows.allSatisfy({ $0.action == .copy }) {
                hint("⌘C", "Copy"); Spacer(minLength: 6)
                hint("esc", "Cancel")
            } else {
                hint("⌘C", "Copy")
                Spacer()
                if state.selected?.action != .copy {
                    hint("⌘R", "Rule")
                } else {
                    hint("esc", "Cancel")
                }
                Spacer()
                hint("↑↓", "Select")
                Spacer()
                hint("↩", state.selected?.action == .copy ? "Copy" : "Open")
                    .foregroundStyle(Color.accentColor)
            }
        }
        .foregroundStyle(.secondary)
    }

    // MARK: Saving a rule

    private func ruleBody(_ draft: RuleDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                well(draft.row)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.displayTitle(draft.row)).font(.system(size: 15)).lineLimit(1)
                    if let detail = state.subtitle(for: draft.row) {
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
        switch state.pending.reason {
        case .invalid, .handoffUncertain: Color(nsColor: .systemOrange)
        default: Color(nsColor: .systemRed)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let source = state.sourceBundleID, let icon = icons.icon(source) {
                Image(nsImage: icon).resizable().frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(state.host).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    if let source = state.sourceBundleID {
                        Text(icons.name(source) ?? source).lineLimit(1).truncationMode(.middle)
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
        .padding(.horizontal, 14).padding(.vertical, 13)
    }

    private func key(for row: PickerRow, in rows: [PickerRow]) -> String {
        if row.action == .copy { return "⌘C" }
        let numbered = rows.filter { $0.action != .copy }
        return numbered.firstIndex(of: row).map { String($0 + 1) } ?? ""
    }

    private func line(_ row: PickerRow, key: String, selected: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                well(row)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.displayTitle(row)).font(.system(size: 15, weight: .medium)).truncationMode(.middle)
                    if let detail = state.subtitle(for: row) {
                        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).truncationMode(.middle)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 3)
            }
            .padding(.leading, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { actions.choose(row) }
            .help([row.name, row.detail].compactMap { $0 }.joined(separator: " · "))
            if selected, let rule = actions.rule, !state.ruleScopes(for: row).isEmpty {
                Button { rule(row) } label: {
                    Image(systemName: "arrow.triangle.branch")
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .accessibilityLabel("Create rule for " + state.displayTitle(row)).help("Create rule…  ⌘R")
            }
            Text(key).font(.system(size: 14, weight: .medium).monospacedDigit())
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(minWidth: 30, minHeight: 44).padding(.trailing, 4)
                .contentShape(Rectangle()).onTapGesture { actions.choose(row) }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? Color.accentColor.opacity(0.13) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected ? Color.accentColor.opacity(0.65) : .clear, lineWidth: 1)
            .allowsHitTesting(false))
    }

    @ViewBuilder private func well(_ row: PickerRow) -> some View {
        if state.profileDirectory(for: row) != nil {
            let tint = Self.color(state.avatarColor(row))
            let initials = state.monogram(row)
            ProfileAvatar(initials: initials, tint: tint, custom: row.color != nil) { appIcon(row) }
        } else {
            appIcon(row).frame(width: 32, height: 32)
                .overlay(alignment: .bottomTrailing) {
                    if let color = row.color {
                        Circle().fill(Self.color(color)).frame(width: 11, height: 11)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    }
                }
        }
    }

    @ViewBuilder private func appIcon(_ row: PickerRow) -> some View {
        if row.action == .copy {
            Image(systemName: "doc.on.doc").font(.system(size: 17)).foregroundStyle(.secondary)
        } else if let bundleID = row.bundleID, let icon = icons.icon(bundleID) {
            Image(nsImage: icon).resizable()
        } else {
            Image(systemName: "app").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(key).fontWeight(.medium)
            Text(label)
        }
        .fixedSize()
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

struct ProfileAvatar<Badge: View>: View {
    let initials: String
    let tint: Color
    let custom: Bool
    @ViewBuilder let badge: () -> Badge

    var body: some View {
        ZStack {
            Circle().fill(!custom ? tint : tint.opacity(0.27))
            Circle().strokeBorder(tint.opacity(0.7), lineWidth: 1)
            Text(initials)
                .foregroundStyle(!custom ? Color.white : Color.primary)
                .font(.system(size: initials.count > 1 ? 12 : 16, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(width: 30, height: 30)
        .overlay(alignment: .bottomTrailing) {
            badge().frame(width: 18, height: 18).offset(x: 7, y: 6)
        }
        .frame(width: 32, height: 32)
    }
}
