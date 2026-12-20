import Foundation
import Network

@MainActor
final class TVDiscoveryService: ObservableObject {
    @Published private(set) var devices: [TVDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var localNetworkDenied = false
    @Published private(set) var statusMessage = "Scan your Wi-Fi for TVs, or add one by IP."

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        localNetworkDenied = false
        statusMessage = "Waiting for Local Network access…"

        var found: [String: TVDevice] = [:]
        for device in CredentialStore.shared.savedDevices() {
            var normalized = device
            normalized.host = NetworkInfo.normalizedHost(device.host)
            normalized.id = normalized.host
            found[normalized.host] = normalized
        }
        publish(found)

        let allowed = await LocalNetworkAccess.request()
        if !allowed {
            localNetworkDenied = true
            isScanning = false
            statusMessage = "Local Network access is off. Enable it in Settings, then scan again."
            return
        }

        guard let phoneIP = NetworkInfo.wifiIPv4Address() else {
            isScanning = false
            statusMessage = "Connect this iPhone to Wi-Fi, then scan again."
            return
        }

        statusMessage = "Looking for TVs on \(phoneIP)…"

        async let bonjour = discoverBonjour()
        async let ssdp = discoverSSDP()
        let nearby = await bonjour + ssdp
        for device in nearby {
            found[device.host] = preferred(found[device.host], device)
        }
        publish(found)

        statusMessage = "Checking the local network for compatible TVs…"
        let ports = await scanSubnet()
        for device in ports {
            found[device.host] = preferred(found[device.host], device)
        }
        publish(found)

        isScanning = false
        let liveCount = devices.filter { !$0.isDemo }.count
        if liveCount == 0 {
            statusMessage = "No TVs found. Add the TV IP from the TV network settings."
        } else {
            statusMessage = "Found \(liveCount) TV\(liveCount == 1 ? "" : "s")."
        }
    }

    func device(forManualHost host: String, name: String, brand: TVBrand) async -> TVDevice {
        let host = NetworkInfo.normalizedHost(host)
        if brand != .generic, brand != .demo {
            return TVDevice(
                id: host,
                name: name.isEmpty ? "\(brand.displayName) (\(host))" : name,
                host: host,
                brand: brand,
                macAddress: nil,
                lastSeen: Date()
            )
        }
        if var detected = await TVBrandDetector.identify(host: host) {
            if !name.isEmpty {
                detected.name = name
            }
            return detected
        }
        return TVDevice(
            id: host,
            name: name.isEmpty ? "TV (\(host))" : name,
            host: host,
            brand: .generic,
            macAddress: nil,
            lastSeen: Date()
        )
    }

    private func preferred(_ existing: TVDevice?, _ incoming: TVDevice) -> TVDevice {
        guard let existing else { return incoming }
        if existing.brand == .generic { return incoming }
        if incoming.name.hasPrefix("TV (") == false, existing.name.hasPrefix("TV (") {
            var merged = incoming
            merged.macAddress = incoming.macAddress ?? existing.macAddress
            return merged
        }
        return existing.brand == incoming.brand ? incoming : existing
    }

    private func publish(_ found: [String: TVDevice]) {
        devices = found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func discoverBonjour() async -> [TVDevice] {
        let endpoints = await BonjourBrowser.browse(types: ["_airplay._tcp", "_googlecast._tcp"], duration: 3.0)
        var devices: [TVDevice] = []
        for endpoint in endpoints {
            guard let resolved = await BonjourBrowser.resolveHost(endpoint) else { continue }
            let host = NetworkInfo.normalizedHost(resolved)
            guard var device = await TVBrandDetector.identify(host: host) else { continue }
            if !endpoint.name.isEmpty {
                device.name = endpoint.name
            }
            devices.append(device)
        }
        return devices
    }

    private func discoverSSDP() async -> [TVDevice] {
        await withCheckedContinuation { continuation in
            let session = SSDPSession()
            session.start { devices in
                continuation.resume(returning: devices)
            }
        }
    }

    nonisolated static func parseSSDP(_ text: String) -> TVDevice? {
        let lines = text.components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                headers[parts[0].trimmingCharacters(in: .whitespaces).uppercased()] =
                    parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let location = headers["LOCATION"] ?? ""
        let server = (headers["SERVER"] ?? "") + " " + (headers["ST"] ?? "") + " " + (headers["USN"] ?? "")
        guard let url = URL(string: location), let rawHost = url.host else { return nil }
        let host = NetworkInfo.normalizedHost(rawHost)
        let brand: TVBrand?
        if server.localizedCaseInsensitiveContains("roku") || location.contains(":8060") {
            brand = .roku
        } else if server.localizedCaseInsensitiveContains("samsung")
                    || server.localizedCaseInsensitiveContains("RemoteControlReceiver")
                    || location.contains(":8001") {
            brand = .samsung
        } else if server.localizedCaseInsensitiveContains("LG")
                    || server.localizedCaseInsensitiveContains("webos")
                    || server.localizedCaseInsensitiveContains("lge")
                    || location.contains(":3000")
                    || location.contains(":3001") {
            brand = .lg
        } else {
            brand = nil
        }
        guard let brand else { return nil }
        return TVDevice(
            id: host,
            name: "\(brand.displayName) (\(host))",
            host: host,
            brand: brand,
            macAddress: nil,
            lastSeen: Date()
        )
    }

    private func scanSubnet() async -> [TVDevice] {
        let prefixes = Set(NetworkInfo.ipv4Addresses().compactMap(NetworkInfo.subnetPrefix(from:)))
        guard !prefixes.isEmpty else { return [] }

        let localIPs = Set(NetworkInfo.ipv4Addresses())
        let hosts = prefixes.flatMap { prefix in
            (1...254).map { "\(prefix).\($0)" }
        }.filter { !localIPs.contains($0) }

        return await withTaskGroup(of: TVDevice?.self, returning: [TVDevice].self) { group in
            var inflight = 0
            var found: [TVDevice] = []
            var iterator = hosts.makeIterator()

            func enqueue(_ host: String) {
                group.addTask {
                    await TVBrandDetector.identify(host: host)
                }
            }

            while inflight < 20, let host = iterator.next() {
                enqueue(host)
                inflight += 1
            }
            for await device in group {
                inflight -= 1
                if let device {
                    found.append(device)
                }
                if let host = iterator.next() {
                    enqueue(host)
                    inflight += 1
                }
            }
            return found
        }
    }

    nonisolated static func isWebOSHost(_ host: String) async -> Bool {
        async let secure = isPortOpen(host: host, port: 3001, timeout: 0.9)
        async let insecure = isPortOpen(host: host, port: 3000, timeout: 0.9)
        let (open3001, open3000) = await (secure, insecure)
        return open3001 || open3000
    }

    nonisolated static func isPortOpen(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port)!,
                using: .tcp
            )
            let queue = DispatchQueue(label: "tvremote.probe.\(host).\(port)")
            var finished = false
            let finish: (Bool) -> Void = { open in
                queue.async {
                    guard !finished else { return }
                    finished = true
                    connection.cancel()
                    continuation.resume(returning: open)
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed:
                    finish(false)
                case .waiting:
                    if case .localNetworkDenied? = connection.currentPath?.unsatisfiedReason {
                        finish(false)
                    }
                case .cancelled:
                    finish(false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }
}

private struct BonjourEndpoint {
    var name: String
    var result: NWBrowser.Result
}

private enum BonjourBrowser {
    static func browse(types: [String], duration: TimeInterval) async -> [BonjourEndpoint] {
        await withTaskGroup(of: [BonjourEndpoint].self, returning: [BonjourEndpoint].self) { group in
            for type in types {
                group.addTask {
                    await browse(type: type, duration: duration)
                }
            }
            var all: [BonjourEndpoint] = []
            for await items in group {
                all.append(contentsOf: items)
            }
            return all
        }
    }

    private static func browse(type: String, duration: TimeInterval) async -> [BonjourEndpoint] {
        await withCheckedContinuation { continuation in
            let session = BonjourSession(type: type)
            session.start(duration: duration) { endpoints in
                continuation.resume(returning: endpoints)
            }
        }
    }

    static func resolveHost(_ endpoint: BonjourEndpoint) async -> String? {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(to: endpoint.result.endpoint, using: .tcp)
            let queue = DispatchQueue(label: "tvremote.resolve.\(endpoint.name)")
            var finished = false
            let finish: (String?) -> Void = { host in
                queue.async {
                    guard !finished else { return }
                    finished = true
                    connection.cancel()
                    continuation.resume(returning: host)
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(host(from: connection.currentPath?.remoteEndpoint))
                case .failed, .cancelled:
                    finish(nil)
                case .waiting:
                    if case .localNetworkDenied? = connection.currentPath?.unsatisfiedReason {
                        finish(nil)
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2.0) {
                finish(host(from: connection.currentPath?.remoteEndpoint))
            }
        }
    }

    private static func host(from endpoint: NWEndpoint?) -> String? {
        guard let endpoint else { return nil }
        switch endpoint {
        case .hostPort(let host, _):
            switch host {
            case .ipv4(let address):
                return NetworkInfo.normalizedHost("\(address)")
            case .ipv6(let address):
                let value = NetworkInfo.normalizedHost("\(address)")
                return value.hasPrefix("fe80:") ? nil : value
            case .name(let name, _):
                return NetworkInfo.normalizedHost(name)
            @unknown default:
                return nil
            }
        default:
            return nil
        }
    }
}

private final class BonjourSession: @unchecked Sendable {
    private let type: String
    private let queue: DispatchQueue
    private var browser: NWBrowser?
    private var collected: [String: BonjourEndpoint] = [:]
    private var finished = false
    private var completion: (([BonjourEndpoint]) -> Void)?
    private var retainedSelf: BonjourSession?

    init(type: String) {
        self.type = type
        self.queue = DispatchQueue(label: "tvremote.bonjour.\(type)")
    }

    func start(duration: TimeInterval, completion: @escaping ([BonjourEndpoint]) -> Void) {
        retainedSelf = self
        self.completion = completion
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    self.collected[name] = BonjourEndpoint(name: name, result: result)
                }
            }
        }
        browser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.finish()
        }
    }

    private func finish() {
        queue.async {
            guard !self.finished else { return }
            self.finished = true
            self.browser?.cancel()
            self.browser = nil
            let completion = self.completion
            self.completion = nil
            completion?(Array(self.collected.values))
            self.retainedSelf = nil
        }
    }
}

private final class SSDPSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "tvremote.ssdp")
    private let connection = NWConnection(host: "239.255.255.250", port: 1900, using: .udp)
    private var collected: [String: TVDevice] = [:]
    private var finished = false
    private var completion: (([TVDevice]) -> Void)?
    private var retainedSelf: SSDPSession?

    func start(completion: @escaping ([TVDevice]) -> Void) {
        retainedSelf = self
        self.completion = completion
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state {
                self.sendSearches()
                self.receive()
            } else if case .failed = state {
                self.finish()
            } else if case .waiting = state {
                if case .localNetworkDenied? = self.connection.currentPath?.unsatisfiedReason {
                    self.finish()
                }
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            self?.finish()
        }
    }

    private func sendSearches() {
        let searches = [
            "urn:lge-com:service:webos-second-screen:1",
            "urn:samsung.com:device:RemoteControlReceiver:1",
            "roku:ecp",
            "urn:schemas-upnp-org:device:MediaRenderer:1",
            "ssdp:all"
        ]
        for st in searches {
            let payload = """
            M-SEARCH * HTTP/1.1\r
            HOST: 239.255.255.250:1900\r
            MAN: "ssdp:discover"\r
            MX: 2\r
            ST: \(st)\r
            \r

            """
            connection.send(content: Data(payload.utf8), completion: .contentProcessed { _ in })
        }
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let text = String(data: data, encoding: .utf8),
               let device = TVDiscoveryService.parseSSDP(text) {
                self.collected[device.host] = device
            }
            if error == nil && !self.finished {
                self.receive()
            }
        }
    }

    private func finish() {
        queue.async {
            guard !self.finished else { return }
            self.finished = true
            self.connection.cancel()
            let devices = Array(self.collected.values)
            let completion = self.completion
            self.completion = nil
            completion?(devices)
            self.retainedSelf = nil
        }
    }
}
