import Foundation

@MainActor
final class LGWebOSClient: ObservableObject, TVRemoteClient {
    @Published private(set) var device: TVDevice
    @Published private(set) var status: ConnectionStatus = .idle
    @Published private(set) var volume: Int = 0
    @Published private(set) var isMuted = false
    @Published private(set) var isPoweredOn = true
    @Published private(set) var currentAppName = ""
    @Published private(set) var apps: [TVAppItem] = TVAppItem.lgPresets
    @Published private(set) var inputs: [TVInput] = []
    @Published private(set) var lastCommand = ""
    @Published private(set) var needsPairingPIN = false
    @Published private(set) var pairingPINError = ""

    private var socket: WebSocketClient?
    private var pointer: WebSocketClient?
    private var receiveTask: Task<Void, Never>?
    private var nextID = 1
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var pairingWaiter: CheckedContinuation<String, Error>?

    init(device: TVDevice) {
        self.device = device
    }

    func connect() async {
        disconnect()
        status = .connecting
        do {
            let socket = try await openControlSocket()
            self.socket = socket
            startReceiveLoop()
            let key = try await register(on: socket)
            CredentialStore.shared.saveClientKey(key, for: device.host)
            status = .connected
            try await openPointerSocket()
            await refreshState()
            _ = try? await request(
                uri: "ssap://system.notifications/createToast",
                payload: ["message": "Free TV Remote connected"]
            )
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
        needsPairingPIN = false
        pairingPINError = ""
        pending.values.forEach { $0.resume(throwing: WebSocketError.closed) }
        pending.removeAll()
        pointer?.close()
        socket?.close()
        pointer = nil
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
                    try await request(uri: "ssap://system/turnOff")
                    isPoweredOn = false
                } else if let mac = device.macAddress {
                    WakeOnLAN.wake(macAddress: mac)
                    isPoweredOn = true
                }
            case .powerOff:
                try await request(uri: "ssap://system/turnOff")
                isPoweredOn = false
            case .powerOn:
                if let mac = device.macAddress {
                    WakeOnLAN.wake(macAddress: mac)
                    isPoweredOn = true
                }
            case .volumeUp:
                try await request(uri: "ssap://audio/volumeUp")
                volume = min(100, volume + 1)
            case .volumeDown:
                try await request(uri: "ssap://audio/volumeDown")
                volume = max(0, volume - 1)
            case .mute:
                isMuted.toggle()
                try await request(uri: "ssap://audio/setMute", payload: ["mute": isMuted])
            case .channelUp:
                try await request(uri: "ssap://tv/channelUp")
            case .channelDown:
                try await request(uri: "ssap://tv/channelDown")
            case .play:
                try await request(uri: "ssap://media.controls/play")
            case .pause:
                try await request(uri: "ssap://media.controls/pause")
            case .stop:
                try await request(uri: "ssap://media.controls/stop")
            case .rewind:
                try await request(uri: "ssap://media.controls/rewind")
            case .fastForward:
                try await request(uri: "ssap://media.controls/fastForward")
            case .input:
                if inputs.isEmpty {
                    await loadInputs()
                }
                try await sendPointerButton("INPUT")
            case .text(let value):
                try await request(
                    uri: "ssap://com.webos.service.ime/insertText",
                    payload: ["text": value, "replace": false]
                )
            case .enter:
                try await request(uri: "ssap://com.webos.service.ime/sendEnterKey")
            case .backspace:
                try await request(
                    uri: "ssap://com.webos.service.ime/deleteCharacters",
                    payload: ["count": 1]
                )
            case .launchApp(let id):
                try await request(uri: "ssap://system.launcher/launch", payload: ["id": id])
            case .pointerMove(let dx, let dy):
                try await sendPointer("type:move\ndx:\(dx)\ndy:\(dy)\ndown:0\n\n")
            case .pointerClick:
                try await sendPointer("type:click\n\n")
            case .pointerScroll(let dx, let dy):
                try await sendPointer("type:scroll\ndx:\(dx)\ndy:\(dy)\n\n")
            default:
                if let name = command.pointerButtonName {
                    try await sendPointerButton(name)
                }
            }
        } catch {
            lastCommand = error.localizedDescription
        }
    }

    func switchInput(_ input: TVInput) async {
        lastCommand = input.name
        _ = try? await request(uri: "ssap://tv/switchInput", payload: ["inputId": input.id])
    }

    func refreshState() async {
        if let payload = try? await request(uri: "ssap://audio/getVolume") {
            applyVolume(payload)
        }
        if let payload = try? await request(uri: "ssap://com.webos.applicationManager/getForegroundAppInfo"),
           let appId = payload["appId"] as? String {
            currentAppName = appId
        }
        await loadApps()
        await loadInputs()
        await loadMAC()
    }

    private func openControlSocket() async throws -> WebSocketClient {
        let host = NetworkInfo.urlHost(device.host)
        let secureURL = URL(string: "wss://\(host):3001/")!
        let insecureURL = URL(string: "ws://\(host):3000/")!

        return try await withThrowingTaskGroup(of: WebSocketClient?.self, returning: WebSocketClient.self) { group in
            group.addTask {
                let client = WebSocketClient(url: secureURL)
                do {
                    try await client.connect(timeout: 3)
                    return client
                } catch {
                    client.close()
                    return nil
                }
            }
            group.addTask {
                let client = WebSocketClient(url: insecureURL)
                do {
                    try await client.connect(timeout: 3)
                    return client
                } catch {
                    client.close()
                    return nil
                }
            }

            var winner: WebSocketClient?
            var extras: [WebSocketClient] = []
            for try await client in group {
                guard let client else { continue }
                if winner == nil {
                    winner = client
                } else if client === winner {
                    continue
                } else if winner?.urlIsSecure == true {
                    extras.append(client)
                } else {
                    extras.append(winner!)
                    winner = client
                }
            }
            extras.forEach { $0.close() }
            if let winner { return winner }
            throw WebSocketError.handshakeFailed
        }
    }

    func submitPairingPIN(_ pin: String) async {
        let digits = pin.filter(\.isNumber)
        guard needsPairingPIN, !digits.isEmpty else { return }
        pairingPINError = ""
        do {
            _ = try await request(uri: "ssap://pairing/setPin", payload: ["pin": digits])
        } catch {
            if needsPairingPIN {
                pairingPINError = "That code was not accepted. Check the TV and try again."
            }
        }
    }

    private func register(on socket: WebSocketClient) async throws -> String {
        do {
            return try await register(on: socket, pairingType: "PIN")
        } catch WebSocketError.timeout {
            throw WebSocketError.timeout
        } catch {
            guard CredentialStore.shared.clientKey(for: device.host) == nil else { throw error }
            needsPairingPIN = false
            pairingPINError = ""
            return try await register(on: socket, pairingType: "PROMPT")
        }
    }

    private func register(on socket: WebSocketClient, pairingType: String) async throws -> String {
        needsPairingPIN = false
        pairingPINError = ""
        status = .pairing
        var payload: [String: Any] = [
            "forcePairing": false,
            "pairingType": pairingType,
            "manifest": Self.unsignedManifest
        ]
        if let key = CredentialStore.shared.clientKey(for: device.host) {
            payload["client-key"] = key
            status = .connecting
        }
        let message: [String: Any] = [
            "type": "register",
            "id": "register_0",
            "payload": payload
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        try await socket.send(String(decoding: data, as: UTF8.self))
        return try await withCheckedThrowingContinuation { continuation in
            pairingWaiter = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000_000)
                if let waiter = self.pairingWaiter {
                    self.pairingWaiter = nil
                    self.needsPairingPIN = false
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
                    if !Task.isCancelled {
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
        let type = json["type"] as? String ?? ""
        let id = json["id"] as? String
        let payload = json["payload"] as? [String: Any] ?? [:]

        if type == "registered" {
            if let key = payload["client-key"] as? String, let waiter = pairingWaiter {
                pairingWaiter = nil
                needsPairingPIN = false
                pairingPINError = ""
                waiter.resume(returning: key)
            }
            return
        }

        if type == "response", let pairingType = payload["pairingType"] as? String {
            let normalized = pairingType.uppercased()
            if normalized == "PIN" || normalized == "LGSWITCH-PIN" {
                needsPairingPIN = true
                status = .pairing
                return
            }
            if normalized == "PROMPT" || normalized == "COMBINED" {
                needsPairingPIN = normalized == "COMBINED"
                status = .pairing
                return
            }
        }

        if type == "error", pairingWaiter != nil, pending[id ?? ""] == nil {
            let message = json["error"] as? String ?? "Pairing was rejected."
            pairingWaiter?.resume(throwing: WebSocketError.transport(message))
            pairingWaiter = nil
            needsPairingPIN = false
            return
        }

        if let id, let waiter = pending.removeValue(forKey: id) {
            if type == "error" {
                let message = json["error"] as? String ?? "The TV rejected that command."
                waiter.resume(throwing: WebSocketError.transport(message))
            } else {
                waiter.resume(returning: payload)
            }
        }
    }

    @discardableResult
    private func request(uri: String, payload: [String: Any] = [:]) async throws -> [String: Any] {
        guard let socket else { throw WebSocketError.notConnected }
        let id = "req_\(nextID)"
        nextID += 1
        let message: [String: Any] = [
            "type": "request",
            "id": id,
            "uri": uri,
            "payload": payload
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do {
                    try await socket.send(String(decoding: data, as: UTF8.self))
                } catch {
                    if let waiter = self.pending.removeValue(forKey: id) {
                        waiter.resume(throwing: error)
                    }
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if let waiter = self.pending.removeValue(forKey: id) {
                    waiter.resume(throwing: WebSocketError.timeout)
                }
            }
        }
    }

    private func openPointerSocket() async throws {
        let payload = try await request(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket")
        guard var path = payload["socketPath"] as? String else { return }
        if path.hasPrefix("ws://") == false && path.hasPrefix("wss://") == false {
            let scheme = "wss"
            path = "\(scheme)://\(NetworkInfo.urlHost(device.host)):3001\(path.hasPrefix("/") ? path : "/\(path)")"
        }
        if let url = URL(string: path) {
            let pointer = WebSocketClient(url: url)
            do {
                try await pointer.connect(timeout: 4)
                self.pointer = pointer
            } catch {
                if var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    components.scheme = url.scheme == "wss" ? "ws" : "wss"
                    components.port = url.scheme == "wss" ? 3000 : 3001
                    if let fallback = components.url {
                        let retry = WebSocketClient(url: fallback)
                        try await retry.connect(timeout: 4)
                        self.pointer = retry
                    }
                }
            }
        }
    }

    private func sendPointerButton(_ name: String) async throws {
        try await sendPointer("type:button\nname:\(name)\n\n")
    }

    private func sendPointer(_ frame: String) async throws {
        if pointer == nil {
            try await openPointerSocket()
        }
        guard let pointer else { throw WebSocketError.notConnected }
        try await pointer.send(frame)
    }

    private func loadApps() async {
        guard let payload = try? await request(uri: "ssap://com.webos.applicationManager/listLaunchPoints"),
              let launchPoints = payload["launchPoints"] as? [[String: Any]] else {
            return
        }
        let mapped = launchPoints.compactMap { item -> TVAppItem? in
            guard let id = item["id"] as? String else { return nil }
            let name = (item["title"] as? String) ?? id
            return TVAppItem(id: id, name: name, symbolName: "app.fill")
        }
        if !mapped.isEmpty {
            apps = mapped
        }
    }

    private func loadInputs() async {
        guard let payload = try? await request(uri: "ssap://tv/getExternalInputList"),
              let devices = payload["devices"] as? [[String: Any]] else {
            return
        }
        inputs = devices.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let name = (item["label"] as? String) ?? (item["id"] as? String) ?? id
            return TVInput(id: id, name: name)
        }
    }

    private func loadMAC() async {
        guard let payload = try? await request(uri: "ssap://com.webos.service.connectionmanager/getinfo") else {
            return
        }
        if let wifi = payload["wifiInfo"] as? [String: Any], let mac = wifi["macAddress"] as? String, !mac.isEmpty {
            device.macAddress = mac
        } else if let wired = payload["wiredInfo"] as? [String: Any], let mac = wired["macAddress"] as? String, !mac.isEmpty {
            device.macAddress = mac
        }
    }

    private func applyVolume(_ payload: [String: Any]) {
        if let value = payload["volume"] as? Int {
            volume = value
        } else if let nested = payload["volumeStatus"] as? [String: Any], let value = nested["volume"] as? Int {
            volume = value
        }
        if let muted = payload["muted"] as? Bool {
            isMuted = muted
        } else if let nested = payload["volumeStatus"] as? [String: Any], let muted = nested["muteStatus"] as? Bool {
            isMuted = muted
        }
    }

    private static let unsignedManifest: [String: Any] = [
        "manifestVersion": 1,
        "appVersion": "1.1",
        "permissions": [
            "LAUNCH",
            "LAUNCH_WEBAPP",
            "APP_TO_APP",
            "CLOSE",
            "TEST_OPEN",
            "TEST_PROTECTED",
            "CONTROL_AUDIO",
            "CONTROL_DISPLAY",
            "CONTROL_INPUT_JOYSTICK",
            "CONTROL_INPUT_MEDIA_RECORDING",
            "CONTROL_INPUT_MEDIA_PLAYBACK",
            "CONTROL_INPUT_TV",
            "CONTROL_POWER",
            "CONTROL_TV_SCREEN",
            "READ_APP_STATUS",
            "READ_CURRENT_CHANNEL",
            "READ_INPUT_DEVICE_LIST",
            "READ_NETWORK_STATE",
            "READ_RUNNING_APPS",
            "READ_TV_CHANNEL_LIST",
            "WRITE_NOTIFICATION_TOAST",
            "READ_POWER_STATE",
            "READ_COUNTRY_INFO",
            "CONTROL_INPUT_TEXT",
            "CONTROL_MOUSE_AND_KEYBOARD",
            "READ_INSTALLED_APPS",
            "READ_SETTINGS",
            "CONTROL_MOUSE_AND_KEYBOARD"
        ]
    ]
}
