// The app: the Dock icon and its menu, starting and stopping the Splash server.
// Requests from other programs are handled in Switching.swift. All state lives on the main queue.
import AppKit

let isTest = ProcessInfo.processInfo.environment["SPLASH_BUTTON_TEST"] != nil

/// What the app remembers between starts. A test has none: it would follow the port of the user's own server, and stop it.
let remembered: UserDefaults? = isTest ? nil : .standard

func notify(_ text: String) {
    if isTest { print("NOTIFY:", text); fflush(stdout); return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    // The text goes in as an argument, so nothing in it can run as a script.
    p.arguments = ["-e", "on run argv", "-e", "display notification (item 1 of argv) with title \"Splash Button\"", "-e", "end run", text]
    try? p.run()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SettingsStore.standard
    var settings = Settings()
    lazy var settingsWindow = SettingsWindow { [weak self] in self?.apply($0) }

    // The server
    var activePort = Settings.defaultPort   // where the server runs, even after the setting changes
    var starting: Model?                    // started by us and not ready yet
    var startedAt: Date?                    // started, but its process is not seen yet
    var stopping = false
    var next: Model?                        // to start once the current one has stopped
    var nextOpensChat = true
    var waitingToOpen = false               // open the chat when the model is ready

    // Requests from other programs
    let proxy = Proxy()
    var pending: [(model: Model, exchange: Exchange)] = []   // waiting for their model, in order
    var active = 0                                           // handed to Splash
    var modelInfo: [String: [String: Any]] = [:]             // what Splash last said of each model

    private var timer: Timer?
    private var ticks = 0
    private var activity: NSObjectProtocol?
    private var hangup: DispatchSourceSignal?

    var logURL: URL {
        isTest ? store.url.deletingLastPathComponent().appendingPathComponent("splash.log")
            : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Splash Button.log")
    }
    func serverURL(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(activePort)/\(path)")! }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        let loaded = store.load()
        settings = loaded.settings
        if let warning = loaded.warning { notify(warning) }
        let saved = remembered?.integer(forKey: "activePort") ?? 0
        activePort = saved > 0 ? saved : settings.port
        if let data = remembered?.data(forKey: "modelInfo") {
            modelInfo = (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: Any]] ?? [:]
        }
        // Without this macOS naps an app with no windows, and requests would wait.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Serving local requests")
        startSwitching()
        handleClick()
        // Every second while something is going on, else every three.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.ticks += 1
            let busy = self.stopping || self.starting != nil || self.waitingToOpen || !self.pending.isEmpty
            if busy || self.ticks % 3 == 0 { self.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if isTest { reloadOnHangup() }
    }

    // MARK: The server

    /// The running server. Follows it on its old port until it stops, then looks at the port from the settings.
    func server() -> ServerProcesses {
        let found = serverProcesses(port: activePort)
        guard found.isEmpty, activePort != settings.port else { return found }
        setActivePort(settings.port)
        return serverProcesses(port: activePort)
    }

    private func setActivePort(_ port: Int) {
        activePort = port
        remembered?.set(port, forKey: "activePort")
    }

    /// A click on the icon: start the default model, or open the chat when one runs.
    func handleClick() {
        if stopping { notify("The model is stopping…"); return }
        if starting != nil { waitForChat(); return }
        if server().isEmpty {
            guard let model = settings.defaultModel else {
                if !settings.models.isEmpty { notify("No model can start: their files are missing.") }
                settingsWindow.show(settings)
                return
            }
            start(model)
            return
        }
        checkReady { ready in if ready { self.openChatPage() } else { self.waitForChat() } }
    }

    private func waitForChat() {
        notify("The model is still loading. The chat opens when it is ready.")
        waitingToOpen = true
    }

    private func openChatPage() {
        if isTest { print("OPEN", serverURL("")); fflush(stdout) } else { NSWorkspace.shared.open(serverURL("")) }
    }

    func start(_ model: Model, openChat: Bool = true) {
        guard let splash = findSplash(settings) else {
            failPending("splash is not installed")
            reportMissingSplash()
            return
        }
        guard isPortFree(settings.port) else {
            failPending("port \(settings.port) is in use")
            notify("Port \(settings.port) is in use by another program. Choose another one in Settings.")
            return
        }
        setActivePort(settings.port)
        prepareLog()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.environment = ProcessInfo.processInfo.environment.merging(
            ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]) { _, new in new }
        // nohup and &! detach the server, so it outlives the app. Arguments are passed as they are, never as shell text.
        p.arguments = ["-fc", "log=$1; shift; echo \"=== $(date '+%F %T') start ===\" >> \"$log\"; nohup \"$@\" >> \"$log\" 2>&1 < /dev/null &!",
                       "zsh", logURL.path, splash] + settings.arguments(for: model)
        do { try p.run() } catch {
            notify("Could not start Splash: \(error.localizedDescription)")
            failPending("cannot start splash")
            return
        }
        starting = model
        startedAt = Date()
        waitingToOpen = openChat
        notify(openChat ? "Starting \(model.name)… The chat opens when it is ready." : "Starting \(model.name) for another program…")
    }

    private func reportMissingSplash() {
        let text = settings.splashPath.isEmpty ? "Install it in Terminal with\n\nbrew install incoai/tap/splash\n\nor choose the program in Settings."
            : "There is no program at \(settings.splashPath). Check it in Settings."
        if isTest { print("NO SPLASH"); fflush(stdout); return }
        let alert = NSAlert()
        alert.messageText = "Splash was not found"
        alert.informativeText = text
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { settingsWindow.show(settings) }
    }

    private func prepareLog() {
        let files = FileManager.default
        try? files.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = (try? files.attributesOfItem(atPath: logURL.path)[.size] as? NSNumber)??.intValue ?? 0
        if size > 20_000_000 {
            let old = logURL.appendingPathExtension("old")
            try? files.removeItem(at: old)
            try? files.moveItem(at: logURL, to: old)
        }
    }

    /// The last error Splash wrote since its latest start.
    private func lastError() -> String? {
        guard let handle = try? FileHandle(forReadingFrom: logURL), let end = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: end > 8192 ? end - 8192 : 0)
        let tail = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        let lines = (tail.components(separatedBy: "=== ").last ?? "").components(separatedBy: "\n")
        return lines.last { $0.lowercased().contains("error") }.map { String($0.prefix(200)) }
    }

    func checkReady(_ done: @escaping (Bool) -> Void) {
        var request = URLRequest(url: serverURL("health"))
        request.timeoutInterval = 2
        URLSession.shared.dataTask(with: request) { _, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { done(ok) }
        }.resume()
    }

    private func poll() {
        if server().isEmpty {
            // A process takes a moment to appear.
            if let s = startedAt, Date().timeIntervalSince(s) < 5 { return }
            if let model = next {
                next = nil
                stopping = false
                start(model, openChat: nextOpensChat)
                return
            }
            if let model = starting, !stopping {
                notify("\(model.name) did not start. " + (lastError() ?? "See the log: Splash Button menu, Show Log."))
                failPending("\(model.modelID) failed to start, see the log of Splash Button")
            }
            if stopping { notify("The model has stopped.") }
            starting = nil
            startedAt = nil
            waitingToOpen = false
            stopping = false
            pump()
            return
        }
        startedAt = nil
        if stopping { return }
        guard starting != nil || waitingToOpen else { pump(); return }
        checkReady { ready in
            guard ready, !self.stopping, self.starting != nil || self.waitingToOpen else { return }
            if self.starting != nil { self.rememberModels() }
            self.starting = nil
            if self.waitingToOpen {
                self.waitingToOpen = false
                notify("The model is ready.")
                self.openChatPage()
            }
            self.pump()
        }
    }

    func stop() {
        let processes = server()
        guard !processes.isEmpty else { return }
        stopping = true
        starting = nil
        startedAt = nil
        waitingToOpen = false
        for pid in processes.roots { kill(pid, SIGINT) }   // as Ctrl+C does
        // Then harder, but only these processes: by then another model may run.
        let port = activePort
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            for pid in serverProcesses(port: port).roots where processes.roots.contains(pid) { kill(pid, SIGTERM) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            for pid in serverProcesses(port: port).all where processes.all.contains(pid) { kill(pid, SIGKILL) }
        }
    }

    // MARK: Settings

    /// Saves new settings and puts them to work. A running model keeps its old options until it restarts.
    func apply(_ new: Settings) {
        let old = settings
        do { try store.save(new) } catch {
            notify("Could not save the settings: \(error.localizedDescription)")
            return
        }
        settings = new
        if old.switcherEnabled != new.switcherEnabled || old.switcherPort != new.switcherPort { startSwitching() }
        let running = server().modelID
        guard !stopping, let before = old.models.first(where: { $0.modelID == running }),
              let now = new.models.first(where: { $0.modelID == running }),
              old.arguments(for: before) != new.arguments(for: now) else { return }
        guard isTest || askToRestart(now) else { return }
        next = now
        nextOpensChat = false
        stop()
    }

    private func askToRestart(_ model: Model) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Restart \(model.name) now?"
        alert.informativeText = "The new settings apply after a restart. An answer being written now would be cut off."
        alert.addButton(withTitle: "Restart")
        alert.addButton(withTitle: "Later")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Tests change the settings file and send SIGHUP in place of using the window.
    private func reloadOnHangup() {
        signal(SIGHUP, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.apply(self.store.load().settings)
        }
        source.resume()
        hangup = source
    }

    // MARK: Menus

    @objc func chooseModel(_ item: NSMenuItem) {
        guard !stopping, let id = item.representedObject as? UUID ?? settings.models.dropFirst(item.tag).first?.uuid,
              let model = settings.models.first(where: { $0.uuid == id }), model.isAvailable else { return }
        let running = server()
        if running.isEmpty {
            if starting == nil { start(model) }
            return
        }
        if running.modelID == model.modelID { handleClick(); return }
        next = model
        nextOpensChat = true
        notify("Switching to \(model.name)…")
        stop()
    }

    @objc func openChat() { handleClick() }
    @objc func showSettings() { settingsWindow.show(settings) }
    @objc func showLog() { NSWorkspace.shared.activateFileViewerSelecting([logURL]) }

    @objc func stopModel() {
        next = nil
        failPending("the model was stopped")
        stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if settingsWindow.isOpen { settingsWindow.bringToFront() } else { handleClick() }
        return false
    }

    /// The Dock asks for this menu every time it opens, so the numbers are fresh.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let running = server()
        let memory = systemMemory()
        let state: String
        if stopping {
            state = next.map { "Switching to \($0.name)…" } ?? "Model is stopping…"
        } else if running.isEmpty {
            state = "Model is not running"
        } else {
            state = "Used: \(gigabytes(running.footprint))"
        }
        menu.addItem(NSMenuItem(title: state, action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Free: \(gigabytes(memory.available)) of \(gigabytes(memory.total))", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        for (i, model) in settings.models.enumerated() {
            let ready = model.isAvailable
            let item = add(ready ? model.name : "\(model.name) (file not found)", ready && !stopping ? #selector(chooseModel(_:)) : nil, to: menu)
            item.tag = i
            item.representedObject = model.uuid
            item.state = running.modelID == model.modelID ? .on : .off
        }
        if !settings.models.isEmpty { menu.addItem(.separator()) }
        if !running.isEmpty && !stopping {
            add("Open Chat", #selector(openChat), to: menu)
            add("Stop Model", #selector(stopModel), to: menu)
        }
        add("Settings…", #selector(showSettings), to: menu)
        return menu
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector?, key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    private func buildMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            main.addItem(item)
            return item.submenu!
        }
        let app = submenu("Splash Button")
        app.addItem(withTitle: "About Splash Button", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        add("Settings…", #selector(showSettings), key: ",", to: app)
        add("Show Log", #selector(showLog), to: app)
        app.addItem(.separator())
        add("Stop Model", #selector(stopModel), to: app)
        app.addItem(withTitle: "Quit Splash Button (model keeps running)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        // Text fields need these for their shortcuts.
        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = submenu("Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
    }
}
