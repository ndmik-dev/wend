import SwiftUI
import WendCore

struct SetupView: View {
    @ObservedObject var model: SettingsModel
    @State private var value: UISettings
    @State private var step = 1
    @State private var choice: UIProfile?
    @State private var original: UISettings
    let finish: () -> Void

    init(model: SettingsModel, finish: @escaping () -> Void) {
        self.model = model
        _value = State(initialValue: model.settings)
        _original = State(initialValue: model.settings)
        self.finish = finish
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case 1:
                heading("Choose what appears in the picker", "Select a browser, individual profiles, or both.")
                List {
                    ForEach($value.profiles, id: \.id) { $profile in
                        Toggle(isOn: $profile.visible) {
                            profileLabel(profile).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 6)
                    }
                }
                .listStyle(.inset)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
                ProfileProblemLines(problems: model.discovery.profileProblems)
                Text("Rename and reorder profiles later in Settings.").foregroundStyle(.secondary)
            case 2:
                heading("When no rule matches", "Choose how Wend handles a new link.")
                Picker("New links", selection: Binding(
                    get: { value.ask ?? (model.config.unmatched == .ask) },
                    set: { value.ask = $0 }
                )) {
                    Text("Show the picker").tag(true)
                    Text("Use my fallback browser").tag(false)
                }.pickerStyle(.radioGroup).labelsHidden()
                Divider()
                Picker("Fallback browser", selection: Binding(
                    get: { value.fallback ?? model.config.fallback },
                    set: { value.fallback = $0 }
                )) {
                    ForEach(value.profiles, id: \.id) { profile in Text(profile.name).tag(profile.id) }
                }
                Text("Hold Option when opening a link to choose for yourself.").foregroundStyle(.secondary)
                Spacer()
            case 3:
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                heading(model.isDefault ? "Wend is ready" : "One last step", "Let Wend handle links from your other apps.")
                HStack {
                    Text("Default browser")
                    Spacer()
                    if model.isDefault { Label("Wend", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else { Button("Set as default…") { model.setDefault() } }
                }
                Divider()
                Toggle("Open at login", isOn: Binding(get: { model.login }, set: { model.setLogin($0) })).toggleStyle(.switch)
                Spacer()
            default:
                if let choice {
                    heading("Would open in \(choice.name)", "Sample only. No browser was launched.")
                    profileLabel(choice)
                    Text("Hold Option to pick a different profile. Press ⌘R in the picker to create a rule.")
                    Button("Try again") { self.choice = nil }
                    Spacer()
                } else {
                    heading("Try a link from Slack", "github.com/acme/design · This sample stays in Wend.")
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(Array(value.profiles.filter(\.visible).prefix(9).enumerated()), id: \.element.id) { index, profile in
                                Button { choice = profile } label: {
                                    HStack {
                                        profileLabel(profile)
                                        Spacer()
                                        Text(String(index + 1)).foregroundStyle(.secondary)
                                    }.padding(8).contentShape(Rectangle())
                                }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
                            }
                        }
                    }
                }
            }
            if let error = model.error { Text(error).foregroundStyle(.red).font(.callout) }
            if step < 3 && original != model.settings {
                Button("Settings changed. Load latest") { original = model.settings; value = original; step = 1 }
            }
            Divider()
            HStack {
                if step == 1 { Button("Skip setup", action: finish) }
                if step == 2 { Button("Back") { step = 1 } }
                if step == 3 { Button("Finish", action: finish) }
                Spacer()
                Button(step < 3 ? "Continue" : step == 3 ? "Try the picker" : "Done") {
                    if step == 2 {
                        guard model.save(value, complete: true) else { return }
                        value = model.settings
                    }
                    if step == 4 { finish() } else { step += 1 }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(step < 3 && (!value.profiles.contains(where: \.visible) || original != model.settings))
            }
        }
        .padding(24)
        .frame(width: 460, height: min(504, max(364, 204 + 52 * CGFloat(value.profiles.count)))
            + 64 * CGFloat(model.discovery.profileProblems.count))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSystem()
        }
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title.bold())
            Text(subtitle).foregroundStyle(.secondary)
        }
    }

    private func profileLabel(_ profile: UIProfile) -> some View {
        HStack {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: profile.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32)
            }
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    if let color = profile.color {
                        let rgb = UInt32(truncatingIfNeeded: color)
                        Circle().fill(Color(red: Double((rgb >> 16) & 255) / 255,
                                            green: Double((rgb >> 8) & 255) / 255,
                                            blue: Double(rgb & 255) / 255))
                            .frame(width: 8, height: 8)
                    }
                    Text(profile.name).font(.system(size: 15)).lineLimit(1)
                }
                if let directory = profile.directory {
                    Text("\(model.discovery.browsers.first(where: { $0.bundleID == profile.bundleID })?.name ?? profile.bundleID) · \(directory)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}
