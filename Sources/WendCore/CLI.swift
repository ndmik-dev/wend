import Foundation

/// What `wend` reads from the system; tests pass fakes.
public struct CLIEnvironment: Sendable {
    public var paths: Paths
    public var lookup: any BrowserLookup
    /// Bundle ids of the current `http` and `https` handlers.
    public var handlers: @Sendable () -> (http: String?, https: String?)
    /// The default browser before Wend, stored by the app.
    public var previousBrowser: String?

    public init(paths: Paths, lookup: any BrowserLookup, handlers: @escaping @Sendable () -> (http: String?, https: String?),
                previousBrowser: String?) {
        self.paths = paths
        self.lookup = lookup
        self.handlers = handlers
        self.previousBrowser = previousBrowser
    }
}

public struct CLIResult: Sendable, Equatable {
    public var stdout = ""
    public var stderr = ""
    public var code: Int32 = 0
}

/// `wend`, SPEC §8. Hands nothing off and writes nothing but `wend init`'s file. Reads `rules.ui.json5` next to
/// the default config, never next to an explicit `--config`.
public enum CLI {
    static let usage = """
        usage: wend test <url> [--from <bundle-id>] [--mod shift|command|control] [--config <path>] [--json]
               wend explain <url> [same options]
               wend validate [--config <path>] [--json]
               wend profiles [--json]
               wend doctor [--json]
               wend init

        """

    public static func run(_ arguments: [String], _ environment: CLIEnvironment) -> CLIResult {
        do {
            if arguments == ["--help"] || arguments == ["-h"] { return CLIResult(stdout: usage) }
            if arguments == ["--version"] { return CLIResult(stdout: "wend 0.1.0\n") }
            let options = try Options(arguments)
            switch options.command {
            case "test", "explain": return route(options, environment, explain: options.command == "explain")
            case "validate": return validate(options, environment)
            case "profiles": return profiles(options, environment)
            case "doctor": return doctor(options, environment)
            case "init": return initialise(options, environment)
            default: throw UsageError("unknown command \"\(options.command)\"")
            }
        } catch let error as UsageError {
            return CLIResult(stderr: "wend: \(error.message)\n\(usage)", code: 64)
        } catch {
            return CLIResult(stderr: "wend: \(error)\n", code: 1)
        }
    }

    // MARK: Options

    struct UsageError: Error {
        var message: String
        init(_ message: String) { self.message = message }
    }

    struct Options {
        var command = ""
        var positional: [String] = []
        var json = false
        var config: String?
        var from: String?
        var modifiers: [Modifier] = []

        init(_ arguments: [String]) throws {
            guard let first = arguments.first else { throw UsageError("no command") }
            command = first
            var rest = arguments.dropFirst()[...]
            func value(_ flag: String) throws -> String {
                guard let next = rest.popFirst() else { throw UsageError("\(flag) needs a value") }
                return next
            }
            while let argument = rest.popFirst() {
                switch argument {
                case "--json": json = true
                case "--config": config = try value(argument)
                case "--from": from = try value(argument)
                case "--mod":
                    let name = try value(argument)
                    if name == "option" { throw UsageError("Option always opens the picker; it cannot be tested") }
                    guard let modifier = Modifier(rawValue: name) else { throw UsageError("unknown modifier \"\(name)\"") }
                    modifiers.append(modifier)
                default:
                    // A URL never starts with "-"; anything that does is an option.
                    if argument.hasPrefix("-") { throw UsageError("unknown option \(argument)") }
                    positional.append(argument)
                }
            }
            let routing = command == "test" || command == "explain"
            if routing, positional.count != 1 { throw UsageError("\(command) takes one URL") }
            if !routing, !positional.isEmpty { throw UsageError("\(command) takes no URL") }
            if !routing, from != nil || !modifiers.isEmpty { throw UsageError("--from and --mod are for test and explain") }
            if command == "init", json || config != nil { throw UsageError("init takes no options") }
            if command == "profiles" || command == "doctor", config != nil { throw UsageError("\(command) reads the default config") }
        }
    }

    // MARK: Config

    enum Loaded {
        case file(Config, URL)
        case none(Config)
    }

    static func loadConfig(_ path: String?, _ environment: CLIEnvironment) throws(ConfigError) -> Loaded {
        let url = path.map { URL(fileURLWithPath: $0) } ?? environment.paths.config
        let store = store(path, environment)
        switch store.reload() {
        case .loaded: return .file(store.active(previousBrowser: environment.previousBrowser), url)
        case .invalid(let error, _): throw error
        case .missing:
            if path != nil { throw ConfigError(["no config at \(url.path)"]) }
            return .none(Config.withoutFile(previousBrowser: environment.previousBrowser))
        }
    }

    static func store(_ path: String?, _ environment: CLIEnvironment) -> ConfigStore {
        guard let path else { return ConfigStore(url: environment.paths.config) }
        return ConfigStore(url: URL(fileURLWithPath: path), uiURL: nil)
    }

    // MARK: test, explain

    private static func route(_ options: Options, _ environment: CLIEnvironment, explain: Bool) -> CLIResult {
        let loaded: Loaded
        do {
            loaded = try loadConfig(options.config, environment)
        } catch {
            return CLIResult(stderr: error.description + "\n", code: 1)
        }
        let config: Config
        var report = RouteReport(input: options.positional[0])
        switch loaded {
        case .file(let value, _): config = value
        case .none(let value):
            config = value
            report.config = "none: every link asks, the fallback is \(value.fallbackTarget?.bundleID ?? "-")"
        }
        let routing = RoutingEnvironment(config: config, discovery: Discovery.run(environment.paths, environment.lookup))
        let context = LinkContext(source: options.from.map { Source(bundleID: $0, confidence: .high) }, modifiers: Set(options.modifiers))
        report.source = options.from
        report.modifiers = options.modifiers.isEmpty ? nil : options.modifiers.map(\.rawValue)

        let route = decide(report.input, context, config, routing)
        var evaluation: Evaluation?
        switch route {
        case .drop(let reason):
            report.decision = "drop"
            report.reason = "\(reason)"
        case .ask(let pending):
            report.decision = "picker"
            evaluation = pending.evaluation
            if let link = pending.link {
                report.link = link.text
                report.cleaned = link.text != report.input
            } else if case .invalid(let reason) = pending.reason {
                report.reason = "\(reason)"
            }
        case .handoff(let link, let target, let value):
            report.decision = "handoff"
            report.link = link.text
            report.cleaned = link.text != report.input
            report.target = target
            report.handoff = chain(link, from: target, config, routing)
            evaluation = value
        }
        if let evaluation {
            report.rule = evaluation.decidingRule.map { config.rules[$0].name }
            if explain {
                report.rules = evaluation.reports.map { RuleReport(index: $0.index, name: $0.name, matched: $0.matched, misses: $0.misses) }
            }
        }
        let code: Int32 = report.decision == "drop" ? 1 : 0
        return CLIResult(stdout: options.json ? json(report) : report.text, code: code)
    }

    /// The handoffs Wend would try, without launching: plans that fail before launch move to the next target.
    static func chain(_ link: Link, from start: String, _ config: Config, _ environment: RoutingEnvironment) -> [StepReport] {
        var steps: [StepReport] = []
        var tried: Set<String> = []
        var next: String? = start
        func step(_ id: String, fallback: Bool) -> Bool {
            guard let target = config.target(id) else {
                steps.append(StepReport(target: id, fallback: fallback, plan: nil, failure: "not a target"))
                return false
            }
            switch HandoffPlan.make(target, link, environment) {
            case .success(let plan):
                steps.append(StepReport(target: id, fallback: fallback, plan: PlanReport(plan), failure: nil))
                return true
            case .failure(let reason):
                steps.append(StepReport(target: id, fallback: fallback, plan: nil, failure: "\(reason)"))
                return false
            }
        }
        while let id = next, tried.insert(id).inserted {
            if step(id, fallback: false) { return steps }
            next = config.target(id)?.elseTarget
        }
        if tried.insert(config.fallback).inserted, step(config.fallback, fallback: true) { return steps }
        return steps
    }

    struct RouteReport: Encodable {
        var input: String
        var config: String?
        var link: String?
        var cleaned: Bool?
        var source: String?
        var modifiers: [String]?
        var decision = ""
        var reason: String?
        var rule: String?
        var target: String?
        var handoff: [StepReport]?
        var rules: [RuleReport]?

        var text: String {
            var lines = Lines()
            if let config { lines.add("config", config) }
            if decision == "drop" {
                lines.add("dropped", reason ?? "")
                return lines.text
            }
            guard let link else {
                lines.add("picker", "\(reason ?? "invalid"); Copy only")
                return lines.text
            }
            lines.add("link", link)
            if cleaned == true { lines.add("cleaned", "tracking parameters removed") }
            if let source { lines.add("source", source) }
            if let modifiers { lines.add("modifiers", modifiers.joined(separator: ", ")) }
            lines.add("rule", rule ?? "none")
            lines.add("target", target ?? "ask: the picker opens")
            if let handoff {
                var items = handoff.map { step in
                    let name = step.fallback ? "\(step.target) (fallback)" : step.target
                    return "\(name): \(step.plan?.text ?? step.failure ?? "")"
                }
                if handoff.last?.plan == nil { items.append("picker with Copy") }
                lines.add("handoff", items)
            }
            if let rules {
                lines.add("rules", rules.map { "[\($0.index)] \"\($0.name)\": \($0.matched ? "matched" : $0.misses.joined(separator: "; "))" })
            }
            return lines.text
        }
    }

    struct StepReport: Encodable {
        var target: String
        var fallback: Bool
        var plan: PlanReport?
        var failure: String?
    }

    struct PlanReport: Encodable {
        var kind: String
        var bundleID: String
        var url: String?
        var arguments: [String]?

        init(_ plan: HandoffPlan) {
            switch plan {
            case .open(let url, let bundleID):
                kind = "open"
                self.bundleID = bundleID
                self.url = url.absoluteString
            case .profile(let bundleID, let arguments):
                kind = "profile"
                self.bundleID = bundleID
                self.arguments = arguments
            }
        }

        var text: String {
            if let url { return "open \(url) with \(bundleID)" }
            let quoted = (arguments ?? []).map { $0.contains(" ") ? "\"\($0)\"" : $0 }
            return ([bundleID] + quoted).joined(separator: " ")
        }
    }

    struct RuleReport: Encodable {
        var index: Int
        var name: String
        var matched: Bool
        var misses: [String]
    }

    // MARK: validate

    private static func validate(_ options: Options, _ environment: CLIEnvironment) -> CLIResult {
        let url = options.config.map { URL(fileURLWithPath: $0) } ?? environment.paths.config
        struct Report: Encodable {
            var path: String
            var settings: String?
            var valid: Bool
            var errors: [String]
        }
        let store = store(options.config, environment)
        let settings = store.uiURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }
        var report = Report(path: url.path, settings: settings, valid: true, errors: [])
        switch store.reload() {
        case .loaded: break
        case .missing: report.errors = ["no config at \(url.path)"]
        case .invalid(let error, _): report.errors = error.messages
        }
        report.valid = report.errors.isEmpty
        let code: Int32 = report.valid ? 0 : 1
        if options.json { return CLIResult(stdout: json(report), code: code) }
        if report.valid {
            let files = [url.path].filter { FileManager.default.fileExists(atPath: $0) } + [settings].compactMap { $0 }
            return CLIResult(stdout: files.map { "ok: \($0)\n" }.joined())
        }
        return CLIResult(stderr: report.errors.map { $0 + "\n" }.joined(), code: code)
    }

    // MARK: profiles

    private static func profiles(_ options: Options, _ environment: CLIEnvironment) -> CLIResult {
        let discovery = Discovery.run(environment.paths, environment.lookup)
        if options.json {
            struct Report: Encodable {
                struct Browser: Encodable {
                    var bundleID: String
                    var name: String
                    var path: String
                    var profiles: [Profile]
                }
                struct Profile: Encodable {
                    var directory: String
                    var name: String
                }
                struct Workspace: Encodable {
                    var domain: String
                    var id: String
                }
                var browsers: [Browser]
                var slackWorkspaces: [Workspace]
                var problems: [String]
            }
            let report = Report(
                browsers: discovery.browsers.map { Report.Browser(bundleID: $0.bundleID, name: $0.name, path: $0.path,
                                                                  profiles: ($0.profiles ?? []).map { Report.Profile(directory: $0.directory, name: $0.name) }) },
                slackWorkspaces: discovery.slackWorkspaces.map { Report.Workspace(domain: $0.domain, id: $0.id) },
                problems: discovery.problems)
            return CLIResult(stdout: json(report))
        }
        var text = ""
        for browser in discovery.browsers {
            text += "\(browser.name)  \(browser.bundleID)\n"
            text += table((browser.profiles ?? []).map { ($0.directory, $0.name) })
        }
        if !discovery.slackWorkspaces.isEmpty {
            text += "Slack workspaces\n" + table(discovery.slackWorkspaces.map { ($0.domain, $0.id) })
        }
        if !discovery.problems.isEmpty {
            text += "problems\n" + discovery.problems.map { "  \($0)\n" }.joined()
        }
        return CLIResult(stdout: text)
    }

    private static func table(_ rows: [(String, String)]) -> String {
        let width = rows.map(\.0.count).max() ?? 0
        return rows.map { "  \($0.0.padding(toLength: width, withPad: " ", startingAt: 0))  \($0.1)\n" }.joined()
    }

    // MARK: doctor

    private static func doctor(_ options: Options, _ environment: CLIEnvironment) -> CLIResult {
        struct Report: Encodable {
            var http: String?
            var https: String?
            var previous: String?
            var config: [String]
            var sources: [String]
        }
        let handlers = environment.handlers()
        let config: [String] = switch ConfigStore(url: environment.paths.config).reload() {
        case .loaded: ["ok"]
        case .missing: ["none: every link asks"]
        case .invalid(let error, _): error.messages
        }
        let discovery = Discovery.run(environment.paths, environment.lookup)
        var sources: [String] = []
        for browser in discovery.browsers where Discovery.chromiumDirectory(for: browser.bundleID) != nil {
            let label = "\(browser.name) profiles"
            if let problem = discovery.problems.first(where: { $0.hasPrefix(label + ":") }) {
                sources.append("\(problem). Write profiles in the config by hand, or grant Wend Full Disk Access.")
            } else {
                sources.append("\(label): ok (\(browser.profiles?.count ?? 0))")
            }
        }
        if let problem = discovery.problems.first(where: { $0.hasPrefix("Slack workspaces:") }) {
            sources.append(problem)
        } else {
            sources.append("Slack workspaces: ok (\(discovery.slackWorkspaces.count))")
        }
        let report = Report(http: handlers.http, https: handlers.https, previous: environment.previousBrowser, config: config, sources: sources)
        if options.json { return CLIResult(stdout: json(report)) }
        func handler(_ id: String?) -> String {
            guard let id else { return "none: not Wend" }
            return Wend.isWend(id) ? id : "\(id): not Wend"
        }
        var lines = Lines()
        lines.add("http", handler(handlers.http))
        lines.add("https", handler(handlers.https))
        lines.add("previous", environment.previousBrowser ?? "none")
        lines.add("config", config)
        lines.add("sources", sources)
        return CLIResult(stdout: lines.text)
    }

    // MARK: init

    private static func initialise(_ options: Options, _ environment: CLIEnvironment) -> CLIResult {
        let url = environment.paths.config
        if FileManager.default.fileExists(atPath: url.path) {
            return CLIResult(stderr: "\(url.path) already exists; not changed\n", code: 1)
        }
        let discovery = Discovery.run(environment.paths, environment.lookup)
        do {
            try StarterConfig.write(StarterConfig.text(browsers: discovery.browsers, previousDefault: environment.previousBrowser ?? environment.handlers().https), to: url)
        } catch {
            return CLIResult(stderr: "cannot write \(url.path): \(error.localizedDescription)\n", code: 1)
        }
        return CLIResult(stdout: "wrote \(url.path)\n")
    }

    // MARK: Output

    struct Lines {
        private var lines: [String] = []

        mutating func add(_ label: String, _ value: String) {
            add(label, [value])
        }

        mutating func add(_ label: String, _ values: [String]) {
            for (index, value) in values.enumerated() {
                let head = index == 0 ? label : ""
                lines.append(head.padding(toLength: 10, withPad: " ", startingAt: 0) + value)
            }
        }

        var text: String { lines.map { $0 + "\n" }.joined() }
    }

    static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(value)) ?? Data("{}".utf8), as: UTF8.self) + "\n"
    }
}

extension Wend {
    /// The app stores the default browser it replaced under this key; the CLI reads it.
    public static let previousBrowserKey = "previousDefaultBrowser"
}
