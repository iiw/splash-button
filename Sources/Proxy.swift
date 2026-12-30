// Takes requests from other programs on a local port, so that the app can load the model a request
// names before Splash sees it. Requests and streamed answers pass through unchanged.
// Everything runs on the main queue.
import Foundation
import Network

func jsonData(_ object: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
}

/// One request: a connection from the client and, once the model is ready, one to Splash.
final class Exchange {
    static let maxHead = 64 * 1024
    static let maxBody = 160 * 1024 * 1024

    let client: NWConnection
    var upstream: NWConnection?
    var buffer = Data()
    var method = "", target = ""
    var headers: [(name: String, value: String)] = []
    var body = Data()
    var isActive = false             // handed to Splash
    var answered = false             // the client has been sent something
    var closed = false
    let allowedHosts: () -> Set<String>
    let onRequest: (Exchange) -> Void
    let onClose: (Exchange) -> Void

    init(_ client: NWConnection, allowedHosts: @escaping () -> Set<String>, onRequest: @escaping (Exchange) -> Void, onClose: @escaping (Exchange) -> Void) {
        self.client = client
        self.allowedHosts = allowedHosts
        self.onRequest = onRequest
        self.onClose = onClose
    }

    var path: String { String(target.prefix { $0 != "?" }) }

    func header(_ name: String) -> String? {
        headers.first { $0.name.lowercased() == name }?.value
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        client.start(queue: .main)
        readHead()
    }

    // MARK: Reading the request

    private func read(_ next: @escaping () -> Void) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            if let data { self.buffer.append(data) }
            if error != nil || (done && (data?.isEmpty ?? true)) { self.close(); return }
            next()
        }
    }

    private func readHead() {
        read { [weak self] in
            guard let self else { return }
            guard let end = self.buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if self.buffer.count > Self.maxHead { self.fail(431, "request headers are too large") } else { self.readHead() }
                return
            }
            let head = String(data: self.buffer[..<end.lowerBound], encoding: .isoLatin1) ?? ""
            self.buffer = Data(self.buffer[end.upperBound...])
            let lines = head.components(separatedBy: "\r\n")
            let first = lines[0].split(separator: " ")
            guard first.count == 3 else { self.fail(400, "malformed request"); return }
            self.method = String(first[0])
            self.target = String(first[1])
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                self.headers.append((String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
            }
            // Local callers only: a web page from elsewhere must not run models here.
            // The user may allow more host names, but never the pages of such a host.
            let host = self.header("host") ?? ""
            guard Self.isLoopback(host) || self.allowedHosts().contains(Self.hostName(host)) else { self.fail(403, "host is not allowed"); return }
            if let origin = self.header("origin"), !Self.isAllowedOrigin(origin) { self.fail(403, "origin is not allowed"); return }
            if self.header("expect")?.lowercased() == "100-continue" {
                self.client.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
            self.readBody()
        }
    }

    /// The name in a Host header, without the port.
    static func hostName(_ host: String) -> String {
        host.lowercased().split(separator: ":").first.map(String.init) ?? ""
    }

    static func isLoopback(_ host: String) -> Bool {
        ["127.0.0.1", "localhost"].contains(hostName(host))
    }

    /// Local web pages, and apps and browser extensions with a scheme of their own. Not `null`:
    /// any web page can send that, with a hidden form for one.
    static func isAllowedOrigin(_ origin: String) -> Bool {
        guard let url = URL(string: origin), let scheme = url.scheme?.lowercased() else { return false }
        return !["http", "https"].contains(scheme) || isLoopback(url.host ?? "")
    }

    private func readBody() {
        if header("transfer-encoding")?.lowercased().contains("chunked") == true {
            if buffer.suffix(5) == Data("0\r\n\r\n".utf8), let decoded = Self.dechunk(buffer) { body = decoded; finish(); return }
        } else {
            let length = Int(header("content-length") ?? "0") ?? -1
            guard length >= 0 else { fail(400, "bad content-length"); return }
            guard length <= Self.maxBody else { fail(413, "request is too large"); return }
            if buffer.count >= length { body = Data(buffer.prefix(length)); finish(); return }
        }
        guard buffer.count <= Self.maxBody else { fail(413, "request is too large"); return }
        read { [weak self] in self?.readBody() }
    }

    static func dechunk(_ data: Data) -> Data? {
        var out = Data(), at = data.startIndex
        while let eol = data.range(of: Data("\r\n".utf8), in: at..<data.endIndex) {
            let size = String(data: data[at..<eol.lowerBound], encoding: .ascii)?.split(separator: ";").first
            guard let size, let n = Int(size.trimmingCharacters(in: .whitespaces), radix: 16), n >= 0 else { return nil }
            if n == 0 { return out }
            guard data.endIndex - eol.upperBound >= n + 2 else { return nil }
            let end = eol.upperBound + n
            out.append(data[eol.upperBound..<end])
            at = end + 2
        }
        return nil
    }

    private func finish() {
        buffer = Data()
        watchClient()
        onRequest(self)
    }

    /// The client hung up, say with its stop button: give up the wait and the answer.
    private func watchClient() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, done, error in
            guard let self, !self.closed else { return }
            if done || error != nil { self.close() } else { self.watchClient() }
        }
    }

    // MARK: Answering

    func respond(_ status: Int, _ object: Any, extra: String = "") {
        guard !closed, !answered else { return }
        answered = true
        let data = jsonData(object)
        let text = HTTPURLResponse.localizedString(forStatusCode: status)
        var out = Data("HTTP/1.1 \(status) \(text)\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\(extra)\r\n".utf8)
        if method != "HEAD" { out.append(data) }
        client.send(content: out, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in self?.close() })
    }

    func fail(_ status: Int, _ message: String, code: String = "splash_button") {
        respond(status, ["error": ["message": message, "type": status < 500 ? "invalid_request_error" : "server_error", "code": code]],
                extra: "x-should-retry: false\r\n")
    }

    /// Hands the request to Splash and returns the answer as it comes.
    func forward(to port: Int) {
        guard !closed, !answered else { return }
        let dropped: Set<String> = ["host", "connection", "keep-alive", "proxy-connection", "content-length", "transfer-encoding", "expect"]
        var head = "\(method) \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n"
        for h in headers where !dropped.contains(h.name.lowercased()) { head += "\(h.name): \(h.value)\r\n" }
        if !body.isEmpty || method == "POST" { head += "Content-Length: \(body.count)\r\n" }
        var request = (head + "\r\n").data(using: .isoLatin1) ?? Data()
        request.append(body)
        body = Data()

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let up = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: NWParameters(tls: nil, tcp: tcp))
        upstream = up
        up.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                up.send(content: request, completion: .contentProcessed { _ in })
                self.pipe(up)
            case .waiting, .failed:
                if self.answered { self.close() } else { self.fail(502, "no model is running") }
            default: break
            }
        }
        up.start(queue: .main)
    }

    private func pipe(_ up: NWConnection) {
        up.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            let last = done || error != nil
            if let data, !data.isEmpty {
                self.answered = true
                self.client.send(content: data, completion: .contentProcessed { [weak self] failure in
                    guard let self, !self.closed else { return }
                    if failure != nil { self.close() } else if last { self.end() } else { self.pipe(up) }
                })
            } else if last {
                if self.answered { self.end() } else { self.fail(502, "splash closed the connection without an answer") }
            } else {
                self.pipe(up)
            }
        }
    }

    private func end() {
        client.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in self?.close() })
    }

    func close() {
        guard !closed else { return }
        closed = true
        upstream?.cancel()
        client.cancel()
        onClose(self)
    }
}

/// Listens on the port and holds the open requests.
final class Proxy {
    private var listener: NWListener?
    private var open: [ObjectIdentifier: Exchange] = [:]

    /// Starts listening, in place of an earlier port if there was one. Open requests go on.
    /// `allowedHosts` is asked for every request: the host names accepted besides the local ones.
    func start(port: Int, allowedHosts: @escaping () -> Set<String>, onRequest: @escaping (Exchange) -> Void, onClose: @escaping (Exchange) -> Void, onFailure: @escaping (String) -> Void) {
        stop()
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!)
        guard let listener = try? NWListener(using: parameters) else { onFailure("cannot open port \(port)"); return }
        self.listener = listener
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state { onFailure(error.localizedDescription) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            let exchange = Exchange(connection, allowedHosts: allowedHosts, onRequest: onRequest) { [weak self] closed in
                self?.open[ObjectIdentifier(closed)] = nil
                onClose(closed)
            }
            self.open[ObjectIdentifier(exchange)] = exchange
            exchange.start()
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
    }
}
