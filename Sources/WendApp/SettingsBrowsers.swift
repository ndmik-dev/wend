import SwiftUI
import WendCore

/// Browsers: visibility in the picker, order, display name and colour. Names and colours change only in Wend.
struct SettingsBrowsers: View {
    @ObservedObject var model: SettingsModel
    let icons: IconCache
    @State private var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Drag to reorder. Hidden profiles still work in rules.").foregroundStyle(.secondary)
            List {
                ForEach(model.settings.profiles, id: \.id) { profile in row(profile) }
                    .onMove { from, to in saveChange(model) { $0.profiles.move(fromOffsets: from, toOffset: to) } }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            ProfileProblemLines(problems: model.discovery.profileProblems)
            Text("Display names only change in Wend.").font(.footnote).foregroundStyle(.secondary)
            if let error = model.error { SettingsErrorLine(text: error) }
        }
        .padding(20)
        .onChange(of: model.settings.profiles.map(\.id)) { _, ids in
            if let editing, !ids.contains(editing) { self.editing = nil }
        }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let id = editing, let profile = model.settings.profiles.first(where: { $0.id == id }) {
                SettingsProfileEditor(profile: profile, icons: icons, detail: detail(profile)) { name, color in
                    saveChange(model) { settings in
                        guard let index = settings.profiles.firstIndex(where: { $0.id == id }) else { return }
                        settings.profiles[index].name = name
                        settings.profiles[index].color = color
                    }
                } done: { editing = nil }
            }
        }
    }

    private func row(_ profile: UIProfile) -> some View {
        let onlyVisible = profile.visible && model.settings.profiles.filter(\.visible).count == 1
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Drag to reorder")
            SettingsWell(icons: icons, bundleID: profile.bundleID, color: profile.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name).lineLimit(1)
                Text(detail(profile)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Edit") { editing = profile.id }.buttonStyle(.link)
            Toggle("Show \(profile.name)", isOn: Binding(get: { profile.visible }, set: { visible in
                saveChange(model) { settings in
                    if let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) { settings.profiles[index].visible = visible }
                }
            }))
            .toggleStyle(.checkbox).labelsHidden().disabled(onlyVisible)
            .help(onlyVisible ? "At least one profile stays in the picker." : "Show in the picker")
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button("Edit…") { editing = profile.id }
            Button("Move Up") { move(profile.id, by: -1) }.disabled(model.settings.profiles.first?.id == profile.id)
            Button("Move Down") { move(profile.id, by: 1) }.disabled(model.settings.profiles.last?.id == profile.id)
        }
    }

    private func detail(_ profile: UIProfile) -> String {
        let app = icons.name(profile.bundleID) ?? profile.bundleID
        guard let directory = profile.directory else { return app }
        let read = model.discovery.browsers.first { $0.bundleID.caseInsensitiveCompare(profile.bundleID) == .orderedSame }?
            .profiles?.first { $0.directory == directory }
        return "\(app) · \(read?.name ?? directory)"
    }

    private func move(_ id: String, by offset: Int) {
        saveChange(model) { settings in
            guard let index = settings.profiles.firstIndex(where: { $0.id == id }),
                  settings.profiles.indices.contains(index + offset) else { return }
            settings.profiles.swapAt(index, index + offset)
        }
    }
}

struct SettingsProfileEditor: View {
    static let maxName = 32
    static let palette: [(name: String, argb: Int)] = [
        ("Blue", 0xFF3478EF), ("Purple", 0xFF9961DD), ("Green", 0xFF26A678),
        ("Orange", 0xFFEF7737), ("Pink", 0xFFE34E78), ("Grey", 0xFF88909E),
    ]

    let profile: UIProfile
    let icons: IconCache
    let detail: String
    let save: (String, Int?) -> Bool
    let done: () -> Void
    @State private var name = ""
    @State private var color: Int?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Profile").font(.headline)
            HStack(spacing: 10) {
                SettingsWell(icons: icons, bundleID: profile.bundleID, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name.isEmpty ? profile.name : name).lineLimit(1)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            TextField("Display name", text: $name, prompt: Text(profile.name))
                .onChange(of: name) { _, value in if value.count > Self.maxName { name = String(value.prefix(Self.maxName)) } }
            Text("Profile colour").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(Self.palette, id: \.argb) { swatch in
                    let chosen = color.map { $0 & 0xFFFFFF } == swatch.argb & 0xFFFFFF
                    Button { color = swatch.argb } label: {
                        Circle().fill(Color(argb: swatch.argb)).frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(chosen ? 0.7 : 0), lineWidth: 2).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(.leading, 4)
            if failed { Text("Not saved. See the message in Settings.").font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if save(trimmed.isEmpty ? profile.name : trimmed, color) { done() } else { failed = true }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            name = profile.name
            color = profile.color
        }
    }
}
