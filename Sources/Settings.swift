// What the user sets in the Settings window, and the JSON file that keeps it.
import Foundation

struct Model: Codable, Equatable, Identifiable {
    var uuid = UUID()
    var title = ""
    /// OWNER/REPO[:VARIANT], what `splash serve --model` takes. Also the model's name in the API.
    var modelID = ""
    /// A local GGUF file or model folder. Empty: Splash takes the model from Hugging Face.
    var modelPath = ""
    /// A local GGUF vision projector (mmproj). Works only with a local model.
    var visionPath = ""
    /// More `splash serve` options, written as in a shell. They come last, so they win.
    var extraArguments = ""

    var id: UUID { uuid }
    var name: String { title.isEmpty ? modelID : title }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID) ?? ""
        modelPath = try c.decodeIfPresent(String.self, forKey: .modelPath) ?? ""
        visionPath = try c.decodeIfPresent(String.self, forKey: .visionPath) ?? ""
        extraArguments = try c.decodeIfPresent(String.self, forKey: .extraArguments) ?? ""
    }

    /// The local files it names exist. A model from Hugging Face is always available: Splash downloads it.
    var isAvailable: Bool {
        [modelPath, visionPath].allSatisfy { $0.isEmpty || FileManager.default.fileExists(atPath: expandPath($0)) }
    }
}

struct Settings: Codable, Equatable {
    static let defaultPort = 12800
    static let defaultSwitcherPort = 12801
    static let kvFormats = ["", "int8", "bf16", "nvfp4", "q4_gs32_zpf16"]

    var port = Settings.defaultPort
    var switcherEnabled = true
    var switcherPort = Settings.defaultSwitcherPort
    /// More host names the switching port answers to, separated by spaces or commas.
    var switcherHosts = ""
    /// Empty: look in the usual Homebrew folders.
    var splashPath = ""
    /// The next three are passed to Splash as they are; empty leaves the choice to Splash.
    var maxContext = ""
    var maxMemory = ""
    var kvFormat = ""
    var persistentCache = true
    /// The first model is the default one: a click on the icon starts it.
    var models: [Model] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? Settings.defaultPort
        switcherEnabled = try c.decodeIfPresent(Bool.self, forKey: .switcherEnabled) ?? true
        switcherPort = try c.decodeIfPresent(Int.self, forKey: .switcherPort) ?? Settings.defaultSwitcherPort
        switcherHosts = try c.decodeIfPresent(String.self, forKey: .switcherHosts) ?? ""
        splashPath = try c.decodeIfPresent(String.self, forKey: .splashPath) ?? ""
        maxContext = try c.decodeIfPresent(String.self, forKey: .maxContext) ?? ""
        maxMemory = try c.decodeIfPresent(String.self, forKey: .maxMemory) ?? ""
        kvFormat = try c.decodeIfPresent(String.self, forKey: .kvFormat) ?? ""
        persistentCache = try c.decodeIfPresent(Bool.self, forKey: .persistentCache) ?? true
        models = try c.decodeIfPresent([Model].self, forKey: .models) ?? []
    }

    /// The default model, or the first available one when its files are missing.
    var defaultModel: Model? { models.first { $0.isAvailable } }

    /// `switcherHosts` as separate names, in lower case.
    var allowedHosts: Set<String> {
        Set(switcherHosts.lowercased().split { $0 == "," || $0.isWhitespace }.map(String.init))
    }

    /// Arguments of `splash` that start this model.
    func arguments(for model: Model) -> [String] {
        var a = ["serve", "--model", model.modelID, "--port", String(port)]
        if !model.modelPath.isEmpty {
            a += ["--model-dir", expandPath(model.modelPath)]
            if !model.visionPath.isEmpty { a += ["--mmproj", expandPath(model.visionPath)] }
        }
        if !maxContext.isEmpty { a += ["--max-context", maxContext] }
        if !maxMemory.isEmpty { a += ["--max-memory", maxMemory] }
        if !kvFormat.isEmpty { a += ["--kv-format", kvFormat] }
        if persistentCache { a.append("--persistent-cache") }
        return a + (splitArguments(model.extraArguments) ?? [])
    }

    /// The first thing that would not work, in words for the user; nil when all is well.
    var problem: String? {
        let ports = 1024...65535
        if !ports.contains(port) { return "The port must be between 1024 and 65535." }
        if switcherEnabled {
            if !ports.contains(switcherPort) { return "The switching port must be between 1024 and 65535." }
            if switcherPort == port { return "The two ports must be different." }
            if let bad = allowedHosts.sorted().first(where: { $0.range(of: "^[a-z0-9]([a-z0-9._-]*[a-z0-9])?$", options: .regularExpression) == nil }) {
                return "\(bad) is not a host name. Write only the name, such as host.docker.internal."
            }
        }
        if !splashPath.isEmpty && !FileManager.default.isExecutableFile(atPath: expandPath(splashPath)) {
            return "There is no program at \(splashPath)."
        }
        if !maxContext.isEmpty && maxContext.range(of: "^[0-9.]+[KkMm]?$", options: .regularExpression) == nil {
            return "Context must be a number of tokens, such as 262144 or 100K."
        }
        if !maxMemory.isEmpty && maxMemory.range(of: "^[0-9.]+([KkMmGg]([Ii]?[Bb])?)?$", options: .regularExpression) == nil {
            return "Memory limit must be a size, such as 24G."
        }
        for model in models {
            if model.modelID.isEmpty { return "Every model needs a model ID." }
            if model.modelID.hasPrefix("-") || model.modelID.contains(where: \.isWhitespace) {
                return "\(model.modelID) is not a model ID."
            }
            if !model.visionPath.isEmpty && model.modelPath.isEmpty {
                return "\(model.name): a vision file works only with a local model file."
            }
            guard let extra = splitArguments(model.extraArguments) else {
                return "\(model.name): a quote in the extra options is not closed."
            }
            if extra.contains(where: { $0.hasPrefix("--port") || $0 == "--model" || $0.hasPrefix("--model=") }) {
                return "\(model.name): set the port and the model in their own fields, not in the extra options."
            }
        }
        if Set(models.map(\.modelID)).count != models.count { return "Two models have the same model ID." }
        return nil
    }
}

func expandPath(_ path: String) -> String { (path as NSString).expandingTildeInPath }

/// Splits options as a shell does: spaces, quotes and backslashes, and nothing else (no variables, no commands).
/// Returns nil when a quote is not closed.
func splitArguments(_ text: String) -> [String]? {
    var out: [String] = [], word = "", inWord = false, escaped = false
    var quote: Character?
    for ch in text {
        if escaped { word.append(ch); escaped = false; continue }
        if ch == "\\" && quote != "'" { escaped = true; inWord = true; continue }
        if let q = quote {
            if ch == q { quote = nil } else { word.append(ch) }
        } else if ch == "'" || ch == "\"" {
            quote = ch
            inWord = true
        } else if ch.isWhitespace {
            if inWord { out.append(word); word = ""; inWord = false }
        } else {
            word.append(ch)
            inWord = true
        }
    }
    if quote != nil || escaped { return nil }
    if inWord { out.append(word) }
    return out
}

/// Keeps the settings in a JSON file.
struct SettingsStore {
    let url: URL

    static var standard: SettingsStore {
        if let path = ProcessInfo.processInfo.environment["SPLASH_BUTTON_SETTINGS"] {
            return SettingsStore(url: URL(fileURLWithPath: path))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SettingsStore(url: support.appendingPathComponent("Splash Button/settings.json"))
    }

    /// The saved settings. A file that cannot be read is set aside, never overwritten.
    func load() -> (settings: Settings, warning: String?) {
        guard let data = try? Data(contentsOf: url) else { return (Settings(), nil) }
        if let settings = try? JSONDecoder().decode(Settings.self, from: data) { return (settings, nil) }
        let aside = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return (Settings(), "The settings file could not be read. It is kept as \(aside.lastPathComponent).")
    }

    func save(_ settings: Settings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(settings).write(to: url, options: .atomic)
        // Extra options may hold an API key.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
