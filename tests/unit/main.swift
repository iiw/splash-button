// Checks of the settings and of recognizing a Splash server. Prints what fails and exits with 1.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAILED:", what) } }

// Splitting options
check(splitArguments("") == [], "nothing")
check(splitArguments("  --a  b\tc ") == ["--a", "b", "c"], "spaces")
check(splitArguments("--a 'b c' \"d e\" f\\ g ''") == ["--a", "b c", "d e", "f g", ""], "quotes")
check(splitArguments("$HOME `id` $(id); x") == ["$HOME", "`id`", "$(id);", "x"], "no shell expansion")
check(splitArguments("'open") == nil && splitArguments("x\\") == nil, "unclosed quote")

// Arguments
var settings = Settings()
var model = Model()
model.modelID = "owner/repo:Q4"
settings.models = [model]
check(settings.port == 12800 && settings.switcherPort == 12801, "default ports")
check(settings.arguments(for: model) == ["serve", "--model", "owner/repo:Q4", "--port", "12800", "--persistent-cache"], "plain arguments")
settings.port = 9000; settings.maxContext = "100K"; settings.maxMemory = "24G"; settings.kvFormat = "bf16"; settings.persistentCache = false
model.modelPath = "~/m.gguf"; model.visionPath = "/v.gguf"; model.extraArguments = "--max-memory 8G"
check(settings.arguments(for: model) == ["serve", "--model", "owner/repo:Q4", "--port", "9000", "--model-dir", NSHomeDirectory() + "/m.gguf",
    "--mmproj", "/v.gguf", "--max-context", "100K", "--max-memory", "24G", "--kv-format", "bf16", "--max-memory", "8G"], "all arguments")
check(!model.isAvailable, "missing files")

// Problems
func problem(_ change: (inout Settings) -> Void) -> Bool { var s = Settings(); s.models = [Model()]; s.models[0].modelID = "a/b"; change(&s); return s.problem != nil }
check(!problem { _ in }, "good settings")
check(problem { $0.port = 80 } && problem { $0.port = 70000 } && problem { $0.port = 0 }, "port range")
check(problem { $0.switcherPort = $0.port }, "same ports")
check(!problem { $0.switcherPort = $0.port; $0.switcherEnabled = false }, "same ports, switching off")
check(problem { $0.maxMemory = "lots" } && problem { $0.maxContext = "-1" }, "sizes")
check(!problem { $0.maxMemory = "24GiB"; $0.maxContext = "1M" }, "good sizes")
check(problem { $0.models[0].modelID = "" } && problem { $0.models[0].modelID = "--host" }, "model ID")
check(problem { $0.models[0].visionPath = "/v" }, "vision without a model file")
check(problem { $0.models[0].extraArguments = "--port 1" } && problem { $0.models[0].extraArguments = "'" }, "extra options")
check(problem { $0.models.append($0.models[0]) }, "twins")

check(problem { $0.switcherHosts = "host:12801" } && problem { $0.switcherHosts = "http://host" } && problem { $0.switcherHosts = "good, *.internal" }, "host names")
check(!problem { $0.switcherHosts = "host.docker.internal, my_mac 192.168.65.254" }, "good host names")
check(!problem { $0.switcherHosts = "*"; $0.switcherEnabled = false }, "host names, switching off")
check(Settings().allowedHosts.isEmpty, "no other host names by default")
settings.switcherHosts = " Host.Docker.Internal,second  third,, "
check(settings.allowedHosts == ["host.docker.internal", "second", "third"], "splitting host names")

// Files
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let store = SettingsStore(url: folder.appendingPathComponent("settings.json"))
check(store.load().settings == Settings() && store.load().warning == nil, "no file")
settings.models = [model]
try store.save(settings)
check(store.load().settings == settings, "save and load")
let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? NSNumber
check(mode?.intValue == 0o600, "file is private")
try Data(#"{"port": 9001, "models": [{"modelID": "a/b"}]}"#.utf8).write(to: store.url)
check(store.load().settings.port == 9001 && store.load().settings.models.first?.modelID == "a/b" && store.load().settings.persistentCache, "missing keys")
try Data("{ not json".utf8).write(to: store.url)
check(store.load().warning != nil && !FileManager.default.fileExists(atPath: store.url.path), "broken file")
check(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("broken") }, "broken file is kept")
try FileManager.default.removeItem(at: folder)

// Recognizing the server
check(isSplashServer(["/opt/homebrew/bin/splash", "serve", "--port", "12800"], port: 12800), "splash")
check(isSplashServer(["/opt/homebrew/Cellar/splash/1.9.1/libexec/python/bin/python3", "-m", "server.server", "--port=12800"], port: 12800), "its Python")
check(!isSplashServer(["/opt/homebrew/bin/splash", "serve", "--port", "12801"], port: 12800), "another port")
check(!isSplashServer(["/bin/zsh", "-c", "splash serve --port 12800"], port: 12800), "a shell that mentions it")
check(!isSplashServer(["vim", "notes", "splash", "--port", "12800"], port: 12800), "an editor that mentions it")

print(failures == 0 ? "unit: all passed" : "unit: \(failures) failed")
exit(failures == 0 ? 0 : 1)
