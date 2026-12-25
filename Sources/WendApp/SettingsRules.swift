import AppKit
import SwiftUI
import WendCore

/// Rules: the manual file's rules read only, the app's rules to edit and reorder with warnings and undo, and a live
/// tester that runs the real `decide` on the merged config. The tested link stays in memory (hard rule 4).
struct SettingsRules: View {
    @ObservedObject var model: SettingsModel
    let icons: IconCache
    @State private var editing: SettingsRuleEditing?
    @State private var feedback = ""
    @State private var hovered: Int?
    @State private var undo: (before: [UIRule], after: [UIRule])?
    @State private var testText = ""
    @State private var testSource = ""

    private var manualRules: [Rule] { model.manual?.rules ?? [] }

    var body: some View {
        let rules = model.settings.rules
        let warnings = shadows(manual: manualRules, rules: rules.map(\.rule))
        List {
            Section {
                tester
            } header: {
                Label("Test a link", systemImage: "link").font(.headline)
            }
            if !manualRules.isEmpty {
                Section {
                    ForEach(Array(manualRules.enumerated()), id: \.offset) { _, rule in manualRow(rule) }
                } header: {
                    Text("In wend.json5 · read only")
                } footer: {
                    Text("These run first. Edit them in wend.json5.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                    row(rule, index: index, shadow: warnings[index])
                }
                .onMove { from, to in change("Rule moved") { $0.rules.move(fromOffsets: from, toOffset: to) } }
                if rules.isEmpty {
                    Text("Press ⌘R in the picker to save a rule, or use Add Rule.").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Saved rules").font(.headline)
                        Text("First match wins. Drag to change priority.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { editing = SettingsRuleEditing(index: nil, rule: UIRule(host: "", target: model.fallbackSelection)) } label: {
                        Label("Add Rule", systemImage: "plus")
                    }.buttonStyle(.borderedProminent)
                }
                .padding(.bottom, 4)
            } footer: {
                if !feedback.isEmpty {
                    HStack(spacing: 8) {
                        Text(feedback).foregroundStyle(.secondary)
                        if undo != nil { Button("Undo") { restore() }.buttonStyle(.link) }
                    }
                    .font(.callout)
                }
            }

        }
        .listStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 10).padding(.top, 10)
        .sheet(item: $editing) { editing in
            SettingsRuleEditor(model: model, icons: icons, editing: editing, sources: sourceApps(including: editing.rule.source)) { result in
                commit(result, at: editing.index, replacing: editing.rule)
            } done: { self.editing = nil }
        }
        .onChange(of: model.draft, initial: true) { _, _ in takeDraft() }
    }

    // MARK: Rows

    private func row(_ rule: UIRule, index: Int, shadow: Shadow?) -> some View {
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("\(index + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 16, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rule.host + (rule.folder.map { $0 + "/…" } ?? "")).font(.system(size: 15)).lineLimit(1).truncationMode(.middle)
                    Text(rule.source.map(appName) ?? "Any app").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.right").foregroundStyle(Color.accentColor)
                model.targetIcon(rule.target, icons: icons)
                Text(model.targetName(rule.target)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    .frame(width: 110, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            if let shadow { warning(shadow, index: index) }
        }
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(hovered == index ? 0.055 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = index } else if hovered == index { hovered = nil }
        }
        .onTapGesture { editing = SettingsRuleEditing(index: index, rule: rule) }
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Edit…") { editing = SettingsRuleEditing(index: index, rule: rule) }
            Button("Move Up") { change("Rule moved") { $0.rules.swapAt(index, index - 1) } }.disabled(index == 0)
            Button("Move Down") { change("Rule moved") { $0.rules.swapAt(index, index + 1) } }
                .disabled(index == model.settings.rules.count - 1)
            Divider()
            Button("Delete Rule", role: .destructive) { change("Rule deleted") { $0.rules.remove(at: index) } }
        }
    }

    private func warning(_ shadow: Shadow, index: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            switch shadow {
            case .rule(let first):
                Text("Rule \(first + 1) matches first. This rule never runs.")
                Button("Move Above") {
                    change("Rule moved") { $0.rules.insert($0.rules.remove(at: index), at: first) }
                }
                .buttonStyle(.link)
            case .manual(_, let name):
                Text("“\(name)” in wend.json5 matches first. This rule never runs.")
            }
        }
        .font(.callout)
        .padding(.leading, 26)
    }

    private func manualRow(_ rule: Rule) -> some View {
        let target: String? = if case .target(let id) = rule.open { id } else { nil }
        return HStack(spacing: 10) {
            Image(systemName: "lock").font(.callout).foregroundStyle(.tertiary).frame(minWidth: 16)
            Text(rule.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Image(systemName: "arrow.right").foregroundStyle(Color.accentColor)
            if let target { model.targetIcon(target, icons: icons) }
            Text(target.map(model.targetName) ?? "Show picker").lineLimit(1).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }

    // MARK: Tester

    @ViewBuilder private var tester: some View {
        HStack(spacing: 8) {
            TextField("Link", text: $testText, prompt: Text(verbatim: "https://github.com/acme/design"))
                .textFieldStyle(.roundedBorder).labelsHidden()
            Picker("Source app", selection: $testSource) {
                Text("Unknown app").tag("")
                ForEach(sourceApps(including: testSource.isEmpty ? nil : testSource), id: \.id) { app in Text(app.name).tag(app.id) }
            }
            .labelsHidden().frame(width: 170)
        }
        let text = testText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let answer = LinkTestAnswer(text: text, source: testSource.isEmpty ? nil : testSource, config: model.config,
                                        environment: RoutingEnvironment(config: model.config, discovery: model.discovery),
                                        manualCount: model.config.rules.count - model.config.uiSettings.rules.count)
            HStack(spacing: 10) {
                switch answer.outcome {
                case .target(let id):
                    model.targetIcon(id, icons: icons)
                    resultText(model.targetName(id), answer.detail)
                case .picker:
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                    resultText("Show picker", answer.detail)
                case .notALink:
                    Image(systemName: "exclamationmark.triangle").frame(width: 28, height: 28).foregroundStyle(.orange)
                    resultText("Not handled", answer.detail)
                }
            }
            .accessibilityElement(children: .combine)
        }
        Text("Test locally without opening the link.").font(.footnote).foregroundStyle(.secondary)
    }

    private func resultText(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).fontWeight(.medium)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Changes

    private func change(_ message: String, _ edit: (inout UISettings) -> Void) {
        let previous = model.settings
        var value = previous
        edit(&value)
        guard value != previous else { return }
        if model.save(value) {
            feedback = message
            undo = (previous.rules, value.rules)
        } else {
            feedback = "Not saved. " + (model.error ?? "")
            undo = nil
        }
    }

    /// `nil` deletes the rule at `index`. Refused when that rule is no longer `original`, so an edit opened before a
    /// reload never overwrites a different rule.
    private func commit(_ rule: UIRule?, at index: Int?, replacing original: UIRule) -> Bool {
        let previous = model.settings
        var value = previous
        if let index, !value.rules.indices.contains(index) || value.rules[index] != original {
            feedback = "The rules changed while you were editing. Open the rule again."
            undo = nil
            return false
        }
        switch (rule, index) {
        case (let rule?, let index?): value.rules[index] = rule
        case (let rule?, nil): value.rules.append(rule)
        case (nil, let index?): value.rules.remove(at: index)
        case (nil, nil): return true
        }
        guard model.save(value) else { return false }
        feedback = rule == nil ? "Rule deleted" : "Rule saved"
        undo = (previous.rules, value.rules)
        if let rule {
            testText = "https://" + rule.host + (rule.folder ?? "")
            testSource = rule.source ?? ""
        }
        return true
    }

    private func restore() {
        guard let undo else { return }
        var value = model.settings
        guard value.rules == undo.after else {
            feedback = "Rules changed since your edit. Nothing was undone."
            self.undo = nil
            return
        }
        value.rules = undo.before
        if model.save(value) {
            feedback = ""
            self.undo = nil
        } else {
            feedback = "Could not undo. " + (model.error ?? "")
            self.undo = nil
        }
    }

    private func takeDraft() {
        guard let draft = model.draft else { return }
        model.draft = nil
        editing = SettingsRuleEditing(index: nil, rule: draft)
    }

    // MARK: Source apps

    private func appName(_ bundleID: String) -> String { icons.name(bundleID) ?? bundleID }

    /// Apps a rule can name: those already in rules, running apps, and `current`.
    private func sourceApps(including current: String?) -> [SettingsSourceApp] {
        var ids = model.settings.rules.compactMap(\.source) + manualRules.flatMap { $0.from ?? [] }
        ids += NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        if let current { ids.append(current) }
        var seen = Set<String>()
        return ids.filter { !Wend.isWend($0) && seen.insert($0.lowercased()).inserted }
            .map { SettingsSourceApp(id: $0, name: appName($0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct SettingsSourceApp: Equatable {
    var id: String
    var name: String
}

struct SettingsRuleEditing: Identifiable {
    let id = UUID()
    /// `nil` for a new rule.
    var index: Int?
    var rule: UIRule
}

struct SettingsRuleEditor: View {
    @ObservedObject var model: SettingsModel
    let icons: IconCache
    let editing: SettingsRuleEditing
    let sources: [SettingsSourceApp]
    /// Saves the rule, or deletes it for `nil`; false when the model refused.
    let commit: (UIRule?) -> Bool
    let done: () -> Void
    @State private var host = ""
    @State private var folder = ""
    @State private var source = ""
    @State private var target = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(editing.index == nil ? "New Rule" : "Edit Rule").font(.system(size: 20, weight: .semibold))
            }
            HStack(spacing: 12) {
                Text(host.isEmpty ? "Website" : host + (folder.isEmpty ? "" : folder))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "arrow.right").foregroundStyle(Color.accentColor)
                model.targetIcon(target, icons: icons)
                Text(model.targetName(target)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            }
            .padding(12).background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            Text("All conditions must match.").foregroundStyle(.secondary)
            Form {
                TextField("Website", text: $host, prompt: Text("github.com"))
                TextField("Folder", text: $folder, prompt: Text("/acme (optional, includes subfolders)"))
                Picker("From", selection: $source) {
                    Text("Any app").tag("")
                    ForEach(sources, id: \.id) { app in Text(app.name).tag(app.id) }
                }
                Picker("Open with", selection: $target) {
                    ForEach(targets, id: \.id) { option in Text(option.name).tag(option.id) }
                }
            }
            .controlSize(.large)
            if let error { SettingsErrorLine(text: error) }
            HStack {
                if editing.index != nil {
                    Button("Delete Rule", role: .destructive) {
                        if commit(nil) { done() } else { error = model.error ?? "Not deleted." }
                    }.foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel", role: .cancel) { done() }.keyboardShortcut(.cancelAction)
                Button("Save Rule") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            host = editing.rule.host
            folder = editing.rule.folder ?? ""
            source = editing.rule.source ?? ""
            target = editing.rule.target
        }
    }

    /// Profiles first, then the manual file's other targets, then the current one if it is neither.
    private var targets: [SettingsSourceApp] {
        var options = model.settings.profiles.map { SettingsSourceApp(id: $0.id, name: model.targetName($0.id)) }
        for item in model.config.targets where !options.contains(where: { $0.id == item.id }) {
            if case .app = item.kind { options.append(SettingsSourceApp(id: item.id, name: model.targetName(item.id))) }
        }
        if !target.isEmpty, !options.contains(where: { $0.id == target }) {
            options.append(SettingsSourceApp(id: target, name: model.targetName(target)))
        }
        return options
    }

    private func save() {
        let rule: UIRule
        do {
            rule = UIRule(host: try RuleInput.host(host), target: target, folder: try RuleInput.folder(folder),
                          source: source.isEmpty ? nil : source)
        } catch {
            self.error = error.description
            return
        }
        guard !target.isEmpty else {
            error = "Choose where to open these links."
            return
        }
        let duplicate = model.settings.rules.indices.contains { index in
            let other = model.settings.rules[index]
            return index != editing.index && other.host == rule.host && other.folder == rule.folder && other.source == rule.source
        }
        guard !duplicate else {
            error = "A rule with these conditions already exists."
            return
        }
        if commit(rule) { done() } else { error = model.error ?? "Rules changed. Reopen this rule to see the latest version." }
    }
}
