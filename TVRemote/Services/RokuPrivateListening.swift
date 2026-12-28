import AVFoundation
import CryptoKit
import Darwin
import Foundation

@MainActor
final class RokuPrivateListening {
    private(set) var isListening = false
    var onStatus: ((String) -> Void)?

    private let host: String
    private var controlSocket: WebSocketClient?
    private var receiveTask: Task<Void, Never>?
    private var rtpSocket: Int32 = -1
    private var rtcpSocket: Int32 = -1
    private var rtpSource: DispatchSourceRead?
    private var rtcpSource: DispatchSourceRead?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var decoder: OpusAudioDecoder?
    private var requestID = 0
    private var authenticated = false
    private var streamRequested = false
    private var delayMicroseconds: UInt32 = 400_000
    private var sentDelay = false
    private var sentVersion = false
    private var receivedCrossDelay = false
    private var receivedNewClient = false
    private var remoteSSRC: UInt32 = 0
    private var localSSRC: UInt32 = UInt32.random(in: 1...UInt32.max)
    private var highestSequence: UInt16 = 0
    private var receivedPackets: UInt32 = 0
    private var keepalive: Task<Void, Never>?
    private var audioWaiter: CheckedContinuation<Void, Error>?
    private var receivedAudio = false
    private let queue = DispatchQueue(label: "tvremote.roku.audio")

    init(host: String) {
        self.host = host
    }

    func start() async throws {
        stop(sendGoodbye: false)
        guard NetworkInfo.wifiIPv4Address() != nil else {
            throw PrivateListeningError.missingLocalAddress
        }
        try openSockets()
        try startPlayback()
        onStatus?("Starting private listening…")

        guard let url = URL(string: "ws://\(NetworkInfo.urlHost(host)):8060/ecp-session") else {
            throw PrivateListeningError.televisionRejected
        }
        let controlSocket = WebSocketClient(url: url, subprotocol: "ecp-2", origin: "Android")
        self.controlSocket = controlSocket
        try await controlSocket.connect(timeout: 6)
        startReceiveLoop()

        do {
            try await waitForAudio()
        } catch {
            stop(sendGoodbye: true)
            throw error
        }
        isListening = true
        onStatus?("Listening on this phone")
    }

    func stop() {
        stop(sendGoodbye: true)
    }

    private func stop(sendGoodbye: Bool) {
        keepalive?.cancel()
        keepalive = nil
        if sendGoodbye {
            sendRTCP(Self.byePacket(ssrc: localSSRC))
        }
        receiveTask?.cancel()
        receiveTask = nil
        controlSocket?.close()
        controlSocket = nil
        audioWaiter?.resume(throwing: PrivateListeningError.timedOut)
        audioWaiter = nil
        closeSockets()
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        decoder = nil
        authenticated = false
        streamRequested = false
        sentDelay = false
        sentVersion = false
        receivedCrossDelay = false
        receivedNewClient = false
        receivedAudio = false
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func waitForAudio() async throws {
        if receivedAudio { return }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                if self.receivedAudio { return }
                try await withCheckedThrowingContinuation { continuation in
                    if self.receivedAudio {
                        continuation.resume()
                    } else {
                        self.audioWaiter = continuation
                    }
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 8_000_000_000)
                throw PrivateListeningError.timedOut
            }
            try await group.next()
            group.cancelAll()
        }
    }

    private func startReceiveLoop() {
        receiveTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    let text = try await self.controlSocket?.receive() ?? ""
                    await self.handleControlMessage(text)
                } catch {
                    if self.isListening || self.audioWaiter != nil {
                        self.fail(PrivateListeningError.televisionRejected)
                    }
                    return
                }
            }
        }
    }

    private func handleControlMessage(_ text: String) async {
        guard let data = text.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        if let challenge = message["param-challenge"] as? String {
            await send([
                "request": "authenticate",
                "param-response": Self.authResponse(for: challenge),
                "param-client-friendly-name": "Free TV Remote",
                "param-has-microphone": "false",
                "param-microphone-sample-rates": "16000"
            ])
            return
        }
        if message["response"] as? String == "authenticate", Self.statusCode(message) == 200 {
            authenticated = true
            await requestStream()
            return
        }
        if message["response"] as? String == "set-audio-output" {
            if Self.statusCode(message) == 200 {
                streamRequested = true
                sendHandshakePackets()
            } else {
                fail(PrivateListeningError.televisionRejected)
            }
        }
    }

    private func requestStream() async {
        guard let localAddress = NetworkInfo.wifiIPv4Address() else {
            fail(PrivateListeningError.missingLocalAddress)
            return
        }
        await send([
            "request": "set-audio-output",
            "param-audio-output": "datagram",
            "param-devname": "\(localAddress):6970:400:960"
        ])
    }

    private func send(_ body: [String: String]) async {
        requestID += 1
        var payload = body
        payload["request-id"] = String(requestID)
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        try? await controlSocket?.send(text)
    }

    private func openSockets() throws {
        rtpSocket = try Self.bindUDP(port: 6970)
        rtcpSocket = try Self.bindUDP(port: 6971)
        rtpSource = makeSource(socket: rtpSocket) { [weak self] data, _ in
            Task { @MainActor in self?.handleRTP(data) }
        }
        rtcpSource = makeSource(socket: rtcpSocket) { [weak self] data, _ in
            Task { @MainActor in self?.handleRTCP(data) }
        }
    }

    private func makeSource(socket: Int32, handler: @escaping (Data, sockaddr_in) -> Void) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
        source.setEventHandler {
            while true {
                var address = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                var buffer = [UInt8](repeating: 0, count: 2_048)
                let count = withUnsafeMutablePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        recvfrom(socket, &buffer, buffer.count, 0, sockaddrPointer, &length)
                    }
                }
                guard count > 0 else { return }
                handler(Data(buffer.prefix(count)), address)
            }
        }
        source.resume()
        return source
    }

    private func closeSockets() {
        rtpSource?.cancel()
        rtcpSource?.cancel()
        rtpSource = nil
        rtcpSource = nil
        if rtpSocket >= 0 { close(rtpSocket) }
        if rtcpSocket >= 0 { close(rtcpSocket) }
        rtpSocket = -1
        rtcpSocket = -1
    }

    private func startPlayback() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback, options: [])
        try session.setActive(true)
        let decoder = try OpusAudioDecoder()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        ))
        try engine.start()
        player.play()
        self.decoder = decoder
        self.engine = engine
        self.player = player
    }

    private func handleRTP(_ data: Data) {
        if data.count > 1, (200...204).contains(data[1]) {
            handleRTCP(data)
            return
        }
        guard let payload = Self.rtpPayload(data) else { return }
        receivedPackets &+= 1
        highestSequence = Self.sequence(data)
        if remoteSSRC == 0 {
            remoteSSRC = Self.ssrc(data)
        }
        guard let buffer = decoder?.decode(payload) else { return }
        player?.scheduleBuffer(buffer, completionHandler: nil)
        receivedAudio = true
        if audioWaiter != nil {
            audioWaiter?.resume()
            audioWaiter = nil
        }
    }

    private func handleRTCP(_ data: Data) {
        var offset = 0
        while offset + 8 <= data.count {
            let lengthWords = Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            let packetLength = (lengthWords + 1) * 4
            guard packetLength >= 8, offset + packetLength <= data.count else { break }
            let packetType = data[offset + 1]
            if packetType == 204, packetLength >= 16 {
                let name = String(bytes: data[offset + 12..<offset + 16], encoding: .ascii) ?? ""
                if name == "NCLI" {
                    receivedNewClient = true
                } else if name == "XDLY", packetLength >= 20 {
                    let reported = Self.uint32(data, offset + 16)
                    receivedCrossDelay = true
                    if reported != delayMicroseconds {
                        delayMicroseconds = reported
                        sentDelay = false
                    }
                }
                sendHandshakePackets()
            }
            offset += packetLength
        }
    }

    private func sendHandshakePackets() {
        guard streamRequested else { return }
        if !sentDelay {
            sendRTCP(Self.appPacket(name: "VDLY", ssrc: 0, payload: Self.bytes(delayMicroseconds)))
            sentDelay = true
        } else if receivedCrossDelay && !sentVersion {
            sendRTCP(Self.appPacket(name: "CVER", ssrc: 0, payload: Data("0002".utf8)))
            sentVersion = true
            startKeepalive()
        }
    }

    private func startKeepalive() {
        keepalive?.cancel()
        keepalive = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.sendRTCP(Self.receiverReport(ssrc: self.localSSRC, remoteSSRC: self.remoteSSRC, sequence: self.highestSequence, packets: self.receivedPackets))
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func sendRTCP(_ packet: Data) {
        guard rtpSocket >= 0 else { return }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(5150).bigEndian
        inet_pton(AF_INET, host, &address.sin_addr)
        packet.withUnsafeBytes { raw in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    _ = sendto(rtpSocket, raw.baseAddress, packet.count, 0, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func fail(_ error: PrivateListeningError) {
        audioWaiter?.resume(throwing: error)
        audioWaiter = nil
        onStatus?(error.localizedDescription)
        stop(sendGoodbye: true)
    }

    private static func bindUDP(port: UInt16) throws -> Int32 {
        let socketFD = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketFD >= 0 else { throw PrivateListeningError.socketFailed }
        var reuse: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_ANY)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(socketFD, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(socketFD)
            throw PrivateListeningError.socketFailed
        }
        let flags = fcntl(socketFD, F_GETFL, 0)
        _ = fcntl(socketFD, F_SETFL, flags | O_NONBLOCK)
        return socketFD
    }

    private static func authResponse(for challenge: String) -> String {
        let key = "95E610D0-7C29-44EF-FB0F-97F1FCE4C297"
        let transformed = String(key.map { character -> Character in
            guard let value = character.hexDigitValue else { return character }
            let inverted = (15 - value + 9) & 15
            return Character(String(inverted, radix: 16, uppercase: true))
        })
        let digest = Insecure.SHA1.hash(data: Data(challenge.utf8) + Data(transformed.utf8))
        return Data(digest).base64EncodedString()
    }

    private static func statusCode(_ message: [String: Any]) -> Int {
        if let value = message["status"] as? Int { return value }
        if let value = message["status"] as? String { return Int(value) ?? 0 }
        return 0
    }

    private static func rtpPayload(_ data: Data) -> Data? {
        guard data.count > 12 else { return nil }
        let cc = Int(data[0] & 0x0F)
        var offset = 12 + cc * 4
        let hasExtension = data[0] & 0x10 != 0
        if hasExtension {
            guard data.count >= offset + 4 else { return nil }
            let words = Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            offset += 4 + words * 4
        }
        var end = data.count
        if data[0] & 0x20 != 0, let padding = data.last, padding > 0 {
            end -= Int(padding)
        }
        guard offset < end else { return nil }
        return data.subdata(in: offset..<end)
    }

    private static func sequence(_ data: Data) -> UInt16 {
        UInt16(data[2]) << 8 | UInt16(data[3])
    }

    private static func ssrc(_ data: Data) -> UInt32 {
        uint32(data, 8)
    }

    private static func uint32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16 | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
    }

    private static func bytes(_ value: UInt32) -> Data {
        var big = value.bigEndian
        return Data(bytes: &big, count: 4)
    }

    private static func appPacket(name: String, ssrc: UInt32, payload: Data) -> Data {
        var packet = Data([0x80, 204, 0, 0])
        packet.append(bytes(ssrc))
        packet.append(Data(name.utf8))
        packet.append(payload)
        let words = UInt16(packet.count / 4 - 1).bigEndian
        packet[2] = UInt8(words >> 8)
        packet[3] = UInt8(words & 0xFF)
        return packet
    }

    private static func receiverReport(ssrc: UInt32, remoteSSRC: UInt32, sequence: UInt16, packets: UInt32) -> Data {
        var packet = Data([0x81, 201, 0, 7])
        packet.append(bytes(ssrc))
        packet.append(bytes(remoteSSRC))
        packet.append(contentsOf: [0, 0, 0, 0])
        packet.append(contentsOf: [UInt8(sequence >> 8), UInt8(sequence & 0xFF), 0, 0])
        packet.append(bytes(packets))
        packet.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0])
        return packet
    }

    private static func byePacket(ssrc: UInt32) -> Data {
        var packet = Data([0x81, 203, 0, 1])
        packet.append(bytes(ssrc))
        return packet
    }
}
