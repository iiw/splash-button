// Requests from other programs: each waits until the model it names is loaded, one model at a time.
import Foundation

extension AppDelegate {
    func startSwitching() {
        guard settings.switcherEnabled else { proxy.stop(); return }
        proxy.start(port: settings.switcherPort,
                    allowedHosts: { [weak self] in self?.settings.allowedHosts ?? [] },
                    onRequest: { [weak self] in self?.route($0) },
                    onClose: { [weak self] in self?.finished($0) },
                    onFailure: { [port = settings.switcherPort] in notify("Loading models on request is off, port \(port): \($0)") })
    }

    /// The model list is ours; everything else goes to Splash, once the right model is loaded.
    func route(_ exchange: Exchange) {
        if exchange.method == "GET", ["/v1/models", "/models"].contains(exchange.path) { listModels(exchange); return }
        guard exchange.method == "POST" else { pass(exchange); return }
        let body = exchange.body
        DispatchQueue.global(qos: .userInitiated).async {
            let id = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["model"] as? String
            DispatchQueue.main.async {
                guard !exchange.closed else { return }
                guard let model = self.settings.models.first(where: { $0.modelID == id }) else { self.pass(exchange); return }
                guard model.isAvailable else { exchange.fail(503, "the files of \(model.modelID) are missing"); return }
                self.pending.append((model, exchange))
                self.pump()
            }
        }
    }

    /// Hands a request to whatever runs.
    private func pass(_ exchange: Exchange) {
        exchange.isActive = true
        active += 1
        exchange.forward(to: activePort)
    }

    func finished(_ exchange: Exchange) {
        pending.removeAll { $0.exchange === exchange }
        if exchange.isActive { exchange.isActive = false; active -= 1 }
        pump()
    }

    func failPending(_ message: String) {
        let waiting = pending
        pending = []
        for p in waiting { p.exchange.fail(503, message) }
    }

    /// Moves the queue on: lets through the requests for the loaded model, or changes the model for the first one.
    func pump() {
        guard !stopping, starting == nil, let first = pending.first else { return }
        let running = server()
        if running.isEmpty { start(first.model, openChat: false); return }
        if running.modelID == first.model.modelID {
            checkReady { ready in if ready { self.release(first.model) } }
            return
        }
        guard active == 0 else { return }   // the other model is still answering
        engineBusy { busy in                // perhaps to the chat page in a browser
            guard !busy, !self.stopping, self.starting == nil, self.active == 0, let first = self.pending.first else { return }
            let running = self.server()
            guard !running.isEmpty, running.modelID != first.model.modelID else { return }
            self.next = first.model
            self.nextOpensChat = false
            self.stop()
        }
    }

    private func release(_ model: Model) {
        guard !stopping, starting == nil else { return }
        while let first = pending.first, first.model.modelID == model.modelID {
            pending.removeFirst()
            pass(first.exchange)
        }
    }

    private func getJSON(_ path: String, _ done: @escaping ([String: Any]?) -> Void) {
        var request = URLRequest(url: serverURL(path))
        request.timeoutInterval = 3
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            DispatchQueue.main.async { done(object) }
        }.resume()
    }

    private func engineBusy(_ done: @escaping (Bool) -> Void) {
        getJSON("status") { status in
            let lanes = ((status?["state"] as? [String: Any])?["active_lanes"] as? NSNumber)?.intValue ?? 0
            done(lanes > 0)
        }
    }

    /// Splash describes only the loaded model (its context, inputs, reasoning levels). We keep what it says for later.
    func rememberModels(_ done: @escaping ([[String: Any]]) -> Void = { _ in }) {
        getJSON("v1/models") { answer in
            let live = answer?["data"] as? [[String: Any]] ?? []
            for entry in live { if let id = entry["id"] as? String { self.modelInfo[id] = entry } }
            if !live.isEmpty, let data = try? JSONSerialization.data(withJSONObject: self.modelInfo) {
                remembered?.set(data, forKey: "modelInfo")
            }
            done(live)
        }
    }

    /// All models from the settings, loaded or not.
    private func listModels(_ exchange: Exchange) {
        rememberModels { live in
            let models = self.settings.models.filter(\.isAvailable)
            var list = models.map { model -> [String: Any] in
                self.modelInfo[model.modelID] ?? ["id": model.modelID, "object": "model", "created": 0, "owned_by": "splash"]
            }
            list += live.filter { entry in !models.contains { $0.modelID == entry["id"] as? String } }
            exchange.respond(200, ["object": "list", "data": list])
        }
    }
}
