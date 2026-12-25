import Testing
@testable import WendCore

@Test func pickerIdentifiesProfilesEvenWhenFallbackOrRenamed() throws {
    let bundle = "com.google.Chrome"
    let config = Config(fallback: "acme", targets: [
        Target(id: "acme", kind: .browser(bundleID: bundle, profile: "Default")),
        Target(id: "other", kind: .browser(bundleID: bundle, profile: "Profile 2")),
        Target(id: "chrome", kind: .browser(bundleID: bundle, profile: nil))
    ], rules: [])
    guard case .ask(let link) = decide("https://example.com", LinkContext(source: nil, option: true),
        config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else { Issue.record("Expected picker"); return }
    let state = PickerState(link, config: config, discovery: DiscoveryReport(browsers: []), appNames: [bundle: "Chrome"])
    let acme = try #require(state.rows.first)
    #expect(state.profileDirectory(for: acme) == "Default")
    #expect(state.subtitle(for: acme) == "Fallback")
    #expect(state.subtitle(for: state.rows[1]) == nil)
    var duplicate = state.rows[1]
    duplicate.name = acme.name
    #expect(state.subtitle(for: duplicate) == "Chrome · Profile 2")
    #expect(state.profileDirectory(for: state.rows[2]) == nil)
    #expect(state.subtitle(for: state.rows[2]) == nil)
}

@Test func browserPrefixesAndMissingColorsDoNotHideProfileIdentity() throws {
    let chrome = "com.google.Chrome"
    let ids = ["google-chrome-personal", "google-chrome-northwind-design", "google-chrome-acme"]
    let targets = ids.enumerated().map { Target(id: $0.element, kind: .browser(bundleID: chrome, profile: "Profile \($0.offset)")) }
    let config = Config(fallback: ids[0], targets: targets)
    guard case .ask(let link) = decide("https://example.com", LinkContext(source: nil, option: true),
        config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else { Issue.record("Expected picker"); return }
    let state = PickerState(link, config: config, discovery: DiscoveryReport(), appNames: [chrome: "Chrome"])
    #expect(state.rows.map(state.displayTitle) == ["Personal", "Northwind Design", "Acme"])
    #expect(state.rows.map(state.monogram) == ["P", "ND", "A"])
    #expect(Set(state.rows.map(state.avatarColor)).count == 3)
    var custom = try #require(state.rows.first)
    custom.name = "Chromeheart Studio"
    custom.color = 0xff129456
    #expect(state.displayTitle(custom) == custom.name)
    #expect(state.avatarColor(custom) == custom.color)
    #expect(state.rows.map(\.action) == ids.map(PickerRow.Action.target))
}

@Test func settingsMatchesPickerWithoutRenamingProfiles() {
    let profile = UIProfile(id: "work", name: "Google Chrome Northwind Studio", bundleID: "com.google.Chrome", directory: "Profile 2")
    let config = Config(fallback: profile.id, targets: [Target(id: profile.id, kind: .browser(bundleID: profile.bundleID, profile: profile.directory))])
    #expect(profile.pickerTitle == "Northwind Studio")
    #expect(ProfileIdentity.initials(profile.pickerTitle) == "NS")
    #expect(config.profileTint(profile.id) == 0xff2563cc)
    #expect(profile.name == "Google Chrome Northwind Studio")
}

@Test func profileEditingPreservesLongNamesAndRejectsStaleEdits() {
    let original = UIProfile(id: "work", name: "Google Chrome Northwind Research and Development", bundleID: "com.google.Chrome", directory: "Default")
    var settings = UISettings(profiles: [original])
    let saved = settings.updateProfile(original, name: original.name, color: 0xff123456)
    #expect(saved)
    #expect(settings.profiles[0].name == original.name)
    let stale = settings.updateProfile(original, name: "Old edit", color: nil)
    #expect(!stale)
    #expect(settings.profiles[0].color == 0xff123456)
    var other = original
    other.id = "other"
    let config = Config.withoutFile(previousBrowser: nil)
    #expect(config.profileTint(original.id, available: [original, other]) != config.profileTint(other.id, available: [original, other]))
}
