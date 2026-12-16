import AppKit
import SwiftUI
import WendCore

/// Direction A · List from `mockups/wend.html` (SPEC §7.1). Draws a `PickerState`; keys live in `PickerController`.
struct PickerView: View {
    let state: PickerState
    let waiting: Int
    let icons: IconCache
    let choose: (PickerRow) -> Void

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
                        .onTapGesture { choose(row) }
                    if row.endsGroup, state.filter.isEmpty, index < rows.count - 1 {
                        Divider().padding(.horizontal, 10).padding(.vertical, 3)
                    }
                }
            }
            .padding(6)
            Divider().padding(.horizontal, 10)
            HStack(spacing: 0) {
                if state.rows.allSatisfy({ $0.action == .copy }) {
                    hint("⌘C", "copy"); Spacer(minLength: 6)
                } else {
                    hint("1–9", "open"); Spacer(minLength: 6)
                    hint("↑↓ ↩", "choose"); Spacer(minLength: 6)
                    hint("⌘C", "copy"); Spacer(minLength: 6)
                    hint("⌘R", "rule"); Spacer(minLength: 6)
                }
                hint("esc", "cancel")
            }
            .font(.system(size: 11)).lineLimit(1).padding(.horizontal, 14).padding(.vertical, 8)
        }
        .frame(width: Self.width, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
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
