import Foundation

@MainActor
final class RokuTVClient: ObservableObject, TVRemoteClient {
    @Published private(set) var device: TVDevice
    @Published private(set) var status: ConnectionStatus = .idle
    @Published private(set) var volume: Int = 10
    @Published private(set) var isMuted = false
    @Published private(set) var isPoweredOn = true
    @Published private(set) var currentAppName = ""
    @Published private(set) var apps: [TVAppItem] = TVAppItem.rokuPresets
    @Published private(set) var inputs: [TVInput] = [
        TVInput(id: "InputTuner", name: "TV"),
        TVInput(id: "InputHDMI1", name: "HDMI 1"),
        TVInput(id: "InputHDMI2", name: "HDMI 2"),
        TVInput(id: "InputHDMI3", name: "HDMI 3"),
        TVInput(id: "InputHDMI4", name: "HDMI 4"),
        TVInput(id: "InputAV1", name: "AV")
    ]
    @Published private(set) var lastCommand = ""
    @Published private(set) var supportsPrivateListening = false
    @Published private(set) var isPrivateListening = false
    @Published private(set) var privateListeningStatus = ""

    private var privateListening: RokuPrivateListening?

    var privateListeningSupport: PrivateListeningSupport {
        supportsPrivateListening ? .available : .unavailable(PrivateListeningSupport.unsupportedBrandMessage(for: .roku))
    }

    init(device: TVDevice) {
        self.device = device
    }

    func connect() async {
        status = .connecting
        do {
            try await refreshDeviceInfo(required: true)
            status = .connected
            lastCommand = "Connected"
            await refreshState()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        stopPrivateListening()
        if status == .connected || status.isBusy {
            status = .disconnected
        }
    }

    func togglePrivateListening() async {
        if isPrivateListening {
            stopPrivateListening()
            lastCommand = "Stopped private listening"
            return
        }
        guard supportsPrivateListening else {
            privateListeningStatus = PrivateListeningSupport.unsupportedBrandMessage(for: .roku)
            lastCommand = privateListeningStatus
            return
        }
        let session = RokuPrivateListening(host: device.host)
        session.onStatus = { [weak self] status in
            self?.privateListeningStatus = status
        }
        privateListening = session
        privateListeningStatus = "Starting private listening…"
        do {
            try await session.start()
            isPrivateListening = session.isListening
            lastCommand = "Private listening"
        } catch {
            session.stop()
            privateListening = nil
            isPrivateListening = false
            privateListeningStatus = error.localizedDescription
            lastCommand = error.localizedDescription
        }
    }

    private func stopPrivateListening() {
        privateListening?.stop()
        privateListening = nil
        isPrivateListening = false
        if privateListeningStatus == "Listening on this phone" || privateListeningStatus.hasPrefix("Starting") {
            privateListeningStatus = ""
        }
    }

    func send(_ command: RemoteCommand) async {
        lastCommand = command.title
        do {
            switch command {
            case .power:
                if isPoweredOn {
                    try await keypress("PowerOff")
                    isPoweredOn = false
                } else {
                    if let mac = device.macAddress {
                        WakeOnLAN.wake(macAddress: mac)
                    }
                    try await keypress("PowerOn")
                    isPoweredOn = true
                }
            case .powerOff:
                try await keypress("PowerOff")
                isPoweredOn = false
            case .powerOn:
                if let mac = device.macAddress {
                    WakeOnLAN.wake(macAddress: mac)
                }
                try await keypress("PowerOn")
                isPoweredOn = true
            case .volumeUp:
                try await keypress("VolumeUp")
                if !isMuted { volume = min(100, volume + 1) }
            case .volumeDown:
                try await keypress("VolumeDown")
                if !isMuted { volume = max(0, volume - 1) }
            case .mute:
                try await keypress("VolumeMute")
                isMuted.toggle()
            case .text(let value):
                for character in value {
                    try await keypress(literalKey(for: character))
                }
            case .enter:
                try await keypress("Enter")
            case .backspace:
                try await keypress("Backspace")
            case .launchApp(let id):
                try await launchApp(id)
            case .pointerMove(let dx, let dy):
                if abs(dx) > abs(dy) {
                    try await keypress(dx > 0 ? "Right" : "Left")
                } else if dy != 0 {
                    try await keypress(dy > 0 ? "Down" : "Up")
                }
            case .pointerClick:
                try await keypress("Select")
            case .input:
                try await keypress("InputHDMI1")
            default:
                if let key = rokuKey(for: command) {
                    try await keypress(key)
                }
            }
            if case .launchApp = command {
                await refreshActiveApp()
            }
        } catch {
            lastCommand = error.localizedDescription
        }
    }

    func refreshState() async {
        try? await refreshDeviceInfo(required: false)
        await refreshApps()
        await refreshActiveApp()
    }

    func switchInput(_ input: TVInput) async {
        lastCommand = input.name
        do {
            try await keypress(input.id)
            currentAppName = input.name
        } catch {
            lastCommand = error.localizedDescription
        }
    }

    private func refreshDeviceInfo(required: Bool) async throws {
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8060/query/device-info") else {
            throw LocalHTTPError.invalidResponse
        }
        do {
            let (data, response) = try await LocalHTTPClient.get(url, timeout: 3)
            try throwIfNeeded(response)
            guard let xml = String(data: data, encoding: .utf8) else {
                throw LocalHTTPError.invalidResponse
            }
            if let name = TVBrandDetector.xmlValue(xml, tag: "user-device-name")
                ?? TVBrandDetector.xmlValue(xml, tag: "friendly-device-name")
                ?? TVBrandDetector.xmlValue(xml, tag: "model-name") {
                device.name = name
            }
            if let mac = TVBrandDetector.xmlValue(xml, tag: "wifi-mac")
                ?? TVBrandDetector.xmlValue(xml, tag: "ethernet-mac") {
                device.macAddress = mac
            }
            if let power = TVBrandDetector.xmlValue(xml, tag: "power-mode") {
                isPoweredOn = power.localizedCaseInsensitiveContains("PowerOn")
            }
            if let listening = TVBrandDetector.xmlValue(xml, tag: "supports-private-listening") {
                supportsPrivateListening = listening.localizedCaseInsensitiveContains("true")
            }
        } catch {
            if required { throw error }
        }
    }

    private func refreshApps() async {
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8060/query/apps"),
              let (data, response) = try? await LocalHTTPClient.get(url, timeout: 3),
              (200..<300).contains(response.statusCode),
              let xml = String(data: data, encoding: .utf8) else {
            return
        }
        let mapped = parseApps(xml)
        if !mapped.isEmpty {
            apps = mapped
        }
    }

    private func refreshActiveApp() async {
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8060/query/active-app"),
              let (data, response) = try? await LocalHTTPClient.get(url, timeout: 2),
              (200..<300).contains(response.statusCode),
              let xml = String(data: data, encoding: .utf8) else {
            return
        }
        if let name = firstAppName(xml) {
            currentAppName = name
        }
    }

    private func launchApp(_ id: String) async throws {
        currentAppName = apps.first(where: { $0.id == id })?.name ?? id
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8060/launch/\(id)") else {
            throw LocalHTTPError.invalidResponse
        }
        let (_, response) = try await LocalHTTPClient.post(url, timeout: 3)
        try throwIfNeeded(response)
    }

    private func keypress(_ key: String) async throws {
        let encoded = encodedPathComponent(key)
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8060/keypress/\(encoded)") else {
            throw LocalHTTPError.invalidResponse
        }
        let (_, response) = try await LocalHTTPClient.post(url, timeout: 3)
        try throwIfNeeded(response)
    }

    private func throwIfNeeded(_ response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        if response.statusCode == 403 {
            throw LocalHTTPError.httpStatus(
                403,
                "The Roku blocked remote commands. On the Roku, open Settings → System → Advanced system settings → Control by mobile apps and choose Enabled."
            )
        }
        throw LocalHTTPError.httpStatus(response.statusCode, "")
    }

    private func rokuKey(for command: RemoteCommand) -> String? {
        switch command {
        case .channelUp: return "ChannelUp"
        case .channelDown: return "ChannelDown"
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .ok: return "Select"
        case .back: return "Back"
        case .home: return "Home"
        case .menu: return "Info"
        case .exit: return "Home"
        case .info: return "Info"
        case .play, .pause: return "Play"
        case .stop: return "Home"
        case .rewind: return "Rev"
        case .fastForward: return "Fwd"
        case .digit(let n) where (0...9).contains(n): return "Lit_\(n)"
        default: return nil
        }
    }

    private func literalKey(for character: Character) -> String {
        "Lit_\(character)"
    }

    private func encodedPathComponent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func parseApps(_ xml: String) -> [TVAppItem] {
        var items: [TVAppItem] = []
        var search = xml.startIndex
        while let start = xml.range(of: "<app ", range: search..<xml.endIndex),
              let end = xml.range(of: "</app>", range: start.upperBound..<xml.endIndex) {
            let chunk = String(xml[start.lowerBound..<end.upperBound])
            if let id = attribute(chunk, name: "id") {
                let name = chunk.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                items.append(TVAppItem(id: id, name: name.isEmpty ? id : name, symbolName: "app.fill"))
            }
            search = end.upperBound
        }
        return items
    }

    private func firstAppName(_ xml: String) -> String? {
        guard let start = xml.range(of: "<app"),
              let close = xml.range(of: ">", range: start.upperBound..<xml.endIndex),
              let end = xml.range(of: "</app>", range: close.upperBound..<xml.endIndex) else {
            return TVBrandDetector.xmlValue(xml, tag: "app")
        }
        let name = String(xml[close.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private func attribute(_ chunk: String, name: String) -> String? {
        let patterns = ["\(name)=\"", "\(name)='"]
        for pattern in patterns {
            guard let start = chunk.range(of: pattern) else { continue }
            let rest = chunk[start.upperBound...]
            let terminator: Character = pattern.hasSuffix("\"") ? "\"" : "'"
            if let end = rest.firstIndex(of: terminator) {
                return String(rest[..<end])
            }
        }
        return nil
    }
}
