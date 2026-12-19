# Wend 0.2 · Guided setup and Settings

Approved prototype: mockups/wend-02.html. Keep existing installs working without migration.
Work test-first within each independent area, then integrate and check the app together.

- [x] Config and CLI: atomic rules.ui.json5 next to wend.json5, manual rules first, validate and reload both, preserve last good and reject stale edits. No rewriting the manual file.
- [x] Settings: General, Browsers (visibility, order, rename, colour), Rules (edit, reorder, warnings, undo, live test), Advanced with collapsed diagnostics.
- [x] Picker: honour profile presentation, allow saving host, source or explicitly confirmed folder rules from keyboard and pointer.
- [x] First run: profile selection, unmatched behaviour, login and default browser actions, simulated link and result. Existing installations skip setup.
- [x] Menu: Settings, timed picker override and recent host rule creation.
- [x] Check builds, tests and isolated UI. No release or replacement of the installed app.

## Shared implementation interfaces

WendCore public types with public mutable fields, Equatable, Sendable and public initializers with labels in this order, optional and collection fields defaulting to nil or empty.

- UISettings(): profiles: [UIProfile], rules: [UIRule], fallback: String?, ask: Bool?, tracking: Bool?
- UIProfile(id: String, name: String, bundleID: String, directory: String? = nil, color: Int? = nil, visible: Bool = true). IDs may reference existing manual targets or add a browser target. Color is ARGB.
- UIRule(host: String, target: String, folder: String? = nil, source: String? = nil). Source is a bundle ID. Folder is a path prefix on segment boundaries. Expose var rule: Rule.
- ConfigStore.uiSettings: UISettings, ConfigStore.manualConfig: Config?, ConfigStore.saveUI(_ settings: UISettings, replacing expected: UISettings) throws. Config.uiSettings: UISettings default empty. Use ConfigStore(url:) for normal app and CLI.
- WendApp SettingsView(model: SettingsModel), model provided by parent @MainActor ObservableObject. Properties (read only to views) settings: UISettings (including discovered profiles), config: Config (merged), manual: Config?, discovery: DiscoveryReport, isDefault: Bool, login: Bool, error: String?. Methods save(_ value: UISettings) -> Bool, setDefault(), setLogin(_ enabled: Bool), runSetup(), openConfig(). @Published var draft: UIRule? (external new rule to edit, clear after consumption), @Published var section: Int (0 General, 1 Browsers, 2 Rules, 3 Advanced).
- PickerController.onSaveRule: ((UIRule, UIProfile) -> Bool)? set by parent, true means persisted. Use pending + row and Config.uiSettings. Picker action after confirmed save opens once. Use UIProfile ID of target or new unique stable id for discovery.
