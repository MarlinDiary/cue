import Foundation
import Network

/// One HTTP request as the connector reads it; header names lower-cased.
nonisolated struct HTTPRequest: Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// What the connector answers.
nonisolated struct HTTPResponse: Sendable {
    var status: Int
    var body = Data()
    var contentType = "text/plain; charset=utf-8"
    var headers: [String: String] = [:]

    static func text(_ status: Int, _ text: String, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, body: Data(text.utf8), headers: headers)
    }

    /// As it goes out: one response per connection, which then closes.
    var serialized: Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        if !body.isEmpty { head += "Content-Type: \(contentType)\r\n" }
        head += "Content-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 100: "Continue"
        case 200: "OK"
        case 202: "Accepted"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 413: "Content Too Large"
        case 431: "Request Header Fields Too Large"
        default: status < 400 ? "OK" : "Error"
        }
    }
}

/// A small HTTP/1.1 server on the loopback address only, where cloudflared hands on what comes through the tunnel: one
/// request per connection, its body by Content-Length or chunked, at most a megabyte.
nonisolated final class LoopbackHTTPServer: @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    let port: UInt16
    private let handler: Handler
    private let queue = DispatchQueue(label: "com.chenye.cue.connector.http")
    private var listener: NWListener?
    /// Told whether the listener came up: nil when it is ready, or what went wrong.
    var onState: (@Sendable (String?) -> Void)?

    init(port: UInt16, handler: @escaping Handler) {
        self.port = port
        self.handler = handler
    }

    /// Listens on the port, in place of a listener there was.
    func start() throws {
        stop()
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.onState?(nil)
            case .failed(let error):
                self?.onState?("\(error)")
                listener.cancel()
            case .waiting(let error): self?.onState?("waiting: \(error)")
            default: break
            }
        }
        let queue = queue, handler = handler
        listener.newConnectionHandler = { connection in
            HTTPExchange(connection: connection, queue: queue, handler: handler).start()
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}

/// One connection: the request read in as it comes, answered, and closed.
nonisolated private final class HTTPExchange: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let handler: LoopbackHTTPServer.Handler
    private var buffer = Data()
    private var head: (method: String, path: String, headers: [String: String], bodyStart: Int)?
    private var continued = false
    private var done = false

    static let maxHead = 64 * 1024
    static let maxBody = 1024 * 1024

    init(connection: NWConnection, queue: DispatchQueue, handler: @escaping LoopbackHTTPServer.Handler) {
        self.connection = connection
        self.queue = queue
        self.handler = handler
    }

    func start() {
        connection.start(queue: queue)
        // A connection that never finishes its request isn't kept for ever.
        queue.asyncAfter(deadline: .now() + 120) { [self] in
            if !done { close() }
        }
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, isComplete, error in
            guard !done else { return }
            if let data, !data.isEmpty { buffer.append(data) }
            switch step() {
            case .needMore:
                if isComplete || error != nil { close() } else { receive() }
            case .answer(let response):
                send(response)
            case .request(let request):
                let handler = handler
                Task {
                    let response = await handler(request)
                    self.queue.async { self.send(response) }
                }
            }
        }
    }

    private enum Step {
        case needMore
        case answer(HTTPResponse)
        case request(HTTPRequest)
    }

    private func step() -> Step {
        if head == nil {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                return buffer.count > Self.maxHead ? .answer(.text(431, "Request header too large\n")) : .needMore
            }
            guard let text = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else {
                return .answer(.text(400, "Bad request\n"))
            }
            var lines = text.components(separatedBy: "\r\n")
            let requestLine = lines.removeFirst().split(separator: " ")
            guard requestLine.count == 3 else { return .answer(.text(400, "Bad request line\n")) }
            var headers: [String: String] = [:]
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[name] = headers[name].map { "\($0), \(value)" } ?? value
            }
            head = (String(requestLine[0]), String(requestLine[1]), headers, end.upperBound)
        }
        guard let head else { return .needMore }
        let received = buffer[head.bodyStart...]
        if head.headers["expect"]?.lowercased() == "100-continue", !continued, received.isEmpty {
            continued = true
            connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
        }
        let body: Data
        if head.headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            switch Self.dechunk(received) {
            case .incomplete:
                return received.count > Self.maxBody + Self.maxHead ? .answer(.text(413, "Request body too large\n"))
                    : .needMore
            case .invalid:
                return .answer(.text(400, "Bad chunked body\n"))
            case .complete(let data):
                guard data.count <= Self.maxBody else { return .answer(.text(413, "Request body too large\n")) }
                body = data
            }
        } else {
            guard let length = Int(head.headers["content-length"] ?? "0"), length >= 0 else {
                return .answer(.text(400, "Bad Content-Length\n"))
            }
            guard length <= Self.maxBody else { return .answer(.text(413, "Request body too large\n")) }
            guard received.count >= length else { return .needMore }
            body = Data(received.prefix(length))
        }
        return .request(HTTPRequest(method: head.method, path: head.path, headers: head.headers, body: body))
    }

    private enum Dechunked {
        case incomplete, invalid
        case complete(Data)
    }

    private static func dechunk(_ data: Data) -> Dechunked {
        let lineEnd = Data("\r\n".utf8)
        var body = Data()
        var index = data.startIndex
        while true {
            guard let end = data.range(of: lineEnd, in: index..<data.endIndex) else { return .incomplete }
            guard let line = String(data: data[index..<end.lowerBound], encoding: .ascii),
                  let size = Int(line.split(separator: ";").first.map(String.init)?
                    .trimmingCharacters(in: .whitespaces) ?? "", radix: 16),
                  // One larger than any body may be isn't waited for: near the largest number there is, the sum below
                  // ended the app (found 2026-12-22).
                  (0...maxBody).contains(size) else { return .invalid }
            index = end.upperBound
            if size == 0 {
                // Any trailers end with an empty line.
                if data[index...].starts(with: lineEnd) { return .complete(body) }
                return data.range(of: Data("\r\n\r\n".utf8), in: index..<data.endIndex) == nil ? .incomplete
                    : .complete(body)
            }
            guard data.distance(from: index, to: data.endIndex) >= size + 2 else { return .incomplete }
            let chunkEnd = data.index(index, offsetBy: size)
            body.append(data[index..<chunkEnd])
            guard data[chunkEnd...].starts(with: lineEnd) else { return .invalid }
            index = data.index(chunkEnd, offsetBy: 2)
            if body.count > maxBody { return .complete(body) }
        }
    }

    private func send(_ response: HTTPResponse) {
        guard !done else { return }
        done = true
        connection.send(content: response.serialized, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [connection] _ in connection.cancel() })
    }

    private func close() {
        done = true
        connection.cancel()
    }
}
