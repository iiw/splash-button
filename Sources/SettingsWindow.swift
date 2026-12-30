// The Settings window. It edits a copy: nothing changes until Save.
import AppKit
import SwiftUI

final class SettingsEditor: ObservableObject {
    @Published var draft = Settings()
    @Published var port = ""
    @Published var switcherPort = ""
    @Published var selection: UUID?
    @Published var problem: String?
    var onSave: (Settings) -> Void = { _ in }
    var onClose: () -> Void = {}

    func load(_ settings: Settings) {
        draft = settings
        port = String(settings.port)
        switcherPort = String(settings.switcherPort)
        selection = settings.models.first?.uuid
        problem = nil
    }

    var index: Int? { draft.models.firstIndex { $0.uuid == selection } }

    func add() {
        let model = Model()
        draft.models.append(model)
        selection = model.uuid
    }

    func remove() {
        guard let i = index else { return }
        draft.models.remove(at: i)
        selection = draft.models.isEmpty ? nil : draft.models[min(i, draft.models.count - 1)].uuid
    }

    func makeDefault() {
        guard let i = index else { return }
        draft.models.insert(draft.models.remove(at: i), at: 0)
    }

    func save() {
        func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var new = draft
        new.port = Int(trim(port)) ?? 0
        new.switcherPort = Int(trim(switcherPort)) ?? (new.switcherEnabled ? 0 : Settings.defaultSwitcherPort)
        new.switcherHosts = trim(new.switcherHosts)
        new.splashPath = trim(new.splashPath)
        new.maxContext = trim(new.maxContext)
        new.maxMemory = trim(new.maxMemory)
        for i in new.models.indices {
            new.models[i].title = trim(new.models[i].title)
            new.models[i].modelID = trim(new.models[i].modelID)
            new.models[i].modelPath = trim(new.models[i].modelPath)
            new.models[i].visionPath = trim(new.models[i].visionPath)
        }
        problem = new.problem
        guard problem == nil else { return }
        onClose()
        onSave(new)
    }
}

struct SettingsView: View {
    @ObservedObject var editor: SettingsEditor

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                models.tabItem { Text("Models") }
                server.tabItem { Text("Server") }
            }
            .padding([.horizontal, .top], 16)
            HStack {
                Text(editor.problem ?? "").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") { editor.onClose() }.keyboardShortcut(.cancelAction)
                Button("Save") { editor.save() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 720, height: 500)
    }

    // MARK: Models

    private var models: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 8) {
                List(selection: $editor.selection) {
                    ForEach(editor.draft.models) { model in
                        HStack {
                            Text(model.name.isEmpty ? "New model" : model.name).lineLimit(1)
                            Spacer()
                            if model.uuid == editor.draft.models.first?.uuid {
                                Text("Default").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tag(model.uuid)
                    }
                }
                .border(.separator)
                HStack {
                    Button { editor.add() } label: { Image(systemName: "plus") }.help("Add a model")
                    Button { editor.remove() } label: { Image(systemName: "minus") }.help("Remove from the list. Files stay on the disk.")
                        .disabled(editor.index == nil)
                    Spacer()
                    Button("Make Default") { editor.makeDefault() }.disabled((editor.index ?? 0) == 0)
                }
            }
            .frame(width: 240)
            if let i = editor.index { modelForm(i) } else {
                Text("Add a model with the + button.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
    }

    private func modelForm(_ i: Int) -> some View {
        // The row may be gone while SwiftUI still redraws the form.
        func field(_ key: WritableKeyPath<Model, String>) -> Binding<String> {
            Binding(get: { editor.draft.models.indices.contains(i) ? editor.draft.models[i][keyPath: key] : "" },
                    set: { if editor.draft.models.indices.contains(i) { editor.draft.models[i][keyPath: key] = $0 } })
        }
        return Form {
            Section {
                TextField("Name", text: field(\.title), prompt: Text("Shown in the menu"))
                TextField("Model ID", text: field(\.modelID), prompt: Text("owner/repo:variant"))
            } footer: {
                note("The Hugging Face model, as in splash serve --model. Other programs ask for the model by this ID. Splash downloads it on the first start.")
            }
            Section {
                file("Model file", field(\.modelPath), folders: true)
                file("Vision file", field(\.visionPath), folders: false)
            } footer: {
                note("Optional. A GGUF file already on this Mac, and its mmproj file for images.")
            }
            Section {
                TextField("Extra options", text: field(\.extraArguments), prompt: Text("--language-only"))
            } footer: {
                note("Any other splash serve options for this model.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Server

    private var server: some View {
        Form {
            Section {
                TextField("Port", text: $editor.port, prompt: Text(String(Settings.defaultPort)))
            } footer: {
                note("The chat page and the API of Splash: http://127.0.0.1:\(editor.port)")
            }
            Section {
                Toggle("Load models on request", isOn: $editor.draft.switcherEnabled)
                if editor.draft.switcherEnabled {
                    TextField("Switching port", text: $editor.switcherPort, prompt: Text(String(Settings.defaultSwitcherPort)))
                    TextField("Other host names", text: $editor.draft.switcherHosts, prompt: Text("None"))
                }
            } footer: {
                note(editor.draft.switcherEnabled
                    ? "Programs that use http://127.0.0.1:\(editor.switcherPort)/v1 get the model they ask for: Splash Button stops the current one and starts theirs. Other host names let programs in containers in, such as host.docker.internal for Docker."
                    : "Programs can use only the model that is running.")
            }
            Section {
                TextField("Context", text: $editor.draft.maxContext, prompt: Text("Automatic"))
                TextField("Memory limit", text: $editor.draft.maxMemory, prompt: Text("Automatic"))
                Picker("KV cache format", selection: $editor.draft.kvFormat) {
                    ForEach(Settings.kvFormats, id: \.self) { Text($0.isEmpty ? "Automatic" : $0).tag($0) }
                }
                Toggle("Keep the chat cache on the SSD across restarts", isOn: $editor.draft.persistentCache)
            } footer: {
                note("Context in tokens, such as 262144 or 100K. Memory such as 24G.")
            }
            Section {
                file("Splash program", $editor.draft.splashPath, folders: false, prompt: "Found automatically")
            }
        }
        .formStyle(.grouped)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func file(_ title: String, _ path: Binding<String>, folders: Bool, prompt: String = "None") -> some View {
        HStack {
            TextField(title, text: path, prompt: Text(prompt))
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = folders
                panel.showsHiddenFiles = true
                panel.resolvesAliases = false
                if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
            }
        }
    }
}

final class SettingsWindow {
    let editor = SettingsEditor()
    private var window: NSWindow?

    init(onSave: @escaping (Settings) -> Void) {
        editor.onSave = onSave
        editor.onClose = { [weak self] in self?.window?.close() }
    }

    var isOpen: Bool { window?.isVisible == true || window?.isMiniaturized == true }

    func show(_ settings: Settings) {
        if isTest { print("SETTINGS"); fflush(stdout); return }
        if !isOpen { editor.load(settings) }
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(editor: editor)))
            window.title = "Splash Button Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        bringToFront()
    }

    func bringToFront() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
