import Foundation
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published var discovery = TVDiscoveryService()
    @Published var savedDevices: [TVDevice] = []
    @Published var demoClient: DemoTVClient?
    @Published var lgClient: LGWebOSClient?
    @Published var samsungClient: SamsungTVClient?
    @Published var rokuClient: RokuTVClient?
    @Published var showingAddDevice = false
    @Published var banner: String?
    @Published private(set) var isRecoveringConnection = false

    private var cancellables: Set<AnyCancellable> = []
    private var didRestoreSession = false
    private var userReturnedToDeviceList = false
    private var isOpeningRemote = false
    private var isRestoringSession = false
    private var connectGeneration = 0
    private let maxConnectAttempts = 4

    init() {
        savedDevices = Self.uniqued(CredentialStore.shared.savedDevices())
        CredentialStore.shared.saveDevices(savedDevices)
        discovery.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    var isRemotePresented: Bool {
        demoClient != nil || lgClient != nil || samsungClient != nil || rokuClient != nil
    }

    var activeStatus: ConnectionStatus? {
        if let demoClient { return demoClient.status }
        if let lgClient { return lgClient.status }
        if let samsungClient { return samsungClient.status }
        if let rokuClient { return rokuClient.status }
        return nil
    }

    func scan() async {
        await discovery.scan()
        mergeSaved(discovery.devices)
    }

    func restoreLastRemoteIfNeeded() async {
        guard !didRestoreSession else { return }
        didRestoreSession = true
        isRestoringSession = true
        defer { isRestoringSession = false }
        guard !isRemotePresented, !userReturnedToDeviceList else { return }
        guard let device = lastDeviceToOpen() else { return }

        let allowed = await LocalNetworkAccess.request()
        guard allowed else { return }
        guard !isRemotePresented, !userReturnedToDeviceList else { return }
        await open(device)
    }

    func handleBecameActive() async {
        if isRemotePresented {
            await recoverConnectionIfNeeded()
        } else if didRestoreSession, !userReturnedToDeviceList, !isOpeningRemote, !isRestoringSession {
            await restoreSavedRemoteIfIdle()
        }
    }

    func recoverConnectionIfNeeded() async {
        guard isRemotePresented, demoClient == nil, !isRecoveringConnection else { return }
        guard let status = activeStatus, status.needsReconnect else { return }
        isRecoveringConnection = true
        await recoverActiveConnection()
    }

    func openDemo() async {
        closeRemote(returningToList: false)
        let client = DemoTVClient()
        demoClient = client
        bind(client)
        await client.connect()
    }

    func open(_ device: TVDevice) async {
        if device.isDemo {
            await openDemo()
            return
        }
        guard !isOpeningRemote else { return }
        isOpeningRemote = true
        defer { isOpeningRemote = false }
        closeRemote(returningToList: false)
        banner = nil
        _ = await LocalNetworkAccess.request()
        var resolved = device
        if resolved.brand == .generic {
            if let detected = await TVBrandDetector.identify(host: resolved.host) {
                resolved = detected
                if !device.name.isEmpty, device.name != "TV (\(device.host))" {
                    resolved.name = device.name
                }
            } else {
                banner = "Could not identify that TV. Choose webOS, Samsung, or Roku when adding by IP."
                return
            }
        }
        remember(resolved)
        CredentialStore.shared.saveLastHost(resolved.host)
        switch resolved.brand {
        case .samsung:
            let client = SamsungTVClient(device: resolved)
            samsungClient = client
            bind(client)
            await connect(client)
            finishOpen(status: client.status, device: client.device)
        case .roku:
            let client = RokuTVClient(device: resolved)
            rokuClient = client
            bind(client)
            await connect(client)
            finishOpen(status: client.status, device: client.device)
        case .lg, .generic, .demo:
            let client = LGWebOSClient(device: resolved)
            lgClient = client
            bind(client)
            await connect(client)
            finishOpen(status: client.status, device: client.device)
        }
    }

    func addManual(host: String, name: String, brand: TVBrand = .generic) async {
        let trimmed = NetworkInfo.normalizedHost(host)
        guard !trimmed.isEmpty else { return }
        let device = await discovery.device(
            forManualHost: trimmed,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            brand: brand
        )
        showingAddDevice = false
        await open(device)
    }

    func sendToActiveRemote(_ command: RemoteCommand) async {
        if let demoClient {
            await demoClient.send(command)
        } else if let lgClient {
            await lgClient.send(command)
        } else if let samsungClient {
            await samsungClient.send(command)
        } else if let rokuClient {
            await rokuClient.send(command)
        }
    }

    func closeRemote() {
        closeRemote(returningToList: true)
    }

    func forget(_ device: TVDevice) {
        savedDevices.removeAll { $0.id == device.id }
        CredentialStore.shared.saveDevices(savedDevices)
        CredentialStore.shared.clearClientKey(for: device.host)
        CredentialStore.shared.clearLastHost(ifMatching: device.host)
    }

    private func restoreSavedRemoteIfIdle() async {
        guard !isRemotePresented, !isOpeningRemote, let device = lastDeviceToOpen() else { return }
        let allowed = await LocalNetworkAccess.request(timeout: 8)
        guard allowed, !isRemotePresented, !userReturnedToDeviceList else { return }
        await open(device)
    }

    private func lastDeviceToOpen() -> TVDevice? {
        if let lastHost = CredentialStore.shared.lastHost(),
           let match = savedDevices.first(where: { $0.host == lastHost }) {
            return match
        }
        return savedDevices.max(by: { $0.lastSeen < $1.lastSeen })
    }

    private func closeRemote(returningToList: Bool) {
        connectGeneration += 1
        isRecoveringConnection = false
        demoClient?.disconnect()
        lgClient?.disconnect()
        samsungClient?.disconnect()
        rokuClient?.disconnect()
        demoClient = nil
        lgClient = nil
        samsungClient = nil
        rokuClient = nil
        if returningToList {
            userReturnedToDeviceList = true
        }
    }

    private func connect(_ client: some TVRemoteClient) async {
        let generation = connectGeneration
        isRecoveringConnection = true
        defer {
            if generation == connectGeneration {
                isRecoveringConnection = false
            }
        }

        for attempt in 1...maxConnectAttempts {
            guard generation == connectGeneration, isCurrent(client) else { return }
            await client.connect()
            guard generation == connectGeneration, isCurrent(client) else { return }
            if client.status == .connected || client.status == .pairing {
                return
            }
            if attempt < maxConnectAttempts {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000)
            }
        }
    }

    private func recoverActiveConnection() async {
        if let lgClient {
            await connect(lgClient)
            finishOpen(status: lgClient.status, device: lgClient.device)
        } else if let samsungClient {
            await connect(samsungClient)
            finishOpen(status: samsungClient.status, device: samsungClient.device)
        } else if let rokuClient {
            await connect(rokuClient)
            finishOpen(status: rokuClient.status, device: rokuClient.device)
        } else {
            isRecoveringConnection = false
        }
    }

    private func isCurrent(_ client: some TVRemoteClient) -> Bool {
        if let lgClient, lgClient === client { return true }
        if let samsungClient, samsungClient === client { return true }
        if let rokuClient, rokuClient === client { return true }
        if let demoClient, demoClient === client { return true }
        return false
    }

    private func finishOpen(status: ConnectionStatus, device: TVDevice) {
        if status == .connected {
            remember(device)
            CredentialStore.shared.saveLastHost(device.host)
            Haptics.success()
        } else if case .failed = status {
            Haptics.error()
        }
    }

    private func remember(_ device: TVDevice) {
        guard !device.isDemo else { return }
        var normalized = device
        normalized.host = NetworkInfo.normalizedHost(device.host)
        normalized.id = normalized.host
        if let index = savedDevices.firstIndex(where: { $0.host == normalized.host }) {
            savedDevices[index] = normalized
        } else {
            savedDevices.append(normalized)
        }
        CredentialStore.shared.saveDevices(savedDevices)
    }

    private static func uniqued(_ devices: [TVDevice]) -> [TVDevice] {
        var seen: [String: TVDevice] = [:]
        for device in devices {
            var normalized = device
            normalized.host = NetworkInfo.normalizedHost(device.host)
            normalized.id = normalized.host
            seen[normalized.host] = normalized
        }
        return seen.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func mergeSaved(_ discovered: [TVDevice]) {
        for device in discovered {
            remember(device)
        }
    }

    private func bind(_ client: some ObservableObject) {
        client.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }
}
