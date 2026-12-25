import AppKit
import SwiftUI
import WendCore

/// Settings navigation stays visible while editing a rule (SPEC §7.3).
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var icons = IconCache()
    @State private var hovered: SettingsSection?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Label("Wend", systemImage: "arrow.triangle.branch")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.accentColor)
                    .padding(.leading, 10).padding(.bottom, 20)
                ForEach(SettingsSection.allCases, id: \.rawValue) { section in
                    let active = model.section == section.rawValue
                    Button { model.section = section.rawValue } label: {
                        HStack(spacing: 10) {
                            section.icon
                            Text(section.title).font(.system(size: 14, weight: active ? .semibold : .regular))
                        }
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(hovered == section ? 0.06 : 0)))
                        .contentShape(Rectangle())
                    }
                    .onHover { inside in
                        if inside { hovered = section } else if hovered == section { hovered = nil }
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
                Spacer()
                Label(model.isDefault ? "Default browser" : "Not default", systemImage: "circle.fill")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .labelStyle(StatusLabelStyle(active: model.isDefault)).padding(.leading, 10)
            }
            .padding(.horizontal, 12).padding(.vertical, 22).frame(width: 176)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text((SettingsSection(rawValue: model.section) ?? .general).title)
                    .font(.system(size: 23, weight: .semibold))
                    .padding(.horizontal, 22).padding(.top, 19)
                switch SettingsSection(rawValue: model.section) ?? .general {
                case .general: SettingsGeneral(model: model)
                case .browsers: SettingsBrowsers(model: model, icons: icons)
                case .rules: SettingsRules(model: model, icons: icons)
                case .advanced: SettingsAdvanced(model: model, icons: icons)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 680, minHeight: 460)
        .onChange(of: model.draft, initial: true) { _, draft in
            if draft != nil { model.section = SettingsSection.rules.rawValue }
        }
    }
}

private struct StatusLabelStyle: LabelStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 8)).foregroundStyle(active ? Color.green : Color.secondary)
            configuration.title
        }
    }
}

enum SettingsSection: Int, CaseIterable {
    case general, browsers, rules, advanced

    var title: String {
        switch self {
        case .general: "General"
        case .browsers: "Browsers"
        case .rules: "Rules"
        case .advanced: "Advanced"
        }
    }

    var icon: some View {
        let (symbol, tint): (String, Color) = switch self {
        case .general: ("gearshape.fill", Color(nsColor: .systemGray))
        case .browsers: ("globe", Color(nsColor: .systemBlue))
        case .rules: ("arrow.triangle.branch", Color(nsColor: .systemIndigo))
        case .advanced: ("wrench.and.screwdriver.fill", Color(nsColor: .systemTeal))
        }
        return Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 23, height: 23).background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint))
    }
}

// MARK: General

struct SettingsGeneral: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("System") {
                LabeledContent {
                    if model.isDefault {
                        Label("Wend", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Set as Default…") { model.setDefault() }
                    }
                } label: {
                    Label("Default browser", systemImage: "globe")
                }
                Toggle(isOn: Binding(get: { model.login }, set: { model.setLogin($0) })) {
                    Label("Open at login", systemImage: "power")
                }
            }
            Section("Link handling") {
                Toggle(isOn: Binding(get: { model.config.unmatched == .ask }, set: { ask in saveChange(model) { $0.ask = ask } })) {
                    Label("Show picker for unmatched links", systemImage: "cursorarrow.click")
                    if case .target(let id) = model.config.unmatched, id != model.config.fallback {
                        Text("Opens in \(model.targetName(id)). Turning this on and off switches to the fallback browser.")
                    } else {
                        Text("When off, links go to the fallback browser.")
                    }
                }
                Picker(selection: Binding(get: { model.fallbackSelection }, set: { id in saveChange(model) { $0.fallback = id } })) {
                    ForEach(model.settings.profiles, id: \.id) { profile in Text(model.targetName(profile.id)).tag(profile.id) }
                    if !model.settings.profiles.contains(where: { $0.id == model.fallbackSelection }) {
                        Text(Target.displayName(model.fallbackSelection)).tag(model.fallbackSelection)
                    }
                } label: {
                    Label("Fallback browser", systemImage: "arrow.triangle.turn.up.right.diamond")
                    Text("Used if the first choice fails.")
                }
                Toggle(isOn: Binding(get: { model.config.clean.tracking }, set: { on in saveChange(model) { $0.tracking = on } })) {
                    Label("Remove tracking parameters", systemImage: "shield.lefthalf.filled")
                    Text("Strip known tags like utm_source.")
                }
            }
            if let error = model.error {
                Section { SettingsErrorLine(text: error) }
            }
            Section {
                Button("Run Setup Again…") { model.runSetup() }.buttonStyle(.link)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .font(.system(size: 14))
    }
}

// MARK: Advanced

struct SettingsAdvanced: View {
    @ObservedObject var model: SettingsModel
    let icons: IconCache
    @State private var diagnostics = false

    var body: some View {
        Form {
            Section("Configuration") {
                LabeledContent {
                    if model.error != nil {
                        Label("Needs attention", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    } else if model.manual == nil {
                        Text("Not created").foregroundStyle(.secondary)
                    } else {
                        Label("Valid", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                } label: {
                    Label(model.errorInSettingsFile ? UISettings.fileName : "wend.json5", systemImage: "doc.text")
                    Text("~/.config/wend/")
                }
                if let error = model.error { SettingsErrorLine(text: error) }
                Button { model.openConfig() } label: {
                    Label("Open Config", systemImage: "folder")
                }.buttonStyle(.link)
            }
            Section("Troubleshooting") {
                DisclosureGroup(diagnostics ? "Hide diagnostics" : "Show diagnostics", isExpanded: $diagnostics) {
                    LabeledContent("HTTP and HTTPS", value: model.isDefault ? "Wend" : "Another app")
                    ForEach(model.discovery.browsers, id: \.bundleID) { browser in
                        LabeledContent(browser.name, value: browser.profiles.map { "\($0.count) profiles" } ?? "Profiles not read")
                    }
                    ForEach(model.discovery.problems, id: \.self) { problem in
                        Text(problem).font(.callout).foregroundStyle(.secondary)
                    }
                    LabeledContent("Terminal") {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("wend doctor")
                            Text("wend explain <link>")
                        }
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            Section("Privacy") {
                Label("Links are tested on this Mac. Full URLs stay out of logs.", systemImage: "lock.shield")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .font(.system(size: 14))
    }
}

// MARK: Shared pieces

/// Saves a change to the current settings; false when the model refused it (its `error` says why).
@MainActor @discardableResult
func saveChange(_ model: SettingsModel, _ change: (inout UISettings) -> Void) -> Bool {
    var value = model.settings
    change(&value)
    return value == model.settings || model.save(value)
}

struct SettingsErrorLine: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
    }
}

/// Browsers whose profiles are missing from the list, and what to do (SPEC §6.1).
struct ProfileProblemLines: View {
    let problems: [ProfileProblem]

    var body: some View {
        ForEach(problems, id: \.text) { problem in
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem.text)
                    Text(problem.advice).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            // Not `fixedSize`: measured at a narrow width, the wrapped text would stretch the page past its window.
            .font(.callout).lineLimit(3).layoutPriority(1)
        }
    }
}

struct SettingsWell: View {
    let icons: IconCache
    let profile: UIProfile
    let tint: Int

    var body: some View {
        if profile.directory != nil {
            ProfileAvatar(initials: ProfileIdentity.initials(profile.pickerTitle),
                          tint: Color(argb: profile.color ?? tint), custom: profile.color != nil) {
                icon
            }
        } else {
            icon.frame(width: 32, height: 32)
                .overlay(alignment: .bottomTrailing) {
                    if let color = profile.color {
                        Circle().fill(Color(argb: color)).frame(width: 11, height: 11)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    }
                }
        }
    }

    @ViewBuilder private var icon: some View {
        if let image = icons.icon(profile.bundleID) {
            Image(nsImage: image).resizable()
        } else {
            Image(systemName: "globe").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }
}

extension Color {
    init(argb: Int) {
        self.init(red: Double((argb >> 16) & 0xFF) / 255, green: Double((argb >> 8) & 0xFF) / 255, blue: Double(argb & 0xFF) / 255)
    }
}

extension SettingsModel {
    /// How a target id reads in Settings: the profile's display name, else the id made readable.
    func targetName(_ id: String) -> String {
        if id == "ask" { return "Show picker" }
        guard let profile = settings.profiles.first(where: { $0.id == id }) else { return Target.displayName(id) }
        let title = profile.pickerTitle
        if settings.profiles.contains(where: { $0.id != id && $0.pickerTitle.caseInsensitiveCompare(title) == .orderedSame }) {
            let browser = discovery.browsers.first { $0.bundleID == profile.bundleID }?.name ?? profile.bundleID
            return [title, browser, profile.directory].compactMap { $0 }.joined(separator: " · ")
        }
        return title
    }

    func browserColor(_ profile: UIProfile) -> Int? {
        guard let directory = profile.directory else { return nil }
        return discovery.browsers.first { $0.bundleID.caseInsensitiveCompare(profile.bundleID) == .orderedSame }?
            .profiles?.first { $0.directory == directory }?.color
    }

    func targetIcon(_ id: String, icons: IconCache) -> some View {
        var profile = settings.profiles.first { $0.id == id } ??
            UIProfile(id: id, name: targetName(id), bundleID: config.target(id)?.bundleID ?? "")
        if profile.color == nil { profile.color = browserColor(profile) }
        return SettingsWell(icons: icons, profile: profile, tint: config.profileTint(id, available: settings.profiles))
    }
}
