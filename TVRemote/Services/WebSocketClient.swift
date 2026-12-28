import Foundation
import Network
import CryptoKit

enum WebSocketError: LocalizedError {
    case invalidURL
    case handshakeFailed
    case closed
    case notConnected
    case timeout
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "The TV address is invalid."
        case .handshakeFailed: return "Could not open a WebSocket to the TV."
        case .closed: return "The TV closed the connection."
        case .notConnected: return "Not connected to the TV."
        case .timeout: return "The TV did not respond in time."
        case .transport(let message): return message
        }
    }
}

/// Minimal WebSocket client that omits the Origin header, which LG webOS TVs reject.
final class WebSocketClient: @unchecked Sendable {
    private let url: URL
    private let subprotocol: String?
    private let origin: String?
    private let queue = DispatchQueue(label: "tvremote.websocket")
    private var connection: NWConnection?
    private var buffer = Data()
    private var handshakeFinished = false
    private var isClosed = false
    private var pendingText: [String] = []
    private var textWaiters: [CheckedContinuation<String, Error>] = []
    private var connectWaiter: CheckedContinuation<Void, Error>?

    var urlIsSecure: Bool {
        url.scheme?.lowercased() == "wss"
    }

    init(url: URL, subprotocol: String? = nil, origin: String? = nil) {
        self.url = url
        self.subprotocol = subprotocol
        self.origin = origin
    }

    func connect(timeout: TimeInterval = 8) async throws {
        guard let host = url.host, let scheme = url.scheme?.lowercased() else {
            throw WebSocketError.invalidURL
        }
        let port = UInt16(url.port ?? (scheme == "wss" ? 443 : 80))
        let parameters = makeParameters(secure: scheme == "wss")
        let connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!,
            using: parameters
        )
        self.connection = connection

        let handshake = Task {
            try await self.startAndHandshake(connection)
        }
        let timer = Task {
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !self.handshakeFinished {
                self.close()
            }
        }
        do {
            try await handshake.value
            timer.cancel()
        } catch {
            timer.cancel()
            self.close()
            handshake.cancel()
            throw error
        }
        if isClosed && !handshakeFinished {
            throw WebSocketError.timeout
        }
    }

    func send(_ text: String) async throws {
        guard handshakeFinished, !isClosed, let connection else {
            throw WebSocketError.notConnected
        }
        let frame = encodeTextFrame(text)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: WebSocketError.transport(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.isClosed {
                    continuation.resume(throwing: WebSocketError.closed)
                    return
                }
                if !self.pendingText.isEmpty {
                    continuation.resume(returning: self.pendingText.removeFirst())
                    return
                }
                self.textWaiters.append(continuation)
            }
        }
    }

    func close() {
        queue.async {
            self.failAll(WebSocketError.closed)
            self.connection?.cancel()
            self.connection = nil
        }
    }

    private func startAndHandshake(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                self.connectWaiter = continuation
                connection.stateUpdateHandler = { [weak self] state in
                    self?.handleState(state)
                }
                connection.start(queue: self.queue)
            }
        }
        try await sendHandshake()
        try await waitForHandshakeResponse()
        handshakeFinished = true
        receiveLoop()
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .ready:
            if let waiter = connectWaiter {
                connectWaiter = nil
                waiter.resume()
            }
        case .failed(let error):
            failAll(WebSocketError.transport(error.localizedDescription))
        case .cancelled:
            failAll(WebSocketError.closed)
        default:
            break
        }
    }

    private func sendHandshake() async throws {
        guard let connection else { throw WebSocketError.notConnected }
        var keyBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, keyBytes.count, &keyBytes)
        let key = Data(keyBytes).base64EncodedString()
        let path = url.path.isEmpty ? "/" : url.path
        let query = url.query.map { "?\($0)" } ?? ""
        let rawHost = url.host ?? ""
        let host = rawHost.contains(":") ? "[\(rawHost)]" : rawHost
        let port = url.port ?? ((url.scheme == "wss") ? 443 : 80)
        var request = """
        GET \(path)\(query) HTTP/1.1\r
        Host: \(host):\(port)\r
        Upgrade: websocket\r
        Connection: Upgrade\r
        Sec-WebSocket-Key: \(key)\r
        Sec-WebSocket-Version: 13\r

        """
        if let subprotocol, !subprotocol.isEmpty {
            request += "Sec-WebSocket-Protocol: \(subprotocol)\r\n"
        }
        if let origin, !origin.isEmpty {
            request += "Origin: \(origin)\r\n"
        }
        request += "\r\n"
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: WebSocketError.transport(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
        expectedAccept = Self.acceptValue(for: key)
    }

    private var expectedAccept: String?

    private func waitForHandshakeResponse() async throws {
        while true {
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: 0..<range.lowerBound)
                buffer.removeSubrange(0..<range.upperBound)
                guard let header = String(data: headerData, encoding: .utf8) else {
                    throw WebSocketError.handshakeFailed
                }
                let statusOK = header.contains("101")
                let acceptOK = expectedAccept.map { header.lowercased().contains($0.lowercased()) } ?? true
                guard statusOK && acceptOK else { throw WebSocketError.handshakeFailed }
                return
            }
            try await readMore()
        }
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.drainFrames()
            }
            if let error {
                self.failAll(WebSocketError.transport(error.localizedDescription))
                return
            }
            if isComplete {
                self.failAll(WebSocketError.closed)
                return
            }
            if !self.isClosed {
                self.receiveLoop()
            }
        }
    }

    private func drainFrames() {
        while true {
            guard let frame = decodeFrame(from: buffer) else { return }
            buffer.removeSubrange(0..<frame.consumed)
            switch frame.opcode {
            case 0x1, 0x2:
                if let text = String(data: frame.payload, encoding: .utf8) {
                    deliver(text)
                }
            case 0x8:
                failAll(WebSocketError.closed)
                connection?.cancel()
                return
            case 0x9:
                sendRaw(encodeFrame(opcode: 0xA, payload: frame.payload))
            default:
                break
            }
        }
    }

    private func deliver(_ text: String) {
        if !textWaiters.isEmpty {
            let waiter = textWaiters.removeFirst()
            waiter.resume(returning: text)
        } else {
            pendingText.append(text)
        }
    }

    private func readMore() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: WebSocketError.transport(error.localizedDescription))
                    return
                }
                if let data {
                    self.queue.async {
                        self.buffer.append(data)
                        continuation.resume()
                    }
                    return
                }
                if isComplete {
                    continuation.resume(throwing: WebSocketError.closed)
                    return
                }
                continuation.resume(throwing: WebSocketError.handshakeFailed)
            }
        }
    }

    private func failAll(_ error: Error) {
        isClosed = true
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.resume(throwing: error)
        }
        let waiters = textWaiters
        textWaiters.removeAll()
        waiters.forEach { $0.resume(throwing: error) }
    }

    private func makeParameters(secure: Bool) -> NWParameters {
        if secure {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_verify_block(
                tls.securityProtocolOptions,
                { _, _, complete in
                    complete(true)
                },
                queue
            )
            return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        }
        return .tcp
    }

    private func encodeTextFrame(_ text: String) -> Data {
        encodeFrame(opcode: 0x1, payload: Data(text.utf8))
    }

    private func encodeFrame(opcode: UInt8, payload: Data) -> Data {
        var frame = Data()
        frame.append(0x80 | opcode)
        let length = payload.count
        if length < 126 {
            frame.append(0x80 | UInt8(length))
        } else if length <= 0xFFFF {
            frame.append(0x80 | 126)
            frame.append(UInt8((length >> 8) & 0xFF))
            frame.append(UInt8(length & 0xFF))
        } else {
            frame.append(0x80 | 127)
            for shift in [56, 48, 40, 32, 24, 16, 8, 0] {
                frame.append(UInt8((length >> shift) & 0xFF))
            }
        }
        var mask = [UInt8](repeating: 0, count: 4)
        _ = SecRandomCopyBytes(kSecRandomDefault, 4, &mask)
        frame.append(contentsOf: mask)
        var masked = Data(count: payload.count)
        for i in 0..<payload.count {
            masked[i] = payload[i] ^ mask[i % 4]
        }
        frame.append(masked)
        return frame
    }

    private func sendRaw(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    private struct Frame {
        var opcode: UInt8
        var payload: Data
        var consumed: Int
    }

    private func decodeFrame(from data: Data) -> Frame? {
        guard data.count >= 2 else { return nil }
        let bytes = [UInt8](data)
        let opcode = bytes[0] & 0x0F
        let masked = (bytes[1] & 0x80) != 0
        var payloadLength = Int(bytes[1] & 0x7F)
        var offset = 2
        if payloadLength == 126 {
            guard data.count >= 4 else { return nil }
            payloadLength = (Int(bytes[2]) << 8) | Int(bytes[3])
            offset = 4
        } else if payloadLength == 127 {
            guard data.count >= 10 else { return nil }
            payloadLength = 0
            for i in 0..<8 {
                payloadLength = (payloadLength << 8) | Int(bytes[2 + i])
            }
            offset = 10
        }
        var mask = [UInt8](repeating: 0, count: 4)
        if masked {
            guard data.count >= offset + 4 else { return nil }
            mask = Array(bytes[offset..<(offset + 4)])
            offset += 4
        }
        guard data.count >= offset + payloadLength else { return nil }
        var payload = Data(bytes[offset..<(offset + payloadLength)])
        if masked {
            for i in 0..<payload.count {
                payload[i] ^= mask[i % 4]
            }
        }
        return Frame(opcode: opcode, payload: payload, consumed: offset + payloadLength)
    }

    private static func acceptValue(for key: String) -> String {
        let magic = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        return Data(digest).base64EncodedString()
    }
}
