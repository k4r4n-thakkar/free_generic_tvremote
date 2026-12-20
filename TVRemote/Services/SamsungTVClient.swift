import Foundation

@MainActor
final class SamsungTVClient: ObservableObject, TVRemoteClient {
    @Published private(set) var device: TVDevice
    @Published private(set) var status: ConnectionStatus = .idle
    @Published private(set) var volume: Int = 10
    @Published private(set) var isMuted = false
    @Published private(set) var isPoweredOn = true
    @Published private(set) var currentAppName = ""
    @Published private(set) var apps: [TVAppItem] = TVAppItem.samsungPresets
    @Published private(set) var inputs: [TVInput] = [
        TVInput(id: "KEY_SOURCE", name: "Source"),
        TVInput(id: "KEY_HDMI", name: "HDMI")
    ]
    @Published private(set) var lastCommand = ""

    private var socket: WebSocketClient?
    private var receiveTask: Task<Void, Never>?
    private var pairingWaiter: CheckedContinuation<String?, Error>?
    private var pendingPairingToken: String?
    private var pendingPairingError: Error?
    private var pendingPairingCompleted = false
    private let remoteName = Data("Free TV Remote".utf8).base64EncodedString()

    init(device: TVDevice) {
        self.device = device
    }

    func connect() async {
        disconnect()
        status = .connecting
        pendingPairingToken = nil
        pendingPairingError = nil
        pendingPairingCompleted = false
        await refreshDeviceInfo()
        do {
            let socket = try await openControlSocket()
            self.socket = socket
            startReceiveLoop()
            status = .pairing
            let token = try await waitForPairing()
            if let token, !token.isEmpty {
                CredentialStore.shared.saveClientKey(token, for: device.host)
            }
            status = .connected
            lastCommand = "Connected"
            await refreshState()
        } catch {
            status = .failed(error.localizedDescription)
            disconnect()
        }
    }

    func disconnect() {
        receiveTask?.cancel()
        receiveTask = nil
        pairingWaiter?.resume(throwing: WebSocketError.closed)
        pairingWaiter = nil
        pendingPairingToken = nil
        pendingPairingError = nil
        pendingPairingCompleted = false
        socket?.close()
        socket = nil
        if status == .connected || status.isBusy {
            status = .disconnected
        }
    }

    func send(_ command: RemoteCommand) async {
        lastCommand = command.title
        do {
            switch command {
            case .power:
                if isPoweredOn {
                    try await sendKey("KEY_POWER")
                    isPoweredOn = false
                } else if let mac = device.macAddress {
                    WakeOnLAN.wake(macAddress: mac)
                    try? await sendKey("KEY_POWER")
                    isPoweredOn = true
                } else {
                    try await sendKey("KEY_POWER")
                    isPoweredOn = true
                }
            case .powerOff:
                try await sendKey("KEY_POWEROFF")
                isPoweredOn = false
            case .powerOn:
                if let mac = device.macAddress {
                    WakeOnLAN.wake(macAddress: mac)
                }
                try await sendKey("KEY_POWER")
                isPoweredOn = true
            case .volumeUp:
                try await sendKey("KEY_VOLUP")
                if !isMuted { volume = min(100, volume + 1) }
            case .volumeDown:
                try await sendKey("KEY_VOLDOWN")
                if !isMuted { volume = max(0, volume - 1) }
            case .mute:
                try await sendKey("KEY_MUTE")
                isMuted.toggle()
            case .text(let value):
                try await sendText(value)
            case .enter:
                try await sendJSON([
                    "method": "ms.remote.control",
                    "params": ["TypeOfRemote": "SendInputEnd"]
                ])
            case .backspace:
                try await sendKey("KEY_BACKSPACE")
            case .launchApp(let id):
                try await launchApp(id)
            case .pointerMove(let dx, let dy):
                try await sendJSON([
                    "method": "ms.remote.control",
                    "params": [
                        "Cmd": "Move",
                        "Position": ["x": dx, "y": dy, "Time": "0"],
                        "TypeOfRemote": "ProcessMouseDevice"
                    ]
                ])
            case .pointerClick:
                try await sendJSON([
                    "method": "ms.remote.control",
                    "params": [
                        "Cmd": "LeftClick",
                        "TypeOfRemote": "ProcessMouseDevice"
                    ]
                ])
            case .input:
                try await sendKey("KEY_SOURCE")
            default:
                if let key = samsungKey(for: command) {
                    try await sendKey(key)
                }
            }
        } catch {
            lastCommand = error.localizedDescription
        }
    }

    func refreshState() async {
        await refreshDeviceInfo()
        try? await sendJSON([
            "method": "ms.channel.emit",
            "params": [
                "event": "ed.installedApp.get",
                "to": "host"
            ]
        ])
    }

    func switchInput(_ input: TVInput) async {
        lastCommand = input.name
        try? await sendKey(input.id)
    }

    private func refreshDeviceInfo() async {
        guard let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8001/api/v2/") else { return }
        guard let (data, response) = try? await LocalHTTPClient.get(url, timeout: 2),
              (200..<300).contains(response.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        let info = json["device"] as? [String: Any] ?? json
        if let name = info["name"] as? String, !name.isEmpty {
            device.name = name
        }
        if let mac = info["wifiMac"] as? String, !mac.isEmpty {
            device.macAddress = mac
        }
        if let power = info["PowerState"] as? String {
            isPoweredOn = power.localizedCaseInsensitiveCompare("on") == .orderedSame
        }
    }

    private func openControlSocket() async throws -> WebSocketClient {
        let host = NetworkInfo.normalizedHost(device.host)
        let token = CredentialStore.shared.clientKey(for: device.host)
        let secure = samsungURL(scheme: "wss", host: host, port: 8002, token: token)
        let insecure = samsungURL(scheme: "ws", host: host, port: 8001, token: token)
        let secureOpen = await TVDiscoveryService.isPortOpen(host: host, port: 8002, timeout: 0.8)

        if secureOpen, let secure {
            let client = WebSocketClient(url: secure)
            do {
                try await client.connect(timeout: 4)
                return client
            } catch {
                client.close()
            }
        }
        guard let insecure else { throw WebSocketError.invalidURL }
        let client = WebSocketClient(url: insecure)
        try await client.connect(timeout: 4)
        return client
    }

    private func samsungURL(scheme: String, host: String, port: Int, token: String?) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = NetworkInfo.normalizedHost(host)
        components.port = port
        components.path = "/api/v2/channels/samsung.remote.control"
        var items = [URLQueryItem(name: "name", value: remoteName)]
        if let token, !token.isEmpty {
            items.append(URLQueryItem(name: "token", value: token))
        }
        components.queryItems = items
        return components.url
    }

    private func waitForPairing() async throws -> String? {
        if pendingPairingCompleted {
            pendingPairingCompleted = false
            if let error = pendingPairingError {
                pendingPairingError = nil
                throw error
            }
            let token = pendingPairingToken
            pendingPairingToken = nil
            return token
        }
        return try await withCheckedThrowingContinuation { continuation in
            pairingWaiter = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if let waiter = self.pairingWaiter {
                    self.pairingWaiter = nil
                    waiter.resume(throwing: WebSocketError.timeout)
                }
            }
        }
    }

    private func startReceiveLoop() {
        receiveTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    guard let socket = self.socket else { return }
                    let text = try await socket.receive()
                    await self.handleIncoming(text)
                } catch {
                    if !Task.isCancelled, self.status == .connected || self.status.isBusy {
                        self.status = .failed(error.localizedDescription)
                    }
                    return
                }
            }
        }
    }

    private func handleIncoming(_ text: String) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        let event = json["event"] as? String ?? ""
        if event == "ms.channel.connect" {
            let payload = json["data"] as? [String: Any] ?? [:]
            let token = (payload["token"] as? String) ?? (payload["id"] as? String)
            finishPairing(token: token, error: nil)
            return
        }
        if event == "ms.channel.unauthorized" || event == "ms.channel.timeOut" {
            finishPairing(
                token: nil,
                error: WebSocketError.transport("The TV denied the remote connection. Choose Allow on the TV.")
            )
            return
        }
        if event == "ed.installedApp.get" {
            applyInstalledApps(json["data"])
        }
    }

    private func finishPairing(token: String?, error: Error?) {
        if let waiter = pairingWaiter {
            pairingWaiter = nil
            if let error {
                waiter.resume(throwing: error)
            } else {
                waiter.resume(returning: token)
            }
            return
        }
        pendingPairingCompleted = true
        if let error {
            pendingPairingError = error
        } else {
            pendingPairingToken = token
        }
    }

    private func applyInstalledApps(_ raw: Any?) {
        let payload = raw as? [String: Any]
        let list = (payload?["data"] as? [[String: Any]])
            ?? (raw as? [[String: Any]])
            ?? []
        let mapped = list.compactMap { item -> TVAppItem? in
            guard let id = (item["appId"] as? String) ?? (item["id"] as? String) else { return nil }
            let name = (item["name"] as? String) ?? id
            return TVAppItem(id: id, name: name, symbolName: "app.fill")
        }
        if !mapped.isEmpty {
            apps = mapped
        }
    }

    private func sendKey(_ key: String) async throws {
        try await sendJSON([
            "method": "ms.remote.control",
            "params": [
                "Cmd": "Click",
                "DataOfCmd": key,
                "Option": "false",
                "TypeOfRemote": "SendRemoteKey"
            ]
        ])
    }

    private func sendText(_ value: String) async throws {
        let encoded = Data(value.utf8).base64EncodedString()
        try await sendJSON([
            "method": "ms.remote.control",
            "params": [
                "Cmd": encoded,
                "DataOfCmd": "base64",
                "TypeOfRemote": "SendInputString"
            ]
        ])
    }

    private func launchApp(_ id: String) async throws {
        currentAppName = apps.first(where: { $0.id == id })?.name ?? id
        if let url = URL(string: "http://\(NetworkInfo.urlHost(device.host)):8001/api/v2/applications/\(id)") {
            _ = try? await LocalHTTPClient.post(url, timeout: 2)
        }
        try await sendJSON([
            "method": "ms.channel.emit",
            "params": [
                "event": "ed.apps.launch",
                "to": "host",
                "data": [
                    "appId": id,
                    "action_type": "DEEP_LINK",
                    "metaTag": ""
                ]
            ]
        ])
    }

    private func sendJSON(_ object: [String: Any]) async throws {
        guard let socket else { throw WebSocketError.notConnected }
        let data = try JSONSerialization.data(withJSONObject: object)
        try await socket.send(String(decoding: data, as: UTF8.self))
    }

    private func samsungKey(for command: RemoteCommand) -> String? {
        switch command {
        case .channelUp: return "KEY_CHUP"
        case .channelDown: return "KEY_CHDOWN"
        case .up: return "KEY_UP"
        case .down: return "KEY_DOWN"
        case .left: return "KEY_LEFT"
        case .right: return "KEY_RIGHT"
        case .ok: return "KEY_ENTER"
        case .back: return "KEY_RETURN"
        case .home: return "KEY_HOME"
        case .menu: return "KEY_MENU"
        case .exit: return "KEY_EXIT"
        case .info: return "KEY_INFO"
        case .play: return "KEY_PLAY"
        case .pause: return "KEY_PAUSE"
        case .stop: return "KEY_STOP"
        case .rewind: return "KEY_REWIND"
        case .fastForward: return "KEY_FF"
        case .digit(let n) where (0...9).contains(n): return "KEY_\(n)"
        case .colorRed: return "KEY_RED"
        case .colorGreen: return "KEY_GREEN"
        case .colorYellow: return "KEY_YELLOW"
        case .colorBlue: return "KEY_CYAN"
        default: return nil
        }
    }
}
