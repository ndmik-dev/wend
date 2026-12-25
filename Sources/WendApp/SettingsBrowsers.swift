import SwiftUI
import WendCore

/// Browsers: visibility in the picker, order, display name and colour. Names and colours change only in Wend.
struct SettingsBrowsers: View {
    @ObservedObject var model: SettingsModel
    let icons: IconCache
    @State private var editing: UIProfile?
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Drag to reorder the picker. Hidden profiles still work in rules.")
                .foregroundStyle(.secondary).padding(.bottom, 5)
            List {
                ForEach(model.settings.profiles, id: \.id) { profile in row(profile) }
                    .onMove { from, to in saveChange(model) { $0.profiles.move(fromOffsets: from, toOffset: to) } }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .frame(maxHeight: CGFloat(model.settings.profiles.count) * 64 + 12)
            ProfileProblemLines(problems: model.discovery.profileProblems)
            Label("Names and colors only change in Wend.", systemImage: "info.circle").foregroundStyle(.secondary)
            if let error = model.error { SettingsErrorLine(text: error) }
        }
        .padding(20).frame(maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let profile = editing {
                SettingsProfileEditor(profile: profile, tint: model.config.profileTint(profile.id, available: model.settings.profiles),
                                      browserColor: model.browserColor(profile), icons: icons, detail: detail(profile)) { name, color in
                    var updated = model.settings
                    guard updated.updateProfile(profile, name: name, color: color) else {
                        return "This profile changed. Close the editor and reopen it to see the latest version."
                    }
                    guard updated != model.settings else { return nil }
                    return model.save(updated) ? nil : model.error ?? "Could not save this profile."
                } done: { editing = nil }
            }
        }
    }

    private func row(_ profile: UIProfile) -> some View {
        let onlyVisible = profile.visible && model.settings.profiles.filter(\.visible).count == 1
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Drag to reorder")
            HStack(spacing: 12) {
                model.targetIcon(profile.id, icons: icons)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.targetName(profile.id)).font(.system(size: 15, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if profile.directory != nil {
                        Text(icons.name(profile.bundleID) ?? profile.bundleID).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
            }
            .contentShape(Rectangle())
            .onTapGesture { editing = profile }
            .help("Edit " + profile.name)
            Button { editing = profile } label: {
                Image(systemName: "pencil").frame(width: 26, height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit profile").accessibilityLabel("Edit " + profile.name)
            Toggle("Show \(profile.name)", isOn: Binding(get: { profile.visible }, set: { visible in
                saveChange(model) { settings in
                    if let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) { settings.profiles[index].visible = visible }
                }
            }))
            .toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(onlyVisible)
            .help(onlyVisible ? "At least one profile stays in the picker." : "Show in the picker")
        }
        .frame(minHeight: 52).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(hovered == profile.id ? 0.055 : 0)))
        .onHover { inside in
            if inside { hovered = profile.id } else if hovered == profile.id { hovered = nil }
        }
        .contextMenu {
            Button("Edit…") { editing = profile }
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
    static let palette: [(name: String, argb: Int)] = [
        ("Blue", 0xFF3478EF), ("Purple", 0xFF9961DD), ("Green", 0xFF26A678),
        ("Orange", 0xFFEF7737), ("Pink", 0xFFE34E78), ("Grey", 0xFF88909E),
    ]

    let profile: UIProfile
    let tint: Int
    let browserColor: Int?
    let icons: IconCache
    let detail: String
    let save: (String, Int?) -> String?
    let done: () -> Void
    @State private var name = ""
    @State private var color: Int?
    @State private var failure: String?

    private var preview: UIProfile {
        var value = profile
        if !name.isEmpty { value.name = name }
        value.color = color ?? browserColor
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Profile").font(.system(size: 20, weight: .semibold))
            HStack(spacing: 10) {
                SettingsWell(icons: icons, profile: preview, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(preview.pickerTitle).font(.system(size: 15, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text("Display name").fontWeight(.medium)
                TextField("Display name", text: $name, prompt: Text(profile.name)).labelsHidden().controlSize(.large)
            }
            let automatic = color == nil || color == browserColor
            HStack {
                Text("Profile color").fontWeight(.medium)
                Spacer()
                Text(automatic ? "Automatic" : Self.palette.first { $0.argb == color }?.name ?? "Custom")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Button { color = nil } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(automatic ? 0.7 : 0), lineWidth: 2).padding(-4))
                        .background(Circle().fill(Color.secondary.opacity(0.15)))
                }.buttonStyle(.plain).help("Use automatic color").accessibilityLabel("Use automatic color")
                ForEach(Self.palette, id: \.argb) { swatch in
                    let chosen = !automatic && color.map { $0 & 0xFFFFFF } == swatch.argb & 0xFFFFFF
                    Button { color = swatch.argb } label: {
                        Circle().fill(Color(argb: swatch.argb)).frame(width: 24, height: 24)
                            .overlay { if chosen { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.white) } }
                            .overlay(Circle().strokeBorder(Color.primary.opacity(chosen ? 0.7 : 0), lineWidth: 2).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(.leading, 4)
            if let failure { SettingsErrorLine(text: failure) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    failure = save(name, color)
                    if failure == nil { done() }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            name = profile.name
            color = profile.color
        }
    }
}
