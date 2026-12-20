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

    private var cancellables: Set<AnyCancellable> = []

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

    func scan() async {
        await discovery.scan()
        mergeSaved(discovery.devices)
    }

    func openDemo() async {
        closeRemote()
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
        closeRemote()
        banner = nil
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
        switch resolved.brand {
        case .samsung:
            let client = SamsungTVClient(device: resolved)
            samsungClient = client
            bind(client)
            await client.connect()
            finishOpen(status: client.status, device: client.device)
        case .roku:
            let client = RokuTVClient(device: resolved)
            rokuClient = client
            bind(client)
            await client.connect()
            finishOpen(status: client.status, device: client.device)
        case .lg, .generic, .demo:
            let client = LGWebOSClient(device: resolved)
            lgClient = client
            bind(client)
            await client.connect()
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
        demoClient?.disconnect()
        lgClient?.disconnect()
        samsungClient?.disconnect()
        rokuClient?.disconnect()
        demoClient = nil
        lgClient = nil
        samsungClient = nil
        rokuClient = nil
    }

    func forget(_ device: TVDevice) {
        savedDevices.removeAll { $0.id == device.id }
        CredentialStore.shared.saveDevices(savedDevices)
        CredentialStore.shared.clearClientKey(for: device.host)
    }

    private func finishOpen(status: ConnectionStatus, device: TVDevice) {
        if status == .connected {
            remember(device)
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
