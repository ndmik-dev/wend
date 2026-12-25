import AppKit
import SwiftUI
import WendCore

/// The Settings window approved in `mockups/wend-02.html` (SPEC §7.3): General, Browsers, Rules, Advanced.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var icons = IconCache()

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Int?>(get: { model.section }, set: { if let value = $0 { model.section = value } })) {
                ForEach(SettingsSection.allCases, id: \.rawValue) { section in
                    Label { Text(section.title) } icon: { section.icon }.tag(section.rawValue)
                }
            }
            .navigationSplitViewColumnWidth(170)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch SettingsSection(rawValue: model.section) ?? .general {
                case .general: SettingsGeneral(model: model)
                case .browsers: SettingsBrowsers(model: model, icons: icons)
                case .rules: SettingsRules(model: model, icons: icons)
                case .advanced: SettingsAdvanced(model: model, icons: icons)
                }
            }
            .navigationTitle((SettingsSection(rawValue: model.section) ?? .general).title)
        }
        .frame(minWidth: 680, minHeight: 460)
        .onChange(of: model.draft, initial: true) { _, draft in
            if draft != nil { model.section = SettingsSection.rules.rawValue }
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
        case .advanced: ("wrench.and.screwdriver.fill", Color(nsColor: .darkGray))
        }
        return Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 20, height: 20).background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint))
    }
}

// MARK: General

struct SettingsGeneral: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Startup") {
                LabeledContent("Default browser") {
                    if model.isDefault {
                        Label("Wend", systemImage: "checkmark").foregroundStyle(.secondary)
                    } else {
                        Button("Set as Default…") { model.setDefault() }
                    }
                }
                Toggle("Open at login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) }))
            }
            Section("Links") {
                Toggle(isOn: Binding(get: { model.config.unmatched == .ask }, set: { ask in saveChange(model) { $0.ask = ask } })) {
                    Text("Show picker for unmatched links")
                    if case .target(let id) = model.config.unmatched, id != model.config.fallback {
                        Text("Opens in \(model.targetName(id)). Turning this on and off switches to the fallback browser.")
                    } else {
                        Text("Turn off to open these links in your fallback browser.")
                    }
                }
                Picker(selection: Binding(get: { model.fallbackSelection }, set: { id in saveChange(model) { $0.fallback = id } })) {
                    ForEach(model.settings.profiles, id: \.id) { profile in Text(profile.name).tag(profile.id) }
                    if !model.settings.profiles.contains(where: { $0.id == model.fallbackSelection }) {
                        Text(Target.displayName(model.fallbackSelection)).tag(model.fallbackSelection)
                    }
                } label: {
                    Text("Fallback browser")
                    Text("If the first choice fails")
                }
                Toggle(isOn: Binding(get: { model.config.clean.tracking }, set: { on in saveChange(model) { $0.tracking = on } })) {
                    Text("Remove tracking parameters")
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
                        Label("Valid", systemImage: "checkmark").foregroundStyle(.secondary)
                    }
                } label: {
                    Text(model.errorInSettingsFile ? UISettings.fileName : "wend.json5")
                    Text("~/.config/wend/")
                }
                if let error = model.error { SettingsErrorLine(text: error) }
                Button("Open Config") { model.openConfig() }
            }
            Section {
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
        }
        .formStyle(.grouped)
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

/// The app icon in a tinted well of the profile colour, as in the picker.
struct SettingsWell: View {
    let icons: IconCache
    let bundleID: String?
    let color: Int?
    var size: CGFloat = 28

    var body: some View {
        let tint = color.map(Color.init(argb:)) ?? Color.secondary
        ZStack {
            RoundedRectangle(cornerRadius: size / 4, style: .continuous).fill(tint.opacity(color == nil ? 0.12 : 0.22))
            if let bundleID, let icon = icons.icon(bundleID) {
                Image(nsImage: icon).resizable().frame(width: size * 0.7, height: size * 0.7)
            }
        }
        .frame(width: size, height: size)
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
        return settings.profiles.first { $0.id == id }?.name ?? Target.displayName(id)
    }

    func targetLook(_ id: String) -> (bundleID: String?, color: Int?) {
        if let profile = settings.profiles.first(where: { $0.id == id }) { return (profile.bundleID, profile.color) }
        return (config.target(id)?.bundleID, nil)
    }
}
